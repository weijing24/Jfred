import AppKit
import Foundation
import JfredCore

/// Disk work for clipboard images. Implementations must do the file work off
/// the main actor. `ClipboardImageStore` is the live actor.
protocol ClipboardImageStoring: Sendable {
    func write(data: Data, type: String, directory: URL) async -> String?
    func read(at path: String) async -> Data?
    func remove(at path: String) async
}

extension ClipboardImageStore: ClipboardImageStoring {}

/// Plain-text write used after a Fast Append merge. Returns the pasteboard
/// change count so polling does not ingest the write again.
@MainActor
protocol ClipboardPasteboarding: AnyObject {
    func writeMarkedPlainText(_ text: String) -> Int
    var changeCount: Int { get }
}

@MainActor
protocol ClipboardSoundPlaying: AnyObject {
    func playFastAppend()
}

protocol ClipPersisting: Sendable {
    func upsert(_ clip: ClipItem)
}

/// One pasteboard observation. Tests supply this instead of `NSPasteboard`.
struct ClipboardSample: Sendable, Equatable {
    var changeCount: Int
    var typeIdentifiers: Set<String>
    var isOwnWrite: Bool
    var text: String?
    var html: Data?
    var rtf: Data?
    var image: Data?
    var imageType: String?
    var filePaths: [String]
    var sourceBundleID: String
    var sourceName: String
    var sourcePath: String?

    init(
        changeCount: Int,
        typeIdentifiers: Set<String> = [],
        isOwnWrite: Bool = false,
        text: String? = nil,
        html: Data? = nil,
        rtf: Data? = nil,
        image: Data? = nil,
        imageType: String? = nil,
        filePaths: [String] = [],
        sourceBundleID: String = "",
        sourceName: String = "",
        sourcePath: String? = nil
    ) {
        self.changeCount = changeCount
        self.typeIdentifiers = typeIdentifiers
        self.isOwnWrite = isOwnWrite
        self.text = text
        self.html = html
        self.rtf = rtf
        self.image = image
        self.imageType = imageType
        self.filePaths = filePaths
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.sourcePath = sourcePath
    }
}

@MainActor
protocol ClipboardSampling: AnyObject {
    var currentChangeCount: Int { get }
    func sample() -> ClipboardSample
}

/// Pure Fast Append decision: a second plain-text copy inside `window` merges
/// onto the latest text clip. Rich flavors and non-text clips never merge.
enum ClipboardFastAppend {
    static let window: TimeInterval = 1.2

    struct Proposal: Equatable, Sendable {
        var merged: String
        var playSound: Bool
    }

    static func separator(named name: String) -> String {
        switch name {
        case "space": return " "
        case "none": return ""
        case "newline": return "\n"
        default: return "\n"
        }
    }

    static func proposal(
        enabled: Bool,
        latest: ClipItem?,
        incoming: String,
        now: Date,
        separatorName: String,
        playSound: Bool,
        window: TimeInterval = ClipboardFastAppend.window
    ) -> Proposal? {
        guard enabled, let latest else { return nil }
        let kind = latest.kind ?? "text"
        guard kind == "text" else { return nil }
        guard latest.html == nil, latest.rtf == nil else { return nil }
        let trimmed = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, incoming != latest.text else { return nil }
        let elapsed = now.timeIntervalSince(latest.date)
        guard elapsed >= 0, elapsed <= window else { return nil }
        let merged = latest.text + separator(named: separatorName) + incoming
        return Proposal(merged: merged, playSound: playSound)
    }
}

/// How a snippet should hit the pasteboard. Rich snippets keep their RTF.
enum SnippetPastePlan: Equatable {
    case plain(text: String, cursorOffset: Int)
    case rich(plain: String, rtf: Data, cursorOffset: Int)
}

/// Clipboard history: polling, filters, retention, Fast Append and snippet paste.
@MainActor
@Observable
final class ClipboardCoordinator {
    private(set) var clips: [ClipItem] = []

    @ObservationIgnored var clipChange = 0
    @ObservationIgnored var clock: @MainActor () -> Date = { Date() }
    @ObservationIgnored var imageStore: any ClipboardImageStoring
    @ObservationIgnored var pasteboard: any ClipboardPasteboarding
    @ObservationIgnored var sounds: any ClipboardSoundPlaying
    @ObservationIgnored var clipStore: any ClipPersisting
    @ObservationIgnored var sampler: any ClipboardSampling
    /// Mark clips dirty and schedule a save. Not called while loading from disk.
    @ObservationIgnored var onClipsEdited: (() -> Void)?
    /// Latest image read, write or delete. Tests await this instead of sleeping.
    @ObservationIgnored private(set) var imageIO: Task<Void, Never>?
    /// Image directory swept for orphans. Nil uses the local ClipImages folder.
    @ObservationIgnored var clipImagesRoot: URL?
    @ObservationIgnored private var lastOrphanSweep: Date?

