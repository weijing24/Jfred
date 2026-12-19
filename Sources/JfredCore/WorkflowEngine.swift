import CoreFoundation
import Foundation

public enum WorkflowScriptLanguage: String, Codable, Sendable {
    case bash
    case php
    case ruby
    case python
    case perl
    case zsh
    case osascript
    case swift
    case external
}

public enum WorkflowArgumentMode: String, Codable, Sendable {
    case argv
    case query
}

public struct WorkflowScriptRequest: Sendable, Equatable {
    public var workflowID: UUID
    public var objectID: UUID
    public var bundleID: String
    public var workflowName: String
    public var workflowVersion: String
    public var keyword: String
    public var language: WorkflowScriptLanguage
    public var source: String
    public var sourceFile: String
    public var argumentMode: WorkflowArgumentMode
    public var escaping: Int
    public var query: String
    public var arguments: [String]
    public var variables: [String: String]
    public var directory: URL
    public var environment: [String: String]

    public init(
        workflowID: UUID,
        objectID: UUID,
        bundleID: String,
        workflowName: String,
        workflowVersion: String,
        keyword: String,
        language: WorkflowScriptLanguage,
        source: String,
        sourceFile: String,
        argumentMode: WorkflowArgumentMode,
        escaping: Int,
        query: String,
        arguments: [String],
        variables: [String: String],
        directory: URL,
        environment: [String: String]
    ) {
        self.workflowID = workflowID
        self.objectID = objectID
        self.bundleID = bundleID
        self.workflowName = workflowName
        self.workflowVersion = workflowVersion
        self.keyword = keyword
        self.language = language
        self.source = source
        self.sourceFile = sourceFile
        self.argumentMode = argumentMode
        self.escaping = escaping
        self.query = query
        self.arguments = arguments
        self.variables = variables
        self.directory = directory
        self.environment = environment
    }
}

public struct WorkflowScriptOutput: Sendable, Equatable {
    public var stdout: String
    public var stderr: String
    public var status: Int32
    public var error: String?

    public init(stdout: String = "", stderr: String = "", status: Int32 = 0, error: String? = nil) {
        self.stdout = stdout
        self.stderr = stderr
        self.status = status
        self.error = error
    }

    public var isSuccess: Bool { error == nil && status == 0 }
}

public protocol WorkflowScriptRunning: Sendable {
    func run(_ request: WorkflowScriptRequest) async -> WorkflowScriptOutput
}

public struct WorkflowItemMod: Codable, Equatable, Sendable {
    public var valid: Bool?
    public var arguments: [String]?
    public var subtitle: String?
    public var variables: [String: String]?
    public var iconPath: String?
    public var copyText: String?
    public var largeTypeText: String?

    public init(
        valid: Bool? = nil,
        arguments: [String]? = nil,
        subtitle: String? = nil,
        variables: [String: String]? = nil,
        iconPath: String? = nil,
        copyText: String? = nil,
        largeTypeText: String? = nil
    ) {
        self.valid = valid
        self.arguments = arguments
        self.subtitle = subtitle
        self.variables = variables
        self.iconPath = iconPath
        self.copyText = copyText
        self.largeTypeText = largeTypeText
    }
}

public struct WorkflowItem: Codable, Equatable, Sendable {
    public var uid: String
    public var title: String
    public var subtitle: String
    public var arguments: [String]
    public var valid: Bool
    public var autocomplete: String
    public var match: String
    public var iconPath: String
    public var iconType: String
    public var type: String
    public var quickLookURL: String
    public var variables: [String: String]
    public var mods: [String: WorkflowItemMod]
    public var copyText: String?
    public var largeTypeText: String?
    public var closeVitor: Bool?
    public var skipKnowledge: Bool?

    public init(
        uid: String = "",
        title: String = "",
        subtitle: String = "",
        arguments: [String] = [],
        valid: Bool = true,
        autocomplete: String = "",
        match: String = "",
        iconPath: String = "",
        iconType: String = "",
        type: String = "default",
        quickLookURL: String = "",
        variables: [String: String] = [:],
        mods: [String: WorkflowItemMod] = [:],
        copyText: String? = nil,
        largeTypeText: String? = nil,
        closeVitor: Bool? = nil,
        skipKnowledge: Bool? = nil
    ) {
        self.uid = uid
        self.title = title
        self.subtitle = subtitle
        self.arguments = arguments
        self.valid = valid
        self.autocomplete = autocomplete
        self.match = match
        self.iconPath = iconPath
        self.iconType = iconType
        self.type = type
        self.quickLookURL = quickLookURL
        self.variables = variables
        self.mods = mods
        self.copyText = copyText
        self.largeTypeText = largeTypeText
        self.closeVitor = closeVitor
        self.skipKnowledge = skipKnowledge
    }

    public var argument: String { arguments.first ?? "" }

    public var skipsKnowledge: Bool { skipKnowledge == true }

    public func applying(modifier: WorkflowModifier) -> WorkflowItem {
        applying(modifiers: modifier)
    }

    public func applying(modifiers: WorkflowModifier) -> WorkflowItem {
        guard let mod = mod(for: modifiers) else { return self }
        var copy = self
        if let valid = mod.valid { copy.valid = valid }
        if let arguments = mod.arguments { copy.arguments = arguments }
        if let subtitle = mod.subtitle { copy.subtitle = subtitle }
        if let variables = mod.variables { copy.variables = variables }
        if let iconPath = mod.iconPath { copy.iconPath = iconPath }
        if let copyText = mod.copyText { copy.copyText = copyText }
        if let largeTypeText = mod.largeTypeText { copy.largeTypeText = largeTypeText }
        return copy
    }

    private func mod(for modifiers: WorkflowModifier) -> WorkflowItemMod? {
        guard let key = modifiers.itemKey else { return nil }
        if let exact = mods[key] { return exact }
        let canonical = WorkflowModifier.canonicalKey(key)
        if let exact = mods[canonical] { return exact }
        return mods.first { WorkflowModifier.canonicalKey($0.key) == canonical }?.value
    }
}

public struct WorkflowScriptFilterCache: Sendable, Equatable {
    public var seconds: Double
    public var looseReload: Bool

    public init(seconds: Double, looseReload: Bool = false) {
        self.seconds = seconds
        self.looseReload = looseReload
    }
}

public struct WorkflowScriptFilterResult: Sendable, Equatable {
    public var items: [WorkflowItem]
    public var variables: [String: String]
    public var rerun: Double?
    public var cache: WorkflowScriptFilterCache?
    public var skipKnowledge: Bool
    public var keepLauncherOpen: Bool

    public init(
        items: [WorkflowItem],
        variables: [String: String] = [:],
        rerun: Double? = nil,
        cache: WorkflowScriptFilterCache? = nil,
        skipKnowledge: Bool = false,
        keepLauncherOpen: Bool = false
    ) {
        self.items = items
        self.variables = variables
        self.rerun = rerun
        self.cache = cache
        self.skipKnowledge = skipKnowledge
        self.keepLauncherOpen = keepLauncherOpen
    }
}

public struct ScriptFilterCacheEntry: Sendable, Equatable {
    public var result: WorkflowScriptFilterResult
    public var storedAt: Date
    public var seconds: Double
    public var looseReload: Bool

    public init(result: WorkflowScriptFilterResult, storedAt: Date, seconds: Double, looseReload: Bool) {
        self.result = result
        self.storedAt = storedAt
        self.seconds = seconds
        self.looseReload = looseReload
    }

    public func isFresh(at now: Date) -> Bool {
        now.timeIntervalSince(storedAt) < seconds
    }
}

public enum ScriptFilterCacheLookup: Sendable, Equatable {
    case miss
    case fresh(WorkflowScriptFilterResult)
    case stale(WorkflowScriptFilterResult)
}

public struct ScriptFilterCacheStore: Sendable {
    public static let maxEntries = 64
    private var entries: [String: ScriptFilterCacheEntry] = [:]

    public init() {}

    public mutating func store(key: String, result: WorkflowScriptFilterResult, at date: Date = Date()) {
        prune(now: date)
        guard let cache = result.cache, cache.seconds > 0 else {
            entries[key] = nil
            return
        }
        entries[key] = ScriptFilterCacheEntry(result: result, storedAt: date, seconds: cache.seconds, looseReload: cache.looseReload)
        if entries.count > Self.maxEntries {
            let kept = entries.sorted { $0.value.storedAt > $1.value.storedAt }.prefix(Self.maxEntries)
            entries = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
    }

    public mutating func prune(now: Date = Date()) {
        entries = entries.filter { _, entry in
            entry.isFresh(at: now) || entry.looseReload
        }
    }

    public func lookup(key: String, now: Date = Date()) -> ScriptFilterCacheLookup {
        guard let entry = entries[key] else { return .miss }
        if entry.isFresh(at: now) { return .fresh(entry.result) }
        if entry.looseReload { return .stale(entry.result) }
        return .miss
    }
}

public struct WorkflowModifier: OptionSet, Codable, Equatable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let command = WorkflowModifier(rawValue: 1 << 20)
    public static let option = WorkflowModifier(rawValue: 1 << 19)
    public static let control = WorkflowModifier(rawValue: 1 << 18)
    public static let shift = WorkflowModifier(rawValue: 1 << 17)
    public static let none: WorkflowModifier = []

    public init(forced: String) {
        switch forced {
        case "command": self = .command
        case "option": self = .option
        case "control": self = .control
        case "shift": self = .shift
        default: self = .none
        }
    }

    public var itemKey: String? {
        var parts: [String] = []
        if contains(.option) { parts.append("alt") }
        if contains(.command) { parts.append("cmd") }
        if contains(.control) { parts.append("ctrl") }
        if contains(.shift) { parts.append("shift") }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "+")
    }

    /// Sorts modifier names so `cmd+alt` and `alt+cmd` share one key.
    public static func canonicalKey(_ key: String) -> String {
        let aliases = key.lowercased()
            .replacingOccurrences(of: "command", with: "cmd")
            .replacingOccurrences(of: "option", with: "alt")
            .replacingOccurrences(of: "control", with: "ctrl")
        let names = aliases.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        let order = ["alt", "cmd", "ctrl", "shift"]
        let present = Set(names)
        return order.filter { present.contains($0) }.joined(separator: "+")
    }
}

