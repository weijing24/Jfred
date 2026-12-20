import Foundation
import JfredCore

/// Ranks one query off the main actor.
protocol SearchEvaluating: Sendable {
    func evaluate(query: String, context: SearchContext) async -> [SearchResult]
}

/// Owns the search index away from `@MainActor` and calls `Search.results`.
actor SearchEvaluator: SearchEvaluating {
    private var index = SearchIndex()

    func evaluate(query: String, context: SearchContext) async -> [SearchResult] {
        var context = context
        index.refresh(for: context)
        context.index = index
        return Search.results(for: query, context: context)
    }

    /// The actor executor is the cooperative pool, so this is false while
    /// `evaluate` is ranking a query.
    func isMainThread() -> Bool {
        Thread.isMainThread
    }
}

/// Launcher fields the search coordinator snapshots and publishes into.
@MainActor
protocol SearchHost: AnyObject {
    var searchQuery: String { get }
    var searchClipboardViewerActive: Bool { get }
    var searchLauncherVisible: Bool { get }
    var searchResultsEmpty: Bool { get }
    var searchPreferences: Preferences { get }
    var searchWorkflows: [Workflow] { get }
    var searchFromHistory: Bool { get set }
    var searchHistoryCursor: Int? { get set }
    var searchTransient: SearchResult? { get set }
    func makeSearchContext(files: [FileHit], definition: String?, spellSuggestions: [String]) -> SearchContext
    func searchInstall(_ rows: [SearchResult], resetSelection: Bool)
    func searchKnowledgeLatch(_ key: String, itemID: String)
    func searchSetSelection(_ id: String, _ stat: SelectionStat)
    func searchSetQueryWeight(_ query: String, _ itemID: String, _ stat: SelectionStat)
    func searchQueryWeight(_ query: String, _ itemID: String) -> SelectionStat?
    func searchSelection(_ id: String) -> SelectionStat?
}

/// Debounced launcher search: built-in results off the main actor, Spotlight streamed in batches,
/// merged with every matching workflow.
@MainActor
@Observable
final class SearchCoordinator {
    weak var host: (any SearchHost)?
    var onRefreshSearching: (() -> Void)?

    let evaluator: any SearchEvaluating
    let spotlight: any SpotlightSearching
    var searchDebounceMs: Int

    private(set) var generation = 0
    var renderedQuery = ""
    private(set) var searching = false
    var typingCadence = TypingCadence()
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var spotlightToken: SpotlightToken?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var cadenceQuery = ""
    private var builtin: [SearchResult] = []
    private var builtinReady = false
    private var streamSerial = 0

    var syncWorkflows: (([WorkflowMatch], TimeInterval) -> Void)?
    var workflowRows: (() -> [SearchResult])?
    var workflowScriptBusy: (() -> Bool)?
    var workflowFileBusy: (() -> Bool)?
    /// Knowledge rows live here. Production uses the local support directory.
    var knowledgeDirectory: @MainActor () -> URL = { SupportPaths.localDirectory() }

    init(
        evaluator: any SearchEvaluating = SearchEvaluator(),
        spotlight: any SpotlightSearching = SpotlightSearch.shared,
        searchDebounceMs: Int = 0
    ) {
        self.evaluator = evaluator
        self.spotlight = spotlight
        self.searchDebounceMs = searchDebounceMs
    }

    var fileBusy: Bool { spotlightToken != nil && searching }

    func beginSession() {
        typingCadence.beginSession()
    }

    func cancel() {
        generation += 1
        searchTask?.cancel()
        searchTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        spotlightToken?.cancel()
        spotlightToken = nil
        searching = false
        streamSerial += 1
        onRefreshSearching?()
    }

