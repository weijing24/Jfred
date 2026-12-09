import Foundation
import Testing
@testable import JfredCore

struct LocalSQLiteStoreTests {
    private func makeDirectory() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("jfred-sqlite-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func schemaVersionIsOne() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalSQLiteStore(directory: directory)
        #expect(store.schemaVersion() == 1)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(LocalSQLiteStore.fileName).path))
    }

    @Test func legacyMigrationIsLosslessAndIdempotent() throws {
        let legacy = try makeDirectory()
        let local = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: legacy)
            try? FileManager.default.removeItem(at: local)
        }
        let kept = ClipItem(id: UUID(), text: "kept-in-db", date: Date(timeIntervalSinceReferenceDate: 10), kind: "text")
        let fromFile = ClipItem(
            id: UUID(),
            text: "from-clips-json",
            date: Date(timeIntervalSinceReferenceDate: 20),
            kind: "text",
            filePaths: ["/tmp/A"]
        )
        let fromState = ClipItem(id: UUID(), text: "from-state-json", date: Date(timeIntervalSinceReferenceDate: 30), kind: "file", filePaths: ["/tmp/B"])
        let duplicate = ClipItem(id: kept.id, text: "should-not-clobber", date: Date(timeIntervalSinceReferenceDate: 11), kind: "text")
        let encoder = JSONEncoder()
        try encoder.encode(ClipHistoryFile(clips: [fromFile, duplicate])).write(to: legacy.appendingPathComponent(StateFileName.clips))
        let when = Date(timeIntervalSinceReferenceDate: 40)
        let state = DiskState(
            preferences: Preferences(),
            workflows: [],
            snippets: [],
            clips: [fromState],
            usage: [],
            knowledge: ["city": "Austin", "kept": "original"],
            selections: ["item-1": SelectionStat(count: 4, lastSelected: when)]
        )
        try encoder.encode(state).write(to: legacy.appendingPathComponent(StateFileName.state))

        let store = try LocalSQLiteStore(directory: local)
        store.upsertClip(kept)
        store.setKnowledge(key: "kept", value: "original")
        let first = store.migrateLegacyIfNeeded(legacyDirectories: [legacy], stateSnapshot: state)
        #expect(first)
        let second = store.migrateLegacyIfNeeded(legacyDirectories: [legacy], stateSnapshot: state)
        #expect(!second)

        let clips = store.loadClips()
        #expect(clips.count == 3)
        #expect(clips.first { $0.id == kept.id }?.text == "kept-in-db")
        #expect(clips.contains { $0.text == "from-clips-json" })
        #expect(clips.contains { $0.text == "from-state-json" })
        #expect(store.loadKnowledge() == ["city": "Austin", "kept": "original"])
        #expect(store.loadSelections()["item-1"] == SelectionStat(count: 4, lastSelected: when))
        #expect(FileManager.default.fileExists(atPath: legacy.appendingPathComponent(StateFileName.clips).path))
        #expect(FileManager.default.fileExists(atPath: legacy.appendingPathComponent(StateFileName.state).path))

        // Clearing clips must not resurrect legacy clips.json on the next launch.
        store.clearClips()
        let third = store.migrateLegacyIfNeeded(legacyDirectories: [legacy], stateSnapshot: nil)
        #expect(!third)
        #expect(store.loadClips().isEmpty)
    }

    @Test func prunesEachClipKindAndReturnsImageFiles() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let store = try LocalSQLiteStore(directory: directory)
        store.replaceClips([
            ClipItem(text: "old text", date: now.addingTimeInterval(-10 * 86_400), kind: "text"),
            ClipItem(text: "new text", date: now.addingTimeInterval(-1 * 86_400), kind: "text"),
            ClipItem(text: "old image", date: now.addingTimeInterval(-10 * 86_400), kind: "image", imageFile: "old.png"),
            ClipItem(text: "new image", date: now.addingTimeInterval(-1 * 86_400), kind: "image", imageFile: "new.png"),
            ClipItem(text: "old file", date: now.addingTimeInterval(-40 * 86_400), kind: "file", filePaths: ["/tmp/old"]),
            ClipItem(text: "new file", date: now.addingTimeInterval(-1 * 86_400), kind: "file", filePaths: ["/tmp/new"]),
            ClipItem(text: "extra", date: now.addingTimeInterval(-2 * 86_400), kind: "text"),
        ])
        let removed = store.pruneClips(now: now, textDays: 3, imageDays: 30, fileDays: 30, maxCount: 3)
        let remaining = store.loadClips().map(\.text)
        #expect(remaining.contains("old text") == false)
        #expect(remaining.contains("old file") == false)
        #expect(remaining.contains("new image"))
        #expect(remaining.contains("old image") == false)
        #expect(removed.contains("old.png"))
        #expect(remaining.count <= 3)
    }

    @Test func searchMatchesTextAndOCR() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalSQLiteStore(directory: directory)
        let older = Date(timeIntervalSinceReferenceDate: 1)
        let newer = Date(timeIntervalSinceReferenceDate: 2)
        store.replaceClips([
            ClipItem(text: "plain hello", date: older, kind: "text", sourceName: "Notes"),
            ClipItem(text: "", date: newer, kind: "image", imageFile: "scan.png", ocrText: "Invoice 42"),
            ClipItem(text: "other", date: newer, kind: "file", filePaths: ["/tmp/Report.pdf"]),
        ])
        let textHits = store.searchClips(query: "HELLO")
        #expect(textHits.map(\.text) == ["plain hello"])
        #expect(textHits[0].html == nil)
        let ocrHits = store.searchClips(query: "invoice", kind: .image)
        #expect(ocrHits.count == 1)
        #expect(ocrHits[0].ocrText == "Invoice 42")
        let fileHits = store.searchClips(query: "report.pdf", kind: .file)
        #expect(fileHits.count == 1)
    }

    @Test func queryWeightsRoundTripReplaceAndClear() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let when = Date(timeIntervalSinceReferenceDate: 1_700)
        let store = try LocalSQLiteStore(directory: directory)
        #expect(store.loadQueryWeights().isEmpty)
        store.recordQueryWeight(query: "safari", itemID: "app:/Applications/Safari.app", stat: SelectionStat(count: 2, lastSelected: when))
        store.recordQueryWeight(query: "safari", itemID: "link:docs", stat: SelectionStat(count: 5, lastSelected: when.addingTimeInterval(10)))
        store.recordQueryWeight(query: "mail", itemID: "app:/Applications/Mail.app", stat: SelectionStat(count: 1, lastSelected: when))

        let loaded = store.loadQueryWeights()
        #expect(loaded["safari"]?["app:/Applications/Safari.app"] == SelectionStat(count: 2, lastSelected: when))
        #expect(loaded["safari"]?["link:docs"]?.count == 5)
        #expect(loaded["mail"]?["app:/Applications/Mail.app"]?.count == 1)

        let replacedWhen = when.addingTimeInterval(30)
        store.replaceQueryWeights([
            "notes": ["app:/Applications/Notes.app": SelectionStat(count: 8, lastSelected: replacedWhen)]
        ])
        let replaced = store.loadQueryWeights()
        #expect(replaced.keys.count == 1)
        #expect(replaced["notes"]?["app:/Applications/Notes.app"] == SelectionStat(count: 8, lastSelected: replacedWhen))
        #expect(replaced["safari"] == nil)

        let reopened = try LocalSQLiteStore(directory: directory)
        #expect(reopened.loadQueryWeights()["notes"]?["app:/Applications/Notes.app"]?.count == 8)
        reopened.clearQueryWeights()
        #expect(reopened.loadQueryWeights().isEmpty)
    }

    @Test func replaceClipsReportsFailureAndMigrationSkipsTheMarker() throws {
        let legacy = try makeDirectory()
        let local = try makeDirectory()
        defer {
            try? FileManager.default.removeItem(at: legacy)
            try? FileManager.default.removeItem(at: local)
        }
        let clip = ClipItem(id: UUID(), text: "legacy-row", date: Date(timeIntervalSinceReferenceDate: 9), kind: "text")
        try JSONEncoder().encode(ClipHistoryFile(clips: [clip])).write(to: legacy.appendingPathComponent(StateFileName.clips))
        let store = try LocalSQLiteStore(directory: local)
        let when = Date(timeIntervalSinceReferenceDate: 12)
        #expect(store.replaceClips([ClipItem(text: "kept", date: when, kind: "text")]))
        #expect(store.replaceKnowledge(["city": "Austin"]))
        #expect(store.replaceSelections(["item": SelectionStat(count: 1, lastSelected: when)]))
        #expect(store.upsertClip(ClipItem(text: "upserted", date: when, kind: "text")))
        #expect(store.recordSelection(itemID: "item-2", stat: SelectionStat(count: 2, lastSelected: when)))
        #expect(store.recordQueryWeight(query: "q", itemID: "item", stat: SelectionStat(count: 1, lastSelected: when)))

        let database = local.appendingPathComponent(LocalSQLiteStore.fileName).path
        try Self.runSQLite(database, """
        CREATE TRIGGER fail_clip_insert BEFORE INSERT ON clips
        BEGIN SELECT RAISE(ABORT, 'fail'); END;
        """)
        let blocked = ClipItem(text: "should-not-land", date: when.addingTimeInterval(1), kind: "text")
        #expect(store.replaceClips([blocked]) == false)
        #expect(store.upsertClip(blocked) == false)
        #expect(store.loadClips().contains { $0.text == "should-not-land" } == false)
        #expect(store.loadClips().contains { $0.text == "kept" })

        let migrated = store.migrateLegacyIfNeeded(legacyDirectories: [legacy], stateSnapshot: nil)
        #expect(!migrated)
        let marker = try Self.runSQLite(database, "SELECT key FROM meta WHERE key LIKE 'migrated:clips:%';")
        #expect(marker.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        #expect(store.loadClips().contains { $0.text == "legacy-row" } == false)

        try Self.runSQLite(database, "DROP TRIGGER fail_clip_insert;")
        let retried = store.migrateLegacyIfNeeded(legacyDirectories: [legacy], stateSnapshot: nil)
        #expect(retried)
        #expect(store.loadClips().contains { $0.text == "legacy-row" })
        let written = try Self.runSQLite(database, "SELECT key FROM meta WHERE key LIKE 'migrated:clips:%';")
        #expect(written.contains("migrated:clips:"))
    }

    @Test func corruptClipIDsStayStableAcrossLoads() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try LocalSQLiteStore(directory: directory)
        let valid = UUID()
        #expect(store.replaceClips([
            ClipItem(id: valid, text: "valid", date: Date(timeIntervalSinceReferenceDate: 4), kind: "text")
        ]))
        let database = directory.appendingPathComponent(LocalSQLiteStore.fileName).path
        try Self.runSQLite(database, """
        INSERT INTO clips (id, text, date, kind, image_file, file_paths_json, html, rtf, image_type, source_path, source_name, ocr_text)
        VALUES ('not-a-uuid', 'corrupt', 8, 'text', '', '[]', '', NULL, '', '', '', '');
        """)
        let first = store.loadClips()
        let second = store.loadClips()
        let corrupt = try #require(first.first { $0.text == "corrupt" })
        let again = try #require(second.first { $0.text == "corrupt" })
        #expect(corrupt.id == again.id)
        #expect(corrupt.id != valid)
        #expect(first.first { $0.text == "valid" }?.id == valid)
        let reopened = try LocalSQLiteStore(directory: directory)
        #expect(reopened.loadClips().first { $0.text == "corrupt" }?.id == corrupt.id)
    }

    @discardableResult
    private static func runSQLite(_ path: String, _ sql: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = [path]
        let input = Pipe()
        let output = Pipe()
        let errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        // `.timeout` is a shell setting. `PRAGMA busy_timeout` would print 5000 on stdout.
        input.fileHandleForWriting.write(Data(".timeout 5000\n\(sql)\n.quit\n".utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errorText = String(decoding: errorData, as: UTF8.self)
        #expect(process.terminationStatus == 0, "sqlite3 failed: \(errorText)")
        return String(decoding: data, as: UTF8.self)
    }

    @Test func missingOCRDecodesAsEmpty() throws {
        let json = #"{"date":1,"id":"00000000-0000-0000-0000-000000000001","text":"hi"}"#
        let clip = try JSONDecoder().decode(ClipItem.self, from: Data(json.utf8))
        #expect(clip.ocrText == "")
        #expect(clip.text == "hi")
        let explicit = try JSONDecoder().decode(Preferences.self, from: Data(#"{"clipboardRetentionText":"1 week","clipboardTextDays":4}"#.utf8))
        #expect(explicit.clipboardTextDays == 4)
        let legacy = try JSONDecoder().decode(Preferences.self, from: Data(#"{"clipboardRetentionText":"1 day","clipboardRetentionImages":"1 year"}"#.utf8))
        #expect(legacy.clipboardTextDays == 1)
        #expect(legacy.clipboardImageDays == 365)
        #expect(legacy.clipboardFileDays == 90)
    }
}
