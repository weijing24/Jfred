import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct WorkflowCoordinatorTests {
    @Test func rapidScriptQueriesCancelThePreviousRun() async {
        let runner = ScriptRunner()
        await runner.setMode(.hangFirst)
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(runner: runner, spotlight: IdleSpotlight(), clock: immediateClock())
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([scriptMatch("one")], automaticDelay: 0)
        await poll { await runner.entered >= 1 }
        coordinator.sync([scriptMatch("two")], automaticDelay: 0)
        await poll { await runner.argumentCount() >= 2 }
        await waitUntil { host.rows.contains { $0.title == "two" } }
        let arguments = await runner.arguments
        #expect(arguments == ["one", "two"])
        #expect(await runner.cancelledFirst)
        #expect(host.rows.map(\.title) == ["two"])
    }

    @Test func stopDropsAnInFlightScriptFilter() async {
        let runner = ScriptRunner()
        await runner.setMode(.hangFirst)
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(runner: runner, spotlight: IdleSpotlight(), clock: immediateClock())
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([scriptMatch("one")], automaticDelay: 0)
        await poll { await runner.entered >= 1 }
        coordinator.stop()
        await poll { await runner.cancelledFirst }
        #expect(await runner.arguments == ["one"])
        #expect(coordinator.displayRows.isEmpty)
        #expect(host.rows.isEmpty)
    }

    @Test func scriptFilterRerunUsesScaledDelayAndCancelsWhenQueryOrLauncherChanges() async {
        let runner = ScriptRunner()
        await runner.setMode(.rerunOnce)
        let counts = SleepCounts()
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(
            runner: runner,
            spotlight: IdleSpotlight(),
            clock: WorkflowClock(now: { Date() }, sleep: { seconds in
                counts.record(seconds)
                do {
                    try await Task.sleep(for: .seconds(30))
                    counts.finish()
                } catch {
                    counts.cancel()
                }
            }),
            rerunDelayScale: 0.01
        )
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([scriptMatch("live")], automaticDelay: 0)
        await waitUntil { host.rows.contains { $0.title == "Live" } }
        await waitUntil { counts.sleeps == 1 }
        #expect(counts.delays == [0.001])
        coordinator.sync([scriptMatch("next")], automaticDelay: 0)
        await waitUntil { counts.cancelled == 1 }
        await waitUntil { host.rows.contains { $0.title == "Next" } }
        #expect(await runner.arguments == ["live", "next"])
        #expect(counts.finished == 0)

        await runner.setMode(.rerunOnce)
        let hideCounts = SleepCounts()
        let hideHost = WorkflowHostDouble()
        let hiding = WorkflowCoordinator(
            runner: runner,
            spotlight: IdleSpotlight(),
            clock: WorkflowClock(now: { Date() }, sleep: { seconds in
                hideCounts.record(seconds)
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    hideCounts.cancel()
                }
            }),
            rerunDelayScale: 1
        )
        hiding.host = hideHost
        hideHost.attach(hiding)
        hiding.sync([scriptMatch("stay")], automaticDelay: 0)
        await waitUntil { hideCounts.sleeps == 1 }
        #expect(hideCounts.delays == [0.1])
        hiding.stop()
        await waitUntil { hideCounts.cancelled == 1 }
        let afterHide = await runner.arguments
        #expect(afterHide.filter { $0 == "stay" }.count == 1)
    }

    @Test func hiddenLauncherAndGenerationDropTheRerun() async {
        let runner = ScriptRunner()
        await runner.setMode(.rerunOnce)
        let gate = ResumeGate()
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(
            runner: runner,
            spotlight: IdleSpotlight(),
            clock: WorkflowClock(now: { Date() }, sleep: { _ in
                await gate.park()
            }),
            rerunDelayScale: 1
        )
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([scriptMatch("held")], automaticDelay: 0)
        await waitUntil { gate.parked }
        host.launcherVisible = false
        host.generation += 1
        gate.release()
        await Task.yield()
        await Task.yield()
        #expect(await runner.arguments == ["held"])
        #expect(host.rows.map(\.title) == ["Held"])
    }

    @Test func scriptFilterRowsKeepSkipsKnowledge() async {
        let runner = ScriptRunner()
        await runner.setMode(.skipRow)
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(runner: runner, spotlight: IdleSpotlight(), clock: immediateClock())
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([scriptMatch("skip")], automaticDelay: 0)
        await waitUntil { host.rows.contains { $0.title == "Secret" } }
        #expect(host.rows.map(\.skipsKnowledge) == [true, false])
    }

    @Test func fileFilterStreamCancelsThePreviousToken() async {
        let spotlight = FilterSpotlight()
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(runner: ScriptRunner(), spotlight: spotlight, clock: immediateClock())
        coordinator.host = host
        host.attach(coordinator)
        coordinator.sync([fileMatch(keyword: "docs")], automaticDelay: 0)
        #expect(spotlight.filterTokens.count == 1)
        spotlight.emit([URL(fileURLWithPath: "/tmp/a.txt")], isFinal: false)
        await waitUntil { host.rows.contains { $0.title == "a.txt" } }
        coordinator.sync([fileMatch(keyword: "pics")], automaticDelay: 0)
        #expect(spotlight.filterTokens[0].cancelled)
        #expect(spotlight.filterTokens.count == 2)
        spotlight.emit([URL(fileURLWithPath: "/tmp/stale.txt")], isFinal: true, token: 0)
        spotlight.emit([URL(fileURLWithPath: "/tmp/b.txt")], isFinal: true, token: 1)
        await waitUntil { host.rows.contains { $0.title == "b.txt" } }
        #expect(!host.rows.contains { $0.title == "stale.txt" })
        host.generation += 1
        spotlight.emit([URL(fileURLWithPath: "/tmp/late.txt")], isFinal: true, token: 1)
        await Task.yield()
        await Task.yield()
        #expect(!host.rows.contains { $0.title == "late.txt" })
    }

    @Test func scriptFilterDoesNotCacheWithoutExplicitCacheConfig() async {
        let runner = ScriptRunner()
        await runner.setMode(.plain)
        let host = WorkflowHostDouble()
        let coordinator = WorkflowCoordinator(runner: runner, spotlight: IdleSpotlight(), clock: immediateClock())
        coordinator.host = host
        host.attach(coordinator)
        let match = scriptMatch("live")

        coordinator.sync([match], automaticDelay: 0)
        await waitUntil { host.rows.contains { $0.title == "Live" } }
        coordinator.stop()
        coordinator.sync([match], automaticDelay: 0)
        await poll { await runner.argumentCount() == 2 }
        #expect(await runner.arguments == ["live", "live"])

        let cachedRunner = ScriptRunner()
        await cachedRunner.setMode(.cached(seconds: 30))
        let cachedHost = WorkflowHostDouble()
        let cachedCoordinator = WorkflowCoordinator(runner: cachedRunner, spotlight: IdleSpotlight(), clock: immediateClock())
        cachedCoordinator.host = cachedHost
        cachedHost.attach(cachedCoordinator)
        cachedCoordinator.sync([match], automaticDelay: 0)
        await waitUntil { cachedHost.rows.contains { $0.title == "Live" } }
        cachedCoordinator.stop()
        cachedCoordinator.sync([match], automaticDelay: 0)
        await waitUntil { cachedHost.rows.contains { $0.title == "Live" } }
        #expect(await cachedRunner.arguments == ["live"])
    }
}

