import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct AppLayerRegressionTests {
    @Test func commitWorkflowViewSelectionFollowsTheMatchingModifierOnly() async {
        let host = ViewEditor()
        let coordinator = WorkflowCoordinator()
        coordinator.editor = host
        let plain = WorkflowObject(kind: .largeType, config: ["text": .string("plain")])
        let command = WorkflowObject(kind: .largeType, config: ["text": .string("command")])
        let option = WorkflowObject(kind: .largeType, config: ["text": .string("option")])
        let view = WorkflowObject(kind: .textView)
        let workflow = Workflow(
            name: "View",
            author: "Tester",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: true,
            builtin: nil,
            objects: [view, plain, command, option],
            connections: [
                WorkflowConnection(source: view.id, destination: plain.id),
                WorkflowConnection(source: view.id, destination: command.id, modifiers: WorkflowModifier.command.rawValue),
                WorkflowConnection(source: view.id, destination: option.id, modifiers: WorkflowModifier.option.rawValue),
            ]
        )
        host.workflows = [workflow]
        let presentation = WorkflowViewPresentation.text(
            WorkflowTextViewState(text: "body", objectID: view.id, workflowID: workflow.id)
        )

        coordinator.activeWorkflowView = presentation
        coordinator.commitWorkflowViewSelection(arg: "body", variables: [:], modifier: WorkflowModifier())
        await waitUntil { host.effects.contains { effect in
            if case .largeType("plain") = effect { return true }
            return false
        } }
        #expect(largeTypes(host.effects) == ["plain"])

        host.effects = []
        coordinator.activeWorkflowView = presentation
        coordinator.commitWorkflowViewSelection(arg: "body", variables: [:], modifier: .command)
        await waitUntil { host.effects.contains { effect in
            if case .largeType("command") = effect { return true }
            return false
        } }
        #expect(largeTypes(host.effects) == ["command"])

        host.effects = []
        coordinator.activeWorkflowView = presentation
        coordinator.commitWorkflowViewSelection(arg: "body", variables: [:], modifier: .option)
        await waitUntil { !host.effects.isEmpty }
        #expect(largeTypes(host.effects) == ["option"])
    }

    @Test func modifiedKeyCharMapsToTheVirtualKeyCode() {
        let command = Hotkey.command
        #expect(KeyComboPosting.plan(keyCode: 0, modifiers: command, keyChar: "v") == KeyComboPostPlan(virtualKey: 9, injectUnicode: false))
        #expect(KeyComboPosting.plan(keyCode: 0, modifiers: command, keyChar: "c") == KeyComboPostPlan(virtualKey: 8, injectUnicode: false))
        #expect(KeyComboPosting.plan(keyCode: 0, modifiers: command, keyChar: "1") == KeyComboPostPlan(virtualKey: 18, injectUnicode: false))
        #expect(KeyComboPosting.plan(keyCode: 0, modifiers: command, keyChar: "V")?.virtualKey != 0)
        let typed = KeyComboPosting.plan(keyCode: 0, modifiers: 0, keyChar: "你")
        #expect(typed == KeyComboPostPlan(virtualKey: 0, injectUnicode: true))
        #expect(KeyComboPosting.plan(keyCode: 0, modifiers: command, keyChar: "你") == nil)
    }

    @Test func gridColumnCountMatchesUpAndDownStepping() {
        let coordinator = WorkflowCoordinator()
        let items = (0..<12).map { WorkflowGridViewItem(id: "\($0)", title: "\($0)") }
        let state = WorkflowGridViewState(items: items, columns: 8, objectID: UUID(), workflowID: UUID())
        coordinator.activeWorkflowView = .grid(state)
        coordinator.workflowGridWidth = 300
        coordinator.workflowGridSelection = 0
        let columns = WorkflowGridColumns.effectiveCount(requested: 8, width: 300)
        #expect(columns >= 1)
        #expect(columns < 8)
        coordinator.nudgeWorkflowView(dx: 0, dy: 1)
        #expect(coordinator.workflowGridSelection == columns)
        coordinator.nudgeWorkflowView(dx: 0, dy: -1)
        #expect(coordinator.workflowGridSelection == 0)

        coordinator.workflowGridWidth = 0
        coordinator.nudgeWorkflowView(dx: 0, dy: 1)
        #expect(coordinator.workflowGridSelection == WorkflowGridColumns.effectiveCount(requested: 8, width: 0))
        #expect(coordinator.workflowGridSelection == 8)
    }

    @Test func chosenSupportFolderPassesThePreviousPreferences() {
        let key = "dev.jim.jfred.syncFolder"
        let saved = UserDefaults.standard.string(forKey: key)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        let model = AppModel()
        model.persistsEdits = false
        model.preferences.syncFolder = "/tmp/jfred-old-sync"
        var migrated: [String] = []
        model.migrateImportedWorkflows = { migrated.append($0) }
        model.applyChosenSupportFolder("/tmp/jfred-new-sync")
        #expect(model.preferences.syncFolder == "/tmp/jfred-new-sync")
        #expect(migrated == ["/tmp/jfred-new-sync"])
    }

    @Test func orphanClipImagesSweepKeepsReferencedAndRecentFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("jfred-orphan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let stale = root.appendingPathComponent("stale.png")
        let recent = root.appendingPathComponent("recent.png")
        let kept = root.appendingPathComponent("kept.png")
        try Data([1]).write(to: stale)
        try Data([2]).write(to: recent)
        try Data([3]).write(to: kept)
        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: stale.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-10)], ofItemAtPath: recent.path)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-120)], ofItemAtPath: kept.path)

        let coordinator = ClipboardCoordinator()
        coordinator.clipImagesRoot = root
        coordinator.clock = { now }
        coordinator.replaceLoadedClips([
            ClipItem(text: "Image", date: now, kind: "image", imageFile: kept.path),
        ])
        coordinator.sweepOrphanImages(now: now)

        #expect(!FileManager.default.fileExists(atPath: stale.path))
        #expect(FileManager.default.fileExists(atPath: recent.path))
        #expect(FileManager.default.fileExists(atPath: kept.path))
    }

    @Test func hoverWaitsForPointerMovementAfterResultsChange() {
        let model = AppModel()
        model.persistsEdits = false
        var pointer = CGPoint(x: 400, y: 300)
        model.pointerLocation = { pointer }
        let rows = ["a", "b", "c"].map {
            SearchResult(id: $0, title: $0, subtitle: "", icon: "", kind: "app", payload: $0, category: "apps", score: 1)
        }

        // Rows rendered under a still pointer must not move the selection.
        model.searchInstall(rows, resetSelection: true)
        model.hoverIndex(2)
        #expect(model.selection == 0)

        pointer.y -= 4
        model.hoverIndex(2)
        #expect(model.selection == 2)

        // Keyboard moves anchor the pointer again.
        model.move(-1)
        #expect(model.selection == 1)
        model.hoverIndex(2)
        #expect(model.selection == 1)
        pointer.y -= 4
        model.hoverIndex(2)
        #expect(model.selection == 2)
    }

    @Test func clipboardViewerKeepsItsFilterAndIgnoresQueryHistory() {
        let model = AppModel()
        model.persistsEdits = false
        model.preferences.clipboardEnabled = true
        model.preferences.clipboardSnippetsAtTop = false
        model.preferences.clipboardSnippetsWhenSearching = false
        model.preferences.showLatestQuery = true
        model.preferences.storeTypedQuery = true
        model.preferences.recentQueries = ["safari"]
        model.preferences.lastQueryDate = Date()
        let match = ClipItem(text: "test clip", date: Date(timeIntervalSince1970: 2))
        let other = ClipItem(text: "other clip", date: Date(timeIntervalSince1970: 1))
        model.clips = [match, other]

        model.showClipboardViewer()
        #expect(model.launcherVisible)
        #expect(model.clipboardViewerActive)
        #expect(!model.selectAllOnFocus)
        #expect(model.query == "")
        #expect(model.results.contains { $0.payload == match.id.uuidString })
        #expect(model.results.contains { $0.payload == other.id.uuidString })

        model.query = "test"
        model.scheduleSearch()
        #expect(model.clipboardViewerActive)
        #expect(model.query == "test")
        #expect(model.results.contains { $0.payload == match.id.uuidString })
        #expect(!model.results.contains { $0.payload == other.id.uuidString })

        model.query = ""
        model.scheduleSearch()
        #expect(model.clipboardViewerActive)
        #expect(model.results.contains { $0.payload == match.id.uuidString })
        #expect(model.results.contains { $0.payload == other.id.uuidString })

        model.selection = 0
        model.move(-1)
        #expect(model.query == "")
        #expect(model.clipboardViewerActive)
        #expect(model.preferences.recentQueries == ["safari"])

        model.query = "test"
        model.toggleLauncher()
        #expect(model.launcherVisible)
        #expect(!model.clipboardViewerActive)
        #expect(model.query == "")
        #expect(!model.selectAllOnFocus)

        model.showClipboardViewer()
        #expect(model.query == "")
        #expect(model.clipboardViewerActive)
        model.query = "test"
        model.hideLauncher(reactivate: false)
        #expect(!model.launcherVisible)
        #expect(!model.clipboardViewerActive)
        #expect(model.query == "")
        #expect(model.results.isEmpty)
        #expect(model.searchCoordinator.renderedQuery == "")
        #expect(!model.selectAllOnFocus)

        model.showLauncher()
        #expect(!model.clipboardViewerActive)
        #expect(model.query == "safari")
        #expect(model.selectAllOnFocus)

        model.hideLauncher(reactivate: false)
        model.showClipboardViewer()
        model.showClipboardViewer()
        #expect(!model.launcherVisible)
        #expect(!model.clipboardViewerActive)
        #expect(model.query == "")
    }
}