public struct WorkflowInvocation: Sendable, Equatable {
    public var workflowID: UUID
    public var inputID: UUID
    public var keyword: String
    public var argument: String
    public var variables: [String: String]

    public init(workflowID: UUID, inputID: UUID, keyword: String, argument: String, variables: [String: String] = [:]) {
        self.workflowID = workflowID
        self.inputID = inputID
        self.keyword = keyword
        self.argument = argument
        self.variables = variables
    }
}

public struct WorkflowRunPayload: Codable, Equatable, Sendable {
    public var workflowID: UUID
    public var inputID: UUID
    public var keyword: String
    public var argument: String
    public var variables: [String: String]
    public var item: WorkflowItem?

    public init(workflowID: UUID, inputID: UUID, keyword: String, argument: String, variables: [String: String] = [:], item: WorkflowItem? = nil) {
        self.workflowID = workflowID
        self.inputID = inputID
        self.keyword = keyword
        self.argument = argument
        self.variables = variables
        self.item = item
    }

    public init(invocation: WorkflowInvocation, item: WorkflowItem? = nil) {
        self.init(
            workflowID: invocation.workflowID,
            inputID: invocation.inputID,
            keyword: invocation.keyword,
            argument: invocation.argument,
            variables: invocation.variables,
            item: item
        )
    }

    public var json: String? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func decode(_ text: String) -> WorkflowRunPayload? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(WorkflowRunPayload.self, from: data)
    }
}

public struct WorkflowMatch: Sendable {
    public var workflow: Workflow
    public var input: WorkflowObject
    public var invocation: WorkflowInvocation

    public init(workflow: Workflow, input: WorkflowObject, invocation: WorkflowInvocation) {
        self.workflow = workflow
        self.input = input
        self.invocation = invocation
    }
}

public struct WorkflowLogEntry: Sendable, Equatable {
    public var objectID: UUID
    public var title: String
    public var detail: String
    public var output: String
    public var isError: Bool

    public init(objectID: UUID, title: String, detail: String = "", output: String = "", isError: Bool = false) {
        self.objectID = objectID
        self.title = title
        self.detail = detail
        self.output = output
        self.isError = isError
    }
}

public struct WorkflowTextViewState: Sendable, Equatable, Codable {
    public var text: String
    public var isMarkdown: Bool
    public var footer: String
    public var inputFile: String
    public var rerun: Double
    public var behaviour: Int
    public var query: String
    public var variables: [String: String]
    public var objectID: UUID
    public var workflowID: UUID

    public init(
        text: String,
        isMarkdown: Bool = true,
        footer: String = "",
        inputFile: String = "",
        rerun: Double = 0,
        behaviour: Int = 0,
        query: String = "",
        variables: [String: String] = [:],
        objectID: UUID,
        workflowID: UUID
    ) {
        self.text = text
        self.isMarkdown = isMarkdown
        self.footer = footer
        self.inputFile = inputFile
        self.rerun = rerun
        self.behaviour = behaviour
        self.query = query
        self.variables = variables
        self.objectID = objectID
        self.workflowID = workflowID
    }
}

public struct WorkflowGridViewItem: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var subtitle: String
    public var arg: String
    public var iconPath: String
    public var variables: [String: String]

    public init(
        id: String,
        title: String = "",
        subtitle: String = "",
        arg: String = "",
        iconPath: String = "",
        variables: [String: String] = [:]
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.arg = arg
        self.iconPath = iconPath
        self.variables = variables
    }
}

public struct WorkflowGridViewState: Sendable, Equatable, Codable {
    public var items: [WorkflowGridViewItem]
    public var columns: Int
    public var aspectRatio: Double
    public var footer: String
    public var query: String
    public var objectID: UUID
    public var workflowID: UUID

    public init(
        items: [WorkflowGridViewItem],
        columns: Int = 6,
        aspectRatio: Double = 1,
        footer: String = "",
        query: String = "",
        objectID: UUID,
        workflowID: UUID
    ) {
        self.items = items
        self.columns = columns
        self.aspectRatio = aspectRatio
        self.footer = footer
        self.query = query
        self.objectID = objectID
        self.workflowID = workflowID
    }
}

public struct WorkflowImageViewState: Sendable, Equatable, Codable {
    public var path: String
    public var title: String
    public var subtitle: String
    public var footer: String
    public var objectID: UUID
    public var workflowID: UUID

    public init(path: String, title: String = "", subtitle: String = "", footer: String = "", objectID: UUID, workflowID: UUID) {
        self.path = path
        self.title = title
        self.subtitle = subtitle
        self.footer = footer
        self.objectID = objectID
        self.workflowID = workflowID
    }
}

public struct WorkflowPDFViewState: Sendable, Equatable, Codable {
    public var path: String
    public var title: String
    public var initialPage: Int
    public var footer: String
    public var objectID: UUID
    public var workflowID: UUID

    public init(path: String, title: String = "", initialPage: Int = 1, footer: String = "", objectID: UUID, workflowID: UUID) {
        self.path = path
        self.title = title
        self.initialPage = initialPage
        self.footer = footer
        self.objectID = objectID
        self.workflowID = workflowID
    }
}

public enum WorkflowViewPresentation: Sendable, Equatable, Codable {
    case text(WorkflowTextViewState)
    case grid(WorkflowGridViewState)
    case image(WorkflowImageViewState)
    case pdf(WorkflowPDFViewState)
}

public struct WorkflowDebugEntry: Sendable, Equatable, Codable {
    public var timestamp: Date
    public var workflowID: UUID
    public var objectID: UUID
    public var objectTitle: String
    public var message: String
    public var query: String
    public var variables: [String: String]

    public init(
        timestamp: Date = Date(),
        workflowID: UUID,
        objectID: UUID,
        objectTitle: String,
        message: String,
        query: String,
        variables: [String: String]
    ) {
        self.timestamp = timestamp
        self.workflowID = workflowID
        self.objectID = objectID
        self.objectTitle = objectTitle
        self.message = message
        self.query = query
        self.variables = variables
    }

    /// Multi-line text appended to the workflow run log.
    public var formatted: String {
        var lines = [message, "Query: \(query)"]
        if !variables.isEmpty {
            lines.append("Variables:")
            for key in variables.keys.sorted() {
                lines.append("\(key): \(variables[key] ?? "")")
            }
        }
        return lines.joined(separator: "\n")
    }
}

public enum WorkflowEffect: Equatable, Sendable {
    case openURL(String)
    case openFile(String)
    case revealFile(String)
    case copy(String)
    case largeType(String)
    case notification(title: String, text: String)
    case playSound(String)
    case speak(String)
    case writeFile(path: String, text: String)
    case terminal(String)
    case unsupported(String)
    case presentView(WorkflowViewPresentation)
    case debugLog(WorkflowDebugEntry)
    case dispatchKeyCombo(keyCode: Int, modifiers: UInt, keyChar: String, count: Int)
    case runExternalTrigger(workflowID: String, triggerID: String, argument: String)
}

public struct WorkflowFrame: Sendable, Equatable {
    public var objectID: UUID
    public var arguments: [String]
    public var variables: [String: String]
    public var modifier: WorkflowModifier
    public var closeVitor: Bool
    public var callDepth: Int

    public init(
        objectID: UUID,
        arguments: [String],
        variables: [String: String],
        modifier: WorkflowModifier,
        closeVitor: Bool = false,
        callDepth: Int = 0
    ) {
        self.objectID = objectID
        self.arguments = arguments
        self.variables = variables
        self.modifier = modifier
        self.closeVitor = closeVitor
        self.callDepth = callDepth
    }

    public var query: String { arguments.joined(separator: " ") }
}

public struct WorkflowRunState: Sendable {
    public var pending: [WorkflowFrame]
    public var logs: [WorkflowLogEntry]
    public var effects: [WorkflowEffect]
    public var processed: Int
    public var limit: Int
    /// True when a connection or item sets Alfred's `vitoclose`, which keeps the launcher visible.
    public var keepLauncherOpen: Bool
    public var skipKnowledge: Bool

    public init(
        pending: [WorkflowFrame],
        logs: [WorkflowLogEntry] = [],
        effects: [WorkflowEffect] = [],
        processed: Int = 0,
        limit: Int = 256,
        keepLauncherOpen: Bool = false,
        skipKnowledge: Bool = false
    ) {
        self.pending = pending
        self.logs = logs
        self.effects = effects
        self.processed = processed
        self.limit = limit
        self.keepLauncherOpen = keepLauncherOpen
        self.skipKnowledge = skipKnowledge
    }

    public var finished: Bool { pending.isEmpty || processed >= limit }
}

public enum WorkflowUniversalInputKind: String, Sendable, Equatable {
    case text
    case url
    case file
}

public struct WorkflowUniversalActionHit: Sendable, Equatable {
    public var workflow: Workflow
    public var object: WorkflowObject

    public init(workflow: Workflow, object: WorkflowObject) {
        self.workflow = workflow
        self.object = object
    }
}

public enum FileFilterQuery {
    public static func items(spec: FileFilterSpec, urls: [URL]) -> [WorkflowItem] {
        urls.map { url in
            WorkflowItem(
                uid: url.path,
                title: url.lastPathComponent,
                subtitle: url.path,
                arguments: [url.path],
                match: url.lastPathComponent,
                iconPath: url.path,
                iconType: "fileicon",
                type: "file"
            )
        }
    }

    public static func execute(spec: FileFilterSpec, provider: (FileFilterSpec) -> [URL]) -> [WorkflowItem] {
        items(spec: spec, urls: provider(spec))
    }
}

public struct WorkflowEngine: Sendable {
    public let workflow: Workflow
    public let runner: any WorkflowScriptRunning
    public let rootURL: URL
    public let environment: [String: String]
    public var allWorkflows: [Workflow]
    public var fileFilterProvider: (@Sendable (FileFilterSpec) -> [WorkflowItem])?
    public static let maxExternalTriggerDepth = 16

    public init(
        workflow: Workflow,
        runner: any WorkflowScriptRunning,
        environment: [String: String] = [:],
        allWorkflows: [Workflow] = [],
        fileFilterProvider: (@Sendable (FileFilterSpec) -> [WorkflowItem])? = nil
    ) {
        self.workflow = workflow
        self.runner = runner
        self.rootURL = workflow.rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        self.environment = environment
        self.allWorkflows = allWorkflows
        self.fileFilterProvider = fileFilterProvider
    }

