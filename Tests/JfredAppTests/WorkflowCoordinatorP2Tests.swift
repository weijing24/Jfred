import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct WorkflowCoordinatorP2Tests {
    @Test func graphUndoAndRedoRestoreObjects() {
        let host = EditorDouble()
        let coordinator = WorkflowCoordinator()
        coordinator.editor = host
        let keyword = WorkflowObject(kind: .keyword, config: ["keyword": .string("go")])
        let workflow = Workflow(name: "Graph", author: "Tester", symbol: "bolt.fill", tint: "561D7E", enabled: true, builtin: nil, objects: [keyword], connections: [])
        host.workflows = [workflow]
        host.focusID = workflow.id
        host.selectedObject = keyword.id
        coordinator.selectedWorkflowObjectIDs = [keyword.id]
        coordinator.addWorkflowObject(.clipboard)
        #expect(host.workflows[0].objects.count == 2)
        #expect(host.workflows[0].connections.count == 1)
        #expect(coordinator.workflowUndoManager.canUndo)
        coordinator.undoWorkflowGraph()
        #expect(host.workflows[0].objects.map(\.kind) == [.keyword])
        #expect(host.workflows[0].connections.isEmpty)
        coordinator.redoWorkflowGraph()
        #expect(host.workflows[0].objects.count == 2)
        #expect(WorkflowCoordinator.defaultConfig(for: .fileFilter)["keyword"]?.stringValue == "files")
    }

    @Test func userConfigurationOverrideReplacesTheDefault() {
        let host = EditorDouble()
        let coordinator = WorkflowCoordinator()
        coordinator.editor = host
        let field = WorkflowValue.object([
            "type": .string("textfield"),
            "variable": .string("token"),
            "config": .object(["default": .string("old")]),
        ])
        var workflow = Workflow(name: "Config", author: "Tester", symbol: "bolt.fill", tint: "561D7E", enabled: true, builtin: nil, objects: [], connections: [])
        workflow.userConfiguration = [field]
        workflow.variables = ["token": "kept-until-save", "other": "stay"]
        host.workflows = [workflow]
        coordinator.setWorkflowUserConfigurationOverrides(workflow.id, values: ["token": "new"])
        #expect(host.workflows[0].variables["token"] == "new")
        #expect(host.workflows[0].variables["other"] == "stay")
        #expect(host.persisted == 1)
        coordinator.resetWorkflowUserConfiguration(workflow.id)
        #expect(host.workflows[0].variables["token"] == nil)
        #expect(host.workflows[0].variables["other"] == "stay")
    }

    @Test func viewPresentationDismissAndDebugEntries() {
        let host = EditorDouble()
        let coordinator = WorkflowCoordinator()
        coordinator.editor = host
        let workflowID = UUID()
        let objectID = UUID()
        let presentation = WorkflowViewPresentation.text(
            WorkflowTextViewState(text: "hello", objectID: objectID, workflowID: workflowID)
        )
        coordinator.presentWorkflowView(presentation)
        #expect(coordinator.activeWorkflowView == presentation)
        #expect(host.orderedLauncher == 1)
        coordinator.dismissWorkflowView()
        #expect(coordinator.activeWorkflowView == nil)
        #expect(host.layouts == 1)

        let entry = WorkflowDebugEntry(
            workflowID: workflowID,
            objectID: objectID,
            objectTitle: "Debug",
            message: "seen",
            query: "q",
            variables: [:]
        )
        coordinator.handleWorkflowEffect(.debugLog(entry))
        #expect(coordinator.workflowDebugEntries.map(\.message) == ["seen"])
        #expect(coordinator.workflowDebugLogs.count == 1)
        #expect(host.debugLines.count == 1)
        #expect(host.debuggerVisible)
        coordinator.clearWorkflowDebugger()
        #expect(coordinator.workflowDebugEntries.isEmpty)
        #expect(host.debugLine == "Debugger Stopped")
    }
}

