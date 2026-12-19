import Foundation
import Testing
@testable import Jfred
@testable import JfredCore

@MainActor
struct UniversalActionsAndHotkeyTests {
    @Test func fileBufferPassesEveryPathAndClearsOnlyWhenAsked() {
        let files = FileActionsDouble()
        let host = ActionsHost()
        let coordinator = UniversalActionsCoordinator(fileActions: files)
        coordinator.host = host
        let app = fileItem("app", "/Applications/A.app", kind: "app")
        let note = fileItem("note", "/tmp/Note.txt")
        coordinator.addBuffer(app, enabled: true)
        coordinator.addBuffer(note, enabled: true)
        #expect(coordinator.fileBuffer.map(\.id) == ["app", "note"])

        host.preferences.fileClearBufferAfterAction = true
        let paths = ["/Applications/A.app", "/tmp/Note.txt"]
        coordinator.perform(fileAction: .copyFile, on: app)
        #expect(files.copiedFiles == [paths])
        #expect(coordinator.fileBuffer.isEmpty)
        coordinator.addBuffer(app, enabled: true)
        coordinator.addBuffer(note, enabled: true)
        coordinator.perform(fileAction: .reveal, on: app)
        #expect(files.revealed == [paths])
        coordinator.addBuffer(app, enabled: true)
        coordinator.addBuffer(note, enabled: true)
        coordinator.perform(fileAction: .moveTo, on: app)
        #expect(files.transferred.map(\.paths) == [paths])
        #expect(files.transferred.map(\.move) == [true])
        coordinator.addBuffer(app, enabled: true)
        coordinator.addBuffer(note, enabled: true)
        coordinator.perform(fileAction: .delete, on: app)
        #expect(files.trashed == [paths])
        #expect(coordinator.fileBuffer.isEmpty)

        coordinator.addBuffer(app, enabled: true)
        coordinator.addBuffer(note, enabled: true)
        coordinator.perform(fileAction: .open, on: app)
        #expect(host.ran.map(\.payload) == ["/Applications/A.app"])
        #expect(coordinator.fileBuffer.map(\.id) == ["app", "note"])

        files.documents = [RecentDocuments.Item(name: "Doc", path: "/tmp/Doc.txt")]
        coordinator.perform(fileAction: .recentDocuments, on: app)
        #expect(files.recentApps == ["/Applications/A.app"])
        #expect(coordinator.fileBuffer.map(\.id) == ["app", "note"])
        #expect(coordinator.launcherActions.map(\.title) == ["Doc"])

        coordinator.perform(fileAction: .browseFolder, on: note)
        #expect(files.browsed == ["/tmp/Note.txt"])
        #expect(coordinator.fileBuffer.count == 2)

        #expect(FileBufferRules.shouldClear(after: .copyFile, preference: true))
        #expect(!FileBufferRules.shouldClear(after: .browseFolder, preference: true))
        #expect(!FileBufferRules.shouldClear(after: .recentDocuments, preference: true))
    }