    init(
        imageStore: any ClipboardImageStoring = ClipboardImageStore.shared,
        pasteboard: any ClipboardPasteboarding = LiveClipboardPasteboard(),
        sounds: any ClipboardSoundPlaying = SystemClipboardSound(),
        clipStore: any ClipPersisting = LiveClipStore(),
        sampler: any ClipboardSampling = LiveClipboardSampler()
    ) {
        self.imageStore = imageStore
        self.pasteboard = pasteboard
        self.sounds = sounds
        self.clipStore = clipStore
        self.sampler = sampler
    }

    func updateFromBinding(_ clips: [ClipItem]) {
        self.clips = clips
        onClipsEdited?()
    }

    /// Load path. Does not schedule a save.
    func replaceLoadedClips(_ clips: [ClipItem]) {
        self.clips = clips
        sweepOrphanImages()
    }

    func recentTextHistory(limit: Int = 20) -> [String] {
        guard limit > 0 else { return [] }
        var rows: [String] = []
        for clip in clips {
            let kind = clip.kind ?? "text"
            if kind == "image" || kind == "file" { continue }
            rows.append(clip.text)
            if rows.count == limit { break }
        }
        return rows
    }

    func pastePlan(template: String, rtf: Data?, clipboard: String?) -> SnippetPastePlan {
        let history = recentTextHistory()
        if let rtf, !rtf.isEmpty,
           let rich = ClipboardBoard.expandRichText(rtf: rtf, clipboard: clipboard, clipboardHistory: history) {
            return .rich(plain: rich.plainText, rtf: rich.rtf, cursorOffset: rich.cursorOffset)
        }
        let expansion = expandSnippet(template, clipboard: clipboard, clipboardHistory: history)
        return .plain(text: expansion.text, cursorOffset: expansion.cursorOffset)
    }

    /// Merges `text` onto the newest text clip when Fast Append allows it.
    @discardableResult
    func appendToLatestClip(_ text: String, preferences: Preferences, now: Date? = nil) -> Bool {
        let stamp = now ?? clock()
        guard let proposal = ClipboardFastAppend.proposal(
            enabled: preferences.clipboardFastAppendEnabled,
            latest: clips.first,
            incoming: text,
            now: stamp,
            separatorName: preferences.clipboardFastAppendSeparator,
            playSound: preferences.clipboardFastAppendPlaySound
        ) else { return false }
        var updated = clips[0]
        updated.text = proposal.merged
        updated.date = stamp
        updated.html = nil
        updated.rtf = nil
        clips[0] = updated
        clipChange = pasteboard.writeMarkedPlainText(proposal.merged)
        clipStore.upsert(updated)
        if proposal.playSound { sounds.playFastAppend() }
        onClipsEdited?()
        return true
    }

    func poll(preferences: Preferences) {
        guard preferences.clipboardEnabled else { return }
        guard sampler.currentChangeCount != clipChange else { return }
        let sample = sampler.sample()
        guard sample.changeCount != clipChange else { return }
        clipChange = sample.changeCount
        prune(preferences: preferences)
        if sample.isOwnWrite { return }
        if ClipboardBoard.shouldIgnore(bundle: sample.sourceBundleID, name: sample.sourceName, extra: preferences.clipboardIgnoreApps) { return }
        let types = sample.typeIdentifiers
        if types.contains("org.nspasteboard.TransientType") { return }
        if preferences.clipboardIgnoreConcealed, types.contains("org.nspasteboard.ConcealedType") { return }
        if preferences.clipboardIgnoreAutoGenerated, types.contains("org.nspasteboard.AutoGeneratedType") { return }
        let remote = types.contains("com.apple.is-remote-clipboard")
        if preferences.clipboardKeepFiles,
           !(remote && preferences.clipboardIgnoreUniversalFiles),
           !sample.filePaths.isEmpty {
            let paths = sample.filePaths
            if preferences.clipboardIgnoreDuplicates, clips.first?.filePaths == paths { return }
            remember(ClipItem(
                text: paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "),
                date: clock(),
                kind: "file",
                filePaths: paths,
                sourcePath: sample.sourcePath,
                sourceName: sample.sourceName
            ), limit: preferences.clipboardLimit)
            return
        }
        if preferences.clipboardKeepImages,
           !(remote && preferences.clipboardIgnoreUniversalText),
           let data = sample.image, let type = sample.imageType {
            ingestImage(
                data: data,
                type: type,
                ignoreDuplicate: preferences.clipboardIgnoreDuplicates,
                sourcePath: sample.sourcePath,
                sourceName: sample.sourceName,
                limit: preferences.clipboardLimit
            )
            return
        }
        guard preferences.clipboardKeepText,
              !(remote && preferences.clipboardIgnoreUniversalText) else { return }
        guard let text = sample.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        guard text.count <= max(4_096, preferences.clipboardMaxSize) else { return }
        if preferences.clipboardIgnoreDuplicates,
           clips.first?.text == text,
           clips.first?.html == sample.html,
           clips.first?.rtf == sample.rtf { return }
        let plain = sample.html == nil && sample.rtf == nil
        if plain, appendToLatestClip(text, preferences: preferences) { return }
        remember(ClipItem(
            text: text,
            date: clock(),
            html: sample.html,
            rtf: sample.rtf,
            sourcePath: sample.sourcePath,
            sourceName: sample.sourceName
        ), limit: preferences.clipboardLimit)
    }

