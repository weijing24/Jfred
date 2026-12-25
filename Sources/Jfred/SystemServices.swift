import JfredCore
import AppKit
import ApplicationServices
import Carbon
import CoreServices
import Darwin
import Foundation

final class ShellBuffer: @unchecked Sendable {
    private var data = Data()
    private let lock = NSLock()

    func append(_ chunk: Data) {
        lock.lock()
        if data.count < 400_000 { data.append(chunk) }
        lock.unlock()
    }

    func snapshot() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }
}

enum Shell {
    static func run(
        _ executable: String,
        _ arguments: [String],
        timeout: TimeInterval = 4,
        directory: URL? = nil,
        environment: [String: String]? = nil
    ) -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        if let environment { process.environment = environment }
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        let collected = ShellBuffer()
        let handle = out.fileHandleForReading
        let fd = handle.fileDescriptor
        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {
            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }
        let ioQueue = DispatchQueue(label: "dev.jim.jfred.shell.io")
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
        source.setEventHandler {
            if drainNonBlocking(fd: fd, into: collected) {
                source.cancel()
            }
        }
        source.resume()
        do {
            try process.run()
        } catch {
            ioQueue.sync { source.cancel() }
            withExtendedLifetime(out) {}
            return ""
        }
        let group = DispatchGroup()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        var timedOut = false
        if group.wait(timeout: .now() + timeout) == .timedOut {
            timedOut = true
            process.terminate()
            _ = group.wait(timeout: .now() + 0.6)
        }
        let drainTail = !timedOut
        ioQueue.sync {
            if drainTail {
                _ = drainNonBlocking(fd: fd, into: collected)
            }
            source.cancel()
        }
        withExtendedLifetime(out) {}
        return String(data: collected.snapshot(), encoding: .utf8) ?? ""
    }

    /// Reads until EOF or `EAGAIN`. `EINTR` retries. Returns `true` on EOF.
    @discardableResult
    private static func drainNonBlocking(fd: Int32, into buffer: ShellBuffer) -> Bool {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                buffer.append(Data(chunk.prefix(n)))
                continue
            }
            if n == 0 { return true }
            if errno == EINTR { continue }
            return false
        }
    }

    static func osascript(_ source: String, timeout: TimeInterval = 4) -> String {
        run("/usr/bin/osascript", ["-e", source], timeout: timeout)
    }
}

/// Runs the shell and AppleScript commands the launcher sends on the user's
/// behalf (system commands, Finder, Terminal). Each can block for its whole
/// timeout, so they run here instead of on the main thread: one at a time, in
/// the order they were asked for, so pressing volume up twice adds 20.
enum CommandQueue {
    private static let queue = DispatchQueue(label: "dev.jim.jfred.commands", qos: .userInitiated)

    static func run(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }
}

/// Runs AppleScript files (.scpt) the user opens from the launcher. One can
/// take up to its 30 s timeout, so scripts get their own serial queue and never
/// hold up volume, eject or Finder commands on `CommandQueue`. Scripts still
/// run one at a time, in the order they were opened.
enum UserScriptQueue {
    private static let queue = DispatchQueue(label: "dev.jim.jfred.user-scripts", qos: .userInitiated)

    static func run(_ work: @escaping @Sendable () -> Void) {
        queue.async(execute: work)
    }
}

/// System commands that spawn a process, run AppleScript or wait on a disk.
/// Call from `CommandQueue`, never from the main thread.
enum SystemEffectRunner {
    static func perform(_ effect: SystemEffect, ejectExclusions: [String]) {
        switch effect {
        case .setOutputVolume(let value):
            _ = Shell.osascript("set volume output volume \(value)")
        case .sleep: _ = Shell.osascript("tell application \"System Events\" to sleep")
        case .restart: _ = Shell.osascript("tell application \"System Events\" to restart")
        case .shutdown: _ = Shell.osascript("tell application \"System Events\" to shut down")
        case .logout: _ = Shell.osascript("tell application \"System Events\" to log out")
        case .lock: _ = Shell.osascript("tell application \"System Events\" to keystroke \"q\" using {command down, control down}")
        case .screensaver: _ = Shell.run("/usr/bin/open", ["-a", "ScreenSaverEngine"])
        case .emptyTrash: _ = Shell.osascript("tell application \"Finder\" to empty trash")
        case .showTrash: _ = Shell.run("/usr/bin/open", [NSHomeDirectory() + "/.Trash"])
        case .eject(let all):
            ejectDisks(all: all, exclusions: ejectExclusions)
        case .toggleDarkMode:
            _ = Shell.osascript("tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
        case .toggleHiddenFiles:
            let current = Shell.run("/usr/bin/defaults", ["read", "com.apple.finder", "AppleShowAllFiles"])
            let next = current.trimmingCharacters(in: .whitespacesAndNewlines) == "1" ? "false" : "true"
            _ = Shell.run("/usr/bin/defaults", ["write", "com.apple.finder", "AppleShowAllFiles", "-bool", next])
            _ = Shell.run("/usr/bin/killall", ["Finder"])
        case .mute: _ = Shell.osascript("set volume with output muted")
        case .volumeUp: changeVolume(10)
        case .volumeDown: changeVolume(-10)
        case .quitAll, .showDesktop, .missionControl, .launchpad, .screenshot, .unknown:
            // Not `runsOnCommandQueue`; AppModel performs these itself.
            break
        }
    }

    private static func ejectDisks(all: Bool, exclusions: [String]) {
        let keys: [URLResourceKey] = [.volumeNameKey, .volumeIsEjectableKey, .volumeIsLocalKey]
        let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? []
        for url in urls {
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.volumeIsEjectable == true else { continue }
            if !all, values.volumeIsLocal == false { continue }
            let name = values.volumeName ?? url.lastPathComponent
            if exclusions.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { continue }
            try? NSWorkspace.shared.unmountAndEjectDevice(at: url)
        }
    }

    private static func changeVolume(_ delta: Int) {
        let text = Shell.osascript("output volume of (get volume settings)")
        let current = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 50
        let next = min(100, max(0, current + delta))
        _ = Shell.osascript("set volume output volume \(next)")
    }
}

enum AppIndexer {
    static func watchPaths(preferences: Preferences) -> [String] {
        roots(preferences: preferences).map(\.0).filter { FileManager.default.fileExists(atPath: $0) }
    }