    @Test func fileBufferExpiresFromTheTimeout() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let coordinator = UniversalActionsCoordinator(fileActions: FileActionsDouble())
        coordinator.clock = { start }
        let item = fileItem("note", "/tmp/Note.txt")
        coordinator.addBuffer(item, enabled: true)
        let later = start.addingTimeInterval(5 * 60)
        #expect(FileBufferRules.isExpired(lastUsed: start, now: later, timeoutMinutes: 5, enabled: true, isEmpty: false))
        #expect(!FileBufferRules.isExpired(lastUsed: start, now: later, timeoutMinutes: 5, enabled: false, isEmpty: false))
        #expect(!FileBufferRules.isExpired(lastUsed: start, now: start.addingTimeInterval(59), timeoutMinutes: 5, enabled: true, isEmpty: false))
        coordinator.pruneFileBuffer(enabled: true, timeoutMinutes: 5, now: start.addingTimeInterval(59))
        #expect(coordinator.fileBuffer.count == 1)
        coordinator.pruneFileBuffer(enabled: true, timeoutMinutes: 5, now: later)
        #expect(coordinator.fileBuffer.isEmpty)
    }

    @Test func hotkeysRegisterConflictsAndDropClipboardWhenDisabled() {
        let keys = HotkeyDouble()
        let host = HotkeyHost()
        let coordinator = HotkeyCoordinator(registrar: keys)
        coordinator.host = host
        var preferences = Preferences()
        preferences.hotkey = Hotkey(keyCode: 49, modifiers: Hotkey.command)
        preferences.clipboardEnabled = true
        var keywordWorkflow = Workflow(name: "Jump", keyword: "jump", enabled: true)
        keywordWorkflow.hotkey = Hotkey(keyCode: 11, modifiers: Hotkey.command)
        let object = WorkflowObject(kind: .hotkey, config: [
            "hotkey": .integer(40),
            "hotmod": .integer(256),
            "action": .integer(0),
        ])
        let objectWorkflow = Workflow(
            name: "Graph",
            author: "",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: true,
            builtin: nil,
            objects: [object],
            connections: [],
            hotkey: nil
        )
        keys.outcomes[1] = .conflictWithApp(existingLabel: "Spotlight")
        keys.outcomes[2] = .systemFailure
        keys.outcomes[3] = .conflictWithApp(existingLabel: "Paste")
        keys.outcomes[100] = .conflictWithApp(existingLabel: "Mail")
        keys.outcomes[101] = .registered
        coordinator.apply(preferences: preferences, workflows: [keywordWorkflow, objectWorkflow], statusItemHidden: true)
        #expect(keys.registrations.map(\.id).sorted() == [1, 2, 3, 100, 101])
        #expect(keys.registrations.first { $0.id == 3 }?.label == "Clipboard")
        #expect(keys.registrations.first { $0.id == 101 }?.label == "Graph · Hotkey")
        #expect(coordinator.hotkeyWarning.contains("Spotlight"))
        #expect(coordinator.selectionHotkeyWarning == "Selection hotkey could not be registered.")
        #expect(coordinator.clipboardHotkeyWarning == "Clipboard hotkey conflicts with Paste.")
        #expect(coordinator.workflowHotkeyWarnings == ["Jump: hotkey conflicts with Mail."])
        #expect(host.revealedStatusItem)

        preferences.clipboardEnabled = false
        keys.outcomes[1] = .registered
        coordinator.apply(preferences: preferences, workflows: [keywordWorkflow, objectWorkflow], statusItemHidden: false)
        #expect(keys.unregistered.contains(3))
        #expect(keys.registrations.contains { $0.id == 3 } == false)
        #expect(coordinator.clipboardHotkeyWarning.isEmpty)
        #expect(coordinator.hotkeyWarning.isEmpty)
    }

    @Test func hotkeyCoordinatorSkipsRebindWhenOnlyCanvasPositionsChange() {
        let keys = HotkeyDouble()
        let coordinator = HotkeyCoordinator(registrar: keys)
        let preferences = Preferences()
        var object = WorkflowObject(kind: .hotkey, config: [
            "hotkey": .integer(40),
            "hotmod": .integer(256),
            "action": .integer(0),
        ], position: WorkflowPoint(x: 40, y: 40))
        var workflow = Workflow(
            name: "Canvas",
            author: "",
            symbol: "bolt.fill",
            tint: "561D7E",
            enabled: true,
            builtin: nil,
            objects: [object],
            connections: []
        )
        coordinator.apply(preferences: preferences, workflows: [workflow], statusItemHidden: false)
        let initialCalls = keys.registerCalls
        #expect(initialCalls > 0)

        object.position = WorkflowPoint(x: 220, y: 180)
        workflow.objects = [object]
        coordinator.apply(preferences: preferences, workflows: [workflow], statusItemHidden: false)
        #expect(keys.registerCalls == initialCalls)

        coordinator.apply(preferences: preferences, workflows: [workflow], statusItemHidden: false, force: true)
        #expect(keys.registerCalls > initialCalls)
    }
}

private func fileItem(_ id: String, _ path: String, kind: String = "file") -> SearchResult {
    SearchResult(id: id, title: id, subtitle: path, icon: "file:\(path)", kind: kind, payload: path, category: "navigation", score: 1)
}