    func prune(preferences: Preferences, now: Date? = nil) {
        let stamp = now ?? clock()
        if lastOrphanSweep == nil || abs(stamp.timeIntervalSince(lastOrphanSweep!)) >= 300 {
            sweepOrphanImages(now: stamp)
            lastOrphanSweep = stamp
        }
        guard !clips.isEmpty else { return }
        var removed: [ClipItem] = []
        clips.removeAll { clip in
            let label = ClipboardRetention.label(forKind: clip.kind ?? "text", preferences: preferences)
            guard let interval = ClipboardRetention.interval(for: label) else { return false }
            let expired = clip.date < stamp.addingTimeInterval(-interval)
            if expired { removed.append(clip) }
            return expired
        }
        if clips.count > preferences.clipboardLimit {
            removed.append(contentsOf: clips.dropFirst(preferences.clipboardLimit))
            clips = Array(clips.prefix(preferences.clipboardLimit))
        }
        guard !removed.isEmpty else { return }
        deleteImages(for: removed)
        onClipsEdited?()
    }

    func removeDuplicateClips() {
        var seen = Set<String>()
        var removed: [ClipItem] = []
        clips.removeAll { clip in
            let key: String
            switch clip.kind {
            case "image":
                key = "image:\(clip.imageFile ?? clip.id.uuidString)"
            case "file":
                key = "file:\((clip.filePaths ?? []).joined(separator: "\n"))"
            default:
                key = "text:\(clip.text)"
            }
            let keep = seen.insert(key).inserted
            if !keep { removed.append(clip) }
            return !keep
        }
        guard !removed.isEmpty else { return }
        deleteImages(for: removed)
        onClipsEdited?()
    }

    func clearHistory(lastMinutes minutes: Int? = nil, now: Date? = nil) {
        let removed: [ClipItem]
        if let minutes {
            let stamp = now ?? clock()
            let cutoff = stamp.addingTimeInterval(-TimeInterval(minutes * 60))
            removed = clips.filter { $0.date >= cutoff }
            clips.removeAll { $0.date >= cutoff }
        } else {
            removed = clips
            clips = []
        }
        deleteImages(for: removed)
        onClipsEdited?()
    }

    func moveToTop(_ clip: ClipItem) -> Bool {
        guard let index = clips.firstIndex(where: { $0.id == clip.id }), index > 0 else { return false }
        let item = clips.remove(at: index)
        clips.insert(item, at: 0)
        onClipsEdited?()
        return true
    }

    static func resolveImagePath(_ clip: ClipItem, syncFolder: String) -> ClipItem {
        guard clip.kind == "image", let file = clip.imageFile, !file.isEmpty else { return clip }
        var copy = clip
        copy.imageFile = SupportPaths.resolvedClipImagePath(file, syncFolder: syncFolder)
        return copy
    }

    static func imagePaths(for clip: ClipItem) -> [String] {
        guard clip.kind == "image", let path = clip.imageFile, !path.isEmpty else { return [] }
        var seen = Set<String>()
        let name = (path as NSString).lastPathComponent
        let candidates = [path, SupportPaths.clipImagesDirectory().appendingPathComponent(name).path]
        return candidates.filter { seen.insert($0).inserted }
    }