    private static func roots(preferences: Preferences) -> [(String, Int)] {
        var roots: [(String, Int)] = []
        if preferences.includeSystemApps || preferences.scopeApplications {
            roots.append(("/Applications", 4))
            roots.append(("/System/Applications", 4))
            // Cryptex copies (Safari) stay searchable when the /Applications symlink is missing.
            roots.append(("/System/Volumes/Preboot/Cryptexes/App/System/Applications", 4))
        }
        if preferences.includeUserApps {
            roots.append(((NSHomeDirectory() as NSString).appendingPathComponent("Applications"), 4))
        }
        if preferences.includePreferencePanes {
            roots.append(("/Library/PreferencePanes", 1))
            roots.append(("/System/Library/PreferencePanes", 1))
            roots.append(((NSHomeDirectory() as NSString).appendingPathComponent("Library/PreferencePanes"), 1))
        }
        for path in preferences.scopePaths {
            roots.append(((path as NSString).expandingTildeInPath, 4))
        }
        return roots
    }

    /// Finder lives in CoreServices, which is not scanned. Keep it searchable.
    private static func finderRecord() -> AppRecord? {
        let path = "/System/Library/CoreServices/Finder.app"
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        return AppRecord(id: path, name: "Finder", path: path, aliases: matchFields(forName: "Finder"))
    }