    /// Every enabled search input whose keyword matches `query`.
    /// A match is an exact keyword (optional argument after a space) or a
    /// prefix match (the keyword prefixes the query, including the attached
    /// form that does not require a space, and the query prefixing the keyword).
    /// Longer keywords come first, then workflow name.
    public static func matches(query: String, workflows: [Workflow], disabledBuiltins: Set<String> = []) -> [WorkflowMatch] {
        struct Hit {
            var match: WorkflowMatch
            var length: Int
            var name: String
            /// The query has entered the whole keyword. These sort ahead of a
            /// keyword the query only prefixes, so `match` stays the longest
            /// keyword that is actually complete.
            var completed: Bool
        }
        var hits: [Hit] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let foldedQuery = fold(trimmed)
        for workflow in workflows where workflow.enabled {
            if let builtin = workflow.builtin, disabledBuiltins.contains(builtin) { continue }
            for input in workflow.searchInputs {
                let keyword = workflow.expandedKeyword(input.keyword)
                guard !keyword.isEmpty, !keyword.contains("{var:") else { continue }
                let foldedKey = fold(keyword)
                let argument: String
                let completed: Bool
                if let exact = matchKeyword(keyword, in: query, attached: !input.withSpace) {
                    argument = exact
                    completed = true
                } else if !foldedQuery.isEmpty, foldedKey.hasPrefix(foldedQuery), foldedKey.count > foldedQuery.count {
                    argument = ""
                    completed = false
                } else {
                    continue
                }
                let variables = workflow.resolvedVariables.merging(["alfred_workflow_keyword": keyword]) { _, new in new }
                let invocation = WorkflowInvocation(
                    workflowID: workflow.id,
                    inputID: input.id,
                    keyword: keyword,
                    argument: argument,
                    variables: variables
                )
                hits.append(Hit(
                    match: WorkflowMatch(workflow: workflow, input: input, invocation: invocation),
                    length: keyword.count,
                    name: workflow.name,
                    completed: completed
                ))
            }
        }
        hits.sort { lhs, rhs in
            if lhs.completed != rhs.completed { return lhs.completed && !rhs.completed }
            if lhs.length != rhs.length { return lhs.length > rhs.length }
            let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.match.invocation.keyword < rhs.match.invocation.keyword
        }
        return hits.map(\.match)
    }

    public static func match(in workflows: [Workflow], query: String, disabledBuiltins: Set<String> = []) -> WorkflowMatch? {
        let hits = matches(query: query, workflows: workflows, disabledBuiltins: disabledBuiltins)
        guard let first = hits.first else { return nil }
        // A keyword the user has not finished typing is a suggestion, not the
        // workflow to run. `matches` already sorts completed keywords first.
        guard matchKeyword(first.invocation.keyword, in: query, attached: !first.input.withSpace) != nil else { return nil }
        return first
    }

    /// Returns items for a Script Filter or List Filter input. A plain Keyword
    /// returns nil; the caller should present the workflow itself as one row.
    public func results(for invocation: WorkflowInvocation) async -> WorkflowScriptFilterResult? {
        guard let input = workflow.object(id: invocation.inputID) else { return nil }
        switch input.kind {
        case .listFilter:
            return listFilterResult(input, query: invocation.argument)
        case .scriptFilter:
            return await scriptFilterResult(input, invocation: invocation)
        case .fileFilter:
            return fileFilterResult(input, query: invocation.argument)
        default:
            return nil
        }
    }

    public func initialState(invocation: WorkflowInvocation, item: WorkflowItem? = nil, modifier: WorkflowModifier = .none, depth: Int = 0) -> WorkflowRunState {
        var variables = invocation.variables
        var arguments = item?.arguments ?? [invocation.argument]
        var keepOpen = false
        var skipKnowledge = false
        if let item {
            let applied = item.applying(modifiers: modifier)
            variables.merge(applied.variables) { _, new in new }
            if !applied.arguments.isEmpty { arguments = applied.arguments }
            keepOpen = applied.closeVitor == true
            skipKnowledge = applied.skipsKnowledge
            if let input = workflow.object(id: invocation.inputID) {
                // A selected result starts after the Script Filter object.
                let outgoing = outgoingFrames(from: input, arguments: arguments, variables: variables, modifier: modifier, depth: depth)
                return WorkflowRunState(pending: outgoing, keepLauncherOpen: keepOpen || outgoing.contains { $0.closeVitor }, skipKnowledge: skipKnowledge)
            }
        }
        return WorkflowRunState(pending: [
            WorkflowFrame(objectID: invocation.inputID, arguments: arguments, variables: variables, modifier: modifier, callDepth: depth)
        ], keepLauncherOpen: keepOpen, skipKnowledge: skipKnowledge)
    }

    public func run(
        invocation: WorkflowInvocation,
        item: WorkflowItem? = nil,
        modifier: WorkflowModifier = .none,
        allWorkflows: [Workflow] = [],
        depth: Int = 0
    ) async -> WorkflowRunState {
        if depth >= Self.maxExternalTriggerDepth {
            return WorkflowRunState(pending: [], logs: [
                WorkflowLogEntry(objectID: invocation.inputID, title: "External Trigger", detail: "Stopped after \(Self.maxExternalTriggerDepth) external trigger calls.", isError: true)
            ])
        }
        var state = initialState(invocation: invocation, item: item, modifier: modifier, depth: depth)
        let catalog = resolvedWorkflows(allWorkflows)
        while !state.finished {
            let didStep = await step(&state, workflows: catalog)
            if !didStep { break }
        }
        return state
    }

    @discardableResult
    public func step(_ state: inout WorkflowRunState, workflows: [Workflow] = []) async -> Bool {
        guard !state.pending.isEmpty else { return false }
        guard state.processed < state.limit else {
            state.pending = []
            state.logs.append(WorkflowLogEntry(objectID: UUID(), title: "Workflow", detail: "Stopped after \(state.limit) objects to prevent a cycle.", isError: true))
            return false
        }
        let frame = state.pending.removeFirst()
        state.processed += 1
        if frame.closeVitor { state.keepLauncherOpen = true }
        guard let object = workflow.object(id: frame.objectID) else {
            state.logs.append(WorkflowLogEntry(objectID: frame.objectID, title: "Missing object", detail: frame.objectID.uuidString, isError: true))
            return true
        }
        let result = await process(object, frame: frame, workflows: resolvedWorkflows(workflows))
        state.logs.append(result.log)
        state.effects.append(contentsOf: result.effects)
        if result.keepLauncherOpen { state.keepLauncherOpen = true }
        if result.skipKnowledge { state.skipKnowledge = true }
        state.pending.append(contentsOf: result.next)
        return true
    }

