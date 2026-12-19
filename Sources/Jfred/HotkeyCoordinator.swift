import AppKit
import Foundation
import JfredCore

/// Registration surface used by `HotkeyCoordinator`. Production uses
/// `HotkeyCenter.shared`; tests supply a fake that never touches Carbon.
protocol HotkeyRegistering: AnyObject {
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String, handler: @escaping () -> Void) -> HotkeyRegistration
    func unregister(id: UInt32)
}

protocol DoubleTapConfiguring: AnyObject {
    func configureDoubleTap(modifier: DoubleTapModifier, threshold: TimeInterval, handler: (() -> Void)?)
    var doubleTapWarning: String { get }
}

extension HotkeyCenter: HotkeyRegistering {}
extension HotkeyCenter: DoubleTapConfiguring {}

/// Launcher, clipboard, selection and workflow hotkeys, plus the conflict
/// strings Preferences and the Workflows pane display.
@MainActor
@Observable
final class HotkeyCoordinator {
    var hotkeyWarning = ""
    var clipboardHotkeyWarning = ""
    var selectionHotkeyWarning = ""
    var hotkeyFieldFocused = false
    var workflowHotkeyWarnings: [String] = []
    var doubleTapWarning = ""

    private struct AppliedConfiguration: Equatable {
        struct ObjectEntry: Equatable {
            var id: UUID
            var title: String
            var keyCode: Int
            var carbonModifiers: Int
        }

        struct WorkflowEntry: Equatable {
            var id: UUID
            var name: String
            var keyword: String
            var hotkey: Hotkey?
            var objects: [ObjectEntry]
        }

        var launcherHotkey: Hotkey
        var selectionHotkey: Hotkey
        var clipboardEnabled: Bool
        var clipboardHotkey: Hotkey
        var doubleTapModifier: DoubleTapModifier
        var doubleTapAction: DoubleTapAction
        var doubleTapThreshold: Double
        var statusItemHidden: Bool
        var workflows: [WorkflowEntry]

        init(preferences: Preferences, workflows: [Workflow], statusItemHidden: Bool) {
            launcherHotkey = preferences.hotkey
            selectionHotkey = preferences.selectionHotkey
            clipboardEnabled = preferences.clipboardEnabled
            clipboardHotkey = preferences.clipboardHotkey
            doubleTapModifier = preferences.doubleTapModifier
            doubleTapAction = preferences.doubleTapAction
            doubleTapThreshold = preferences.doubleTapThreshold
            self.statusItemHidden = statusItemHidden
            self.workflows = workflows.filter(\.enabled).map { workflow in
                let objects = workflow.objects.filter { $0.kind == .hotkey }.compactMap { object -> ObjectEntry? in
                    guard let config = object.hotkeyConfig, config.carbonModifiers != 0 else { return nil }
                    return ObjectEntry(
                        id: object.id,
                        title: object.title,
                        keyCode: config.keyCode,
                        carbonModifiers: config.carbonModifiers
                    )
                }
                return WorkflowEntry(
                    id: workflow.id,
                    name: workflow.name,
                    keyword: objects.isEmpty ? workflow.keyword : "",
                    hotkey: objects.isEmpty ? workflow.hotkey : nil,
                    objects: objects
                )
            }
        }
    }

    @ObservationIgnored private var workflowHotkeyIDs: [UInt32] = []
    @ObservationIgnored private var lastApplied: AppliedConfiguration?
    @ObservationIgnored var registrar: any HotkeyRegistering
    @ObservationIgnored var doubleTapCenter: any DoubleTapConfiguring
    @ObservationIgnored weak var host: HotkeyCoordinatorHost?

    init(registrar: any HotkeyRegistering = HotkeyCenter.shared, doubleTapCenter: any DoubleTapConfiguring = HotkeyCenter.shared) {
        self.registrar = registrar
        self.doubleTapCenter = doubleTapCenter
    }

