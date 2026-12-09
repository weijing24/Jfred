import AppKit
import Foundation
import JfredCore

/// Runs one Script Filter or List Filter off the main actor.
protocol ScriptFilterRunning: Sendable {
    func runScriptFilter(match: WorkflowMatch, env: [String: String], workingDirectory: URL?) async -> WorkflowScriptFilterResult?
}

/// Live runner. Uses the process-backed workflow engine.
struct LiveScriptFilterRunner: ScriptFilterRunning {
    func runScriptFilter(match: WorkflowMatch, env: [String: String], workingDirectory: URL?) async -> WorkflowScriptFilterResult? {
        await WorkflowRuntime.runScriptFilter(match: match, env: env, workingDirectory: workingDirectory)
    }
}

/// Clock for Script Filter rerun and cache age. Tests inject a short sleep.
struct WorkflowClock: Sendable {
    var now: @Sendable () -> Date
    var sleep: @Sendable (TimeInterval) async -> Void

    static let live = WorkflowClock(
        now: { Date() },
        sleep: { seconds in
            if seconds > 0 {
                try? await Task.sleep(for: .seconds(seconds))
            }
        }
    )
}

/// What `WorkflowCoordinator` reads and asks the facade to do.
@MainActor
protocol WorkflowHost: AnyObject {
    var wfLauncherVisible: Bool { get }
    var wfGeneration: Int { get }
    var wfSelections: [String: SelectionStat] { get }
    var wfResultsEmpty: Bool { get }
    var wfAutomaticDelay: TimeInterval { get }
    func wfDirectory(_ workflow: Workflow) -> URL?
    func wfMissingWorkflow()
    func wfFinished(_ state: WorkflowRunState)
}

/// Script Filter lifecycle, list/file filters, keyword rows, graph runs, and package export.
@MainActor
@Observable
final class WorkflowCoordinator {
    weak var host: (any WorkflowHost)?
    /// Republish launcher rows after a filter finishes or a modifier chord changes.
    var onChange: (() -> Void)?
    @ObservationIgnored weak var editor: (any WorkflowEditing)?

    var workflowDebugEntries: [WorkflowDebugEntry] = []
    var workflowDebugLogs: [String] = []
    var activeWorkflowView: WorkflowViewPresentation?
    var workflowGridFilter = ""
    var workflowGridSelection = 0
    /// Width of the grid view. Up/Down stepping uses the same column count as the grid.
    var workflowGridWidth: CGFloat = 0
    var workflowImageScale: Double = 1
    var workflowImageOffsetWidth: Double = 0
    var workflowImageOffsetHeight: Double = 0
    var workflowImageFit = true
    var workflowPDFPage = 1
    var workflowPDFPageCount = 1
    var workflowPDFContinuous = true
    var workflowPDFZoom: Double = 0
    var workflowViewRerunDeadline: Date?
    var workflowViewRefreshing = false
    var launcherDragActive = false
    var selectedWorkflowObjectIDs: Set<UUID> = []
    var workflowClipboard: WorkflowCanvasClipboard?
    @ObservationIgnored let workflowUndoManager = UndoManager()
    var workflowUndoGeneration = 0
    @ObservationIgnored var workflowViewRerun: Task<Void, Never>?

    var rerunDelayScale: Double
    var clock: WorkflowClock
    private let runner: any ScriptFilterRunning
    private let spotlight: any SpotlightSearching