    public func scriptFilterResult(_ input: WorkflowObject, invocation: WorkflowInvocation) async -> WorkflowScriptFilterResult? {
        let request = scriptRequest(for: input, arguments: [invocation.argument], variables: invocation.variables, keyword: invocation.keyword)
        let output = await runner.run(request)
        if output.wasCancelled { return nil }
        // Some legacy workflows exit non-zero after printing a valid result
        // document (for example Alfred-Workflow's version check). Prefer the
        // stdout document when it contains items.
        if !output.isSuccess, output.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return WorkflowScriptFilterResult(items: [], variables: [:])
        }
        var result = WorkflowScriptFilterParser.parse(output.stdout)
        if input.filtersResults, !invocation.argument.isEmpty {
            result.items = WorkflowScriptFilterParser.filter(result.items, query: invocation.argument, mode: input.filterMatchMode)
        }
        if result.skipKnowledge {
            for index in result.items.indices where result.items[index].skipKnowledge == nil {
                result.items[index].skipKnowledge = true
            }
        }
        if result.keepLauncherOpen {
            for index in result.items.indices where result.items[index].closeVitor == nil {
                result.items[index].closeVitor = true
            }
        }
        return result
    }

    public func fileFilterResult(_ input: WorkflowObject, query: String) -> WorkflowScriptFilterResult {
        let spec = FileFilterSpec(object: input, query: query)
        let provided = fileFilterProvider?(spec) ?? []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items = trimmed.isEmpty || !spec.fields.isEmpty
            ? provided
            : WorkflowScriptFilterParser.filter(provided, query: trimmed, mode: 0)
        return WorkflowScriptFilterResult(items: items)
    }

    public func listFilterResult(_ input: WorkflowObject, query: String) -> WorkflowScriptFilterResult? {
        let rows = WorkflowScriptFilterParser.parseListItems(input.config[string: "items"])
        let filtered: [WorkflowItem]
        if query.trimmingCharacters(in: .whitespaces).isEmpty {
            filtered = rows
        } else {
            filtered = WorkflowScriptFilterParser.filter(rows, query: query, mode: 2)
        }
        return WorkflowScriptFilterResult(items: filtered)
    }

    public func scriptRequest(for object: WorkflowObject, arguments: [String], variables: [String: String], keyword: String) -> WorkflowScriptRequest {
        let query = arguments.joined(separator: " ")
        let argumentMode: WorkflowArgumentMode = object.scriptArgumentType == 1 ? .argv : .query
        let source: String
        if argumentMode == .query {
            source = WorkflowTemplate.expand(object.script, query: query, variables: variables, escaping: object.escaping, rootURL: rootURL)
        } else {
            source = WorkflowTemplate.expand(object.script, query: query, variables: variables, escaping: 0, rootURL: rootURL)
        }
        var mergedEnvironment = environment
        mergedEnvironment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (mergedEnvironment["PATH"] ?? "/usr/bin:/bin")
        for (key, value) in workflow.configurationVariables { mergedEnvironment[key] = value }
        for (key, value) in workflow.variables { mergedEnvironment[key] = value }
        for (key, value) in variables { mergedEnvironment[key] = value }
        mergedEnvironment["alfred_workflow_bundleid"] = workflow.bundleID
        mergedEnvironment["alfred_workflow_name"] = workflow.name
        mergedEnvironment["alfred_workflow_version"] = workflow.version
        mergedEnvironment["alfred_workflow_uid"] = workflow.id.uuidString
        mergedEnvironment["alfred_workflow_keyword"] = keyword
        mergedEnvironment["alfred_version"] = "5.8.1"
        mergedEnvironment["alfred_version_build"] = "2349"
        mergedEnvironment["alfred_workflow_cache"] = cacheDirectory.path
        mergedEnvironment["alfred_workflow_data"] = dataDirectory.path
        mergedEnvironment["alfred_workflow_root"] = rootURL.path
        return WorkflowScriptRequest(
            workflowID: workflow.id,
            objectID: object.id,
            bundleID: workflow.bundleID,
            workflowName: workflow.name,
            workflowVersion: workflow.version,
            keyword: keyword,
            language: WorkflowEngine.language(for: object),
            source: source,
            sourceFile: object.scriptFile,
            argumentMode: argumentMode,
            escaping: object.escaping,
            query: query,
            arguments: argumentMode == .argv ? arguments : [],
            variables: variables,
            directory: rootURL,
            environment: mergedEnvironment
        )
    }

    public var cacheDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Caches/JfredLocal/Workflows/\(workflow.bundleID.isEmpty ? workflow.id.uuidString : workflow.bundleID)", isDirectory: true)
    }

    public var dataDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/JfredLocal/Workflow Data/\(workflow.bundleID.isEmpty ? workflow.id.uuidString : workflow.bundleID)", isDirectory: true)
    }

    public static func language(for object: WorkflowObject) -> WorkflowScriptLanguage {
        if !object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .external }
        if object.script.hasPrefix("#!") { return .external }
        switch object.scriptType {
        case 0: return .bash
        case 1: return .php
        case 2: return .ruby
        case 3: return .python
        case 4: return .perl
        case 5: return .zsh
        case 6: return .osascript
        case 7: return .swift
        default: return .zsh
        }
    }

    /// Evaluates Alfred's Hotkey Related Apps scope.
    /// Empty `relatedApps` matches every app. Otherwise mode 0 = "have focus", mode 1 = "don't have focus".
    public static func matches(frontmostBundleID: String, relatedApps: [String], mode: Int) -> Bool {
        guard !relatedApps.isEmpty else { return true }
        let front = frontmostBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let listed = relatedApps.contains { appMatches($0, frontmost: front) }
        switch mode {
        case 1:
            return !listed
        default:
            return listed
        }
    }

    public static func matchingUniversalActions(
        workflows: [Workflow],
        inputKind: WorkflowUniversalInputKind,
        itemCount: Int
    ) -> [WorkflowUniversalActionHit] {
        guard itemCount > 0 else { return [] }
        var hits: [WorkflowUniversalActionHit] = []
        for workflow in workflows where workflow.enabled {
            for object in workflow.objects where object.kind == .universalAction {
                guard let config = object.universalActionConfig, config.showInUniversalActions else { continue }
                let acceptsKind: Bool
                switch inputKind {
                case .text: acceptsKind = config.acceptsText
                case .url: acceptsKind = config.acceptsURLs
                case .file: acceptsKind = config.acceptsFiles
                }
                guard acceptsKind else { continue }
                switch config.acceptsMulti {
                case .single where itemCount != 1: continue
                case .multi where itemCount < 2: continue
                case .both: break
                default: break
                }
                hits.append(WorkflowUniversalActionHit(workflow: workflow, object: object))
            }
        }
        return hits
    }

    private static func appMatches(_ listed: String, frontmost: String) -> Bool {
        let item = listed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !item.isEmpty, !frontmost.isEmpty else { return false }
        if item.caseInsensitiveCompare(frontmost) == .orderedSame { return true }
        if let bundleID = bundleIdentifier(forAppPath: item),
           bundleID.caseInsensitiveCompare(frontmost) == .orderedSame {
            return true
        }
        let name = URL(fileURLWithPath: item).deletingPathExtension().lastPathComponent
        return name.caseInsensitiveCompare(frontmost) == .orderedSame
    }

    /// Related Apps entries may be a bundle id or a path such as `/Applications/Mail.app`.
    private static func bundleIdentifier(forAppPath entry: String) -> String? {
        let looksLikePath = entry.contains("/") || entry.hasPrefix("~") || entry.lowercased().hasSuffix(".app")
        guard looksLikePath else { return nil }
        let path = (entry as NSString).expandingTildeInPath
        if let identifier = Bundle(path: path)?.bundleIdentifier, !identifier.isEmpty {
            return identifier
        }
        let plistURL = URL(fileURLWithPath: path).appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              let identifier = plist["CFBundleIdentifier"] as? String,
              !identifier.isEmpty else { return nil }
        return identifier
    }

    private func resolvedWorkflows(_ override: [Workflow]) -> [Workflow] {
        if !override.isEmpty { return override }
        if !allWorkflows.isEmpty { return allWorkflows }
        return [workflow]
    }

    private struct Processed {
        var log: WorkflowLogEntry
        var effects: [WorkflowEffect]
        var next: [WorkflowFrame]
        var keepLauncherOpen: Bool = false
        var skipKnowledge: Bool = false
    }

    private func process(_ object: WorkflowObject, frame: WorkflowFrame, workflows: [Workflow]) async -> Processed {
        let query = frame.query
        let variables = frame.variables
        func expanded(_ value: String, escaping: Int = 0) -> String {
            WorkflowTemplate.expand(value, query: query, variables: variables, escaping: escaping, rootURL: rootURL)
        }
        func log(_ detail: String, output: String = "", error: Bool = false) -> WorkflowLogEntry {
            WorkflowLogEntry(objectID: object.id, title: object.title, detail: detail, output: output, isError: error)
        }
        func next(_ arguments: [String] = frame.arguments, variables: [String: String]? = nil, branch: String? = nil) -> [WorkflowFrame] {
            outgoingFrames(from: object, arguments: arguments, variables: variables ?? frame.variables, modifier: frame.modifier, branch: branch, depth: frame.callDepth)
        }

        switch object.kind {
        case .keyword, .hotkey, .universalAction, .externalTriggerInput, .junction, .scriptFilter, .listFilter, .fileFilter:
            return Processed(log: log("Passed “\(query)” through"), effects: [], next: next())

        case .runScript, .appleScript:
            let request = scriptRequest(for: object, arguments: frame.arguments, variables: variables, keyword: workflow.keyword)
            let output = await runner.run(request)
            let stdout = output.stdout.trimmingCharacters(in: .newlines)
            let detail = output.isSuccess ? "Ran \(object.title)" : "Script failed (\(output.status))"
            let entry = log(detail, output: output.isSuccess ? stdout : output.stderr, error: !output.isSuccess)
            return Processed(log: entry, effects: [], next: next(stdout.isEmpty ? frame.arguments : [stdout]))

        case .openURL:
            let url = expanded(object.config[string: "url"])
            return Processed(log: log(url), effects: [.openURL(url)], next: next())

        case .openFile:
            let path = expanded(object.config[string: "path"])
            return Processed(log: log(path), effects: [.openFile(path)], next: next())

        case .revealFile:
            let path = expanded(object.config[string: "path"])
            return Processed(log: log(path), effects: [.revealFile(path)], next: next())

        case .clipboard:
            let text = expanded(object.config[string: "clipboardtext"].isEmpty ? object.config[string: "text"] : object.config[string: "clipboardtext"])
            return Processed(log: log(text), effects: [.copy(text)], next: next())

        case .largeType:
            let text = expanded(object.config[string: "text"])
            return Processed(log: log(text), effects: [.largeType(text)], next: next())

        case .notification:
            let title = expanded(object.config[string: "title"])
            let configuredText = object.config[string: "text"]
            let text = expanded(configuredText.isEmpty ? query : configuredText)
            return Processed(log: log(text), effects: [.notification(title: title, text: text)], next: next())

        case .playSound:
            let path = expanded(object.config[string: "path"])
            return Processed(log: log(path), effects: [.playSound(path)], next: next())

        case .speak:
            let text = expanded(object.config[string: "text"])
            return Processed(log: log(text), effects: [.speak(text)], next: next())

        case .writeFile:
            let path = expanded(object.config[string: "path"])
            let text = expanded(object.config[string: "text"].isEmpty ? object.config[string: "content"] : object.config[string: "text"])
            return Processed(log: log(path), effects: [.writeFile(path: path, text: text)], next: next())

        case .terminal:
            let command = expanded(object.config[string: "command"].isEmpty ? object.script : object.config[string: "command"])
            return Processed(log: log(command), effects: [.terminal(command)], next: next())

        case .argument:
            var outputVariables = frame.variables
            for (key, value) in object.config.strings("variables") {
                outputVariables[key] = expanded(value)
            }
            let passthrough = object.config["passthroughargument"]?.boolValue ?? false
            let argument = passthrough ? frame.arguments : [expanded(object.config[string: "argument"])]
            let detail = argument.joined(separator: " ")
            return Processed(log: log(detail), effects: [], next: next(argument, variables: outputVariables))

        case .conditional:
            let branch = conditionalBranch(object, query: query, variables: variables, rootURL: rootURL)
            let label = branch.flatMap { conditionLabel(in: object, uid: $0) } ?? "otherwise"
            return Processed(log: log(label), effects: [], next: next(branch: branch))

        case .filter:
            let input = expanded(object.config[string: "inputstring"])
            let match = expanded(object.config[string: "matchstring"])
            let mode = object.config[integer: "matchmode"]
            let caseSensitive = object.config["matchcasesensitive"]?.boolValue ?? false
            let passed = WorkflowTemplate.filterMatches(input, pattern: match, mode: mode, caseSensitive: caseSensitive)
            return Processed(log: log(passed ? "Passed filter" : "Stopped by filter"), effects: [], next: passed ? next() : [])

        case .delay:
            let seconds = max(0, min(30, object.config["seconds"]?.doubleValue ?? object.config["delay"]?.doubleValue ?? 0.3))
            try? await Task.sleep(for: .seconds(seconds))
            return Processed(log: log("Waited \(seconds)s"), effects: [], next: next())

        case .debug:
            let text = expanded(object.config[string: "text"].isEmpty ? query : object.config[string: "text"])
            let shown = debugVariables(frame.variables, object: object)
            let entry = WorkflowDebugEntry(
                workflowID: workflow.id,
                objectID: object.id,
                objectTitle: object.title,
                message: text,
                query: query,
                variables: shown
            )
            return Processed(log: log(entry.formatted), effects: [.debugLog(entry)], next: next())

        case .externalTrigger:
            return await callExternalTrigger(object, frame: frame, workflows: workflows, log: log)

        case .automationTask:
            let task = object.config[string: "taskuid"]
            return Processed(log: log("Alfred Automation Task not supported: \(task)", error: true), effects: [.unsupported("Automation Task: \(task)")], next: next())

        case .textView:
            let sourceQuery: String
            if !object.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let request = scriptRequest(for: object, arguments: frame.arguments, variables: variables, keyword: workflow.keyword)
                let output = await runner.run(request)
                let stdout = output.stdout.trimmingCharacters(in: .newlines)
                sourceQuery = stdout.isEmpty ? query : stdout
            } else {
                sourceQuery = query
            }
            let textState = textViewState(object, query: sourceQuery, variables: variables)
            return Processed(log: log(textState.text), effects: [.presentView(.text(textState))], next: [])

        case .gridView:
            let sourceQuery: String
            if !object.script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let request = scriptRequest(for: object, arguments: frame.arguments, variables: variables, keyword: workflow.keyword)
                let output = await runner.run(request)
                let stdout = output.stdout.trimmingCharacters(in: .newlines)
                sourceQuery = stdout.isEmpty ? query : stdout
            } else {
                sourceQuery = query
            }
            let gridState = gridViewState(object, query: sourceQuery, variables: variables)
            return Processed(log: log("\(gridState.items.count) items"), effects: [.presentView(.grid(gridState))], next: [])

        case .imageView:
            let imageState = imageViewState(object, query: query, variables: variables)
            return Processed(log: log(imageState.path), effects: [.presentView(.image(imageState))], next: [])

        case .pdfView:
            let pdfState = pdfViewState(object, query: query, variables: variables)
            return Processed(log: log(pdfState.path), effects: [.presentView(.pdf(pdfState))], next: [])

        case .replace:
            let what = expanded(configString(object, present: "replacewhat", fallback: "matchstring"))
            let replacement = expanded(configString(object, present: "replacewith", fallback: "replacestring"))
            let mode = object.config["replacemode"] != nil ? object.config[integer: "replacemode"] : object.config[integer: "matchmode"]
            let caseSensitive = replaceCaseSensitive(object)
            let multiline = object.config["regexmultiline"]?.boolValue ?? false
            let output = Self.replace(query, what: what, with: replacement, regex: mode == 1, caseSensitive: caseSensitive, multiline: multiline)
            let failed = mode == 1 && !what.isEmpty && (try? NSRegularExpression(pattern: what)) == nil
            return Processed(log: log(output, error: failed), effects: [], next: next([output]))

        case .transform:
            let transformed = Self.transform(query, mode: transformMode(object))
            return Processed(log: log(transformed), effects: [], next: next([transformed]))

        case .split:
            let parts = splitParts(query, object: object)
            if splitWritesVariables(object) {
                var outputVariables = variables
                for (index, part) in parts.enumerated() {
                    outputVariables["split\(index + 1)"] = part
                }
                let detail = parts.joined(separator: ", ")
                return Processed(log: log(detail), effects: [], next: next(variables: outputVariables))
            }
            return Processed(log: log(parts.joined(separator: ", ")), effects: [], next: next(parts))

        case .dispatchKeyCombo:
            let keyCode = object.config["keycode"]?.intValue ?? object.config[integer: "key"]
            let modifiers = UInt(truncatingIfNeeded: object.config["keymod"]?.intValue ?? object.config["mod"]?.intValue ?? 0)
            let keyChar = expanded(firstConfig(object, "keychar", "keystring", "hotstring"))
            let rawCount = object.config["count"]?.intValue ?? object.config["repeat"]?.intValue ?? 1
            let count = max(1, rawCount)
            return Processed(
                log: log(keyChar.isEmpty ? "key \(keyCode)" : keyChar),
                effects: [.dispatchKeyCombo(keyCode: keyCode, modifiers: modifiers, keyChar: keyChar, count: count)],
                next: next()
            )

        case .unknown:
            return Processed(log: log("Unsupported object \(object.type)", error: true), effects: [], next: next())
        }
    }

    private func callExternalTrigger(
        _ object: WorkflowObject,
        frame: WorkflowFrame,
        workflows: [Workflow],
        log: (String, String, Bool) -> WorkflowLogEntry
    ) async -> Processed {
        let triggerID = WorkflowTemplate.expand(firstConfig(object, "externaltriggerid", "triggerid"), query: frame.query, variables: frame.variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let bundle = WorkflowTemplate.expand(object.config[string: "workflowbundleid"], query: frame.query, variables: frame.variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let workflowID = WorkflowTemplate.expand(object.config[string: "workflowid"], query: frame.query, variables: frame.variables)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let passVariables = object.config["passthroughvars"]?.boolValue ?? true
        let passArgument = object.config["passinputasargument"]?.boolValue ?? true
        let argument = passArgument ? frame.query : ""
        let effectWorkflowID: String
        if !bundle.isEmpty, bundle != "self" {
            effectWorkflowID = bundle
        } else if bundle.isEmpty, !workflowID.isEmpty {
            effectWorkflowID = workflowID
        } else {
            effectWorkflowID = workflow.bundleID
        }
        let lookupID = bundle.isEmpty ? workflowID : (bundle == "self" ? "" : bundle)
        guard frame.callDepth + 1 < Self.maxExternalTriggerDepth else {
            return Processed(log: log("Stopped after \(Self.maxExternalTriggerDepth) external trigger calls.", "", true), effects: [], next: [])
        }
        let unresolved = Processed(
            log: log("External trigger \(triggerID)", "", false),
            effects: [.runExternalTrigger(workflowID: effectWorkflowID, triggerID: triggerID, argument: argument)],
            next: []
        )
        guard let target = externalWorkflow(id: lookupID, in: workflows) else {
            return unresolved
        }
        guard let input = target.objects.first(where: { object in
            object.kind == .externalTriggerInput && object.config[string: "triggerid"] == triggerID
        }) else {
            return unresolved
        }
        var variables = target.resolvedVariables
        if passVariables {
            variables.merge(frame.variables) { _, incoming in incoming }
        }
        let nested = WorkflowEngine(workflow: target, runner: runner, environment: environment, allWorkflows: workflows, fileFilterProvider: fileFilterProvider)
        // passinputasargument is false: the nested frame gets an empty argument, same as `argument`.
        let nestedArguments = passArgument ? frame.arguments : [""]
        var state = WorkflowRunState(pending: [
            WorkflowFrame(objectID: input.id, arguments: nestedArguments, variables: variables, modifier: frame.modifier, closeVitor: frame.closeVitor, callDepth: frame.callDepth + 1)
        ], keepLauncherOpen: frame.closeVitor)
        while !state.finished {
            let didStep = await nested.step(&state, workflows: workflows)
            if !didStep { break }
        }
        let nestedDetail = state.logs.map(\.detail).filter { !$0.isEmpty }.joined(separator: "\n")
        let summary = "Called \(target.name) / \(triggerID)"
        let entry = log(nestedDetail.isEmpty ? summary : "\(summary)\n\(nestedDetail)", "", state.logs.contains { $0.isError })
        return Processed(log: entry, effects: state.effects, next: [], keepLauncherOpen: state.keepLauncherOpen, skipKnowledge: state.skipKnowledge)
    }

    private func externalWorkflow(id workflowID: String, in workflows: [Workflow]) -> Workflow? {
        let candidates = workflows.filter(\.enabled)
        if workflowID.isEmpty { return candidates.first { $0.id == workflow.id } ?? workflow }
        return candidates.first { workflow in
            workflow.bundleID == workflowID || workflow.id.uuidString == workflowID || workflow.name == workflowID
        }
    }

    private func outgoingFrames(
        from object: WorkflowObject,
        arguments: [String],
        variables: [String: String],
        modifier: WorkflowModifier,
        branch: String? = nil,
        depth: Int = 0
    ) -> [WorkflowFrame] {
        var links = workflow.outgoing(from: object.id)
        if object.kind == .conditional {
            if let branch {
                links = links.filter { $0.sourceOutputUID == branch }
            } else {
                links = links.filter { ($0.sourceOutputUID ?? "").isEmpty }
            }
        } else {
            let pressed = modifier.rawValue
            let modifierLinks = links.filter { $0.modifiers != 0 && ($0.modifiers & pressed) == $0.modifiers }
            if let exact = modifierLinks.first(where: { $0.modifiers == pressed }) {
                links = [exact]
            } else if let best = modifierLinks.max(by: { $0.modifiers.nonzeroBitCount < $1.modifiers.nonzeroBitCount }) {
                links = [best]
            } else {
                links = links.filter { $0.modifiers == 0 }
            }
        }
        return links.map {
            WorkflowFrame(objectID: $0.destination, arguments: arguments, variables: variables, modifier: modifier, closeVitor: $0.closeVitor, callDepth: depth)
        }
    }

    private func conditionLabel(in object: WorkflowObject, uid: String) -> String? {
        let conditions = object.config["conditions"]?.arrayValue ?? []
        for condition in conditions {
            guard let bits = condition.objectValue else { continue }
            if bits[string: "uid"] == uid {
                let label = bits[string: "outputlabel"]
                return label.isEmpty ? uid : label
            }
        }
        return nil
    }

    private func conditionalBranch(_ object: WorkflowObject, query: String, variables: [String: String], rootURL: URL) -> String? {
        let conditions = object.config["conditions"]?.arrayValue ?? []
        for condition in conditions {
            guard let bits = condition.objectValue else { continue }
            let input = WorkflowTemplate.expand(bits[string: "inputstring"].isEmpty ? query : bits[string: "inputstring"], query: query, variables: variables, rootURL: rootURL)
            let pattern = WorkflowTemplate.expand(bits[string: "matchstring"], query: query, variables: variables, rootURL: rootURL)
            let mode = bits[integer: "matchmode"]
            let caseSensitive = bits["matchcasesensitive"]?.boolValue ?? false
            if WorkflowTemplate.conditionalMatches(input, pattern: pattern, mode: mode, caseSensitive: caseSensitive) {
                return bits[string: "uid"]
            }
        }
        return nil
    }

    private func readTextFile(_ path: String) -> String? {
        guard !path.isEmpty else { return nil }
        return try? String(contentsOf: URL(fileURLWithPath: path), encoding: .utf8)
    }

    private func resolveWorkflowPath(_ raw: String, query: String, variables: [String: String]) -> String {
        let expanded = WorkflowTemplate.expand(raw, query: query, variables: variables, rootURL: rootURL)
        let trimmed = expanded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let tilde = (trimmed as NSString).expandingTildeInPath
        if tilde.hasPrefix("/") || tilde.hasPrefix("http://") || tilde.hasPrefix("https://") { return tilde }
        return rootURL.appendingPathComponent(tilde).path
    }

    private func firstConfig(_ object: WorkflowObject, _ keys: String...) -> String {
        for key in keys where object.config[key] != nil {
            return object.config[string: key]
        }
        return ""
    }

    private func configString(_ object: WorkflowObject, present key: String, fallback: String) -> String {
        if object.config[key] != nil { return object.config[string: key] }
        return object.config[string: fallback]
    }

    private enum DebugScope {
        case none
        case useful
        case all
    }

    private func debugVariables(_ variables: [String: String], object: WorkflowObject) -> [String: String] {
        switch debugScope(object) {
        case .none:
            return [:]
        case .all:
            return variables
        case .useful:
            return variables.filter { !$0.key.hasPrefix("alfred_") }
        }
    }

    private func debugScope(_ object: WorkflowObject) -> DebugScope {
        if object.config["allvariables"]?.boolValue == true { return .all }
        if let named = object.config["variables"]?.stringValue?.lowercased() {
            switch named {
            case "all", "allvariables": return .all
            case "none", "off": return .none
            case "useful", "usefulvariables": return .useful
            default: break
            }
        }
        if let mode = object.config["variablemode"]?.intValue {
            return debugScope(mode: mode)
        }
        if let raw = object.config["variables"], raw.stringValue?.allSatisfy(\.isNumber) == true, let mode = raw.intValue {
            return debugScope(mode: mode)
        }
        return .useful
    }

    private func debugScope(mode: Int) -> DebugScope {
        switch mode {
        case 0: return .none
        case 2: return .all
        default: return .useful
        }
    }

    private func textViewState(_ object: WorkflowObject, query: String, variables: [String: String]) -> WorkflowTextViewState {
        let inputFile = resolveWorkflowPath(object.config[string: "inputfile"], query: query, variables: variables)
        let json = jsonObject(query)
        let text: String
        if json?["response"] != nil {
            text = stringValue(json?["response"])
        } else if let fileText = readTextFile(inputFile) {
            text = fileText
        } else {
            let configured = WorkflowTemplate.expand(object.config[string: "text"], query: query, variables: variables, rootURL: rootURL)
            text = configured.isEmpty ? query : configured
        }
        let footer: String
        if let json, json["footer"] != nil {
            footer = stringValue(json["footer"])
        } else {
            footer = WorkflowTemplate.expand(object.config[string: "footer"], query: query, variables: variables, rootURL: rootURL)
        }
        let behaviour: Int
        if let json, json["behaviour"] != nil {
            behaviour = intValue(json["behaviour"]) ?? object.config[integer: "behaviour"]
        } else {
            behaviour = object.config[integer: "behaviour"]
        }
        let rerun: Double
        if let json, json["rerun"] != nil {
            rerun = doubleValue(json["rerun"]) ?? 0
        } else {
            rerun = max(0, object.config["rerun"]?.doubleValue ?? 0)
        }
        let markdown: Bool
        if let json, let flag = boolValue(json["markdown"]) {
            markdown = flag
        } else if object.config["markdown"] != nil {
            markdown = object.config["markdown"]?.boolValue ?? true
        } else if let format = object.config["format"]?.stringValue?.lowercased(), format == "plain" || format == "text" {
            markdown = false
        } else {
            markdown = true
        }
        var merged = variables
        if let json {
            merged.merge(stringMap(json["variables"])) { _, new in new }
        }
        return WorkflowTextViewState(
            text: text,
            isMarkdown: markdown,
            footer: footer,
            inputFile: inputFile,
            rerun: rerun,
            behaviour: behaviour,
            query: query,
            variables: merged,
            objectID: object.id,
            workflowID: workflow.id
        )
    }

    private func gridViewState(_ object: WorkflowObject, query: String, variables: [String: String]) -> WorkflowGridViewState {
        let json = jsonObject(query)
        let items: [WorkflowGridViewItem]
        if let rows = json?["items"] as? [Any] {
            items = gridItems(fromJSON: rows, query: query, variables: variables)
        } else if let configured = configuredGridItems(object, query: query, variables: variables), !configured.isEmpty {
            items = configured
        } else {
            let source = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? firstConfig(object, "path", "directory", "folder")
                : query
            items = gridItems(fromPaths: source, query: query, variables: variables)
        }
        var columns = object.config["columns"]?.intValue ?? 0
        if columns <= 0 { columns = 6 }
        var aspect = aspectRatio(from: object.config["aspectratio"] ?? object.config["aspect"]) ?? 1
        var footer = WorkflowTemplate.expand(object.config[string: "footer"], query: query, variables: variables, rootURL: rootURL)
        if let json {
            if let value = intValue(json["columns"]), value > 0 { columns = value }
            if json["aspectratio"] != nil || json["aspect"] != nil {
                aspect = aspectRatio(fromAny: json["aspectratio"] ?? json["aspect"]) ?? aspect
            }
            if json["footer"] != nil { footer = stringValue(json["footer"]) }
        }
        return WorkflowGridViewState(
            items: items,
            columns: columns,
            aspectRatio: aspect,
            footer: footer,
            query: query,
            objectID: object.id,
            workflowID: workflow.id
        )
    }

    private func configuredGridItems(_ object: WorkflowObject, query: String, variables: [String: String]) -> [WorkflowGridViewItem]? {
        guard let value = object.config["items"] else { return nil }
        if let text = value.stringValue {
            let trimmed = WorkflowTemplate.expand(text, query: query, variables: variables, rootURL: rootURL)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let object = jsonObject(trimmed), let rows = object["items"] as? [Any] {
                return gridItems(fromJSON: rows, query: query, variables: variables)
            }
            if let data = trimmed.data(using: .utf8), let rows = try? JSONSerialization.jsonObject(with: data) as? [Any] {
                return gridItems(fromJSON: rows, query: query, variables: variables)
            }
            return nil
        }
        if let rows = value.arrayValue {
            return gridItems(fromJSON: rows.map(\.anyValue), query: query, variables: variables)
        }
        return nil
    }

    private func gridItems(fromJSON rows: [Any], query: String, variables: [String: String]) -> [WorkflowGridViewItem] {
        var items: [WorkflowGridViewItem] = []
        for (index, row) in rows.enumerated() {
            guard let object = row as? [String: Any] else { continue }
            let uid = stringValue(object["uid"])
            items.append(WorkflowGridViewItem(
                id: uid.isEmpty ? "\(index)" : uid,
                title: stringValue(object["title"]),
                subtitle: stringValue(object["subtitle"]),
                arg: argumentString(object["arg"]),
                iconPath: iconPath(object["icon"], query: query, variables: variables),
                variables: stringMap(object["variables"])
            ))
        }
        return items
    }

    private func gridItems(fromPaths text: String, query: String, variables: [String: String]) -> [WorkflowGridViewItem] {
        let maxItems = 2_000
        let lines = text.split(whereSeparator: \.isNewline).map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        var items: [WorkflowGridViewItem] = []
        for line in lines {
            if items.count >= maxItems { break }
            let path = resolveWorkflowPath(line, query: query, variables: variables)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue {
                let folder = URL(fileURLWithPath: path, isDirectory: true)
                let children = (try? FileManager.default.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                let files = children.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                for file in files {
                    if items.count >= maxItems { break }
                    let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                    guard values?.isDirectory != true else { continue }
                    items.append(gridFileItem(file.path))
                }
            } else {
                items.append(gridFileItem(path))
            }
        }
        return items
    }

    private func gridFileItem(_ path: String) -> WorkflowGridViewItem {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return WorkflowGridViewItem(id: path, title: name, subtitle: path, arg: path, iconPath: path)
    }

    private func imageViewState(_ object: WorkflowObject, query: String, variables: [String: String]) -> WorkflowImageViewState {
        let json = jsonObject(query)
        let dynamic = json != nil && (json?["path"] != nil || json?["image"] != nil || json?["file"] != nil)
        let rawPath = dynamic ? firstJSONString(json, "path", "image", "file") : {
            let configured = firstConfig(object, "image", "path", "file")
            return configured.isEmpty ? query : configured
        }()
        let title = dynamic && json?["title"] != nil
            ? stringValue(json?["title"])
            : WorkflowTemplate.expand(object.config[string: "title"], query: query, variables: variables, rootURL: rootURL)
        let subtitleSource = dynamic && (json?["subtitle"] != nil || json?["subtext"] != nil)
            ? firstJSONString(json, "subtitle", "subtext")
            : {
                let subtitle = object.config[string: "subtitle"]
                return subtitle.isEmpty ? object.config[string: "subtext"] : subtitle
            }()
        let subtitle = dynamic && (json?["subtitle"] != nil || json?["subtext"] != nil)
            ? subtitleSource
            : WorkflowTemplate.expand(subtitleSource, query: query, variables: variables, rootURL: rootURL)
        let footer = dynamic && json?["footer"] != nil
            ? stringValue(json?["footer"])
            : WorkflowTemplate.expand(object.config[string: "footer"], query: query, variables: variables, rootURL: rootURL)
        return WorkflowImageViewState(
            path: resolveWorkflowPath(rawPath, query: query, variables: variables),
            title: title,
            subtitle: subtitle,
            footer: footer,
            objectID: object.id,
            workflowID: workflow.id
        )
    }

    private func pdfViewState(_ object: WorkflowObject, query: String, variables: [String: String]) -> WorkflowPDFViewState {
        let json = jsonObject(query)
        let dynamic = json != nil && (json?["path"] != nil || json?["pdf"] != nil || json?["file"] != nil)
        let rawPath = dynamic ? firstJSONString(json, "path", "pdf", "file") : {
            let configured = firstConfig(object, "path", "pdf", "file")
            return configured.isEmpty ? query : configured
        }()
        let title = dynamic && json?["title"] != nil
            ? stringValue(json?["title"])
            : WorkflowTemplate.expand(object.config[string: "title"], query: query, variables: variables, rootURL: rootURL)
        let footer = dynamic && json?["footer"] != nil
            ? stringValue(json?["footer"])
            : WorkflowTemplate.expand(object.config[string: "footer"], query: query, variables: variables, rootURL: rootURL)
        let page: Int
        if let json, json["page"] != nil || json["initialpage"] != nil || json["initialPage"] != nil {
            page = intValue(json["page"] ?? json["initialpage"] ?? json["initialPage"]) ?? 1
        } else if object.config["page"] != nil || object.config["initialpage"] != nil {
            page = object.config["page"]?.intValue ?? object.config["initialpage"]?.intValue ?? 1
        } else {
            page = 1
        }
        return WorkflowPDFViewState(
            path: resolveWorkflowPath(rawPath, query: query, variables: variables),
            title: title,
            initialPage: page,
            footer: footer,
            objectID: object.id,
            workflowID: workflow.id
        )
    }

    private func replaceCaseSensitive(_ object: WorkflowObject) -> Bool {
        if object.config["casesensitive"] != nil {
            return object.config["casesensitive"]?.boolValue ?? true
        }
        if object.config["regexcaseinsensitive"] != nil {
            return object.config["regexcaseinsensitive"]?.boolValue != true
        }
        return true
    }

    private func transformMode(_ object: WorkflowObject) -> Int {
        for key in ["transform", "mode"] {
            guard let value = object.config[key] else { continue }
            if let name = value.stringValue?.lowercased(), let mapped = Self.transformMode(named: name) {
                return mapped
            }
            if value.stringValue?.allSatisfy(\.isNumber) == true, let number = value.intValue {
                return number
            }
        }
        return object.config[integer: "type"]
    }

    private func splitParts(_ query: String, object: WorkflowObject) -> [String] {
        var delimiter = firstConfig(object, "delimiter", "splitter", "separator")
        if delimiter.isEmpty { delimiter = "," }
        delimiter = unescapeDelimiter(delimiter)
        let trim = object.config["trim"]?.boolValue ?? true
        let discardEmpty = object.config["discardempty"]?.boolValue
            ?? object.config["removeempty"]?.boolValue
            ?? object.config["skipempty"]?.boolValue
            ?? true
        var parts = query.components(separatedBy: delimiter)
        if trim {
            parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        if discardEmpty {
            parts = parts.filter { !$0.isEmpty }
        }
        return parts
    }

    private func splitWritesVariables(_ object: WorkflowObject) -> Bool {
        if let text = object.config["output"]?.stringValue?.lowercased(), text.hasPrefix("var") { return true }
        if let text = object.config["outputas"]?.stringValue?.lowercased(), text.hasPrefix("var") { return true }
        if object.config["output"]?.intValue == 1 { return true }
        if object.config["outputmode"]?.intValue == 1 { return true }
        if object.config["outputas"]?.intValue == 1 { return true }
        return false
    }

    private func unescapeDelimiter(_ raw: String) -> String {
        switch raw {
        case "\\n": return "\n"
        case "\\t": return "\t"
        case "\\r": return "\r"
        default: return raw
        }
    }

    private static func replace(
        _ input: String,
        what: String,
        with replacement: String,
        regex: Bool,
        caseSensitive: Bool,
        multiline: Bool
    ) -> String {
        guard !what.isEmpty else { return input }
        if !regex {
            var options: String.CompareOptions = []
            if !caseSensitive { options.insert(.caseInsensitive) }
            return input.replacingOccurrences(of: what, with: replacement, options: options)
        }
        var options: NSRegularExpression.Options = []
        if !caseSensitive { options.insert(.caseInsensitive) }
        if multiline { options.insert(.anchorsMatchLines) }
        guard let expression = try? NSRegularExpression(pattern: what, options: options) else { return input }
        let range = NSRange(input.startIndex..., in: input)
        return expression.stringByReplacingMatches(in: input, range: range, withTemplate: replacement)
    }

    private static func transform(_ input: String, mode: Int) -> String {
        switch mode {
        case 0:
            return input.trimmingCharacters(in: .whitespacesAndNewlines)
        case 1:
            return input.uppercased()
        case 2:
            return input.lowercased()
        case 3:
            return input.capitalized
        case 4:
            return input.applyingTransform(.stripDiacritics, reverse: false) ?? input
        case 5:
            return String(input.filter { $0.isLetter || $0.isNumber })
        case 6:
            return String(input.reversed())
        case 7:
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-_.~")
            return input.addingPercentEncoding(withAllowedCharacters: allowed) ?? input
        case 8:
            return input.removingPercentEncoding ?? input
        case 9:
            return input
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "'", with: "&apos;")
        default:
            return input
        }
    }

    private static func transformMode(named: String) -> Int? {
        switch named.replacingOccurrences(of: " ", with: "") {
        case "trim", "trimwhitespace": return 0
        case "uppercase", "upper": return 1
        case "lowercase", "lower": return 2
        case "capitalize", "capitalise", "capitalized": return 3
        case "stripdiacritics", "diacritics": return 4
        case "stripnonalphanumeric", "nonalphanumeric": return 5
        case "reverse": return 6
        case "urlencode", "encodeurl": return 7
        case "urldecode", "decodeurl": return 8
        case "htmlescape", "xmlescape", "html", "xml", "html/xmlescape": return 9
        default: return nil
        }
    }

    private func jsonObject(_ text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.first == "{", let data = trimmed.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func firstJSONString(_ object: [String: Any]?, _ keys: String...) -> String {
        guard let object else { return "" }
        for key in keys where object[key] != nil {
            return stringValue(object[key])
        }
        return ""
    }

    private func stringValue(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            if number.doubleValue.rounded() == number.doubleValue, abs(number.doubleValue) < Double(Int.max) {
                return String(number.intValue)
            }
            return number.stringValue
        }
        return ""
    }

    private func boolValue(_ value: Any?) -> Bool? {
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
            return number.boolValue
        }
        if let text = value as? String {
            switch text.lowercased() {
            case "true", "yes", "1": return true
            case "false", "no", "0": return false
            default: return nil
            }
        }
        return nil
    }

    private func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.intValue
        }
        if let text = value as? String { return Int(text) }
        return nil
    }

    private func doubleValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            return number.doubleValue
        }
        if let text = value as? String { return Double(text) }
        return nil
    }

    private func argumentString(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let rows = value as? [Any] {
            return rows.map { stringValue($0) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return stringValue(value)
    }

    private func stringMap(_ value: Any?) -> [String: String] {
        guard let object = value as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        for (key, raw) in object {
            if let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                result[key] = number.boolValue ? "1" : "0"
            } else {
                result[key] = argumentString(raw)
            }
        }
        return result
    }

    private func iconPath(_ value: Any?, query: String, variables: [String: String]) -> String {
        let raw: String
        if let object = value as? [String: Any] {
            raw = stringValue(object["path"])
        } else {
            raw = stringValue(value)
        }
        guard !raw.isEmpty else { return "" }
        return resolveWorkflowPath(raw, query: query, variables: variables)
    }

    private func aspectRatio(from value: WorkflowValue?) -> Double? {
        guard let value else { return nil }
        if let text = value.stringValue, text.contains(":") { return ratio(text) }
        if let number = value.doubleValue, number > 0 { return number }
        return nil
    }

    private func aspectRatio(fromAny value: Any?) -> Double? {
        if let text = value as? String {
            if text.contains(":") { return ratio(text) }
            guard let number = Double(text), number > 0 else { return nil }
            return number
        }
        if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue > 0 {
            return number.doubleValue
        }
        return nil
    }

    private func ratio(_ text: String) -> Double? {
        let parts = text.split(separator: ":")
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]), height != 0 else { return nil }
        let value = width / height
        return value > 0 ? value : nil
    }
}