@MainActor
private final class ActionsHost: UniversalActionsHost {
    var preferences = Preferences()
    var workflows: [Workflow] = []
    var knowledge: [String: String] = [:]
    var results: [SearchResult] = []
    var selection = 0
    var ran: [SearchResult] = []

    var uaPreferences: Preferences { preferences }
    var uaWorkflows: [Workflow] { workflows }
    var uaKnowledge: [String: String] {
        get { knowledge }
        set { knowledge = newValue }
    }
    var uaResults: [SearchResult] { results }
    var uaSelection: Int {
        get { selection }
        set { selection = newValue }
    }
    func uaScheduleSave() {}
    func uaLayout() {}
    func uaRun(_ item: SearchResult, forced: String) { ran.append(item) }
    func uaReveal(_ item: SearchResult) {}
    func uaHideLauncher(reactivate: Bool) {}
    func uaQuickLook() {}
    func uaLargeType() {}
    func uaPasteClipboard(_ clip: ClipItem) {}
    func uaPasteSnippet(_ item: SearchResult) {}
    func uaPasteText(_ text: String) {}
    func uaWriteClipboard(_ text: String) {}
    func uaSnippetPlainText(_ item: SearchResult) -> String { item.title }
    func uaOpenURL(_ url: URL) {}
    func uaRunWorkflow(payloadText: String) {}
    func uaOpenFile(_ path: String) {}
    func uaClip(id: String) -> ClipItem? { nil }
}

@MainActor
private final class FileActionsDouble: FileActionPerforming {
    var copiedFiles: [[String]] = []
    var revealed: [[String]] = []
    var transferred: [(paths: [String], move: Bool, replace: Bool)] = []
    var trashed: [[String]] = []
    var browsed: [String] = []
    var recentApps: [String] = []
    var documents: [RecentDocuments.Item] = []

    func showPackageContents(_ path: String) {}
    func openWith(_ paths: [String]) {}
    func reveal(_ paths: [String]) { revealed.append(paths) }
    func getInfo(_ paths: [String]) {}
    func transfer(_ paths: [String], move: Bool, replace: Bool) {
        transferred.append((paths, move, replace))
    }
    func trash(_ paths: [String]) { trashed.append(paths) }
    func browseEnclosing(_ path: String) { browsed.append(path) }
    func openTerminal(at path: String) {}
    func copyPaths(_ paths: [String]) {}
    func copyFiles(_ paths: [String]) { copiedFiles.append(paths) }
    func recentDocuments(appAt path: String) -> [RecentDocuments.Item] {
        recentApps.append(path)
        return documents
    }
}

@MainActor
private final class HotkeyHost: HotkeyCoordinatorHost {
    var hotkeyWorkflows: [Workflow] = []
    var revealedStatusItem = false
    func hotkeyToggleLauncher() {}
    func hotkeyShowSelectionActions() {}
    func hotkeyShowClipboardViewer() {}
    func hotkeyShowSnippets() {}
    func hotkeyShowLauncher(query: String) {}
    func hotkeyRunWorkflow(payload: WorkflowRunPayload) {}
    func hotkeyRevealStatusItem() { revealedStatusItem = true }
}

@MainActor
private final class HotkeyDouble: @MainActor HotkeyRegistering {
    struct Registration: Equatable {
        var id: UInt32
        var keyCode: UInt32
        var modifiers: UInt32
        var label: String
    }

    var registrations: [Registration] = []
    var registerCalls = 0
    var unregistered: [UInt32] = []
    var outcomes: [UInt32: HotkeyRegistration] = [:]

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String, handler: @escaping () -> Void) -> HotkeyRegistration {
        registerCalls += 1
        registrations.removeAll { $0.id == id }
        registrations.append(Registration(id: id, keyCode: keyCode, modifiers: modifiers, label: label))
        return outcomes[id] ?? .registered
    }

    func unregister(id: UInt32) {
        unregistered.append(id)
        registrations.removeAll { $0.id == id }
    }
}