@MainActor
private final class WorkflowHostDouble: WorkflowHost {
    var launcherVisible = true
    var generation = 1
    var selections: [String: SelectionStat] = [:]
    var resultsEmpty = false
    var automaticDelay: TimeInterval = 0
    var rows: [SearchResult] = []

    func attach(_ coordinator: WorkflowCoordinator) {
        coordinator.onChange = { [weak self, weak coordinator] in
            guard let self, let coordinator else { return }
            self.rows = coordinator.displayRows
        }
    }

    var wfLauncherVisible: Bool { launcherVisible }
    var wfGeneration: Int { generation }
    var wfSelections: [String: SelectionStat] { selections }
    var wfResultsEmpty: Bool { resultsEmpty }
    var wfAutomaticDelay: TimeInterval { automaticDelay }
    func wfDirectory(_ workflow: Workflow) -> URL? { nil }
    func wfMissingWorkflow() {}
    func wfFinished(_ state: WorkflowRunState) {}
}

private enum ScriptMode: Sendable {
    case hangFirst
    case rerunOnce
    case skipRow
    case plain
    case cached(seconds: Double)
}

private actor ScriptRunner: ScriptFilterRunning {
    var arguments: [String] = []
    var entered = 0
    var cancelledFirst = false
    private var mode: ScriptMode = .plain

    func setMode(_ mode: ScriptMode) {
        self.mode = mode
    }

    func argumentCount() -> Int { arguments.count }

    func runScriptFilter(match: WorkflowMatch, env: [String: String], workingDirectory: URL?) async -> WorkflowScriptFilterResult? {
        let argument = match.invocation.argument
        arguments.append(argument)
        switch mode {
        case .hangFirst:
            if arguments.count == 1 {
                entered += 1
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    cancelledFirst = true
                    return nil
                }
                return nil
            }
            return WorkflowScriptFilterResult(items: [WorkflowItem(uid: argument, title: titled(argument))])
        case .rerunOnce:
            let firstForArgument = arguments.filter { $0 == argument }.count == 1
            let item = WorkflowItem(uid: argument, title: titled(argument))
            if firstForArgument, argument != "next" {
                return WorkflowScriptFilterResult(items: [item], rerun: 0.1)
            }
            return WorkflowScriptFilterResult(items: [item])
        case .skipRow:
            return WorkflowScriptFilterResult(items: [
                WorkflowItem(uid: "secret", title: "Secret", skipKnowledge: true),
                WorkflowItem(uid: "public", title: "Public", skipKnowledge: false),
            ])
        case .plain:
            return WorkflowScriptFilterResult(items: [WorkflowItem(uid: argument, title: titled(argument))])
        case .cached(let seconds):
            return WorkflowScriptFilterResult(
                items: [WorkflowItem(uid: argument, title: titled(argument))],
                cache: WorkflowScriptFilterCache(seconds: seconds, looseReload: false)
            )
        }
    }

    private func titled(_ argument: String) -> String {
        switch argument {
        case "live": "Live"
        case "next": "Next"
        case "held": "Held"
        case "stay": "Stay"
        default: argument
        }
    }
}

