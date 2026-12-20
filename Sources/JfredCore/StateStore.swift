import Foundation

/// Everything `state.json` holds. Since clips and usage moved to their own
/// files, `state.json` keeps empty `clips` and `usage` arrays: older Jfred
/// releases require both keys and would otherwise fail to read the file.
public struct DiskState: Codable, Equatable, Sendable {
    public var preferences: Preferences
    public var workflows: [Workflow]
    public var snippets: [Snippet]
    public var clips: [ClipItem]
    public var usage: [UsageEvent]
    public var knowledge: [String: String]
    public var selections: [String: SelectionStat]

    public var skippedWorkflowCount = 0

    public init(preferences: Preferences, workflows: [Workflow], snippets: [Snippet], clips: [ClipItem], usage: [UsageEvent], knowledge: [String: String], selections: [String: SelectionStat]) {
        self.preferences = preferences
        self.workflows = workflows
        self.snippets = snippets
        self.clips = clips
        self.usage = usage
        self.knowledge = knowledge
        self.selections = selections
        self.skippedWorkflowCount = 0
    }

    /// Empty preferences, workflows and local tables. Used when a partial write
    /// has to create `state.json` and nothing has been read yet.
    public init() {
        self.init(preferences: Preferences(), workflows: [], snippets: [], clips: [], usage: [], knowledge: [:], selections: [:])
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        preferences = try container.decode(Preferences.self, forKey: .preferences)
        if let lossy = try container.decodeIfPresent(LossyDecodableArray<Workflow>.self, forKey: .workflows) {
            workflows = lossy.elements
            skippedWorkflowCount = lossy.skippedIndexes.count
            for index in lossy.skippedIndexes {
                let line = "Jfred: skipped unreadable workflow at index \(index) in state.json\n"
                FileHandle.standardError.write(Data(line.utf8))
            }
        } else {
            workflows = []
            skippedWorkflowCount = 0
        }
        snippets = try container.decode([Snippet].self, forKey: .snippets)
        clips = try container.decodeIfPresent([ClipItem].self, forKey: .clips) ?? []
        usage = try container.decodeIfPresent([UsageEvent].self, forKey: .usage) ?? []
        knowledge = try container.decode([String: String].self, forKey: .knowledge)
        selections = try container.decodeIfPresent([String: SelectionStat].self, forKey: .selections) ?? [:]
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(preferences, forKey: .preferences)
        try container.encode(workflows, forKey: .workflows)
        try container.encode(snippets, forKey: .snippets)
        try container.encode(clips, forKey: .clips)
        try container.encode(usage, forKey: .usage)
        try container.encode(knowledge, forKey: .knowledge)
        try container.encode(selections, forKey: .selections)
    }

    private enum CodingKeys: String, CodingKey {
        case preferences, workflows, snippets, clips, usage, knowledge, selections
    }

    public static func == (lhs: DiskState, rhs: DiskState) -> Bool {
        lhs.preferences == rhs.preferences && lhs.workflows == rhs.workflows && lhs.snippets == rhs.snippets
            && lhs.clips == rhs.clips && lhs.usage == rhs.usage && lhs.knowledge == rhs.knowledge
            && lhs.selections == rhs.selections
    }
}

/// The parts of Jfred's saved state that are written separately.
public struct StateSections: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    /// `state.json`: preferences, workflows, snippets, knowledge, selections.
    public static let main = StateSections(rawValue: 1)
    /// `clips.json`: the clipboard history.
    public static let clips = StateSections(rawValue: 2)
    /// `usage.json`: usage events for the statistics pane.
    public static let usage = StateSections(rawValue: 4)
    public static let all: StateSections = [.main, .clips, .usage]
}

/// File names in the support folder. All live next to each other, so the
/// sync-folder option moves them together.
public enum StateFileName {
    public static let state = "state.json"
    public static let backup = "state.json.bak"
    public static let clips = "clips.json"
    public static let usage = "usage.json"
    /// A split file that could not be read is moved here instead of being
    /// overwritten.
    public static func unreadable(_ name: String) -> String { name + ".unreadable" }
}