    static func applications(preferences: Preferences) -> [AppRecord] {
        let roots = roots(preferences: preferences)
        var seen = Set<String>()
        var apps: [AppRecord] = []
        for (root, depth) in roots {
            for app in scan(root: root, maxDepth: depth) {
                let canonical = URL(fileURLWithPath: app.path).resolvingSymlinksInPath().path
                if seen.insert(canonical).inserted {
                    apps.append(app)
                }
            }
        }
        if preferences.includeSystemApps, let finder = finderRecord() {
            let canonical = URL(fileURLWithPath: finder.path).resolvingSymlinksInPath().path
            if seen.insert(canonical).inserted {
                apps.append(finder)
            }
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func scan(root: String, maxDepth: Int) -> [AppRecord] {
        let rootURL = URL(fileURLWithPath: root)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root, isDirectory: &isDir), isDir.boolValue else { return [] }
        let keys: [URLResourceKey] = [.isHiddenKey, .isSymbolicLinkKey, .isAliasFileKey]
        guard let enumerator = FileManager.default.enumerator(at: rootURL, includingPropertiesForKeys: keys, options: []) else { return [] }
        let rootCount = rootURL.pathComponents.count
        var results: [AppRecord] = []
        while let url = enumerator.nextObject() as? URL {
            if results.count >= 4000 { break }
            let depth = url.pathComponents.count - rootCount
            if depth > maxDepth {
                enumerator.skipDescendants()
                continue
            }
            if url.lastPathComponent.hasPrefix(".") {
                enumerator.skipDescendants()
                continue
            }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let ext = url.pathExtension.lowercased()
            if values?.isHidden == true {
                let link = values?.isSymbolicLink == true || values?.isAliasFile == true
                let bundle = ext == "app" || ext == "prefpane"
                guard bundle && link else {
                    enumerator.skipDescendants()
                    continue
                }
                let resolved = resolvedBundle(url)
                let targetHidden = (try? resolved.resourceValues(forKeys: [.isHiddenKey]))?.isHidden == true
                guard FileManager.default.fileExists(atPath: resolved.path), !targetHidden else {
                    enumerator.skipDescendants()
                    continue
                }
            }
            if ext == "app" || ext == "prefpane" {
                let resolved = resolvedBundle(url)
                var name = FileManager.default.displayName(atPath: resolved.path)
                for suffix in [".app", ".prefPane", ".prefpane"] where name.hasSuffix(suffix) {
                    name = String(name.dropLast(suffix.count))
                }
                if ext == "prefpane" {
                    name = PreferencePaneNames.displayName(for: resolved, fallback: name)
                }
                let aliases = bundleAliases(for: resolved, displayName: name)
                let standardRoot = url.path.hasPrefix("/Applications/") || url.path.hasPrefix("/System/Applications/")
                let recordPath = standardRoot ? url.path : resolved.path
                results.append(AppRecord(id: recordPath, name: name, path: recordPath, aliases: aliases))
                enumerator.skipDescendants()
                continue
            }
            let last = url.lastPathComponent
            if last == "node_modules" || last == ".git" {
                enumerator.skipDescendants()
            }
        }
        return results
    }

    /// Extra names for bundles whose identifier is the stable search key.
    private static let bundleIdentifierAliases: [String: [String]] = [
        "com.apple.ScreenSharing": ["VNC"],
    ]

    static func bundleAliases(for url: URL, displayName: String) -> [String] {
        var aliases: [String] = []
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        let plist = propertyList(at: plistURL) ?? [:]
        for key in ["CFBundleName", "CFBundleDisplayName"] {
            if let value = plist[key] as? String {
                appendAlias(value, to: &aliases, displayName: displayName)
            }
        }
        if let identifier = plist["CFBundleIdentifier"] as? String,
           let extras = bundleIdentifierAliases[identifier] {
            for extra in extras {
                appendAlias(extra, to: &aliases, displayName: displayName)
            }
        }
        if let keywords = plist["MDItemKeywords"] as? String {
            appendKeywords(keywords, to: &aliases, displayName: displayName)
        } else if let keywords = plist["MDItemKeywords"] as? [String] {
            for keyword in keywords {
                appendKeywords(keyword, to: &aliases, displayName: displayName)
            }
        }
        let loctableURL = url.appendingPathComponent("Contents/Resources/InfoPlist.loctable")
        if let table = propertyList(at: loctableURL) {
            var seenLocales = Set<String>()
            for key in loctableKeys() {
                let folded = key.lowercased()
                guard seenLocales.insert(folded).inserted else { continue }
                guard let entry = localizedEntry(table, key: key),
                      let keywords = entry["MDItemKeywords"] else { continue }
                appendKeywords(keywords, to: &aliases, displayName: displayName)
            }
        }
        return Array(matchFields(forName: displayName, aliases: aliases).dropFirst())
    }

    private static func propertyList(at url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { return nil }
        return plist
    }

    /// Preferred languages, then English and Base. Caps the loctable walk.
    private static func loctableKeys() -> [String] {
        var keys: [String] = []
        func add(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if !keys.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                keys.append(trimmed)
            }
        }
        for language in Locale.preferredLanguages.prefix(6) {
            add(language)
            let pieces = language.split(separator: "-").map(String.init)
            if let languageCode = pieces.first {
                add(languageCode)
            }
            if pieces.count >= 2 {
                add(pieces[0] + "-" + pieces[1])
                add(pieces[0] + "_" + pieces[1])
            }
            if pieces.count >= 3 {
                add(pieces[0] + "_" + pieces[2])
                add(pieces[0] + "-" + pieces[2])
            }
            add(language.replacingOccurrences(of: "-", with: "_"))
        }
        for extra in ["en", "en_US", "en-US", "Base"] {
            add(extra)
        }
        return keys
    }

    private static func localizedEntry(_ table: [String: Any], key: String) -> [String: String]? {
        let value = table[key] ?? table.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }?.value
        guard let value else { return nil }
        if let strings = value as? [String: String] { return strings }
        if let typed = value as? [String: Any] {
            var strings: [String: String] = [:]
            for (entryKey, entryValue) in typed {
                if let text = entryValue as? String { strings[entryKey] = text }
            }
            return strings
        }
        return nil
    }

    private static func appendKeywords(_ raw: String, to aliases: inout [String], displayName: String) {
        for part in raw.components(separatedBy: CharacterSet(charactersIn: ",，;；")) {
            appendAlias(part, to: &aliases, displayName: displayName)
        }
    }

    private static func appendAlias(_ raw: String, to aliases: inout [String], displayName: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, aliases.count < 32 else { return }
        guard trimmed.caseInsensitiveCompare(displayName) != .orderedSame else { return }
        guard !aliases.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) else { return }
        aliases.append(trimmed)
    }

    private static func resolvedBundle(_ url: URL) -> URL {
        if let values = try? url.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey]) {
            if values.isAliasFile == true, let destination = try? URL(resolvingAliasFileAt: url) {
                return destination
            }
            if values.isSymbolicLink == true {
                return url.resolvingSymlinksInPath()
            }
        }
        return url
    }
}