private final class SleepCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var delayValues: [TimeInterval] = []
    private var sleepCount = 0
    private var cancelCount = 0
    private var finishCount = 0

    var delays: [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return delayValues
    }

    var sleeps: Int {
        lock.lock()
        defer { lock.unlock() }
        return sleepCount
    }

    var cancelled: Int {
        lock.lock()
        defer { lock.unlock() }
        return cancelCount
    }

    var finished: Int {
        lock.lock()
        defer { lock.unlock() }
        return finishCount
    }

    func record(_ seconds: TimeInterval) {
        lock.lock()
        sleepCount += 1
        delayValues.append(seconds)
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelCount += 1
        lock.unlock()
    }

    func finish() {
        lock.lock()
        finishCount += 1
        lock.unlock()
    }
}

private final class ResumeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Never>?
    private var isParked = false

    var parked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return isParked
    }

    func park() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            self.continuation = continuation
            isParked = true
            lock.unlock()
        }
    }

    func release() {
        lock.lock()
        let continuation = continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume()
    }
}

private final class FilterToken: @unchecked Sendable {
    var cancelled = false
    var updates: [@Sendable ([URL], Bool) -> Void] = []
}

private final class FilterSpotlight: SpotlightSearching, @unchecked Sendable {
    var filterTokens: [FilterToken] = []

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
    ) -> SpotlightToken {
        let token = FilterToken()
        token.updates.append(onUpdate)
        filterTokens.append(token)
        return SpotlightToken { token.cancelled = true }
    }

    func emit(_ urls: [URL], isFinal: Bool, token: Int? = nil) {
        let index = token ?? (filterTokens.count - 1)
        filterTokens[index].updates.forEach { $0(urls, isFinal) }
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

private func immediateClock() -> WorkflowClock {
    WorkflowClock(now: { Date() }, sleep: { _ in })
}

private func scriptMatch(_ argument: String) -> WorkflowMatch {
    let input = WorkflowObject(kind: .scriptFilter, config: [
        "keyword": .string("sf"),
        "queuemode": .integer(2),
        "queuedelaymode": .integer(0),
        "queuedelayimmediatelyinitially": .boolean(true),
    ])
    let workflow = Workflow(
        name: "Filter",
        author: "",
        symbol: "bolt.fill",
        tint: "561D7E",
        enabled: true,
        builtin: nil,
        objects: [input],
        connections: []
    )
    return WorkflowMatch(
        workflow: workflow,
        input: input,
        invocation: WorkflowInvocation(workflowID: workflow.id, inputID: input.id, keyword: "sf", argument: argument)
    )
}

private func fileMatch(keyword: String) -> WorkflowMatch {
    let input = WorkflowObject(kind: .fileFilter, config: [
        "keyword": .string(keyword),
        "withspace": .boolean(true),
    ])
    let workflow = Workflow(
        name: keyword,
        author: "",
        symbol: "folder",
        tint: "561D7E",
        enabled: true,
        builtin: nil,
        objects: [input],
        connections: []
    )
    return WorkflowMatch(
        workflow: workflow,
        input: input,
        invocation: WorkflowInvocation(workflowID: workflow.id, inputID: input.id, keyword: keyword, argument: "q")
    )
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

@MainActor
private func poll(_ condition: @MainActor () async -> Bool, milliseconds: Int = 3000) async {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: .milliseconds(milliseconds))
    while await condition() == false {
        if clock.now >= deadline { return }
        try? await Task.sleep(for: .milliseconds(10))
    }
}
