import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct SearchCoordinatorTests {
    @Test func rapidQueriesDropStaleResults() async {
        let evaluator = RecordingEvaluator()
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: evaluator, spotlight: IdleSpotlight(), searchDebounceMs: 200)
        coordinator.host = host
        host.preferences = quietPreferences()
        host.query = "one"
        coordinator.schedule()
        host.query = "two"
        coordinator.schedule()
        await waitUntil { host.installed.map(\.id) == ["row:two"] }
        let queries = await evaluator.queries
        #expect(queries == ["two"])
        #expect(host.installed.map(\.title) == ["two"])
        #expect(coordinator.renderedQuery == "two")
    }

    @Test func searchEvaluatorRanksOffTheMainThread() async {
        let evaluator = SearchEvaluator()
        let onActor = await evaluator.isMainThread()
        #expect(!onActor)
        let forced = row("builtin", title: "Notes")
        let context = SearchContext(preferences: quietPreferences(), forcedResults: [forced])
        let ranked = await evaluator.evaluate(query: "notes", context: context)
        #expect(ranked == [forced])

        let probe = ThreadProbeEvaluator()
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: probe, spotlight: IdleSpotlight(), searchDebounceMs: 0)
        coordinator.host = host
        host.preferences = quietPreferences()
        host.query = "notes"
        coordinator.schedule()
        await waitUntil { host.installed.map(\.id) == ["off-main"] }
        #expect(await probe.sawMainThread == [false])
    }

    @Test func spotlightBackfillInstallsIncrementallyAndCancelsThePreviousToken() async {
        let spotlight = ScriptedSpotlight()
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: FileEchoEvaluator(), spotlight: spotlight, searchDebounceMs: 0)
        coordinator.host = host
        host.preferences = quietPreferences()
        host.query = "find alpha"
        coordinator.schedule()
        await waitUntil { spotlight.searchTokens.count == 1 }
        let alpha = FileHit(path: "/tmp/alpha.txt", name: "alpha.txt")
        spotlight.emitSearch([alpha], isFinal: false)
        await waitUntil { host.installed.map(\.id) == ["/tmp/alpha.txt"] }
        #expect(coordinator.searching)

        host.query = "find beta"
        coordinator.schedule()
        #expect(spotlight.searchTokens[0].cancelled)
        await waitUntil { spotlight.searchTokens.count == 2 }
        spotlight.emitSearch([alpha], isFinal: true)
        let beta = FileHit(path: "/tmp/beta.txt", name: "beta.txt")
        spotlight.emitSearch([beta], isFinal: false, token: 1)
        await waitUntil { host.installed.map(\.id) == ["/tmp/beta.txt"] }
        spotlight.emitSearch([beta], isFinal: true, token: 1)
        await waitUntil { !coordinator.searching }
        #expect(host.installed.map(\.id) == ["/tmp/beta.txt"])
        #expect(spotlight.searchTokens[1].cancelled == false)
    }

    @Test func workflowsAndBuiltinsCoexist() async {
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: RecordingEvaluator(rows: [row("builtin:go", title: "Open Go")]), spotlight: IdleSpotlight())
        coordinator.host = host
        host.preferences = quietPreferences()
        host.workflows = [workflow(name: "Note", keyword: "note"), workflow(name: "Notes", keyword: "notes")]
        var matches: [WorkflowMatch] = []
        coordinator.syncWorkflows = { found, _ in matches = found }
        coordinator.workflowRows = {
            matches.map { match in
                row("wf:\(match.workflow.name)", title: match.workflow.name, kind: "workflow")
            }
        }
        host.query = "notesextra"
        coordinator.schedule()
        await waitUntil { host.installed.contains { $0.id == "builtin:go" } }
        #expect(matches.map(\.workflow.name).sorted() == ["Note", "Notes"])
        #expect(host.installed.map(\.id) == ["wf:Note", "wf:Notes", "builtin:go"] || host.installed.map(\.id) == ["wf:Notes", "wf:Note", "builtin:go"])
        #expect(host.installed.contains { $0.id == "builtin:go" })
        #expect(host.installed.filter { $0.kind == "workflow" }.count == 2)
    }

    @Test func commitRecordsQueryWeightsAndSkipsKnowledgeWritesNothing() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("jfred-app-tests-\(UUID().uuidString)", isDirectory: true)
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: RecordingEvaluator(), spotlight: IdleSpotlight())
        coordinator.host = host
        coordinator.knowledgeDirectory = { directory }
        let normal = row("item-normal", title: "Safari")
        coordinator.recordCommit(normal, query: "Safari", latch: true)
        #expect(host.latches == [fold("Safari") + "|item-normal"])
        #expect(host.selections["item-normal"]?.count == 1)
        #expect(host.weights[fold("Safari")]?["item-normal"]?.count == 1)
        let store = try LocalSQLiteStore(directory: directory)
        #expect(store.loadQueryWeights()[fold("Safari")]?["item-normal"]?.count == 1)
        #expect(store.loadSelections()["item-normal"]?.count == 1)

        let skipped = row("item-skip", title: "Secret", skips: true)
        coordinator.recordCommit(skipped, query: "Secret", latch: true)
        #expect(host.latches.count == 1)
        #expect(host.selections["item-skip"] == nil)
        #expect(host.weights[fold("Secret")] == nil)
        #expect(store.loadQueryWeights()[fold("Secret")] == nil)
        #expect(store.loadSelections()["item-skip"] == nil)
    }

    @Test func clipboardViewerDoesNotHijackPathsOrFileKeywords() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-clip-view-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("x".utf8).write(to: root.appendingPathComponent("alpha.txt"))

        let spotlight = ScriptedSpotlight()
        let evaluator = RecordingEvaluator(rows: [row("should-not-run", title: "Should Not Run")])
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: evaluator, spotlight: spotlight)
        coordinator.host = host
        host.preferences = quietPreferences()
        host.clipboardViewerActive = true
        let fileClip = ClipItem(text: "File", date: Date(), kind: "file", filePaths: [root.appendingPathComponent("alpha.txt").path])
        let textClip = ClipItem(text: "open report draft", date: Date())
        host.clips = [textClip, fileClip]
        host.workflows = [workflow(name: "Open", keyword: "open")]
        var workflowCalls: [[String]] = []
        coordinator.syncWorkflows = { matches, _ in
            workflowCalls.append(matches.map(\.workflow.name))
        }

        host.query = "open report"
        coordinator.schedule()
        #expect(host.installed.contains { $0.payload == textClip.id.uuidString && $0.kind == "clipboard" })
        #expect(!host.installed.contains { $0.id == "should-not-run" || $0.id.hasPrefix("browse:") })
        #expect(coordinator.renderedQuery == "\u{0}clipboard:open report")
        #expect(spotlight.searchTokens.isEmpty)
        #expect(workflowCalls == [[]])
        #expect(await evaluator.queries == [])

        host.query = root.path + "/"
        coordinator.schedule()
        #expect(host.installed.contains { $0.payload == fileClip.id.uuidString })
        #expect(!host.installed.contains { $0.id.hasPrefix("browse:") })
        #expect(coordinator.renderedQuery == "\u{0}clipboard:" + host.query)
        #expect(spotlight.searchTokens.isEmpty)
        #expect(workflowCalls == [[], []])

        host.resultsEmpty = true
        host.clipboardViewerActive = false
        host.query = "open report"
        coordinator.schedule()
        await waitUntil { !spotlight.searchTokens.isEmpty }
        #expect(coordinator.renderedQuery == "open report")
        #expect(spotlight.searchTokens.count == 1)
    }

    @Test func emptyQueryClearsWithoutWaitingForDebounce() async {
        let evaluator = RecordingEvaluator()
        let host = SearchHostDouble()
        let coordinator = SearchCoordinator(evaluator: evaluator, spotlight: IdleSpotlight(), searchDebounceMs: 5_000)
        coordinator.host = host
        host.preferences = quietPreferences()
        host.query = "hello"
        coordinator.schedule()
        #expect(coordinator.searching)
        host.query = ""
        host.installed = [row("stale", title: "stale")]
        let clock = ContinuousClock()
        let started = clock.now
        coordinator.schedule()
        #expect(!coordinator.searching)
        await waitUntil { host.installed.map(\.id) == ["row:"] }
        #expect(host.installed.map(\.id) == ["row:"])
        #expect(started.duration(to: clock.now) < .seconds(2))
        #expect(await evaluator.queries == [""])
    }
}