enum PreferencePaneNames {
    private static let mapped: [String: String] = [
        "Accounts.prefPane": "Users & Groups",
        "AppleIDPrefPane.prefPane": "Apple ID",
        "Appearance.prefPane": "Appearance",
        "DateAndTime.prefPane": "Date & Time",
        "DesktopScreenEffectsPref.prefPane": "Desktop & Screen Saver",
        "FamilySharingPrefPane.prefPane": "Family",
        "PrintAndScan.prefPane": "Printers & Scanners",
        "PrivacyAndSecurity.prefPane": "Privacy & Security",
        "SharingPref.prefPane": "Sharing",
        "TouchID.prefPane": "Touch ID",
        "UniversalAccessPref.prefPane": "Accessibility",
        "Notifications.prefPane": "Notifications",
        "Sound.prefPane": "Sound",
        "Network.prefPane": "Network",
        "Bluetooth.prefPane": "Bluetooth",
        "Battery.prefPane": "Battery",
        "Displays.prefPane": "Displays",
        "Trackpad.prefPane": "Trackpad",
        "Mouse.prefPane": "Mouse",
        "Keyboard.prefPane": "Keyboard",
        "Desktop.prefPane": "Desktop",
        "Dock.prefPane": "Dock",
        "Spotlight.prefPane": "Spotlight",
        "TimeMachine.prefPane": "Time Machine",
        "SoftwareUpdate.prefPane": "Software Update",
    ]

    static func displayName(for url: URL, fallback: String) -> String {
        let bundled = bundleName(url)
        let stem = url.deletingPathExtension().lastPathComponent
        if let bundled, bundled.caseInsensitiveCompare(stem) != .orderedSame {
            return bundled
        }
        if let known = mapped[url.lastPathComponent] { return known }
        return bundled ?? fallback
    }

    private static func bundleName(_ url: URL) -> String? {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let name = plist[key] as? String {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }
}

/// Where the file search looks. `SpotlightSearch` runs the queries.
enum FileSearch {
    static func scopeRoots(_ preferences: Preferences) -> [String] {
        // Read mount points from the kernel's cache. Calling stat or statfs on a
        // network mount (an NFS share, ~/OrbStack) can block until the server
        // answers, so those are ruled out before anything touches them.
        let remote = networkMounts()
        var roots: [String] = []
        if preferences.scopeApplications {
            roots.append("/Applications")
            roots.append("/System/Applications")
        }
        if preferences.scopeHome {
            let configured = preferences.fileCustomHomeFolder.trimmingCharacters(in: .whitespaces)
            let homePath = (configured.isEmpty || configured == "~")
                ? NSHomeDirectory()
                : (configured as NSString).expandingTildeInPath
            // Names only: asking for resource values would stat every entry.
            if !isUnder(homePath, remote), let names = try? FileManager.default.contentsOfDirectory(atPath: homePath) {
                for name in names.sorted() where !name.hasPrefix(".") {
                    let path = (homePath as NSString).appendingPathComponent(name)
                    if shouldIndex(path, remote: remote) { roots.append(path) }
                }
            }
        }
        for path in preferences.scopePaths {
            let expanded = (path as NSString).expandingTildeInPath
            if shouldIndex(expanded, remote: remote) { roots.append(expanded) }
        }
        var seen = Set<String>()
        return roots.filter { seen.insert($0).inserted }
    }

    /// Home music libraries and network mounts each raise a privacy prompt.
    private static func shouldIndex(_ path: String, remote: [String]) -> Bool {
        if isUnder(path, remote) { return false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return false }
        let name = (path as NSString).lastPathComponent
        if name == "Library" || name == "Music" { return false }
        var info = statfs()
        guard statfs(path, &info) == 0 else { return false }
        return info.f_flags & UInt32(MNT_LOCAL) != 0
    }

    private static func isUnder(_ path: String, _ mounts: [String]) -> Bool {
        mounts.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Mount points of file systems that are not local, without contacting them.
    private static func networkMounts() -> [String] {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return [] }
        var paths: [String] = []
        for index in 0..<Int(count) {
            var info = mounts[index]
            guard info.f_flags & UInt32(MNT_LOCAL) == 0 else { continue }
            let path = withUnsafeBytes(of: &info.f_mntonname) { raw in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if path.count > 1 { paths.append(path) }
        }
        return paths
    }
}

enum BookmarkIndex {
    static func load(preferences: Preferences, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [LinkRecord] {
        BrowserDataIndex.bookmarks(preferences: preferences, home: home).map {
            LinkRecord(id: $0.id, title: $0.title, url: $0.url, source: $0.source)
        }
    }

    static func history(preferences: Preferences, home: URL = FileManager.default.homeDirectoryForCurrentUser, limit: Int = BrowserDataIndex.historyLimit) -> [BookmarkRecord] {
        BrowserDataIndex.history(preferences: preferences, home: home, limit: limit)
    }
}

/// Bookmark and history reads for Safari, Chrome, Firefox, Arc, Brave and Edge.
/// History databases go through `BrowserData`, which copies the SQLite file and
/// its `-wal` / `-shm` siblings before opening the copy read-only.
/// Neither method hops to the main actor.
enum BrowserDataIndex {
    static let historyLimit = 500