    func apply(preferences: Preferences, workflows: [Workflow], statusItemHidden: Bool, force: Bool = false) {
        let configuration = AppliedConfiguration(preferences: preferences, workflows: workflows, statusItemHidden: statusItemHidden)
        if !force, lastApplied == configuration { return }
        lastApplied = configuration
        let launcherHotkey = registrar.register(
            id: 1,
            keyCode: UInt32(preferences.hotkey.keyCode),
            modifiers: preferences.hotkey.carbonModifiers,
            label: "Launcher"
        ) { [weak self] in
            Self.runOnMain { self?.host?.hotkeyToggleLauncher() }
        }
        let selection = preferences.selectionHotkey
        let selectionHotkey = registrar.register(
            id: 2,
            keyCode: UInt32(selection.keyCode),
            modifiers: selection.carbonModifiers,
            label: "Universal Actions"
        ) { [weak self] in
            Self.runOnMain { self?.host?.hotkeyShowSelectionActions() }
        }
        selectionHotkeyWarning = Self.featureHotkeyWarning(selectionHotkey, name: "Selection hotkey")
        if preferences.clipboardEnabled {
            let clipboardHotkey = preferences.clipboardHotkey
            let registered = registrar.register(
                id: 3,
                keyCode: UInt32(clipboardHotkey.keyCode),
                modifiers: clipboardHotkey.carbonModifiers,
                label: "Clipboard"
            ) { [weak self] in
                Self.runOnMain { self?.host?.hotkeyShowClipboardViewer() }
            }
            clipboardHotkeyWarning = Self.featureHotkeyWarning(registered, name: "Clipboard hotkey")
        } else {
            registrar.unregister(id: 3)
            clipboardHotkeyWarning = ""
        }
        for id in workflowHotkeyIDs { registrar.unregister(id: id) }
        workflowHotkeyIDs.removeAll()
        switch launcherHotkey {
        case .registered:
            hotkeyWarning = ""
        case .conflictWithApp, .systemFailure:
            hotkeyWarning = Self.hotkeyWarning(launcherHotkey, fallback: "That hotkey is already in use. Pick another.")
            if statusItemHidden {
                host?.hotkeyRevealStatusItem()
            }
        }
        var warnings: [String] = []
        var nextID: UInt32 = 100
        for workflow in workflows where workflow.enabled {
            let objects = workflow.objects.filter { $0.kind == .hotkey }
            if objects.isEmpty {
                guard let hotkey = workflow.hotkey else { continue }
                let id = nextID
                nextID += 1
                let keyword = workflow.keyword
                let outcome = registrar.register(
                    id: id,
                    keyCode: UInt32(hotkey.keyCode),
                    modifiers: hotkey.carbonModifiers,
                    label: workflow.name
                ) { [weak self] in
                    Self.runOnMain {
                        let text = keyword.isEmpty ? "" : keyword + " "
                        self?.host?.hotkeyShowLauncher(query: text)
                    }
                }
                recordWorkflowHotkey(id, workflow: workflow.name, outcome: outcome, warnings: &warnings)
                continue
            }
            for object in objects {
                guard let config = object.hotkeyConfig, config.carbonModifiers != 0 else { continue }
                let id = nextID
                nextID += 1
                let workflowID = workflow.id
                let objectID = object.id
                let outcome = registrar.register(
                    id: id,
                    keyCode: UInt32(config.keyCode),
                    modifiers: UInt32(config.carbonModifiers),
                    label: "\(workflow.name) · \(object.title.isEmpty ? "Hotkey" : object.title)"
                ) { [weak self] in
                    Self.runOnMain { self?.fireWorkflowHotkey(workflowID: workflowID, objectID: objectID) }
                }
                recordWorkflowHotkey(id, workflow: workflow.name, outcome: outcome, warnings: &warnings)
            }
        }
        workflowHotkeyWarnings = warnings
        let action = preferences.doubleTapAction
        doubleTapCenter.configureDoubleTap(
            modifier: preferences.doubleTapModifier,
            threshold: preferences.doubleTapThreshold
        ) { [weak self] in
            Self.runOnMain { self?.performDoubleTap(action) }
        }
        doubleTapWarning = doubleTapCenter.doubleTapWarning
    }

    /// Double-tap of one modifier, with no other keys held.
    func performDoubleTap(_ action: DoubleTapAction) {
        switch action {
        case .launcher:
            host?.hotkeyToggleLauncher()
        case .clipboard:
            host?.hotkeyShowClipboardViewer()
        case .snippets:
            host?.hotkeyShowSnippets()
        }
    }

    /// Writes the workflow-level hotkey. Returns false when `id` is unknown.
    func setWorkflowHotkey(_ id: UUID, keyCode: UInt16, modifiers: UInt, workflows: inout [Workflow]) -> Bool {
        guard let index = workflows.firstIndex(where: { $0.id == id }) else { return false }
        workflows[index].hotkey = Hotkey(keyCode: keyCode, modifiers: modifiers)
        return true
    }