    func schedule() {
        guard let host else { return }
        generation += 1
        let token = generation
        let raw = host.searchQuery
        if raw != cadenceQuery {
            cadenceQuery = raw
            typingCadence.keystroke(at: ProcessInfo.processInfo.systemUptime)
        }
        searchTask?.cancel()
        searchTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        spotlightToken?.cancel()
        spotlightToken = nil
        streamSerial += 1
        builtinReady = false
        searching = false

        if host.searchClipboardViewerActive {
            var context = snapshot(host: host, raw: raw, files: [])
            context.clipboardViewerMode = true
            let rows = Search.results(for: raw, context: context)
            builtin = rows
            builtinReady = true
            syncWorkflows?([], typingCadence.delay)
            publish(rows, query: "\u{0}clipboard:\(raw)")
            onRefreshSearching?()
            return
        }

        if FileBrowser.isPathQuery(raw) {
            syncWorkflows?([], typingCadence.delay)
            searching = true
            onRefreshSearching?()
            searchTask = Task { [weak self] in
                let entries = await Task.detached(priority: .userInitiated) {
                    FileBrowser.entries(for: raw) ?? []
                }.value
                guard let self, !Task.isCancelled, token == self.generation else { return }
                let browser = Self.fileBrowserRows(entries)
                self.builtin = browser
                self.builtinReady = true
                self.searching = false
                self.publish(browser, query: raw)
                self.onRefreshSearching?()
            }
            return
        }
        if host.searchTransient != nil {
            if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                syncWorkflows?([], typingCadence.delay)
                onRefreshSearching?()
                return
            }
            host.searchTransient = nil
        }
        if host.searchFromHistory {
            host.searchFromHistory = false
        } else {
            host.searchHistoryCursor = nil
        }

        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferences = host.searchPreferences
        let disabled = disabledBuiltins(host.searchWorkflows)
        let useWorkflows = !raw.hasPrefix(" ") && !trimmed.hasPrefix(">")
        let matches: [WorkflowMatch]
        if useWorkflows {
            matches = WorkflowEngine.matches(query: trimmed, workflows: host.searchWorkflows, disabledBuiltins: disabled).filter {
                matchKeyword($0.invocation.keyword, in: trimmed, attached: !$0.input.withSpace) != nil
            }
        } else {
            matches = []
        }
        syncWorkflows?(matches, typingCadence.delay)