public enum WorkflowTemplate {
    public static func expand(_ text: String, query: String, variables: [String: String], escaping: Int = 0, rootURL: URL? = nil) -> String {
        guard !text.isEmpty else { return text }
        var result = text
        for _ in 0..<3 {
            let before = result
            result = replaceQuery(in: result, query: query, escaping: escaping)
            for (key, value) in variables {
                result = result.replacingOccurrences(of: "{var:\(key)}", with: value)
            }
            if before == result { break }
        }
        result = result.replacingOccurrences(of: "{date}", with: dateString("yyyy-MM-dd"))
        result = result.replacingOccurrences(of: "{time}", with: dateString("HH:mm:ss"))
        result = result.replacingOccurrences(of: "{datetime}", with: dateString("yyyy-MM-dd HH:mm:ss"))
        if result.contains("{uuid}") { result = result.replacingOccurrences(of: "{uuid}", with: UUID().uuidString) }
        if let rootURL {
            result = result.replacingOccurrences(of: "{workflow_dir}", with: rootURL.path)
            result = result.replacingOccurrences(of: "{workflow}", with: rootURL.path)
        }
        return result
    }

    /// Alfred's Conditional utility exposes five comparisons: equal, not
    /// equal, greater than, less than and regex.
    public static func conditionalMatches(_ input: String, pattern: String, mode: Int, caseSensitive: Bool) -> Bool {
        let lhs = caseSensitive ? input : input.lowercased()
        let rhs = caseSensitive ? pattern : pattern.lowercased()
        switch mode {
        case 0: return lhs == rhs
        case 1: return lhs != rhs
        case 2:
            guard let a = Double(input), let b = Double(pattern) else { return false }
            return a > b
        case 3:
            guard let a = Double(input), let b = Double(pattern) else { return false }
            return a < b
        case 4:
            guard let regex = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]) else { return false }
            let range = NSRange(input.startIndex..., in: input)
            return regex.firstMatch(in: input, range: range) != nil
        default: return lhs == rhs
        }
    }

    /// The legacy Filter utility exposes equal, not equal and regex.
    public static func filterMatches(_ input: String, pattern: String, mode: Int, caseSensitive: Bool) -> Bool {
        switch mode {
        case 1: return caseSensitive ? input != pattern : input.lowercased() != pattern.lowercased()
        case 2:
            guard let regex = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive]) else { return false }
            let range = NSRange(input.startIndex..., in: input)
            return regex.firstMatch(in: input, range: range) != nil
        default: return caseSensitive ? input == pattern : input.lowercased() == pattern.lowercased()
        }
    }

    private static func replaceQuery(in text: String, query: String, escaping: Int) -> String {
        guard text.contains("{query}") else { return text }
        var result = ""
        var index = text.startIndex
        while let range = text.range(of: "{query}", range: index..<text.endIndex) {
            result += text[index..<range.lowerBound]
            let quoted = quoteContext(text, at: range.lowerBound)
            result += escapeQuery(query, mask: escaping, quote: quoted)
            index = range.upperBound
        }
        result += text[index...]
        return result
    }

    private enum QuoteContext {
        case none
        case single
        case double
    }

    private static func quoteContext(_ text: String, at index: String.Index) -> QuoteContext {
        var single = false
        var double = false
        var escaped = false
        var cursor = text.startIndex
        while cursor < index {
            let character = text[cursor]
            if escaped { escaped = false }
            else if character == "\\" { escaped = true }
            else if character == "'" && !double { single.toggle() }
            else if character == "\"" && !single { double.toggle() }
            cursor = text.index(after: cursor)
        }
        if single { return .single }
        if double { return .double }
        return .none
    }

    private static func escapeQuery(_ query: String, mask: Int, quote: QuoteContext) -> String {
        guard mask != 0 else { return query }
        var result = ""
        for character in query {
            switch quote {
            case .single:
                if character == "'" { result += "'\\''" } else { result.append(character) }
            case .double:
                if character == "\\" || character == "\"" || character == "$" || character == "`" {
                    result += "\\\(character)"
                } else {
                    result.append(character)
                }
            case .none:
                if character == "\\" || character == "\"" || character == "$" || character == "`" {
                    result += "\\\(character)"
                } else if mask & 1 != 0, character == " " {
                    result += "\\ "
                } else if mask & 64 != 0, "&;|<>(){}[]*?!#~".contains(character) {
                    result += "\\\(character)"
                } else {
                    result.append(character)
                }
            }
        }
        return result
    }

    private static func dateString(_ format: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = format
        return formatter.string(from: Date())
    }
}