/// `clips.json`.
public struct ClipHistoryFile: Codable, Equatable, Sendable {
    public var clips: [ClipItem]
    public init(clips: [ClipItem]) { self.clips = clips }
}

/// `usage.json`.
public struct UsageHistoryFile: Codable, Equatable, Sendable {
    public var usage: [UsageEvent]
    public init(usage: [UsageEvent]) { self.usage = usage }
}

/// What `StateStore.load` read.
public struct LoadedState: Sendable {
    /// `state.json`, or `state.json.bak` when the first could not be read. Its
    /// `clips` and `usage` are the ones below.
    public var state: DiskState?
    public var usedBackup: Bool
    /// The clipboard history: `clips.json`, plus any clips an older Jfred left
    /// in `state.json`.
    public var clips: [ClipItem]
    public var usage: [UsageEvent]
    /// Sections to write soon, because clips or usage still sit in
    /// `state.json` and need to move to their own files.
    public var sectionsToWrite: StateSections
    /// Split files that exist but could be neither read nor moved aside. They
    /// must not be overwritten; see `StateWriter.configure`.
    public var protectedSections: StateSections = []
}

/// Reads Jfred's saved state and moves the clipboard history and usage events
/// out of `state.json` into `clips.json` and `usage.json`, so that a copied
/// clip does not rewrite workflows and preferences.
public enum StateStore {
    public static let usageLimit = 20_000

    public static func load(directory: URL) -> LoadedState {
        let fileManager = FileManager.default
        var state = readState(directory.appendingPathComponent(StateFileName.state))
        var usedBackup = false
        if state == nil, let backup = readState(directory.appendingPathComponent(StateFileName.backup)) {
            state = backup
            usedBackup = true
        }
        let legacyClips = state?.clips ?? []
        let legacyUsage = state?.usage ?? []
        var toWrite: StateSections = []

        var protected: StateSections = []
        let clipsFile: ClipHistoryFile? = readSection(directory, StateFileName.clips, fileManager: fileManager, protecting: .clips, in: &protected)
        let clips: [ClipItem]
        if let clipsFile {
            // A state.json with clips was written by an older Jfred after the
            // split, so its clips are newer; a backup's are older.
            clips = mergeClips(clipsFile.clips, legacy: legacyClips, legacyIsNewer: !usedBackup)
        } else {
            clips = legacyClips
        }
        if !legacyClips.isEmpty { toWrite.formUnion([.clips, .main]) }

        let usageFile: UsageHistoryFile? = readSection(directory, StateFileName.usage, fileManager: fileManager, protecting: .usage, in: &protected)
        let usage: [UsageEvent]
        if let usageFile {
            usage = mergeUsage(usageFile.usage, legacy: legacyUsage)
        } else {
            usage = Array(legacyUsage.suffix(usageLimit))
        }
        if !legacyUsage.isEmpty { toWrite.formUnion([.usage, .main]) }

        state?.clips = clips
        state?.usage = usage
        return LoadedState(state: state, usedBackup: usedBackup, clips: clips, usage: usage, sectionsToWrite: toWrite, protectedSections: protected)
    }