    static func bookmarks(preferences: Preferences, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BookmarkRecord] {
        var rows: [BookmarkRecord] = []
        for file in BrowserData.defaultBookmarkFiles(home: home) where browserEnabled(file.browser, preferences) {
            rows.append(contentsOf: loadBookmarks(file))
        }
        return dedupe(rows)
    }

    static func history(preferences: Preferences, home: URL = FileManager.default.homeDirectoryForCurrentUser, limit: Int = historyLimit) -> [BookmarkRecord] {
        guard preferences.browserHistoryEnabled else { return [] }
        let cap = min(max(0, limit), 2000)
        var buckets: [[BookmarkRecord]] = []
        for file in BrowserData.defaultHistoryFiles(home: home) where browserEnabled(file.browser, preferences) {
            buckets.append(loadHistory(file, limit: cap))
        }
        return mergeRoundRobin(buckets, limit: cap)
    }

    private static func browserEnabled(_ browser: String, _ preferences: Preferences) -> Bool {
        switch browser {
        case "Safari": return preferences.safariBookmarks
        case "Chrome": return preferences.chromeBookmarks
        case "Firefox": return preferences.firefoxBookmarks
        case "Arc": return preferences.arcBookmarks
        case "Brave": return preferences.braveBookmarks
        case "Edge": return preferences.edgeBookmarks
        default: return false
        }
    }

    private static func loadBookmarks(_ file: BrowserProfileFile) -> [BookmarkRecord] {
        switch file.browser {
        case "Safari":
            return (try? BrowserData.loadSafariBookmarks(at: file.url)) ?? []
        case "Firefox":
            return (try? BrowserData.loadFirefoxBookmarks(at: file.url)) ?? []
        default:
            return (try? BrowserData.loadChromiumBookmarks(at: file.url, source: file.browser)) ?? []
        }
    }

    private static func loadHistory(_ file: BrowserProfileFile, limit: Int) -> [BookmarkRecord] {
        switch file.browser {
        case "Safari":
            return (try? BrowserData.loadSafariHistory(at: file.url, limit: limit)) ?? []
        case "Firefox":
            return (try? BrowserData.loadFirefoxHistory(at: file.url, limit: limit)) ?? []
        default:
            return (try? BrowserData.loadChromiumHistory(at: file.url, source: file.browser, limit: limit)) ?? []
        }
    }

    private static func dedupe(_ rows: [BookmarkRecord]) -> [BookmarkRecord] {
        var seen = Set<String>()
        var out: [BookmarkRecord] = []
        for row in rows {
            let url = row.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty, seen.insert(url).inserted else { continue }
            out.append(row)
        }
        return out
    }

    /// One row per URL, taking turns across browsers so one profile cannot fill the cap.
    private static func mergeRoundRobin(_ buckets: [[BookmarkRecord]], limit: Int) -> [BookmarkRecord] {
        var merged: [BookmarkRecord] = []
        var seen = Set<String>()
        var index = 0
        while merged.count < limit {
            var progressed = false
            for bucket in buckets {
                guard index < bucket.count else { continue }
                progressed = true
                let row = bucket[index]
                let url = row.url.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty, seen.insert(url).inserted else { continue }
                merged.append(row)
                if merged.count >= limit { break }
            }
            if !progressed { break }
            index += 1
        }
        return merged
    }
}

enum DictionaryLookup {
    /// Spelling guesses for `word`. Empty when the checker accepts it.
    /// `NSSpellChecker` is main-thread-only, so a background caller hops over.
    static func spell(_ word: String) -> [String] {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if Thread.isMainThread { return spellOnMain(trimmed) }
        return DispatchQueue.main.sync { spellOnMain(trimmed) }
    }

    private static func spellOnMain(_ word: String) -> [String] {
        let checker = NSSpellChecker.shared
        let language = checker.language()
        let range = checker.checkSpelling(of: word, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        guard range.location != NSNotFound, range.length > 0 else { return [] }
        let guesses = checker.guesses(forWordRange: range, in: word, language: language, inSpellDocumentWithTag: 0) ?? []
        var seen = Set<String>()
        var results: [String] = []
        for guess in guesses {
            let trimmed = guess.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed.lowercased()).inserted else { continue }
            results.append(trimmed)
        }
        return results
    }