public enum WorkflowScriptFilterParser {
    public static func parse(_ text: String) -> WorkflowScriptFilterResult {
        for object in jsonObjects(in: text) {
            if let result = parseJSONObject(object) { return result }
        }
        if let result = parseXML(text) { return result }
        return WorkflowScriptFilterResult(items: [])
    }

    public static func parseListItems(_ text: String) -> [WorkflowItem] {
        guard let data = text.data(using: .utf8),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        return rows.map { item(from: $0, basePath: nil) }
    }

    public static func filter(_ items: [WorkflowItem], query: String, mode: Int) -> [WorkflowItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return items }
        return items.filter { item in
            let haystack = item.match.isEmpty ? item.title : item.match
            return matches(haystack, query: needle, mode: mode)
        }
    }

    private static func matches(_ text: String, query: String, mode: Int) -> Bool {
        let haystack = fold(text)
        let needle = fold(query)
        guard !needle.isEmpty else { return true }
        switch mode {
        case 1:
            return haystack.hasPrefix(needle)
        case 2:
            let words = Set(needle.split(separator: " ").map(String.init))
            let hay = Set(haystack.split { !$0.isLetter && !$0.isNumber }.map(String.init))
            return words.isSubset(of: hay)
        case 3:
            var cursor = haystack.startIndex
            for word in needle.split(separator: " ") {
                guard let range = haystack[cursor...].range(of: word) else { return false }
                cursor = range.upperBound
            }
            return true
        default:
            return wordStartPrefix(haystack, needle)
        }
    }

    private static func wordStartPrefix(_ haystack: String, _ needle: String) -> Bool {
        var cursor = haystack.startIndex
        while let range = haystack[cursor...].range(of: needle) {
            if range.lowerBound == haystack.startIndex {
                return true
            }
            let previous = haystack[haystack.index(before: range.lowerBound)]
            if !previous.isLetter && !previous.isNumber {
                return true
            }
            cursor = range.upperBound
        }
        return false
    }

    private static func jsonObjects(in text: String) -> [[String: Any]] {
        let chars = Array(text)
        var results: [[String: Any]] = []
        var index = 0
        while index < chars.count {
            if chars[index] == "{", let end = balancedEnd(chars, from: index) {
                let slice = String(chars[index...end])
                if let data = slice.data(using: .utf8),
                   let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                    results.append(object)
                }
                index = end + 1
                continue
            }
            index += 1
        }
        return results
    }

    private static func balancedEnd(_ chars: [Character], from start: Int) -> Int? {
        var depth = 0
        var inString = false
        var escape = false
        for index in start..<chars.count {
            let character = chars[index]
            if inString {
                if escape { escape = false; continue }
                if character == "\\" { escape = true; continue }
                if character == "\"" { inString = false }
                continue
            }
            if character == "\"" { inString = true; continue }
            if character == "{" { depth += 1 }
            if character == "}" {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    private static func parseJSONObject(_ object: [String: Any]) -> WorkflowScriptFilterResult? {
        if let rows = object["items"] as? [[String: Any]] {
            let variables = (object["variables"] as? [String: Any] ?? [:]).compactMapValues { value in
                if let text = value as? String { return text }
                if let number = value as? NSNumber { return number.stringValue }
                return nil
            }
            return WorkflowScriptFilterResult(
                items: rows.map { item(from: $0, basePath: nil) },
                variables: variables,
                rerun: (object["rerun"] as? NSNumber)?.doubleValue ?? Double(object["rerun"] as? String ?? ""),
                cache: cache(from: object["cache"]),
                skipKnowledge: object["skipknowledge"] as? Bool ?? false,
                keepLauncherOpen: object["vitoclose"] as? Bool ?? object["closevitor"] as? Bool ?? false
            )
        }
        if object["items"] is [Any] {
            return WorkflowScriptFilterResult(items: [])
        }
        return nil
    }

    private static func item(from row: [String: Any], basePath: String?) -> WorkflowItem {
        let arguments: [String]
        if let array = row["arg"] as? [Any] {
            arguments = array.compactMap { value in
                if let text = value as? String { return text }
                if let number = value as? NSNumber { return number.stringValue }
                return nil
            }
        } else if let text = row["arg"] as? String {
            arguments = [text]
        } else if let number = row["arg"] as? NSNumber {
            arguments = [number.stringValue]
        } else {
            arguments = []
        }
        let icon = row["icon"] as? [String: Any] ?? [:]
        let iconPath = icon["path"] as? String ?? (row["icon"] as? String) ?? ""
        var mods: [String: WorkflowItemMod] = [:]
        for (key, value) in row["mods"] as? [String: Any] ?? [:] {
            guard let value = value as? [String: Any] else { continue }
            let modArgs: [String]?
            if let array = value["arg"] as? [Any] {
                modArgs = array.compactMap { $0 as? String }
            } else if let text = value["arg"] as? String {
                modArgs = [text]
            } else {
                modArgs = nil
            }
            let text = value["text"] as? [String: Any] ?? [:]
            let canonical = WorkflowModifier.canonicalKey(key)
            mods[canonical] = WorkflowItemMod(
                valid: value["valid"] as? Bool,
                arguments: modArgs,
                subtitle: value["subtitle"] as? String,
                variables: (value["variables"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String },
                iconPath: (value["icon"] as? [String: Any])?["path"] as? String,
                copyText: text["copy"] as? String,
                largeTypeText: text["largetype"] as? String
            )
        }
        let text = row["text"] as? [String: Any] ?? [:]
        return WorkflowItem(
            uid: row["uid"] as? String ?? "",
            title: row["title"] as? String ?? "",
            subtitle: row["subtitle"] as? String ?? "",
            arguments: arguments,
            valid: (row["valid"] as? Bool) ?? true,
            autocomplete: row["autocomplete"] as? String ?? "",
            match: row["match"] as? String ?? "",
            iconPath: iconPath,
            iconType: icon["type"] as? String ?? "",
            type: row["type"] as? String ?? "default",
            quickLookURL: row["quicklookurl"] as? String ?? "",
            variables: (row["variables"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String },
            mods: mods,
            copyText: text["copy"] as? String,
            largeTypeText: text["largetype"] as? String,
            closeVitor: row["vitoclose"] as? Bool ?? row["closevitor"] as? Bool,
            skipKnowledge: row["skipknowledge"] as? Bool
        )
    }

    private static func cache(from value: Any?) -> WorkflowScriptFilterCache? {
        guard let object = value as? [String: Any] else { return nil }
        let seconds = (object["seconds"] as? NSNumber)?.doubleValue ?? Double(object["seconds"] as? String ?? "") ?? 0
        let loose = object["loosereload"] as? Bool ?? (object["loosereload"] as? NSNumber)?.boolValue ?? false
        return WorkflowScriptFilterCache(seconds: seconds, looseReload: loose)
    }

    private static func parseXML(_ text: String) -> WorkflowScriptFilterResult? {
        // Legacy workflows sometimes print a second XML document after the
        // first (for example Alfred-Workflow's error item). Parse the first
        // complete <items> document, matching Alfred's behaviour.
        guard let start = text.range(of: "<items"),
              let end = text.range(of: "</items>", range: start.upperBound..<text.endIndex) else { return nil }
        let document = String(text[start.lowerBound..<end.upperBound])
        let delegate = XMLItemDelegate()
        let parser = XMLParser(data: Data(document.utf8))
        parser.delegate = delegate
        guard parser.parse() else { return nil }
        return WorkflowScriptFilterResult(items: delegate.items)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: .current)
    }
}

private final class XMLItemDelegate: NSObject, XMLParserDelegate {
    var items: [WorkflowItem] = []
    private var current: WorkflowItem?
    private var text = ""
    private var element = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        element = elementName
        text = ""
        if elementName == "item" {
            let arg = attributeDict["arg"].map { [$0] } ?? []
            current = WorkflowItem(
                uid: attributeDict["uid"] ?? "",
                arguments: arg,
                valid: (attributeDict["valid"]?.lowercased() != "no"),
                autocomplete: attributeDict["autocomplete"] ?? "",
                type: attributeDict["type"] ?? "default"
            )
        } else if elementName == "icon" {
            current?.iconType = attributeDict["type"] ?? ""
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "title": current?.title = value
        case "subtitle": current?.subtitle = value
        case "arg": current?.arguments = [value]
        case "icon": current?.iconPath = value
        case "item":
            if let current { items.append(current) }
            current = nil
        default: break
        }
        text = ""
        element = ""
    }
}
