import Foundation
import SQLite3

/// A browser file that exists on disk.
public struct BrowserProfileFile: Equatable, Sendable {
    public var browser: String
    public var url: URL

    public init(browser: String, url: URL) {
        self.browser = browser
        self.url = url
    }
}

/// Bookmark and history readers for Safari, Chromium-family browsers, and Firefox.
/// SQLite files are copied, with their `-wal` and `-shm` siblings, before they are opened.
public enum BrowserData: Sendable {
    public enum BrowserDataError: Error, Equatable, Sendable, LocalizedError {
        case unreadableFile
        case snapshotFailed
        case sqlite(String)

        public var errorDescription: String? {
            switch self {
            case .unreadableFile: "The browser file could not be read."
            case .snapshotFailed: "The browser database could not be copied."
            case .sqlite(let message): message
            }
        }
    }

    /// Copies `dbURL` and any sibling `-wal` / `-shm` files into a temporary directory,
    /// opens the copy read-only, runs `body`, then removes the copy.
    public static func withSQLiteSnapshot<T>(at dbURL: URL, _ body: (OpaquePointer) throws -> T) throws -> T {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: dbURL.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            throw BrowserDataError.snapshotFailed
        }
        let staging = fm.temporaryDirectory.appendingPathComponent("jfred-sqlite-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            throw BrowserDataError.snapshotFailed
        }
        defer { try? fm.removeItem(at: staging) }

        let destination = staging.appendingPathComponent(dbURL.lastPathComponent)
        do {
            try fm.copyItem(at: dbURL, to: destination)
            for suffix in ["-wal", "-shm"] {
                let sibling = URL(fileURLWithPath: dbURL.path + suffix)
                guard fm.fileExists(atPath: sibling.path) else { continue }
                do {
                    try fm.copyItem(at: sibling, to: URL(fileURLWithPath: destination.path + suffix))
                } catch let error as CocoaError where error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile {
                    // A live browser may checkpoint and unlink -wal/-shm mid-copy.
                    continue
                }
            }
        } catch {
            throw BrowserDataError.snapshotFailed
        }