@MainActor
private final class SearchHostDouble: SearchHost {
    var query = ""
    var launcherVisible = true
    var clipboardViewerActive = false
    var resultsEmpty = false
    var preferences = Preferences()
    var workflows: [Workflow] = []
    var clips: [ClipItem] = []
    var searchFromHistory = false
    var searchHistoryCursor: Int?
    var searchTransient: SearchResult?
    var installed: [SearchResult] = []
    var latches: [String] = []
    var selections: [String: SelectionStat] = [:]
    var weights: [String: [String: SelectionStat]] = [:]

    var searchQuery: String { query }
    var searchClipboardViewerActive: Bool { clipboardViewerActive }
    var searchLauncherVisible: Bool { launcherVisible }
    var searchResultsEmpty: Bool { resultsEmpty }
    var searchPreferences: Preferences { preferences }
    var searchWorkflows: [Workflow] { workflows }

    func makeSearchContext(files: [FileHit], definition: String?, spellSuggestions: [String]) -> SearchContext {
        SearchContext(preferences: preferences, clips: clips, files: files, definition: definition, spellSuggestions: spellSuggestions)
    }

    func searchInstall(_ rows: [SearchResult], resetSelection: Bool) {
        installed = rows
        _ = resetSelection
    }

    func searchKnowledgeLatch(_ key: String, itemID: String) {
        latches.append("\(key)|\(itemID)")
    }