    /// Loads synced preferences from `syncDirectory` and clipboard, knowledge,
    /// selections and usage from `localDirectory`. Legacy JSON is imported into
    /// SQLite without being deleted. The returned `DiskState` is the in-memory
    /// join; the synced file is left unchanged until the next isolated write.
    public static func load(syncDirectory: URL, localDirectory: URL) -> LoadedState {
        let fileManager = FileManager.default
        var state = readState(syncDirectory.appendingPathComponent(StateFileName.state))
        var usedBackup = false
        if state == nil, let backup = readState(syncDirectory.appendingPathComponent(StateFileName.backup)) {
            state = backup
            usedBackup = true
        }
        var protected: StateSections = []
        let legacyUsage = state?.usage ?? []
        let legacyClips = state?.clips ?? []
        let legacyKnowledge = state?.knowledge ?? [:]
        let legacySelections = state?.selections ?? [:]

        let localUsage: UsageHistoryFile? = readSection(localDirectory, StateFileName.usage, fileManager: fileManager, protecting: .usage, in: &protected)
        var syncedUsage: UsageHistoryFile?
        if localDirectory.standardizedFileURL != syncDirectory.standardizedFileURL {
            syncedUsage = readSection(syncDirectory, StateFileName.usage, fileManager: fileManager, protecting: [], in: &protected)
        }
        var usage = localUsage?.usage ?? syncedUsage?.usage ?? []
        if localUsage != nil, let syncedUsage {
            usage = mergeUsage(usage, legacy: syncedUsage.usage)
        }
        usage = mergeUsage(usage, legacy: legacyUsage)

        var clips = legacyClips
        var knowledge = legacyKnowledge
        var selections = legacySelections
        if let store = try? LocalSQLiteStore(directory: localDirectory) {
            store.migrateLegacyIfNeeded(legacyDirectories: [localDirectory, syncDirectory], stateSnapshot: state)
            clips = store.loadClips()
            knowledge = store.loadKnowledge()
            selections = store.loadSelections()
            if let localQueries = store.loadRecentQueries() {
                state?.preferences.recentQueries = localQueries.queries
                state?.preferences.lastQueryDate = localQueries.lastQueryDate
            } else if let legacyQueries = state?.preferences.recentQueries, !legacyQueries.isEmpty {
                _ = store.saveRecentQueries(legacyQueries, lastQueryDate: state?.preferences.lastQueryDate)
            }
        }

        var toWrite: StateSections = []
        if !legacyClips.isEmpty || !legacyKnowledge.isEmpty || !legacySelections.isEmpty {
            toWrite.formUnion(.main)
        }
        if !legacyUsage.isEmpty { toWrite.formUnion(.usage) }

        state?.clips = clips
        state?.usage = usage
        state?.knowledge = knowledge
        state?.selections = selections
        return LoadedState(state: state, usedBackup: usedBackup, clips: clips, usage: usage, sectionsToWrite: toWrite, protectedSections: protected)
    }

    /// The history from `clips.json` with clips still in `state.json`. An older
    /// Jfred run after a downgrade starts from an empty history, so clips it
    /// recorded are newer and go first (`legacyIsNewer`). A clip in both
    /// places, left by a crash between the two writes, appears once.
    public static func mergeClips(_ current: [ClipItem], legacy: [ClipItem], legacyIsNewer: Bool = true) -> [ClipItem] {
        guard !legacy.isEmpty else { return current }
        var seen = Set<UUID>()
        var merged: [ClipItem] = []
        merged.reserveCapacity(current.count + legacy.count)
        for clip in legacyIsNewer ? legacy + current : current + legacy where seen.insert(clip.id).inserted {
            merged.append(clip)
        }
        return merged
    }

    /// Usage events from both places, oldest first, without duplicates, keeping
    /// the newest `usageLimit`.
    public static func mergeUsage(_ current: [UsageEvent], legacy: [UsageEvent]) -> [UsageEvent] {
        guard !legacy.isEmpty else { return Array(current.suffix(usageLimit)) }
        struct Key: Hashable {
            var time: Double
            var category: String
        }
        var seen = Set<Key>()
        var merged: [UsageEvent] = []
        for event in current + legacy where seen.insert(Key(time: event.date.timeIntervalSinceReferenceDate, category: event.category)).inserted {
            merged.append(event)
        }
        merged.sort { $0.date < $1.date }
        return Array(merged.suffix(usageLimit))
    }