        var handle: OpaquePointer?
        let status = sqlite3_open_v2(destination.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard status == SQLITE_OK, let handle else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "unable to open sqlite"
            if let handle { _ = sqlite3_close(handle) }
            throw BrowserDataError.sqlite(message)
        }
        defer { _ = sqlite3_close(handle) }
        return try body(handle)
    }

    public static func loadSafariBookmarks(at url: URL) throws -> [BookmarkRecord] {
        guard let data = try? Data(contentsOf: url),
              let root = try? PropertyListSerialization.propertyList(from: data, format: nil) else {
            throw BrowserDataError.unreadableFile
        }
        var records: [BookmarkRecord] = []
        var seen = Set<String>()
        walkSafari(root, into: &records, seen: &seen)
        return records
    }

    public static func loadChromiumBookmarks(at url: URL, source: String) throws -> [BookmarkRecord] {
        guard let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else {
            throw BrowserDataError.unreadableFile
        }
        var records: [BookmarkRecord] = []
        var seen = Set<String>()
        for key in ["bookmark_bar", "other", "synced"] {
            guard let node = roots[key] else { continue }
            walkChromium(node, source: source, into: &records, seen: &seen)
        }
        return records
    }

    public static func loadFirefoxBookmarks(at url: URL) throws -> [BookmarkRecord] {
        try withSQLiteSnapshot(at: url) { db in
            try queryBookmarks(
                db,
                sql: """
                SELECT IFNULL(b.title, ''), p.url
                FROM moz_bookmarks b
                JOIN moz_places p ON p.id = b.fk
                WHERE b.type = 1 AND p.url IS NOT NULL AND p.url != ''
                ORDER BY b.id
                """,
                source: "Firefox"
            )
        }
    }

    public static func loadSafariHistory(at url: URL, limit: Int) throws -> [BookmarkRecord] {
        try withSQLiteSnapshot(at: url) { db in
            try queryHistory(
                db,
                sql: """
                SELECT i.url,
                       COALESCE(
                         (SELECT v2.title FROM history_visits v2
                          JOIN history_items i2 ON i2.id = v2.history_item
                          WHERE i2.url = i.url AND v2.title IS NOT NULL AND v2.title != ''
                          ORDER BY v2.visit_time DESC LIMIT 1),
                         i.url
                       )
                FROM history_items i
                JOIN history_visits v ON v.history_item = i.id
                WHERE i.url IS NOT NULL AND i.url != ''
                GROUP BY i.url
                ORDER BY MAX(v.visit_time) DESC, COUNT(v.id) DESC, i.url ASC
                LIMIT ?
                """,
                source: "Safari",
                limit: limit
            )
        }
    }

    public static func loadChromiumHistory(at url: URL, source: String, limit: Int) throws -> [BookmarkRecord] {
        try withSQLiteSnapshot(at: url) { db in
            try queryHistory(
                db,
                sql: """
                SELECT url, title
                FROM (
                    SELECT url,
                           IFNULL(title, '') AS title,
                           MAX(last_visit_time) OVER (PARTITION BY url) AS max_time,
                           MAX(visit_count) OVER (PARTITION BY url) AS max_count,
                           ROW_NUMBER() OVER (
                               PARTITION BY url
                               ORDER BY last_visit_time DESC, visit_count DESC, id DESC
                           ) AS rn
                    FROM urls
                    WHERE url IS NOT NULL AND url != ''
                )
                WHERE rn = 1
                ORDER BY max_time DESC, max_count DESC, url ASC
                LIMIT ?
                """,
                source: source,
                limit: limit
            )
        }
    }

    public static func loadFirefoxHistory(at url: URL, limit: Int) throws -> [BookmarkRecord] {
        try withSQLiteSnapshot(at: url) { db in
            try queryHistory(
                db,
                sql: """
                SELECT url, title
                FROM (
                    SELECT url,
                           IFNULL(title, '') AS title,
                           MAX(last_visit_date) OVER (PARTITION BY url) AS max_time,
                           MAX(visit_count) OVER (PARTITION BY url) AS max_count,
                           ROW_NUMBER() OVER (
                               PARTITION BY url
                               ORDER BY last_visit_date DESC, visit_count DESC, id DESC
                           ) AS rn
                    FROM moz_places
                    WHERE visit_count > 0 AND url IS NOT NULL AND url != ''
                )
                WHERE rn = 1
                ORDER BY max_time DESC, max_count DESC, url ASC
                LIMIT ?
                """,
                source: "Firefox",
                limit: limit
            )
        }
    }

    /// Safari, Chrome, Firefox, Arc, Brave, and Edge bookmark files that exist under `home`.
    public static func defaultBookmarkFiles(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BrowserProfileFile] {
        var files: [BrowserProfileFile] = []
        appendFile("Safari", home.appendingPathComponent("Library/Safari/Bookmarks.plist"), to: &files)
        appendChromiumDefaults(home: home, fileName: "Bookmarks", to: &files)
        for places in firefoxPlaces(home: home) {
            files.append(BrowserProfileFile(browser: "Firefox", url: places))
        }
        return files
    }

    /// Safari, Chrome, Firefox, Arc, Brave, and Edge history databases that exist under `home`.
    public static func defaultHistoryFiles(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [BrowserProfileFile] {
        var files: [BrowserProfileFile] = []
        appendFile("Safari", home.appendingPathComponent("Library/Safari/History.db"), to: &files)
        appendChromiumDefaults(home: home, fileName: "History", to: &files)
        for places in firefoxPlaces(home: home) {
            files.append(BrowserProfileFile(browser: "Firefox", url: places))
        }
        return files
    }

    private static let chromiumProfiles: [(browser: String, relative: String)] = [
        ("Chrome", "Library/Application Support/Google/Chrome/Default"),
        ("Arc", "Library/Application Support/Arc/User Data/Default"),
        ("Brave", "Library/Application Support/BraveSoftware/Brave-Browser/Default"),
        ("Edge", "Library/Application Support/Microsoft Edge/Default"),
    ]

    private static func appendChromiumDefaults(home: URL, fileName: String, to files: inout [BrowserProfileFile]) {
        for profile in chromiumProfiles {
            appendFile(profile.browser, home.appendingPathComponent(profile.relative).appendingPathComponent(fileName), to: &files)
        }
    }

    private static func appendFile(_ browser: String, _ url: URL, to files: inout [BrowserProfileFile]) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return }
        files.append(BrowserProfileFile(browser: browser, url: url))
    }

    private static func firefoxPlaces(home: URL) -> [URL] {
        let root = home.appendingPathComponent("Library/Application Support/Firefox", isDirectory: true)
        let ini = root.appendingPathComponent("profiles.ini")
        guard let text = try? String(contentsOf: ini, encoding: .utf8) else { return [] }
        let sections = iniSections(text)
        var profiles: [(path: String, relative: Bool, isDefault: Bool)] = []
        var installDefaults: [String] = []
        for section in sections {
            if let path = section.values["Path"] {
                let relative = section.values["IsRelative"] != "0"
                let isDefault = section.values["Default"] == "1"
                profiles.append((path, relative, isDefault))
            } else if let path = section.values["Default"], section.name.hasPrefix("Install") {
                installDefaults.append(path)
            }
        }
        let chosen: [String]
        if !installDefaults.isEmpty {
            chosen = installDefaults
        } else {
            let defaults = profiles.filter(\.isDefault).map(\.path)
            chosen = defaults.isEmpty ? profiles.map(\.path) : defaults
        }
        var urls: [URL] = []
        var seen = Set<String>()
        for path in chosen {
            let relative = profiles.first { $0.path == path }?.relative ?? !path.hasPrefix("/")
            let directory = relative ? root.appendingPathComponent(path) : URL(fileURLWithPath: path)
            let places = directory.appendingPathComponent("places.sqlite")
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: places.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            if seen.insert(places.path).inserted {
                urls.append(places)
            }
        }
        return urls.sorted { $0.path < $1.path }
    }

    private struct IniSection {
        var name: String
        var values: [String: String]
    }

    private static func iniSections(_ text: String) -> [IniSection] {
        var sections: [IniSection] = []
        var current: IniSection?
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") && line.hasSuffix("]"), line.count >= 2 {
                if let current { sections.append(current) }
                let name = String(line.dropFirst().dropLast())
                current = IniSection(name: name, values: [:])
                continue
            }
            guard var section = current, let eq = line.firstIndex(of: "=") else { continue }
            let key = String(line[..<eq]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty else { continue }
            section.values[key] = value
            current = section
        }
        if let current { sections.append(current) }
        return sections
    }

    private static func walkSafari(_ node: Any, into records: inout [BookmarkRecord], seen: inout Set<String>) {
        guard let dict = node as? [String: Any] else { return }
        if let url = (dict["URLString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty, seen.insert(url).inserted {
            let uriTitle = (dict["URIDictionary"] as? [String: Any])?["title"] as? String
            let title = preferredTitle(uriTitle ?? dict["Title"] as? String, fallback: url)
            records.append(BookmarkRecord(id: "Safari:\(url)", title: title, url: url, source: "Safari"))
        }
        if let children = dict["Children"] as? [Any] {
            for child in children { walkSafari(child, into: &records, seen: &seen) }
        }
    }

    private static func walkChromium(_ node: Any, source: String, into records: inout [BookmarkRecord], seen: inout Set<String>) {
        guard let dict = node as? [String: Any] else { return }
        if (dict["type"] as? String) == "url",
           let url = (dict["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !url.isEmpty,
           seen.insert(url).inserted {
            let title = preferredTitle(dict["name"] as? String, fallback: url)
            records.append(BookmarkRecord(id: "\(source):\(url)", title: title, url: url, source: source))
        }
        if let children = dict["children"] as? [Any] {
            for child in children {
                walkChromium(child, source: source, into: &records, seen: &seen)
            }
        }
    }

    private static func preferredTitle(_ raw: String?, fallback: String) -> String {
        let title = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? fallback : title
    }

    private static func queryBookmarks(_ db: OpaquePointer, sql: String, source: String) throws -> [BookmarkRecord] {
        let rows = try query(db, sql: sql, limit: nil)
        var records: [BookmarkRecord] = []
        var seen = Set<String>()
        for row in rows {
            let title = row.count > 0 ? row[0] : ""
            let url = row.count > 1 ? row[1] : ""
            guard !url.isEmpty, seen.insert(url).inserted else { continue }
            records.append(BookmarkRecord(id: "\(source):\(url)", title: preferredTitle(title, fallback: url), url: url, source: source))
        }
        return records
    }

    private static func queryHistory(_ db: OpaquePointer, sql: String, source: String, limit: Int) throws -> [BookmarkRecord] {
        let rows = try query(db, sql: sql, limit: limit)
        var records: [BookmarkRecord] = []
        var seen = Set<String>()
        let cap = limit < 0 ? 0 : limit
        for row in rows {
            if records.count >= cap { break }
            let url = row.count > 0 ? row[0] : ""
            let title = row.count > 1 ? row[1] : ""
            guard !url.isEmpty, seen.insert(url).inserted else { continue }
            records.append(BookmarkRecord(id: "\(source):\(url)", title: preferredTitle(title, fallback: url), url: url, source: source))
        }
        return records
    }

    private static func query(_ db: OpaquePointer, sql: String, limit: Int?) throws -> [[String]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw BrowserDataError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        defer { _ = sqlite3_finalize(statement) }
        if let limit {
            let bounded = limit < 0 ? 0 : min(limit, Int(Int32.max))
            guard sqlite3_bind_int64(statement, 1, sqlite3_int64(bounded)) == SQLITE_OK else {
                throw BrowserDataError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
        }
        var rows: [[String]] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_DONE { break }
            guard code == SQLITE_ROW else {
                throw BrowserDataError.sqlite(String(cString: sqlite3_errmsg(db)))
            }
            let columns = sqlite3_column_count(statement)
            var row: [String] = []
            row.reserveCapacity(Int(columns))
            for index in 0..<columns {
                if let text = sqlite3_column_text(statement, index) {
                    row.append(String(cString: text))
                } else {
                    row.append("")
                }
            }
            rows.append(row)
        }
        return rows
    }
}
