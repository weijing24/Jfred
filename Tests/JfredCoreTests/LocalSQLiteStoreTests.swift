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