    @ObservationIgnored private var scriptQueues: [String: ScriptFilterQueue<WorkflowMatch>] = [:]
    @ObservationIgnored private var scriptRuns: [RunKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var scriptDelays: [String: Task<Void, Never>] = [:]
    private var scriptFilterCache: [String: ScriptFilterCacheBox] = [:]
    private var lastResults: [UUID: (match: WorkflowMatch, result: WorkflowScriptFilterResult)] = [:]
    @ObservationIgnored private var scriptRerun: Task<Void, Never>?
    private var workflowModifiers: WorkflowModifier = .none
    @ObservationIgnored private var fileTokens: [UUID: SpotlightToken] = [:]
    @ObservationIgnored private var fileBusyIDs: Set<UUID> = []
    private var rowsByInput: [UUID: [SearchResult]] = [:]
    private var activeOrder: [UUID] = []

    private struct RunKey: Hashable {
        var filter: String
        var id: Int
    }

    private struct ScriptFilterRun: Sendable {
        var rows: [SearchResult]
        var result: WorkflowScriptFilterResult
    }

    private struct ScriptFilterCacheBox {
        var date: Date
        var rows: [SearchResult]
        var result: WorkflowScriptFilterResult?
        var seconds: Double
        var looseReload: Bool
    }

    private enum ScriptFilterCacheHit {
        case fresh(rows: [SearchResult], result: WorkflowScriptFilterResult?)
        case stale(rows: [SearchResult], result: WorkflowScriptFilterResult?)
    }

    init(
        runner: any ScriptFilterRunning = LiveScriptFilterRunner(),
        spotlight: any SpotlightSearching = SpotlightSearch.shared,
        clock: WorkflowClock = .live,
        rerunDelayScale: Double = 1
    ) {
        self.runner = runner
        self.spotlight = spotlight
        self.clock = clock
        self.rerunDelayScale = rerunDelayScale
    }

    var scriptBusy: Bool {
        scriptQueues.values.contains { $0.isBusy }
    }

    var fileBusy: Bool {
        !fileBusyIDs.isEmpty
    }

    var modifiers: WorkflowModifier { workflowModifiers }

    var displayRows: [SearchResult] {
        activeOrder.flatMap { rowsByInput[$0] ?? [] }
    }

    /// Completed keyword matches replace the previous workflow rows.
    func sync(_ matches: [WorkflowMatch], automaticDelay: TimeInterval) {
        cancelScriptRerun()
        let ids = matches.map(\.input.id)
        activeOrder = ids
        let keep = Set(ids)
        rowsByInput = rowsByInput.filter { keep.contains($0.key) }
        lastResults = lastResults.filter { keep.contains($0.key) }

        let scriptIDs = Set(matches.filter { $0.input.kind == .scriptFilter }.map(Self.filterID))
        for key in scriptQueues.keys where !scriptIDs.contains(key) {
            if let queue = scriptQueues[key] {
                var copy = queue
                perform(copy.reset(), filter: key)
            }
            scriptQueues[key] = nil
        }
        for id in fileTokens.keys where !keep.contains(id) {
            fileTokens.removeValue(forKey: id)?.cancel()
            fileBusyIDs.remove(id)
        }

        for match in matches {
            switch match.input.kind {
            case .scriptFilter:
                scheduleScriptFilter(match, automaticDelay: automaticDelay, ignoreCache: false)
            case .listFilter:
                runListFilter(match)
            case .fileFilter:
                streamFileFilter(match)
            default:
                if let row = WorkflowRuntime.directRow(for: match) {
                    store(rows: [stamp(row)], for: match.input.id)
                }
            }
        }
        onChange?()
    }

    func stop() {
        cancelScriptRerun()
        lastResults.removeAll()
        for key in Array(scriptQueues.keys) {
            if var queue = scriptQueues[key] {
                perform(queue.reset(), filter: key)
            }
            scriptQueues[key] = nil
        }
        for task in scriptRuns.values { task.cancel() }
        scriptRuns.removeAll()
        for task in scriptDelays.values { task.cancel() }
        scriptDelays.removeAll()
        for token in fileTokens.values { token.cancel() }
        fileTokens.removeAll()
        fileBusyIDs.removeAll()
        rowsByInput.removeAll()
        activeOrder.removeAll()
        onChange?()
    }

    func setModifiers(_ flags: NSEvent.ModifierFlags) {
        let next = Self.workflowModifier(flags)
        guard next != workflowModifiers else { return }
        workflowModifiers = next
        guard host?.wfLauncherVisible == true else { return }
        var changed = false
        for (id, pair) in lastResults {
            let rows = stampedRows(WorkflowRuntime.rows(for: pair.match, result: pair.result, modifier: next), result: pair.result)
            guard !rows.isEmpty else { continue }
            store(rows: ordered(rows), for: id)
            changed = true
        }
        if changed { onChange?() }
    }

    func run(payload: WorkflowRunPayload, workflows: [Workflow], forced: String) {
        let modifier = workflowModifiers
        Task {
            guard let state = await WorkflowRuntime.run(payload: payload, workflows: workflows, forced: forced, modifier: modifier) else {
                await MainActor.run { [weak self] in self?.host?.wfMissingWorkflow() }
                return
            }
            await MainActor.run { [weak self] in self?.host?.wfFinished(state) }
        }
    }

    func exportPackage(_ workflow: Workflow, to destination: URL) throws {
        try WorkflowPackage.export(workflow: workflow, directory: host?.wfDirectory(workflow), to: destination)
    }

    /// A detached copy with new object identities and no imported bundle.
    static func duplicate(_ workflow: Workflow) -> Workflow {
        var copy = workflow
        copy.id = UUID()
        copy.name += " Copy"
        copy.builtin = nil
        copy.bundleID = ""
        copy.rootPath = nil
        copy.hotkey = nil
        var remap: [UUID: UUID] = [:]
        for objectIndex in copy.objects.indices {
            let old = copy.objects[objectIndex].id
            let new = UUID()
            remap[old] = new
            copy.objects[objectIndex].id = new
            copy.objects[objectIndex].alfredUID = new.uuidString
        }
        copy.connections = copy.connections.map { connection in
            var connection = connection
            connection.id = UUID()
            connection.source = remap[connection.source] ?? connection.source
            connection.destination = remap[connection.destination] ?? connection.destination
            return connection
        }
        return copy
    }

    // MARK: - Script Filter

    private func scheduleScriptFilter(_ match: WorkflowMatch, automaticDelay: TimeInterval, ignoreCache: Bool) {
        cancelScriptRerun()
        let filter = Self.filterID(match)
        let request = ScriptFilterQueue<WorkflowMatch>.Request(
            filter: filter,
            argument: match.invocation.argument,
            behaviour: ScriptFilterRunBehaviour(config: match.input.config),
            payload: match
        )
        if !ignoreCache, let cached = cachedScriptFilter(match) {
            switch cached {
            case .fresh(let rows, let result):
                var queue = scriptQueues[filter] ?? ScriptFilterQueue()
                let commands = queue.answer(request)
                scriptQueues[filter] = queue
                perform(commands, filter: filter)
                note(match, result: result)
                store(rows: ordered(rows), for: match.input.id)
                if let result { armScriptRerun(match, result: result) }
                return
            case .stale(let rows, let result):
                note(match, result: result)
                store(rows: ordered(rows), for: match.input.id)
            }
        }
        if host?.wfResultsEmpty == true, rowsByInput[match.input.id] == nil {
            let icon = match.workflow.resolvedIcon(objectUID: match.input.alfredUID).resource
            store(rows: [statusRow(id: "run:pending:\(match.input.id.uuidString)", title: match.invocation.keyword, subtitle: "Running…", icon: icon, category: "action")], for: match.input.id)
        }
        var queue = scriptQueues[filter] ?? ScriptFilterQueue()
        let commands = queue.submit(request, automaticDelay: automaticDelay)
        scriptQueues[filter] = queue
        perform(commands, filter: filter)
    }

    private func perform(_ commands: [ScriptFilterQueue<WorkflowMatch>.Command], filter: String) {
        for command in commands {
            switch command {
            case .terminate(let id):
                scriptRuns.removeValue(forKey: RunKey(filter: filter, id: id))?.cancel()
            case .wait(let seconds, let ticket):
                scriptDelays[filter]?.cancel()
                scriptDelays[filter] = nil
                if seconds <= 0 {
                    var queue = scriptQueues[filter] ?? ScriptFilterQueue()
                    let next = queue.fire(ticket: ticket)
                    scriptQueues[filter] = queue
                    perform(next, filter: filter)
                } else {
                    scriptDelays[filter] = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(seconds))
                        guard !Task.isCancelled, let self else { return }
                        self.scriptDelays[filter] = nil
                        var queue = self.scriptQueues[filter] ?? ScriptFilterQueue()
                        let next = queue.fire(ticket: ticket)
                        self.scriptQueues[filter] = queue
                        self.perform(next, filter: filter)
                        self.onChange?()
                    }
                }
            case .launch(let id, let request):
                launchScriptFilter(id, filter: filter, match: request.payload)
            }
        }
    }

    private func launchScriptFilter(_ id: Int, filter: String, match: WorkflowMatch) {
        let key = RunKey(filter: filter, id: id)
        scriptRuns[key] = Task { [weak self] in
            guard let self else { return }
            let ran = await self.scriptFilterRun(match)
            guard !Task.isCancelled, let ran else { return }
            self.finishScriptFilter(id, filter: filter, match: match, run: ran)
        }
    }

    private func scriptFilterRun(_ match: WorkflowMatch) async -> ScriptFilterRun? {
        let env = ProcessInfo.processInfo.environment
        let directory = host?.wfDirectory(match.workflow)
        let ran = await runner.runScriptFilter(match: match, env: env, workingDirectory: directory)
        if Task.isCancelled { return nil }
        let result = ran ?? WorkflowScriptFilterResult(items: [])
        if result.items.isEmpty {
            let icon = match.workflow.resolvedIcon(objectUID: match.input.alfredUID).resource
            let empty = statusRow(id: "run:empty:\(match.input.id.uuidString)", title: "No matches", subtitle: match.invocation.keyword, icon: icon, category: "action")
            return ScriptFilterRun(rows: [empty], result: result)
        }
        let rows = stampedRows(WorkflowRuntime.rows(for: match, result: result, modifier: workflowModifiers), result: result)
        return ScriptFilterRun(rows: rows, result: result)
    }

    private func finishScriptFilter(_ id: Int, filter: String, match: WorkflowMatch, run: ScriptFilterRun) {
        scriptRuns[RunKey(filter: filter, id: id)] = nil
        var queue = scriptQueues[filter] ?? ScriptFilterQueue()
        let (outcome, commands) = queue.finish(runID: id)
        scriptQueues[filter] = queue
        switch outcome {
        case .current, .interim:
            cache(run.rows, for: match, result: run.result)
            note(match, result: run.result)
            store(rows: ordered(run.rows), for: match.input.id)
            armScriptRerun(match, result: run.result)
        case .stale:
            cache(run.rows, for: match, result: run.result)
        case .unknown:
            break
        }
        perform(commands, filter: filter)
        onChange?()
    }

    func cancelScriptRerun() {
        scriptRerun?.cancel()
        scriptRerun = nil
    }

    private func armScriptRerun(_ match: WorkflowMatch, result: WorkflowScriptFilterResult) {
        cancelScriptRerun()
        guard let rerun = result.rerun, match.input.kind == .scriptFilter else { return }
        let delay = min(5.0, max(0.1, rerun)) * max(0, rerunDelayScale)
        let token = host?.wfGeneration ?? 0
        let inputID = match.input.id
        let clock = self.clock
        scriptRerun = Task { [weak self] in
            await clock.sleep(delay)
            guard let self, !Task.isCancelled else { return }
            guard self.host?.wfLauncherVisible == true, self.host?.wfGeneration == token else { return }
            guard self.lastResults[inputID]?.match.input.id == inputID else { return }
            let automatic = self.host?.wfAutomaticDelay ?? 0
            self.scheduleScriptFilter(match, automaticDelay: automatic, ignoreCache: true)
            self.onChange?()
        }
    }

    // MARK: - List and file filters

    private func runListFilter(_ match: WorkflowMatch) {
        if case .fresh(let rows, _)? = cachedScriptFilter(match) {
            store(rows: rows, for: match.input.id)
            return
        }
        let token = host?.wfGeneration ?? 0
        Task { [weak self] in
            guard let self else { return }
            guard let ran = await self.scriptFilterRun(match) else { return }
            guard self.host?.wfGeneration == token else { return }
            self.cache(ran.rows, for: match, result: ran.result)
            self.note(match, result: ran.result)
            self.store(rows: ran.rows, for: match.input.id)
            self.onChange?()
        }
    }

    private func streamFileFilter(_ match: WorkflowMatch) {
        let spec = FileFilterSpec(object: match.input, query: match.invocation.argument)
        let token = host?.wfGeneration ?? 0
        let inputID = match.input.id
        fileTokens[inputID]?.cancel()
        if host?.wfResultsEmpty == true, rowsByInput[inputID] == nil {
            let icon = match.workflow.resolvedIcon(objectUID: match.input.alfredUID).resource
            store(rows: [statusRow(id: "search:pending:\(inputID.uuidString)", title: match.invocation.keyword, subtitle: "Searching…", icon: icon, category: "action")], for: inputID)
        }
        fileBusyIDs.insert(inputID)
        fileTokens[inputID] = spotlight.streamFileFilter(spec, limit: 40, timeout: 0.8, debounceMs: 0) { [weak self] urls, isFinal in
            let urls = urls
            Task { @MainActor in
                guard let self, self.host?.wfGeneration == token else { return }
                let items = FileFilterQuery.items(spec: spec, urls: urls)
                let result = WorkflowScriptFilterResult(items: items)
                let rows: [SearchResult]
                if items.isEmpty {
                    let icon = match.workflow.resolvedIcon(objectUID: match.input.alfredUID).resource
                    rows = [self.statusRow(id: "run:empty:\(inputID.uuidString)", title: "No matches", subtitle: match.invocation.keyword, icon: icon, category: "action")]
                } else {
                    rows = self.stampedRows(WorkflowRuntime.rows(for: match, result: result, modifier: self.workflowModifiers), result: result)
                }
                if isFinal { self.fileBusyIDs.remove(inputID) }
                self.note(match, result: result)
                self.store(rows: rows, for: inputID)
                self.onChange?()
            }
        }
    }

    // MARK: - Rows and cache

    private func store(rows: [SearchResult], for inputID: UUID) {
        rowsByInput[inputID] = rows
    }

    private func note(_ match: WorkflowMatch, result: WorkflowScriptFilterResult?) {
        guard let result else { return }
        lastResults[match.input.id] = (match, result)
    }

    private func ordered(_ rows: [SearchResult]) -> [SearchResult] {
        let selections = host?.wfSelections ?? [:]
        var slots: [Int] = []
        var movable: [SearchResult] = []
        for (index, row) in rows.enumerated() where !row.skipsKnowledge {
            slots.append(index)
            movable.append(row)
        }
        guard movable.contains(where: { (selections[$0.id]?.count ?? 0) > 0 }) else { return rows }
        let ranked = movable.enumerated().sorted { lhs, rhs in
            let left = selections[lhs.element.id]?.count ?? 0
            let right = selections[rhs.element.id]?.count ?? 0
            if left != right { return left > right }
            return lhs.offset < rhs.offset
        }.map(\.element)
        var copy = rows
        for (slot, row) in zip(slots, ranked) {
            copy[slot] = row
        }
        return copy
    }

    private func stampedRows(_ rows: [SearchResult], result: WorkflowScriptFilterResult) -> [SearchResult] {
        let skipping = Set(result.items.filter(\.skipsKnowledge).map(\.uid))
        return rows.map { row in
            guard let payload = WorkflowRunPayload.decode(row.payload) else { return stamp(row) }
            if payload.item?.skipsKnowledge == true || skipping.contains(payload.item?.uid ?? "") {
                return stamp(row, force: true)
            }
            return row
        }
    }

    private func stamp(_ row: SearchResult, force: Bool = false) -> SearchResult {
        let skip = force || row.skipsKnowledge || (row.kind == "workflow" && WorkflowRunPayload.decode(row.payload)?.item?.skipsKnowledge == true)
        guard skip, !row.skipsKnowledge else { return row }
        return SearchResult(
            id: row.id,
            title: row.title,
            subtitle: row.subtitle,
            icon: row.icon,
            kind: row.kind,
            payload: row.payload,
            category: row.category,
            score: row.score,
            tier: row.tier,
            badge: row.badge,
            badgeName: row.badgeName,
            skipsKnowledge: true
        )
    }

    private func statusRow(id: String, title: String, subtitle: String, icon: String, category: String) -> SearchResult {
        SearchResult(id: id, title: title, subtitle: subtitle, icon: icon, kind: "text", payload: "", category: category, score: 1)
    }

    private static func filterID(_ match: WorkflowMatch) -> String {
        "\(match.workflow.id.uuidString)|\(match.input.id.uuidString)"
    }

    private static func cacheKey(_ match: WorkflowMatch) -> String {
        "\(filterID(match))|\(match.invocation.argument)"
    }

    private func cachedScriptFilter(_ match: WorkflowMatch) -> ScriptFilterCacheHit? {
        guard let cached = scriptFilterCache[Self.cacheKey(match)] else { return nil }
        let age = clock.now().timeIntervalSince(cached.date)
        if age < cached.seconds {
            return .fresh(rows: cached.rows, result: cached.result)
        }
        if cached.looseReload {
            return .stale(rows: cached.rows, result: cached.result)
        }
        return nil
    }

    private func cache(_ rows: [SearchResult], for match: WorkflowMatch, result: WorkflowScriptFilterResult?) {
        let key = Self.cacheKey(match)
        let seconds: Double
        let loose: Bool
        if let cache = result?.cache {
            guard cache.seconds > 0 else {
                scriptFilterCache[key] = nil
                return
            }
            seconds = cache.seconds
            loose = cache.looseReload
        } else {
            seconds = 8
            loose = false
        }
        scriptFilterCache[key] = ScriptFilterCacheBox(date: clock.now(), rows: rows, result: result, seconds: seconds, looseReload: loose)
        if scriptFilterCache.count > 40 {
            let trimmed = scriptFilterCache.sorted { $0.value.date > $1.value.date }.prefix(24)
            scriptFilterCache = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
    }

    static func workflowModifier(_ flags: NSEvent.ModifierFlags) -> WorkflowModifier {
        var raw = 0
        if flags.contains(.command) { raw |= WorkflowModifier.command.rawValue }
        if flags.contains(.option) { raw |= WorkflowModifier.option.rawValue }
        if flags.contains(.control) { raw |= WorkflowModifier.control.rawValue }
        if flags.contains(.shift) { raw |= WorkflowModifier.shift.rawValue }
        return WorkflowModifier(rawValue: raw)
    }
}