@MainActor
private final class ViewEditor: WorkflowEditing {
    var workflows: [Workflow] = []
    var effects: [WorkflowEffect] = []
    var editWorkflows: [Workflow] {
        get { workflows }
        set { workflows = newValue }
    }
    var editWorkflowID: UUID? { workflows.first?.id }
    var editConfigPresented: Bool { false }
    var editSelectedObject: UUID? {
        get { nil }
        set { _ = newValue }
    }
    var editDebugQuery: String { "" }
    func editGraphChanged() {}
    func editPersist() {}
    func editApplyHotkeys() {}
    func editOrderLauncher() {}
    func editLayoutLauncher(animated: Bool) {}
    func editActivatePreviousApp() {}
    func editSetDebugLine(_ text: String) {}
    func editAppendDebugLine(_ text: String) {}
    func editReplaceDebugLines(_ lines: [String]) {}
    func editRevealDebugger() {}
    func editSelectWorkflowIfNeeded(_ id: UUID) {}
    func editSearch(query: String, show: Bool) {}
    func editShowSnippets() {}
    func editApplyEffects(_ effects: [WorkflowEffect]) { self.effects.append(contentsOf: effects) }
}

private func largeTypes(_ effects: [WorkflowEffect]) -> [String] {
    effects.compactMap { effect in
        if case .largeType(let text) = effect { return text }
        return nil
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool, milliseconds: Int = 2000) async {
    let steps = max(1, milliseconds / 20)
    for _ in 0..<steps {
        if condition() { return }
        try? await Task.sleep(for: .milliseconds(20))
    }
}