    static func readState(_ url: URL) -> DiskState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(DiskState.self, from: data)
    }

    /// Nil when the file is missing. A file that exists but cannot be read or
    /// decoded is moved aside so the next save does not overwrite it; when even
    /// that fails, `section` is added to `protected`.
    static func readSection<Section: Decodable>(_ directory: URL, _ name: String, fileManager: FileManager, protecting section: StateSections, in protected: inout StateSections) -> Section? {
        let url = directory.appendingPathComponent(name)
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(Section.self, from: data) {
            return decoded
        }
        let aside = directory.appendingPathComponent(StateFileName.unreadable(name))
        try? fileManager.removeItem(at: aside)
        let line: String
        do {
            try fileManager.moveItem(at: url, to: aside)
            line = "Jfred: \(name) was unreadable; moved it to \(aside.lastPathComponent)\n"
        } catch {
            protected.formUnion(section)
            line = "Jfred: \(name) is unreadable and could not be moved; it will not be overwritten\n"
        }
        FileHandle.standardError.write(Data(line.utf8))
        return nil
    }
}

/// Encodes and writes Jfred's state on a serial background queue.
///
/// The main thread hands over a snapshot of value types; encoding and file IO
/// happen here. Snapshots submitted while a write runs are merged, newest
/// section wins, so a burst of changes produces at most one more write.
/// `flush()` waits for the write in progress and writes anything pending.
///
/// When `clips.json` or `usage.json` cannot be written, its data goes into
/// `state.json` instead, as older releases stored it, and every later write
/// retries the file. Loading moves it out again.
public final class StateWriter: @unchecked Sendable {
    /// The sections to write. A nil section is left as it is on disk.
    public struct Snapshot: Sendable {
        /// Written to `state.json` with empty `clips` and `usage`.
        public var main: DiskState?
        public var clips: [ClipItem]?
        public var usage: [UsageEvent]?
        public var knowledge: [String: String]?
        public var selections: [String: SelectionStat]?
        /// Synced folder. Nil keeps the directory passed to `submit(_:to:)`.
        public var syncDirectory: URL?
        /// Local folder. Nil uses `syncDirectory`, then the `submit` directory.
        public var localDirectory: URL?
        /// When false, `main` updates `state.json` without replacing the local
        /// knowledge and selection tables. Defaults to true so existing callers
        /// keep writing those tables from `main`.
        public var includesLocalTablesInMain: Bool = true

        public init(
            main: DiskState? = nil,
            clips: [ClipItem]? = nil,
            usage: [UsageEvent]? = nil,
            knowledge: [String: String]? = nil,
            selections: [String: SelectionStat]? = nil,
            syncDirectory: URL? = nil,
            localDirectory: URL? = nil,
            includesLocalTablesInMain: Bool = true
        ) {
            self.main = main
            self.clips = clips
            self.usage = usage
            self.knowledge = knowledge
            self.selections = selections
            self.syncDirectory = syncDirectory
            self.localDirectory = localDirectory
            self.includesLocalTablesInMain = includesLocalTablesInMain
        }

        public var isEmpty: Bool { main == nil && clips == nil && usage == nil && knowledge == nil && selections == nil }

        /// True when this snapshot names a local folder, so clipboard history
        /// goes to SQLite instead of `clips.json`.
        var isolatesLocalData: Bool { syncDirectory != nil || localDirectory != nil }

        mutating func merge(_ newer: Snapshot) {
            if self.main != nil && newer.main != nil {
                self.includesLocalTablesInMain = self.includesLocalTablesInMain || newer.includesLocalTablesInMain
            } else if newer.main != nil {
                self.includesLocalTablesInMain = newer.includesLocalTablesInMain
            }
            if let main = newer.main { self.main = main }
            if let clips = newer.clips { self.clips = clips }
            if let usage = newer.usage { self.usage = usage }
            if let knowledge = newer.knowledge { self.knowledge = knowledge }
            if let selections = newer.selections { self.selections = selections }
            if let syncDirectory = newer.syncDirectory { self.syncDirectory = syncDirectory }
            if let localDirectory = newer.localDirectory { self.localDirectory = localDirectory }
        }
    }

    private struct PendingWrite {
        var snapshot: Snapshot
        var syncDirectory: URL
        var localDirectory: URL
        var isolated: Bool
    }

    private let queue = DispatchQueue(label: "dev.jim.jfred.state", qos: .utility)
    private let lock = NSLock()
    private var pending: PendingWrite?