    func searchSetSelection(_ id: String, _ stat: SelectionStat) {
        selections[id] = stat
    }

    func searchSetQueryWeight(_ query: String, _ itemID: String, _ stat: SelectionStat) {
        var bucket = weights[query] ?? [:]
        bucket[itemID] = stat
        weights[query] = bucket
    }

    func searchQueryWeight(_ query: String, _ itemID: String) -> SelectionStat? {
        weights[query]?[itemID]
    }

    func searchSelection(_ id: String) -> SelectionStat? {
        selections[id]
    }
}

private actor RecordingEvaluator: SearchEvaluating {
    var queries: [String] = []
    var rows: [SearchResult]

    init(rows: [SearchResult] = []) {
        self.rows = rows
    }

    func evaluate(query: String, context: SearchContext) async -> [SearchResult] {
        queries.append(query)
        if !rows.isEmpty { return rows }
        return [row("row:\(query)", title: query)]
    }
}

private actor ThreadProbeEvaluator: SearchEvaluating {
    var sawMainThread: [Bool] = []

    func evaluate(query: String, context: SearchContext) async -> [SearchResult] {
        let main = isMainThread()
        sawMainThread.append(main)
        return [row(main ? "main" : "off-main")]
    }

    private func isMainThread() -> Bool {
        Thread.isMainThread
    }
}

private actor FileEchoEvaluator: SearchEvaluating {
    func evaluate(query: String, context: SearchContext) async -> [SearchResult] {
        context.files.map { hit in
            SearchResult(
                id: hit.path,
                title: hit.name,
                subtitle: hit.path,
                icon: "file:\(hit.path)",
                kind: "file",
                payload: hit.path,
                category: "navigation",
                score: 1
            )
        }
    }
}

private final class TokenBox: @unchecked Sendable {
    var cancelled = false
    var updates: [@Sendable ([FileHit], Bool) -> Void] = []
}

private final class ScriptedSpotlight: SpotlightSearching, @unchecked Sendable {
    var searchTokens: [TokenBox] = []

    func search(_ query: FileQuery, preferences: Preferences) async -> [FileHit]? { nil }
    func cancel() {}
    func searchFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) async -> [URL]? { nil }
    func fileFilterURLs(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) -> [URL] { [] }

    func streamSearch(
        _ query: FileQuery,
        preferences: Preferences,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void
    ) -> SpotlightToken {
        let box = TokenBox()
        box.updates.append(onUpdate)
        searchTokens.append(box)
        return SpotlightToken { box.cancelled = true }
    }

    func streamFileFilter(
        _ spec: FileFilterSpec,
        limit: Int,
        timeout: TimeInterval,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([URL], Bool) -> Void
    ) -> SpotlightToken {
        SpotlightToken {}
    }

    func emitSearch(_ hits: [FileHit], isFinal: Bool, token: Int? = nil) {
        let index = token ?? (searchTokens.count - 1)
        searchTokens[index].updates.forEach { $0(hits, isFinal) }
    }
}

private final class IdleSpotlight: SpotlightSearching, @unchecked Sendable {
    func search(_ query: FileQuery, preferences: Preferences) async -> [FileHit]? { nil }
    func cancel() {}
    func searchFileFilter(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) async -> [URL]? { nil }
    func fileFilterURLs(_ spec: FileFilterSpec, limit: Int, timeout: TimeInterval) -> [URL] { [] }
    func streamSearch(
        _ query: FileQuery,
        preferences: Preferences,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([FileHit], Bool) -> Void
    ) -> SpotlightToken { SpotlightToken {} }
    func streamFileFilter(
        _ spec: FileFilterSpec,
        limit: Int,
        timeout: TimeInterval,
        debounceMs: Int,
        onUpdate: @escaping @Sendable ([URL], Bool) -> Void
    ) -> SpotlightToken { SpotlightToken {} }
}

private func row(_ id: String, title: String? = nil, kind: String = "text", payload: String = "", skips: Bool = false) -> SearchResult {
    SearchResult(
        id: id,
        title: title ?? id,
        subtitle: "",
        icon: "symbol:circle",
        kind: kind,
        payload: payload,
        category: "general",
        score: 1,
        skipsKnowledge: skips
    )
}

private func workflow(name: String, keyword: String) -> Workflow {
    Workflow(name: name, keyword: keyword)
}

private func quietPreferences() -> Preferences {
    var preferences = Preferences()
    preferences.dictionaryEnabled = false
    preferences.dictionarySpellEnabled = false
    preferences.calculatorEnabled = false
    return preferences
}

@MainActor
private func waitUntil(_ condition: () -> Bool, milliseconds: Int = 3000) async {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .milliseconds(milliseconds))
    while !condition() {
        if clock.now >= deadline { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}