        guard let fileQuery = Search.fileQuery(raw: raw, preferences: preferences) else {
            startTextSearch(raw: raw, token: token)
            onRefreshSearching?()
            return
        }
        if fileQuery.text.isEmpty {
            startTextSearch(raw: raw, token: token)
            onRefreshSearching?()
            return
        }
        if host.searchResultsEmpty, (workflowRows?() ?? []).isEmpty {
            publish([
                SearchResult(id: "search:pending", title: "Searching…", subtitle: trimmed, icon: "symbol:magnifyingglass", kind: "text", payload: "", category: "navigation", score: 1)
            ], query: raw)
        }
        let delay = fileQuery.launchDelay
        let debounce = searchDebounceMs
        searching = true
        let spotlight = self.spotlight
        let serialBase = streamSerial
        searchTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, token == self.generation else { return }
            }
            guard let self, !Task.isCancelled, token == self.generation else { return }
            let prefs = self.host?.searchPreferences ?? preferences
            self.spotlightToken = spotlight.streamSearch(fileQuery, preferences: prefs, debounceMs: debounce) { [weak self] hits, isFinal in
                let hits = hits
                Task { @MainActor in
                    guard let self, token == self.generation, self.streamSerial == serialBase else { return }
                    await self.applyFiles(hits, raw: raw, token: token, serial: serialBase, isFinal: isFinal)
                }
            }
            self.onRefreshSearching?()
        }
        onRefreshSearching?()
    }

    func republish() {
        guard let host else { return }
        if host.searchClipboardViewerActive {
            publish(builtinReady ? builtin : [], query: "\u{0}clipboard:" + host.searchQuery)
            onRefreshSearching?()
            return
        }
        let workflow = workflowRows?() ?? []
        if workflow.isEmpty, !builtinReady { return }
        publish(merge(workflow, builtinReady ? builtin : []), query: host.searchQuery)
        onRefreshSearching?()
    }

    /// Selection counts and per-query weights. Items that skip knowledge write nothing.
    /// Returns true when the local SQLite store persisted the commit directly.
    @discardableResult
    func recordCommit(_ item: SearchResult, query: String, latch: Bool) -> Bool {
        guard let host else { return false }
        if item.skipsKnowledge { return true }
        if item.kind == "workflow", WorkflowRunPayload.decode(item.payload)?.item?.skipsKnowledge == true { return true }
        let folded = fold(query)
        if latch, !folded.isEmpty {
            host.searchKnowledgeLatch(folded, itemID: item.id)
        }
        var stat = host.searchSelection(item.id) ?? SelectionStat(count: 0, lastSelected: Date())
        stat.count += 1
        stat.lastSelected = Date()
        host.searchSetSelection(item.id, stat)
        var weight: SelectionStat?
        if !folded.isEmpty {
            var nextWeight = host.searchQueryWeight(folded, item.id) ?? SelectionStat(count: 0, lastSelected: stat.lastSelected)
            nextWeight.count += 1
            nextWeight.lastSelected = stat.lastSelected
            host.searchSetQueryWeight(folded, item.id, nextWeight)
            weight = nextWeight
        }
        guard let store = LocalStorePool.shared.store(at: knowledgeDirectory()) else { return false }
        var ok = store.recordSelection(itemID: item.id, stat: stat)
        if latch, !folded.isEmpty {
            ok = store.setKnowledge(key: folded, value: item.id) && ok
        }
        if let weight, !folded.isEmpty {
            ok = store.recordQueryWeight(query: folded, itemID: item.id, stat: weight) && ok
        }
        return ok
    }

    func loadQueryWeights() -> [String: [String: SelectionStat]] {
        LocalStorePool.shared.store(at: knowledgeDirectory())?.loadQueryWeights() ?? [:]
    }

    func clearKnowledgeStore() {
        guard let store = LocalStorePool.shared.store(at: knowledgeDirectory()) else { return }
        store.replaceKnowledge([:])
        store.replaceSelections([:])
        store.clearQueryWeights()
    }

    // MARK: - Evaluation

    private func startTextSearch(raw: String, token: Int) {
        guard let host else { return }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let debounce = trimmed.isEmpty ? 0 : searchDebounceMs
        let context = snapshot(host: host, raw: raw, files: [])
        let evaluator = evaluator
        searching = debounce > 0
        let job = Task { [weak self] in
            if debounce > 0 {
                try? await Task.sleep(for: .milliseconds(debounce))
                guard let self, !Task.isCancelled, token == self.generation else { return }
            }
            guard let self, !Task.isCancelled, token == self.generation else { return }
            var working = context
            if working.preferences.dictionaryEnabled,
               working.preferences.dictionarySpellEnabled,
               let word = argument(of: working.preferences.dictionarySpellKeyword, in: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
               !word.isEmpty {
                // NSSpellChecker runs on @MainActor after the typing debounce.
                working.spellSuggestions = DictionaryLookup.spell(word)
                guard !Task.isCancelled, token == self.generation else { return }
            }
            var rows = await evaluator.evaluate(query: raw, context: working)
            if Task.isCancelled || token != self.generation { return }
            if let word = Search.wantsDefinition(raw: raw, preferences: working.preferences), !word.isEmpty {
                let definition = await Task.detached { DictionaryLookup.define(word) }.value
                guard !Task.isCancelled, token == self.generation, let definition else {
                    self.finishText(rows, raw: raw, token: token)
                    return
                }
                working.definition = definition
                rows = await evaluator.evaluate(query: raw, context: working)
                guard !Task.isCancelled, token == self.generation else { return }
            }
            self.finishText(rows, raw: raw, token: token)
        }
        if debounce > 0 {
            debounceTask = job
        } else {
            searchTask = job
        }
    }

    private func finishText(_ rows: [SearchResult], raw: String, token: Int) {
        guard token == generation else { return }
        builtin = rows
        builtinReady = true
        searching = false
        publish(merge(workflowRows?() ?? [], rows), query: raw)
        onRefreshSearching?()
    }

    private func applyFiles(_ hits: [FileHit], raw: String, token: Int, serial: Int, isFinal: Bool) async {
        guard token == generation, streamSerial == serial, let host else { return }
        let context = snapshot(host: host, raw: raw, files: hits)
        let evaluator = evaluator
        let rows = await evaluator.evaluate(query: raw, context: context)
        guard !Task.isCancelled, token == generation, streamSerial == serial else { return }
        builtin = rows
        builtinReady = true
        if isFinal {
            searching = false
        }
        publish(merge(workflowRows?() ?? [], rows), query: raw)
        onRefreshSearching?()
    }

    private func snapshot(host: some SearchHost, raw: String, files: [FileHit]) -> SearchContext {
        _ = raw
        return host.makeSearchContext(files: files, definition: nil, spellSuggestions: [])
    }

    private func publish(_ rows: [SearchResult], query: String) {
        let reset = renderedQuery != query
        renderedQuery = query
        host?.searchInstall(rows, resetSelection: reset)
    }

    private func merge(_ workflow: [SearchResult], _ builtin: [SearchResult]) -> [SearchResult] {
        var seen = Set(workflow.map(\.id))
        return workflow + builtin.filter { seen.insert($0.id).inserted }
    }

    private func disabledBuiltins(_ workflows: [Workflow]) -> Set<String> {
        Set(workflows.compactMap { workflow -> String? in
            guard let builtin = workflow.builtin, !workflow.enabled else { return nil }
            return builtin
        })
    }

    private static func fileBrowserRows(_ entries: [FileBrowser.Entry]) -> [SearchResult] {
        entries.map { entry in
            SearchResult(
                id: "browse:\(entry.path)",
                title: entry.name,
                subtitle: entry.path,
                icon: entry.isDirectory ? "symbol:folder" : "file:\(entry.path)",
                kind: entry.isDirectory ? "folder" : "file",
                payload: entry.path,
                category: "navigation",
                score: 2
            )
        }
    }
}
