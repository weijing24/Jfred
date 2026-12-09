import Foundation
import JfredCore

enum WorkflowRuntime {
    static let runner = ProcessWorkflowRunner()

    static func engine(for workflow: Workflow, workflows: [Workflow] = []) -> WorkflowEngine {
        WorkflowEngine(
            workflow: workflow,
            runner: runner,
            environment: ProcessInfo.processInfo.environment,
            allWorkflows: workflows,
            fileFilterProvider: { spec in
                FileFilterQuery.items(spec: spec, urls: SpotlightSearch.shared.fileFilterURLs(spec))
            }
        )
    }

    /// Script Filter / List Filter items for one matched input.
    /// `workingDirectory` fills in a missing workflow root. An empty `env` uses the process environment.
    static func runScriptFilter(match: WorkflowMatch, env: [String: String], workingDirectory: URL?) async -> WorkflowScriptFilterResult? {
        var workflow = match.workflow
        if workflow.rootPath == nil, let workingDirectory {
            workflow.rootPath = workingDirectory.path
        }
        let environment = env.isEmpty ? ProcessInfo.processInfo.environment : env
        let engine = WorkflowEngine(
            workflow: workflow,
            runner: runner,
            environment: environment,
            allWorkflows: [],
            fileFilterProvider: { spec in
                FileFilterQuery.items(spec: spec, urls: SpotlightSearch.shared.fileFilterURLs(spec))
            }
        )
        return await engine.results(for: match.invocation)
    }

    static func match(in workflows: [Workflow], query: String, disabledBuiltins: Set<String>) -> WorkflowMatch? {
        WorkflowEngine.match(in: workflows, query: query, disabledBuiltins: disabledBuiltins)
    }

    static func rows(for match: WorkflowMatch, result: WorkflowScriptFilterResult, modifier: WorkflowModifier = .none) -> [SearchResult] {
        let invocation = match.invocation
        return result.items.enumerated().compactMap { index, item in
            let shown = item.applying(modifiers: modifier)
            guard let payload = WorkflowRunPayload(invocation: invocation, item: item).json else { return nil }
            let suffix = item.uid.isEmpty ? String(index) : item.uid
            let subtitle = shown.subtitle.isEmpty ? match.workflow.details : shown.subtitle
            return SearchResult(
                id: "wf:\(match.workflow.id.uuidString):\(match.input.id.uuidString):\(suffix)",
                title: shown.title,
                subtitle: subtitle,
                icon: icon(for: shown, workflow: match.workflow, objectUID: match.input.alfredUID),
                kind: "workflow",
                payload: payload,
                category: "action",
                score: 2
            )
        }
    }

    static func directRow(for match: WorkflowMatch) -> SearchResult? {
        guard let payload = WorkflowRunPayload(invocation: match.invocation).json else { return nil }
        return SearchResult(
            id: "wf:\(match.workflow.id.uuidString):\(match.input.id.uuidString)",
            title: match.workflow.name,
            subtitle: match.workflow.details.isEmpty ? "Workflow  ·  \(match.invocation.keyword)" : match.workflow.details,
            icon: WorkflowIcon.resolve(
                path: "",
                workflowRoot: match.workflow.rootPath,
                workflowSymbol: match.workflow.symbol,
                objectUID: match.input.alfredUID
            ).resource,
            kind: "workflow",
            payload: payload,
            category: "action",
            score: 2
        )
    }

    static func run(payload: WorkflowRunPayload, workflows: [Workflow], forced: String, modifier: WorkflowModifier = .none) async -> WorkflowRunState? {
        guard let workflow = workflows.first(where: { $0.id == payload.workflowID }) else { return nil }
        let invocation = WorkflowInvocation(
            workflowID: payload.workflowID,
            inputID: payload.inputID,
            keyword: payload.keyword,
            argument: payload.argument,
            variables: payload.variables
        )
        let resolved = modifier == .none ? WorkflowModifier(forced: forced) : modifier
        if let item = payload.item {
            let applied = item.applying(modifiers: resolved)
            guard applied.valid else {
                return WorkflowRunState(pending: [], logs: [
                    WorkflowLogEntry(objectID: payload.inputID, title: "Workflow", detail: "This result is not valid for the current query.", isError: true)
                ])
            }
        }
        return await engine(for: workflow, workflows: workflows).run(
            invocation: invocation,
            item: payload.item,
            modifier: resolved,
            allWorkflows: workflows
        )
    }

    static func icon(for item: WorkflowItem, workflow: Workflow, objectUID: String? = nil) -> String {
        WorkflowIcon.resolve(
            path: item.iconPath,
            type: item.iconType,
            workflowRoot: workflow.rootPath,
            workflowSymbol: workflow.symbol,
            objectUID: objectUID
        ).resource
    }
}