    /// Resolves a workflow hotkey object and runs it when the frontmost app matches.
    func fireWorkflowHotkey(workflowID: UUID, objectID: UUID) {
        guard let host,
              let found = Self.lookup(workflowID: workflowID, objectID: objectID, workflows: host.hotkeyWorkflows),
              WorkflowEngine.matches(
                frontmostBundleID: NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "",
                relatedApps: found.config.relatedApps,
                mode: found.config.relatedAppsMode
              ) else { return }
        let workflow = found.workflow
        let object = found.object
        let config = found.config
        switch config.argument {
        case .selection where Self.finderIsFrontmost():
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let paths = Accessibility.finderSelection()
                let fallback = paths.isEmpty ? (Accessibility.selectedText() ?? "") : paths.joined(separator: "\n")
                Task { @MainActor in
                    self?.dispatch(workflow: workflow, object: object, config: config, argument: fallback)
                }
            }
        case .finderSelection:
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let paths = Accessibility.finderSelection()
                Task { @MainActor in
                    self?.dispatch(workflow: workflow, object: object, config: config, argument: paths.joined(separator: "\n"))
                }
            }
        default:
            dispatch(workflow: workflow, object: object, config: config, argument: Self.argument(for: config))
        }
    }

    static func lookup(workflowID: UUID, objectID: UUID, workflows: [Workflow]) -> (workflow: Workflow, object: WorkflowObject, config: WorkflowHotkeyConfig)? {
        guard let workflow = workflows.first(where: { $0.id == workflowID && $0.enabled }),
              let object = workflow.object(id: objectID),
              let config = object.hotkeyConfig else { return nil }
        return (workflow, object, config)
    }

    static func argument(for config: WorkflowHotkeyConfig, selection: String? = nil, clipboard: String? = nil, findPasteboard: String? = nil) -> String {
        switch config.argument {
        case .none:
            return ""
        case .selection:
            return selection ?? Accessibility.selectedText() ?? ""
        case .finderSelection:
            return ""
        case .clipboard:
            return clipboard ?? NSPasteboard.general.string(forType: .string) ?? ""
        case .findPasteboard:
            return findPasteboard ?? NSPasteboard(name: .find).string(forType: .string) ?? ""
        case .fixedText:
            return config.fixedText
        }
    }

    static func featureHotkeyWarning(_ outcome: HotkeyRegistration, name: String) -> String {
        switch outcome {
        case .registered:
            return ""
        case .conflictWithApp(let existing):
            return "\(name) conflicts with \(existing)."
        case .systemFailure:
            return "\(name) could not be registered."
        }
    }

    static func hotkeyWarning(_ outcome: HotkeyRegistration, fallback: String) -> String {
        switch outcome {
        case .registered:
            return ""
        case .conflictWithApp(let existing):
            return "\(fallback) (\(existing))"
        case .systemFailure:
            return fallback
        }
    }

    private func dispatch(workflow: Workflow, object: WorkflowObject, config: WorkflowHotkeyConfig, argument: String) {
        switch config.action {
        case .showInLauncher:
            let keyword = workflow.keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            var text = keyword.isEmpty ? "" : keyword + " "
            if !argument.isEmpty { text += argument }
            host?.hotkeyShowLauncher(query: text)
        case .passThrough:
            let invocation = WorkflowInvocation(
                workflowID: workflow.id,
                inputID: object.id,
                keyword: workflow.keyword,
                argument: argument,
                variables: workflow.resolvedVariables
            )
            host?.hotkeyRunWorkflow(payload: WorkflowRunPayload(invocation: invocation))
        }
    }

    private func recordWorkflowHotkey(_ id: UInt32, workflow: String, outcome: HotkeyRegistration, warnings: inout [String]) {
        switch outcome {
        case .registered:
            workflowHotkeyIDs.append(id)
        case .conflictWithApp(let existing):
            warnings.append("\(workflow): hotkey conflicts with \(existing).")
        case .systemFailure:
            warnings.append("\(workflow): hotkey could not be registered.")
        }
    }

    static func finderIsFrontmost() -> Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
    }

    /// HotkeyCenter already hops to the main thread once. Call handlers directly
    /// when we are on main; otherwise one async hop is enough.
    private static func runOnMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated { body() }
        } else {
            DispatchQueue.main.async { body() }
        }
    }
}

@MainActor
protocol HotkeyCoordinatorHost: AnyObject {
    var hotkeyWorkflows: [Workflow] { get }
    func hotkeyToggleLauncher()
    func hotkeyShowSelectionActions()
    func hotkeyShowClipboardViewer()
    func hotkeyShowSnippets()
    func hotkeyShowLauncher(query: String)
    func hotkeyRunWorkflow(payload: WorkflowRunPayload)
    func hotkeyRevealStatusItem()
}