    static func define(_ word: String) -> String? {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let range = CFRange(location: 0, length: (trimmed as NSString).length)
        guard let value = DCSCopyTextDefinition(nil, trimmed as CFString, range)?.takeRetainedValue() else { return nil }
        let text = value as String
        return text.isEmpty ? nil : text
    }
}

enum OnePassword {
    static func items() -> [AppRecord] {
        let binaries = ["/opt/homebrew/bin/op", "/usr/local/bin/op", "/usr/bin/op"]
        guard let binary = binaries.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return [] }
        let text = Shell.run(binary, ["item", "list", "--format=json"], timeout: 12)
        guard let data = text.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return [] }
        return rows.compactMap { row in
            guard let id = row["id"] as? String, let title = row["title"] as? String else { return nil }
            return AppRecord(id: id, name: title, path: id)
        }
    }
}

enum Accessibility {
    static func prompt() -> Bool {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func trusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func selectedText() -> String? {
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focused as! AXUIElement, kAXSelectedTextAttribute as CFString, &value) == .success,
              let text = value as? String,
              !text.isEmpty else { return nil }
        return text
    }

    static func finderSelection() -> [String] {
        let text = Shell.osascript("""
        tell application "Finder"
          try
            set sel to selection as alias list
          on error
            return ""
          end try
          set out to ""
          repeat with f in sel
            set out to out & POSIX path of f & linefeed
          end repeat
          return out
        end tell
        """)
        return text.split(separator: "\n").map(String.init).filter { $0.hasPrefix("/") }
    }
}

/// Post one key press. Returns false when the events could not be created.
@discardableResult
func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) -> Bool {
    guard let down = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: true),
          let up = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: false) else { return false }
    down.flags = flags
    up.flags = flags
    down.post(tap: .cghidEventTap)
    up.post(tap: .cghidEventTap)
    return true
}

/// Virtual key codes Jfred posts.
enum KeyCode {
    static let v: CGKeyCode = 9
    static let delete: CGKeyCode = 51
    static let leftArrow: CGKeyCode = 123
}

final class SnippetExpander: @unchecked Sendable {
    /// Non-zero tag stamped on keystrokes this expander posts, so the tap ignores them.
    static let syntheticEventTag: Int64 = 0x4A465244

    static let shared = SnippetExpander()
    private let lock = NSLock()
    private var enabled = false
    private var suspended = false
    private var snippets: [String: String] = [:]
    private var richSnippets: [String: Data] = [:]
    private var buffer = ""
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var tapWarningStorage = ""
    private var wordBased = true
    private var playSound = true
    private var restoreClipboard = true
    private var expandImmediately = false
    private var ignoreApps: [String] = []
    private var frontBundle = ""
    private var frontName = ""
    private var frontObserver: NSObjectProtocol?
    private let syntheticSource: CGEventSource? = {
        let source = CGEventSource(stateID: .hidSystemState)
        source?.userData = SnippetExpander.syntheticEventTag
        return source
    }()

    var tapWarning: String {
        lock.lock()
        defer { lock.unlock() }
        return tapWarningStorage
    }

    func update(enabled: Bool, snippets: [Snippet], wordBased: Bool = true, playSound: Bool = true, restoreClipboard: Bool = true, ignoreApps: [String] = [], expandImmediately: Bool = false) {
        lock.lock()
        self.enabled = enabled
        self.wordBased = wordBased
        self.playSound = playSound
        self.restoreClipboard = restoreClipboard
        self.expandImmediately = expandImmediately
        self.ignoreApps = ignoreApps
        let autoExpandable = snippets.filter(\.autoExpand)
        self.snippets = Dictionary(autoExpandable.map { ($0.keyword, $0.text) }, uniquingKeysWith: { first, _ in first })
        self.richSnippets = Dictionary(
            autoExpandable.compactMap { snippet -> (String, Data)? in
                guard let rtf = snippet.rtf, !rtf.isEmpty else { return nil }
                return (snippet.keyword, rtf)
            },
            uniquingKeysWith: { first, _ in first }
        )
        if !enabled { tapWarningStorage = "" }
        lock.unlock()
        watchFrontmostApp()
        if enabled { install() }
    }

    func setSuspended(_ value: Bool) {
        lock.lock()
        suspended = value
        if value { buffer = "" }
        lock.unlock()
    }