@MainActor
struct HotkeyCoordinatorDoubleTapTests {
    @Test func doubleTapConfiguresTheModifierAndDispatchesTheAction() {
        let keys = TapRegistrar()
        let taps = TapDouble()
        taps.warning = "needs permission"
        let host = TapHost()
        let coordinator = HotkeyCoordinator(registrar: keys, doubleTapCenter: taps)
        coordinator.host = host
        var preferences = Preferences()
        preferences.doubleTapModifier = .option
        preferences.doubleTapAction = .snippets
        preferences.doubleTapThreshold = 0.2
        coordinator.apply(preferences: preferences, workflows: [], statusItemHidden: false)
        #expect(taps.modifier == .option)
        #expect(taps.threshold == 0.2)
        #expect(coordinator.doubleTapWarning == "needs permission")
        taps.handler?()
        #expect(host.snippets == 1)
        #expect(host.launchers == 0)

        preferences.doubleTapAction = .clipboard
        coordinator.apply(preferences: preferences, workflows: [], statusItemHidden: false)
        taps.handler?()
        #expect(host.clipboards == 1)

        preferences.doubleTapAction = .launcher
        coordinator.apply(preferences: preferences, workflows: [], statusItemHidden: false)
        taps.handler?()
        #expect(host.launchers == 1)
    }
}

@MainActor
private final class EditorDouble: WorkflowEditing {
    var workflows: [Workflow] = []
    var focusID: UUID?
    var selectedObject: UUID?
    var configPresented = false
    var persisted = 0
    var orderedLauncher = 0
    var layouts = 0
    var debugLines: [String] = []
    var debugLine = ""
    var debuggerVisible = false

    var editWorkflows: [Workflow] {
        get { workflows }
        set { workflows = newValue }
    }
    var editWorkflowID: UUID? { focusID }
    var editConfigPresented: Bool { configPresented }
    var editSelectedObject: UUID? {
        get { selectedObject }
        set { selectedObject = newValue }
    }
    var editDebugQuery: String { "q" }
    func editGraphChanged() {}
    func editPersist() { persisted += 1 }
    func editApplyHotkeys() {}
    func editOrderLauncher() { orderedLauncher += 1 }
    func editLayoutLauncher(animated: Bool) { layouts += 1 }
    func editActivatePreviousApp() {}
    func editSetDebugLine(_ text: String) { debugLine = text }
    func editAppendDebugLine(_ text: String) { debugLines.append(text) }
    func editReplaceDebugLines(_ lines: [String]) { debugLines = lines }
    func editRevealDebugger() { debuggerVisible = true }
    func editSelectWorkflowIfNeeded(_ id: UUID) { if focusID == nil { focusID = id } }
    func editSearch(query: String, show: Bool) {}
    func editShowSnippets() {}
    func editApplyEffects(_ effects: [WorkflowEffect]) {}
}

@MainActor
private final class TapHost: HotkeyCoordinatorHost {
    var hotkeyWorkflows: [Workflow] = []
    var launchers = 0
    var clipboards = 0
    var snippets = 0
    func hotkeyToggleLauncher() { launchers += 1 }
    func hotkeyShowSelectionActions() {}
    func hotkeyShowClipboardViewer() { clipboards += 1 }
    func hotkeyShowSnippets() { snippets += 1 }
    func hotkeyShowLauncher(query: String) {}
    func hotkeyRunWorkflow(payload: WorkflowRunPayload) {}
    func hotkeyRevealStatusItem() {}
}

@MainActor
private final class TapRegistrar: @MainActor HotkeyRegistering {
    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String, handler: @escaping () -> Void) -> HotkeyRegistration {
        .registered
    }
    func unregister(id: UInt32) {}
}

@MainActor
private final class TapDouble: @MainActor DoubleTapConfiguring {
    var modifier = DoubleTapModifier.none
    var threshold: TimeInterval = 0
    var handler: (() -> Void)?
    var warning = ""
    var doubleTapWarning: String { warning }
    func configureDoubleTap(modifier: DoubleTapModifier, threshold: TimeInterval, handler: (() -> Void)?) {
        self.modifier = modifier
        self.threshold = threshold
        self.handler = handler
    }
}