    private func remember(_ clip: ClipItem, limit: Int) {
        clips.insert(clip, at: 0)
        var removed: [ClipItem] = []
        if clips.count > limit {
            removed = Array(clips.dropFirst(limit))
            clips = Array(clips.prefix(limit))
        }
        deleteImages(for: removed)
        onClipsEdited?()
    }

    /// Duplicate check, file write and OCR all run off the main actor.
    private func ingestImage(data: Data, type: String, ignoreDuplicate: Bool, sourcePath: String?, sourceName: String?, limit: Int) {
        let previous = clips.first
        let previousPath = previous.flatMap { Self.resolveImagePath($0, syncFolder: SupportPaths.configuredSyncFolder()).imageFile }
        let directory = SupportPaths.clipImagesDirectory()
        let store = imageStore
        let persist = clipStore
        let stamp = clock()
        enqueueImageIO { [weak self] in
            if ignoreDuplicate, previous?.kind == "image", let previousPath, let existing = await store.read(at: previousPath), existing == data {
                return
            }
            guard let path = await store.write(data: data, type: type, directory: directory) else { return }
            let recognized = ClipboardBoard.recognizeText(in: data)
            let clip = ClipItem(
                text: "Image",
                date: stamp,
                kind: "image",
                imageFile: path,
                imageType: type,
                sourcePath: sourcePath,
                sourceName: sourceName,
                ocrText: recognized ?? ""
            )
            persist.upsert(clip)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.remember(clip, limit: limit)
            }
        }
    }

    /// Removes ClipImages files no live clip references. Files touched in the last `grace` seconds stay.
    func sweepOrphanImages(now: Date? = nil, grace: TimeInterval = 60) {
        let root = clipImagesRoot ?? SupportPaths.clipImagesDirectory()
        let stamp = now ?? clock()
        let referenced = Set(clips.compactMap { clip -> String? in
            guard let file = clip.imageFile?.trimmingCharacters(in: .whitespacesAndNewlines), !file.isEmpty else { return nil }
            return (file as NSString).lastPathComponent
        })
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey]
        guard let files = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) else { return }
        for file in files {
            let values = try? file.resourceValues(forKeys: keys)
            if values?.isRegularFile == false { continue }
            if referenced.contains(file.lastPathComponent) { continue }
            guard let modified = values?.contentModificationDate else { continue }
            if stamp.timeIntervalSince(modified) < grace { continue }
            try? fm.removeItem(at: file)
        }
    }

    private func deleteImages(for clips: [ClipItem]) {
        let paths = clips.flatMap { Self.imagePaths(for: $0) }
        guard !paths.isEmpty else { return }
        let store = imageStore
        enqueueImageIO {
            for path in paths {
                await store.remove(at: path)
            }
        }
    }

    private func enqueueImageIO(_ body: @escaping @Sendable () async -> Void) {
        let previous = imageIO
        imageIO = Task.detached {
            await previous?.value
            await body()
        }
    }
}

@MainActor
final class LiveClipboardSampler: ClipboardSampling {
    var currentChangeCount: Int { NSPasteboard.general.changeCount }

    func sample() -> ClipboardSample {
        let board = NSPasteboard.general
        let captured = ClipboardBoard.capture(board)
        let app = NSWorkspace.shared.frontmostApplication
        return ClipboardSample(
            changeCount: board.changeCount,
            typeIdentifiers: Set((board.types ?? []).map(\.rawValue)),
            isOwnWrite: ClipboardBoard.isOwnWrite(board),
            text: captured.string,
            html: captured.html,
            rtf: captured.rtf,
            image: captured.image,
            imageType: captured.imageType,
            filePaths: captured.fileURLs.map(\.path),
            sourceBundleID: app?.bundleIdentifier ?? "",
            sourceName: app?.localizedName ?? "",
            sourcePath: app?.bundleURL?.path
        )
    }
}

@MainActor
final class LiveClipboardPasteboard: ClipboardPasteboarding {
    var changeCount: Int { NSPasteboard.general.changeCount }

    func writeMarkedPlainText(_ text: String) -> Int {
        let board = NSPasteboard.general
        board.clearContents()
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: ClipboardBoard.origin)
        board.writeObjects([item])
        return board.changeCount
    }
}

@MainActor
final class SystemClipboardSound: ClipboardSoundPlaying {
    func playFastAppend() {
        if NSSound(named: "Tink")?.play() != true {
            NSSound(named: "Pop")?.play()
        }
    }
}

struct LiveClipStore: ClipPersisting {
    func upsert(_ clip: ClipItem) {
        guard let store = LocalStorePool.shared.store(at: SupportPaths.localDirectory()) else { return }
        store.upsertClip(clip)
    }
}