    private func install() {
        lock.lock()
        let exists = tap != nil
        lock.unlock()
        if exists { return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
        guard let created = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                SnippetExpander.shared.reenableTap()
                return Unmanaged.passUnretained(event)
            }
            if event.getIntegerValueField(.eventSourceUserData) == SnippetExpander.syntheticEventTag {
                return Unmanaged.passUnretained(event)
            }
            SnippetExpander.shared.handle(event)
            return Unmanaged.passUnretained(event)
        }, userInfo: nil) else {
            lock.lock()
            tapWarningStorage = "Snippet auto-expansion needs Accessibility or Input Monitoring permission. Open System Settings → Privacy & Security and allow Jfred."
            lock.unlock()
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, created, 0)
        lock.lock()
        tap = created
        self.source = source
        tapWarningStorage = ""
        lock.unlock()
        // A .defaultTap holds every keystroke in every app until the callback
        // returns. Serve it from its own run loop so a busy main thread (a
        // synchronous osascript, a state save, a slow search) cannot stall typing
        // system-wide or get the tap disabled by timeout.
        let thread = Thread { [self] in
            self.runTapLoop()
        }
        thread.name = "Jfred snippet expander tap"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    /// Body of the tap thread. The source stays attached for the life of the app,
    /// so `CFRunLoopRun` does not return.
    private func runTapLoop() {
        lock.lock()
        let tap = self.tap
        let source = self.source
        lock.unlock()
        guard let tap, let source else { return }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopRun()
    }

    /// Called on the tap thread when macOS disables the tap.
    private func reenableTap() {
        lock.lock()
        let tap = self.tap
        lock.unlock()
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Runs on the tap thread. Keep it non-blocking: read state under the lock and
    /// hand any expansion to the main queue.
    private func watchFrontmostApp() {
        if frontObserver == nil {
            frontObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                self?.rememberFrontApp(app)
            }
        }
        rememberFrontApp(NSWorkspace.shared.frontmostApplication)
    }

    private func rememberFrontApp(_ app: NSRunningApplication?) {
        lock.lock()
        frontBundle = app?.bundleIdentifier ?? ""
        frontName = app?.localizedName ?? ""
        lock.unlock()
    }

    private func clearBuffer() {
        lock.lock()
        buffer = ""
        lock.unlock()
    }

    private func handle(_ event: CGEvent) {
        lock.lock()
        let active = enabled && !suspended
        let table = snippets
        let wordBasedMatch = wordBased
        let immediate = expandImmediately
        let excluded = ignoreApps
        let bundle = frontBundle
        let name = frontName
        lock.unlock()
        guard active else { return }
        if IsSecureEventInputEnabled() {
            clearBuffer()
            return
        }
        if SnippetMatching.appExcluded(bundleIdentifier: bundle, localizedName: name, rules: excluded) {
            clearBuffer()
            return
        }
        let flags = event.flags
        let hasModifier = flags.contains(.maskCommand) || flags.contains(.maskControl) || flags.contains(.maskAlternate)
        let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        event.keyboardGetUnicodeString(maxStringLength: 4, actualStringLength: &length, unicodeString: &chars)
        let text = String(utf16CodeUnits: chars, count: length)
        lock.lock()
        let shouldCheck = SnippetTypingBuffer.consume(
            buffer: &buffer,
            keyCode: keyCode,
            text: text,
            hasCommandOrCtrlOrAlt: hasModifier
        )
        let current = buffer
        let rtfTable = richSnippets
        lock.unlock()
        guard shouldCheck else { return }
        guard let match = SnippetMatching.expansion(buffer: current, table: table, wordBased: wordBasedMatch, expandImmediately: immediate) else { return }
        let rtf = rtfTable[match.keyword]
        clearBuffer()
        DispatchQueue.main.async {
            self.expand(match.replacement, rtf: rtf, deleting: match.deletes)
        }
    }

    /// Replace the typed keyword with the snippet. Pasteboard work stays on main.
    @MainActor
    private func expand(_ replacement: String, rtf: Data?, deleting deletes: Int) {
        // Read before the temporary write below replaces the clipboard.
        let history = AppRuntime.model?.clipboardCoordinator.recentTextHistory() ?? []
        let clipboard = TemporaryClipboard.userText()
        let pasteDelayMs = AppRuntime.model?.preferences.pasteDelayMs ?? 80
        let restoreDelay = max(0.35, Double(max(0, pasteDelayMs)) / 1000.0 + 0.25)
        lock.lock()
        buffer = ""
        let restore = restoreClipboard
        let sound = playSound
        lock.unlock()
        postSynthetic(KeyCode.delete, count: deletes)
        let pending: ClipboardRestore?
        let expansion: SnippetExpansion
        if let rtf, !rtf.isEmpty,
           let rich = ClipboardBoard.expandRichText(rtf: rtf, clipboard: clipboard, clipboardHistory: history) {
            expansion = SnippetExpansion(text: rich.plainText, cursorOffset: rich.cursorOffset)
            pending = TemporaryClipboard.writeRich(rtf: rich.rtf, plainText: rich.plainText, restoring: restore)
        } else {
            expansion = expandSnippet(replacement, clipboard: clipboard, clipboardHistory: history)
            pending = TemporaryClipboard.write(expansion.text, restoring: restore)
        }
        postSynthetic(KeyCode.v, flags: .maskCommand)
        if expansion.cursorOffset > 0 {
            let offset = expansion.cursorOffset
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
                self.postSynthetic(KeyCode.leftArrow, count: offset)
            }
        }
        if let pending {
            DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
                TemporaryClipboard.restore(pending)
            }
        }
        if sound { NSSound(named: "Purr")?.play() }
        AppRuntime.model?.record(category: "expansion")
    }

    /// Post synthetic key presses the tap must not read as typing: the deletes
    /// and ⌘V of an expansion, and the Left Arrows that place a `{cursor}`.
    /// Each event carries `syntheticEventTag` so the tap callback skips it.
    func postSynthetic(_ keyCode: CGKeyCode, flags: CGEventFlags = [], count: Int = 1) {
        guard count > 0 else { return }
        for _ in 0..<count {
            guard let down = CGEvent(keyboardEventSource: syntheticSource, virtualKey: keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: syntheticSource, virtualKey: keyCode, keyDown: false) else { continue }
            down.flags = flags
            up.flags = flags
            down.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
            up.setIntegerValueField(.eventSourceUserData, value: Self.syntheticEventTag)
            syntheticSource?.userData = Self.syntheticEventTag
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}

enum SupportPaths {
    /// Local hint so launch can open the sync folder before `state.json` is read.
    private static let syncFolderDefaultsKey = "dev.jim.jfred.syncFolder"

    static func configuredSyncFolder() -> String {
        UserDefaults.standard.string(forKey: syncFolderDefaultsKey) ?? ""
    }

    static func storeSyncFolder(_ path: String) {
        UserDefaults.standard.set(path, forKey: syncFolderDefaultsKey)
    }

    /// Always `~/Library/Application Support/JfredLocal`, mode 0700.
    static func localDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url = appSupport.appendingPathComponent("JfredLocal", isDirectory: true)
        adoptPreviousState(into: url)
        secureDirectory(url)
        return url
    }

    /// `syncFolder/JfredLocal` when configured, otherwise `localDirectory()`.
    static func syncDirectory(syncFolder: String) -> URL {
        guard !syncFolder.isEmpty else { return localDirectory() }
        let base = URL(fileURLWithPath: (syncFolder as NSString).expandingTildeInPath, isDirectory: true)
        let url = base.appendingPathComponent("JfredLocal", isDirectory: true)
        secureDirectory(url)
        return url
    }

    static func directory(syncFolder: String) -> URL {
        syncDirectory(syncFolder: syncFolder)
    }

    /// Clipboard images stay on this Mac, never in the sync folder.
    static func clipImagesDirectory() -> URL {
        let url = localDirectory().appendingPathComponent("ClipImages", isDirectory: true)
        secureDirectory(url)
        return url
    }

    /// Prefer the local ClipImages file. Fall back to a pre-migration copy under the sync folder.
    static func resolvedClipImagePath(_ stored: String, syncFolder: String) -> String {
        let name = (stored as NSString).lastPathComponent
        let local = clipImagesDirectory().appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: local) { return local }
        if FileManager.default.fileExists(atPath: stored) { return stored }
        let legacy = syncDirectory(syncFolder: syncFolder)
            .appendingPathComponent("ClipImages", isDirectory: true)
            .appendingPathComponent(name).path
        if FileManager.default.fileExists(atPath: legacy) { return legacy }
        return local
    }

    private static func secureDirectory(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
    }

    private static func adoptPreviousState(into directory: URL) {
        let destination = directory.appendingPathComponent("state.json")
        if FileManager.default.fileExists(atPath: destination.path) { return }
        let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JlfredLocal/state.json")
        guard FileManager.default.fileExists(atPath: legacy.path) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.copyItem(at: legacy, to: destination)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
    }
}

/// Shared WAL SQLite handles keyed by directory so hot paths reuse one open
/// connection instead of re-opening and re-running schema checks on every write.
final class LocalStorePool: @unchecked Sendable {
    static let shared = LocalStorePool()
    private let lock = NSLock()
    private var stores: [String: LocalSQLiteStore] = [:]

    func store(at directory: URL) -> LocalSQLiteStore? {
        let key = directory.standardizedFileURL.path
        let dbPath = directory.appendingPathComponent(LocalSQLiteStore.fileName).path
        lock.lock()
        if let cached = stores[key], FileManager.default.fileExists(atPath: dbPath) {
            lock.unlock()
            return cached
        }
        stores[key] = nil
        lock.unlock()
        guard let opened = try? LocalSQLiteStore(directory: directory) else { return nil }
        lock.lock()
        if let existing = stores[key], FileManager.default.fileExists(atPath: dbPath) {
            lock.unlock()
            return existing
        }
        stores[key] = opened
        lock.unlock()
        return opened
    }
}