    // Only touched on `queue`.
    private var canOverwriteStateFile = true
    private var canReplaceStateBackup = false
    /// Split files never written this session.
    private var protectedSections: StateSections = []
    /// The newest `state.json` contents handed over, for rewriting it when a
    /// split file fails or recovers.
    private var lastMain: DiskState?
    /// Sync folder for the newest write. Isolated flushes must not treat this as the clips folder.
    private var lastDirectory: URL?
    /// Local folder for SQLite and `usage.json`. Equal to `lastDirectory` for a non-isolated writer.
    private var lastLocalDirectory: URL?
    /// True when the newest write kept clipboard, knowledge and selections out of the sync folder.
    private var lastIsolated = false
    /// Local rows whose SQLite or split file could not be written.
    private var unwrittenClips: [ClipItem]?
    private var unwrittenKnowledge: [String: String]?
    private var unwrittenSelections: [String: SelectionStat]?
    private var unwrittenUsage: [UsageEvent]?
    /// `state.json` on disk still holds knowledge, selections, clips or usage that belong elsewhere.
    private var mainHoldsSplitData = false
    /// Cached SQLite store for `lastLocalDirectory` so isolated writes reuse one WAL handle.
    private var cachedStore: (path: String, store: LocalSQLiteStore)?

    public init() {}

    /// The `state.json` safety rules from loading: an existing `state.json`
    /// that could not be read is not overwritten, and `state.json.bak` is only
    /// replaced once a good `state.json` has been read or written.
    /// `protectedSections` are split files that exist but could not be read;
    /// their data goes into `state.json` instead.
    public func configure(canOverwriteStateFile: Bool, canReplaceStateBackup: Bool, protectedSections: StateSections = []) {
        queue.sync {
            self.canOverwriteStateFile = canOverwriteStateFile
            self.canReplaceStateBackup = canReplaceStateBackup
            self.protectedSections = protectedSections.subtracting(.main)
        }
    }

    public func submit(_ snapshot: Snapshot, to directory: URL) {
        guard !snapshot.isEmpty else { return }
        let sync = snapshot.syncDirectory ?? directory
        let local = snapshot.localDirectory ?? sync
        let isolated = snapshot.isolatesLocalData
        enqueue(snapshot, sync: sync, local: local, isolated: isolated)
    }

    /// Writes synced `state.json` to `syncDirectory` and local usage plus SQLite
    /// rows to `localDirectory`. `localDirectory` defaults to `syncDirectory`.
    public func submit(_ snapshot: Snapshot, syncDirectory: URL, localDirectory: URL? = nil) {
        var copy = snapshot
        copy.syncDirectory = syncDirectory
        copy.localDirectory = localDirectory ?? syncDirectory
        submit(copy, to: syncDirectory)
    }

    /// Blocks until the write in progress and every submitted snapshot are on
    /// disk, and retries a split file that failed earlier.
    /// An isolated writer retries SQLite and local `usage.json` only. It never
    /// writes `clips.json` into the sync folder.
    public func flush() {
        queue.sync {
            drain()
            if lastIsolated {
                let pending = unwrittenClips != nil || unwrittenKnowledge != nil || unwrittenSelections != nil
                    || unwrittenUsage != nil || mainHoldsSplitData
                if pending, let lastDirectory, let lastLocalDirectory {
                    writeIsolated(Snapshot(), syncDirectory: lastDirectory, localDirectory: lastLocalDirectory)
                }
            } else if unwrittenClips != nil || unwrittenUsage != nil, let lastDirectory {
                write(Snapshot(), to: lastDirectory)
            }
        }
    }

    private func drain() {
        lock.lock()
        let next = pending
        pending = nil
        lock.unlock()
        guard let next else { return }
        if next.isolated {
            writeIsolated(next.snapshot, syncDirectory: next.syncDirectory, localDirectory: next.localDirectory)
        } else {
            write(next.snapshot, to: next.syncDirectory)
        }
    }

