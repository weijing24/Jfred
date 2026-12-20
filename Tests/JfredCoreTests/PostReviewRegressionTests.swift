import Foundation
import Testing
@testable import JfredCore

struct PostReviewRegressionTests {
    private func makeDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("jfred-review-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func recentQueriesRoundTripThroughSQLite() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalSQLiteStore(directory: directory)
        #expect(store.loadRecentQueries() == nil)
        let date = Date(timeIntervalSinceReferenceDate: 780_000_000)
        #expect(store.saveRecentQueries(["one", "two"], lastQueryDate: date))
        let loaded = store.loadRecentQueries()
        #expect(loaded?.queries == ["one", "two"])
        #expect(loaded?.lastQueryDate == date)
        #expect(store.saveRecentQueries([], lastQueryDate: nil))
        #expect(store.loadRecentQueries()?.queries.isEmpty == true)
        #expect(store.loadRecentQueries()?.lastQueryDate == nil)
    }

    @Test func loadCopiesLegacyRecentQueriesThenPrefersSQLite() throws {
        let sync = try makeDirectory()
        let local = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: sync)
            try? FileManager.default.removeItem(at: local)
        }
        var state = StateStoreTests.sampleState()
        state.preferences.recentQueries = ["alpha"]
        state.preferences.lastQueryDate = StateStoreTests.base
        try StateStoreTests.writeLegacy(state, to: sync)
        let loaded = StateStore.load(syncDirectory: sync, localDirectory: local)
        #expect(loaded.state?.preferences.recentQueries == ["alpha"])
        #expect(loaded.state?.preferences.lastQueryDate == StateStoreTests.base)
        let store = try LocalSQLiteStore(directory: local)
        #expect(store.loadRecentQueries()?.queries == ["alpha"])
        #expect(store.saveRecentQueries(["beta"], lastQueryDate: nil))
        let again = StateStore.load(syncDirectory: sync, localDirectory: local)
        #expect(again.state?.preferences.recentQueries == ["beta"])
        #expect(again.state?.preferences.lastQueryDate == nil)
    }

    @Test func nonIsolatedKnowledgeWriteCreatesStateFile() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = StateWriter()
        writer.submit(StateWriter.Snapshot(knowledge: ["city": "Austin"]), to: directory)
        writer.flush()
        let state = try JSONDecoder().decode(DiskState.self, from: Data(contentsOf: directory.appendingPathComponent(StateFileName.state)))
        #expect(state.knowledge == ["city": "Austin"])
    }

    @Test func isolatedKnowledgeFallsBackWhenLocalStoreCannotOpen() throws {
        let sync = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: sync) }
        let blocked = sync.appendingPathComponent("not-a-directory")
        try Data("blocked".utf8).write(to: blocked)
        let writer = StateWriter()
        writer.submit(
            StateWriter.Snapshot(knowledge: ["kept": "value"], selections: ["item": SelectionStat(count: 4, lastSelected: StateStoreTests.base)]),
            syncDirectory: sync,
            localDirectory: blocked
        )
        writer.flush()
        let state = try JSONDecoder().decode(DiskState.self, from: Data(contentsOf: sync.appendingPathComponent(StateFileName.state)))
        #expect(state.knowledge == ["kept": "value"])
        #expect(state.selections["item"]?.count == 4)
    }

    @Test func isolatedMainWithoutLocalTablesLeavesSQLiteRows() throws {
        let sync = try makeDirectory()
        let local = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: sync)
            try? FileManager.default.removeItem(at: local)
        }
        let store = try LocalSQLiteStore(directory: local)
        #expect(store.replaceKnowledge(["keep": "yes"]))
        #expect(store.replaceSelections(["item": SelectionStat(count: 2, lastSelected: StateStoreTests.base)]))
        var main = StateStoreTests.sampleState()
        main.knowledge = ["wipe": "no"]
        main.selections = [:]
        main.preferences.clipboardLimit = 999
        let writer = StateWriter()
        writer.submit(
            StateWriter.Snapshot(main: main, includesLocalTablesInMain: false),
            syncDirectory: sync,
            localDirectory: local
        )
        writer.flush()
        let reloaded = try LocalSQLiteStore(directory: local)
        #expect(reloaded.loadKnowledge() == ["keep": "yes"])
        #expect(reloaded.loadSelections()["item"]?.count == 2)
        let written = try JSONDecoder().decode(DiskState.self, from: Data(contentsOf: sync.appendingPathComponent(StateFileName.state)))
        #expect(written.preferences.clipboardLimit == 999)
        #expect(written.knowledge.isEmpty)
        #expect(written.selections.isEmpty)
    }

    @Test func mergingMainKeepsLocalTableSyncIfEitherSnapshotNeedsIt() {
        var older = StateWriter.Snapshot(main: DiskState(), includesLocalTablesInMain: false)
        older.merge(StateWriter.Snapshot(main: DiskState(), includesLocalTablesInMain: true))
        #expect(older.includesLocalTablesInMain)
        var kept = StateWriter.Snapshot(main: DiskState(), includesLocalTablesInMain: true)
        kept.merge(StateWriter.Snapshot(knowledge: ["a": "b"]))
        #expect(kept.includesLocalTablesInMain)
        var fresh = StateWriter.Snapshot(knowledge: ["a": "b"])
        fresh.merge(StateWriter.Snapshot(main: DiskState(), includesLocalTablesInMain: false))
        #expect(fresh.includesLocalTablesInMain == false)
    }

    @Test func archiveCommentWordsAreNotSymlinks() {
        #expect(WorkflowPackage.archiveModeIsSymlink("lrwxr-xr-x"))
        #expect(WorkflowPackage.archiveModeIsSymlink("lrwxrwxrwx"))
        #expect(SnippetPackage.archiveModeIsSymlink("lrwxr-xr-x"))
        #expect(WorkflowPackage.archiveModeIsSymlink("localization") == false)
        #expect(SnippetPackage.archiveModeIsSymlink("localization notes for translators") == false)
        #expect(WorkflowPackage.archiveModeIsSymlink("-rw-r--r--") == false)
        #expect(SnippetPackage.archiveModeIsSymlink("l?????????") == false)
    }
}