    private func enqueue(_ snapshot: Snapshot, sync: URL, local: URL, isolated: Bool) {
        lock.lock()
        if var current = pending, current.syncDirectory == sync, current.localDirectory == local, current.isolated == isolated {
            current.snapshot.merge(snapshot)
            pending = current
        } else if let current = pending {
            var merged = current.snapshot
            merged.merge(snapshot)
            pending = PendingWrite(snapshot: merged, syncDirectory: sync, localDirectory: local, isolated: isolated || current.isolated)
        } else {
            pending = PendingWrite(snapshot: snapshot, syncDirectory: sync, localDirectory: local, isolated: isolated)
        }
        lock.unlock()
        queue.async { self.drain() }
    }

    private func sqliteStore(for localDirectory: URL) -> LocalSQLiteStore? {
        let key = localDirectory.standardizedFileURL.path
        let dbPath = localDirectory.appendingPathComponent(LocalSQLiteStore.fileName).path
        if let cached = cachedStore, cached.path == key, FileManager.default.fileExists(atPath: dbPath) {
            return cached.store
        }
        cachedStore = nil
        guard let store = try? LocalSQLiteStore(directory: localDirectory) else { return nil }
        cachedStore = (key, store)
        return store
    }

    /// Synced `state.json` keeps preferences, snippets and workflows only.
    /// Clipboard rows, knowledge and selections stay in the local database.
    private func writeIsolated(_ snapshot: Snapshot, syncDirectory: URL, localDirectory: URL) {
        lastDirectory = syncDirectory
        lastLocalDirectory = localDirectory
        lastIsolated = true
        if let main = snapshot.main { lastMain = main }
        if let knowledge = snapshot.knowledge, var main = lastMain {
            main.knowledge = knowledge
            lastMain = main
        }
        if let selections = snapshot.selections, var main = lastMain {
            main.selections = selections
            lastMain = main
        }
        if let usage = snapshot.usage ?? unwrittenUsage {
            if writeSplit(.usage, UsageHistoryFile(usage: usage), named: StateFileName.usage, in: localDirectory) {
                unwrittenUsage = nil
            } else {
                unwrittenUsage = usage
            }
        }
        let clipsToWrite = snapshot.clips ?? unwrittenClips
        let mainKnowledge = snapshot.includesLocalTablesInMain ? snapshot.main?.knowledge : nil
        let mainSelections = snapshot.includesLocalTablesInMain ? snapshot.main?.selections : nil
        let knowledgeToWrite = snapshot.knowledge ?? mainKnowledge ?? unwrittenKnowledge
        let selectionsToWrite = snapshot.selections ?? mainSelections ?? unwrittenSelections

        var clipsOK = clipsToWrite == nil
        var knowledgeOK = knowledgeToWrite == nil
        var selectionsOK = selectionsToWrite == nil
        let opened: Bool
        if let store = sqliteStore(for: localDirectory) {
            opened = true
            if let clipsToWrite {
                if store.replaceClips(clipsToWrite) {
                    unwrittenClips = nil
                    clipsOK = true
                } else {
                    unwrittenClips = clipsToWrite
                }
            }
            if let knowledgeToWrite {
                if store.replaceKnowledge(knowledgeToWrite) {
                    unwrittenKnowledge = nil
                    knowledgeOK = true
                } else {
                    unwrittenKnowledge = knowledgeToWrite
                }
            }
            if let selectionsToWrite {
                if store.replaceSelections(selectionsToWrite) {
                    unwrittenSelections = nil
                    selectionsOK = true
                } else {
                    unwrittenSelections = selectionsToWrite
                }
            }
        } else {
            opened = false
            if let clipsToWrite { unwrittenClips = clipsToWrite }
            if let knowledgeToWrite { unwrittenKnowledge = knowledgeToWrite }
            if let selectionsToWrite { unwrittenSelections = selectionsToWrite }
        }

        // Knowledge and selections leave state.json only after every local SQLite
        // write in this attempt succeeds. A failed open or replace keeps them.
        let persisted = opened && clipsOK && knowledgeOK && selectionsOK
        let needsFallbackMain = !persisted && (knowledgeToWrite != nil || selectionsToWrite != nil)
        if lastMain == nil, snapshot.main != nil || mainHoldsSplitData || needsFallbackMain {
            lastMain = StateStore.readState(syncDirectory.appendingPathComponent(StateFileName.state)) ?? DiskState()
        }
        guard snapshot.main != nil || mainHoldsSplitData || needsFallbackMain, var main = lastMain else { return }
        main.clips = []
        main.usage = []
        if persisted {
            main.knowledge = [:]
            main.selections = [:]
        } else {
            if let unwrittenKnowledge { main.knowledge = unwrittenKnowledge }
            if let unwrittenSelections { main.selections = unwrittenSelections }
        }
        if writeMain(main, to: syncDirectory) {
            mainHoldsSplitData = !persisted
        }
    }

    private func write(_ snapshot: Snapshot, to directory: URL) {
        lastDirectory = directory
        lastLocalDirectory = directory
        lastIsolated = false
        if let main = snapshot.main { lastMain = main }
        var rewriteMain = snapshot.main != nil
        if snapshot.knowledge != nil || snapshot.selections != nil {
            if lastMain == nil && snapshot.main == nil {
                lastMain = StateStore.readState(directory.appendingPathComponent(StateFileName.state)) ?? DiskState()
            }
            if let knowledge = snapshot.knowledge, var main = lastMain {
                main.knowledge = knowledge
                lastMain = main
                rewriteMain = true
            }
            if let selections = snapshot.selections, var main = lastMain {
                main.selections = selections
                lastMain = main
                rewriteMain = true
            }
        }
        // Split files first. A crash between the writes then leaves clips in
        // both places, which loading merges, never in neither.
        if let clips = snapshot.clips ?? unwrittenClips {
            let fresh = snapshot.clips != nil
            if writeSplit(.clips, ClipHistoryFile(clips: clips), named: StateFileName.clips, in: directory) {
                unwrittenClips = nil
            } else {
                unwrittenClips = clips
                // state.json must hold these clips until clips.json does.
                if fresh || !mainHoldsSplitData { rewriteMain = true }
            }
        }
        if let usage = snapshot.usage ?? unwrittenUsage {
            let fresh = snapshot.usage != nil
            if writeSplit(.usage, UsageHistoryFile(usage: usage), named: StateFileName.usage, in: directory) {
                unwrittenUsage = nil
            } else {
                unwrittenUsage = usage
                if fresh || !mainHoldsSplitData { rewriteMain = true }
            }
        }
        // A split file written at last: take its data out of state.json.
        if mainHoldsSplitData, unwrittenClips == nil, unwrittenUsage == nil { rewriteMain = true }
        guard rewriteMain, var main = lastMain else { return }
        main.clips = unwrittenClips ?? []
        main.usage = unwrittenUsage ?? []
        if writeMain(main, to: directory) {
            mainHoldsSplitData = unwrittenClips != nil || unwrittenUsage != nil
        }
    }

    private func writeSplit<Section: Encodable>(_ section: StateSections, _ value: Section, named name: String, in directory: URL) -> Bool {
        if protectedSections.contains(section) { return false }
        return Self.write(value, to: directory.appendingPathComponent(name))
    }

    /// True when `state.json` was written.
    @discardableResult
    private func writeMain(_ state: DiskState, to directory: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(state) else { return false }
        let destination = directory.appendingPathComponent(StateFileName.state)
        let backup = directory.appendingPathComponent(StateFileName.backup)
        let current = try? Data(contentsOf: destination)
        if !canOverwriteStateFile, current != nil { return false }
        if StateFile.shouldUpdateBackup(current: current, newWorkflowCount: state.workflows.count, allowed: canReplaceStateBackup) {
            try? current?.write(to: backup, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
        }
        let written = (try? data.write(to: destination, options: .atomic)) != nil
        if written {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            canReplaceStateBackup = true
            canOverwriteStateFile = true
        }
        return written
    }

    private static func write<Section: Encodable>(_ section: Section, to url: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(section)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            let line = "Jfred: could not write \(url.lastPathComponent): \(error.localizedDescription)\n"
            FileHandle.standardError.write(Data(line.utf8))
            return false
        }
    }
}
