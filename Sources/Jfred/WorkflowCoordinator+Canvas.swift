import AppKit
import ApplicationServices
import Foundation
import JfredCore

/// Column count shared by the grid view and Up/Down nudging.
enum WorkflowGridColumns {
    static let spacing: CGFloat = 10
    static let horizontalInset: CGFloat = 24
    static let minimumCell: CGFloat = 96

    static func effectiveCount(requested: Int, width: CGFloat) -> Int {
        let requested = max(1, requested)
        guard width > 1 else { return requested }
        let available = width - horizontalInset
        guard available > 0 else { return 1 }
        let fitted = Int((available + spacing) / (minimumCell + spacing))
        return max(1, min(requested, fitted))
    }
}

/// How `postKeyCombo` turns a key code and character into a virtual key.
struct KeyComboPostPlan: Equatable {
    var virtualKey: Int
    var injectUnicode: Bool
}

enum KeyComboPosting {
    /// Modified `keyChar` values map to a macOS virtual key. Unmodified text stays a Unicode string.
    static func plan(keyCode: Int, modifiers: UInt, keyChar: String) -> KeyComboPostPlan? {
        if keyCode == 0, !keyChar.isEmpty, modifiers != 0 {
            guard let mapped = KeyComboVirtualKey.code(for: keyChar) else { return nil }
            return KeyComboPostPlan(virtualKey: mapped, injectUnicode: false)
        }
        let inject = keyCode == 0 && modifiers == 0 && !keyChar.isEmpty
        return KeyComboPostPlan(virtualKey: keyCode, injectUnicode: inject)
    }
}

enum KeyComboVirtualKey {
    static func code(for keyChar: String) -> Int? {
        if keyChar == " " { return 49 }
        switch keyChar.lowercased() {
        case "space": return 49
        case "return", "enter", "\r", "\n": return 36
        case "tab", "\t": return 48
        case "escape", "esc", "\u{1b}": return 53
        case "left", "←": return 123
        case "right", "→": return 124
        case "down", "↓": return 125
        case "up", "↑": return 126
        default: break
        }
        let token = keyChar.count == 1 ? keyChar : keyChar.trimmingCharacters(in: .whitespacesAndNewlines)
        guard token.count == 1, let character = token.lowercased().first else { return nil }
        return characters[character]
    }

    private static let characters: [Character: Int] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35,
        "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "`": 50,
        "!": 18, "@": 19, "#": 20, "$": 21, "^": 22, "%": 23, "+": 24, "(": 25, "&": 26, "_": 27, "*": 28, ")": 29,
        "}": 30, "{": 33, "\"": 39, ":": 41, "|": 42, "<": 43, "?": 44, ">": 47, "~": 50,
    ]
}

/// Graph, debugger, and native workflow views. `AppModel` forwards these calls.
@MainActor
protocol WorkflowEditing: AnyObject {
    var editWorkflows: [Workflow] { get set }
    var editWorkflowID: UUID? { get }
    var editConfigPresented: Bool { get }
    var editSelectedObject: UUID? { get set }
    var editDebugQuery: String { get }
    func editGraphChanged()
    func editPersist()
    func editApplyHotkeys()
    func editOrderLauncher()
    func editLayoutLauncher(animated: Bool)
    func editActivatePreviousApp()
    func editSetDebugLine(_ text: String)
    func editAppendDebugLine(_ text: String)
    func editReplaceDebugLines(_ lines: [String])
    func editRevealDebugger()
    func editSelectWorkflowIfNeeded(_ id: UUID)
    func editSearch(query: String, show: Bool)
    func editShowSnippets()
    func editApplyEffects(_ effects: [WorkflowEffect])
}

extension WorkflowCoordinator {
    func currentEditingWorkflow() -> Workflow? {
        guard let id = editor?.editWorkflowID else { return nil }
        return editor?.editWorkflows.first { $0.id == id }
    }

    func applyWorkflowGraph(objects: [WorkflowObject], connections: [WorkflowConnection]) {
        mutateFocused { workflow in
            workflow.objects = objects
            workflow.connections = connections
        }
    }

    func replaceWorkflowGraph(workflowID: UUID, objects: [WorkflowObject], connections: [WorkflowConnection], actionName: String) {
        guard let editor else { return }
        var workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        let previousObjects = workflows[index].objects
        let previousConnections = workflows[index].connections
        guard previousObjects != objects || previousConnections != connections else { return }
        workflows[index].objects = objects
        workflows[index].connections = connections
        editor.editWorkflows = workflows
        registerGraphUndo(workflowID: workflowID, objects: previousObjects, connections: previousConnections, actionName: actionName)
        editor.editGraphChanged()
    }

    func noteGraphUndo(previousObjects: [WorkflowObject], previousConnections: [WorkflowConnection], actionName: String) {
        guard let editor, let workflowID = editor.editWorkflowID else { return }
        let workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        guard workflows[index].objects != previousObjects || workflows[index].connections != previousConnections else { return }
        registerGraphUndo(workflowID: workflowID, objects: previousObjects, connections: previousConnections, actionName: actionName)
        editor.editGraphChanged()
    }

    func undoWorkflowGraph() {
        guard workflowUndoManager.canUndo else { return }
        workflowUndoManager.undo()
        workflowUndoGeneration &+= 1
    }

    func redoWorkflowGraph() {
        guard workflowUndoManager.canRedo else { return }
        workflowUndoManager.redo()
        workflowUndoGeneration &+= 1
    }

    func addWorkflowObject(_ kind: WorkflowObjectKind) {
        guard let editor, let workflow = currentEditingWorkflow() else { return }
        let selected = workflow.objects.first { $0.id == editor.editSelectedObject }
        let position = selected.map { WorkflowPoint(x: $0.position.x + 240, y: $0.position.y) } ?? WorkflowPoint(x: 40, y: 40)
        let object = WorkflowObject(kind: kind, config: Self.defaultConfig(for: kind), position: position)
        mutateWorkflowGraph("Add Object") { workflow in
            let anchor = selected?.id
            workflow.objects.append(object)
            if let anchor, workflow.defaultOutgoing(from: anchor) == nil {
                workflow.connect(anchor, object.id)
            }
        }
        editor.editSelectedObject = object.id
        selectedWorkflowObjectIDs = [object.id]
    }

    func deleteWorkflowObjects(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        mutateWorkflowGraph("Delete") { workflow in
            workflow.objects.removeAll { ids.contains($0.id) }
            workflow.connections.removeAll { ids.contains($0.source) || ids.contains($0.destination) }
        }
        selectedWorkflowObjectIDs.subtract(ids)
        if let selected = editor?.editSelectedObject, !selectedWorkflowObjectIDs.contains(selected) {
            editor?.editSelectedObject = selectedWorkflowObjectIDs.first
        }
    }

    func copySelectedWorkflowObjects() {
        guard let workflow = currentEditingWorkflow() else { return }
        let objects = workflow.objects.filter { selectedWorkflowObjectIDs.contains($0.id) }
        guard !objects.isEmpty else { return }
        workflowClipboard = WorkflowCanvasClipboard.copy(objects: objects, connections: workflow.connections)
    }

    func pasteWorkflowObjects() {
        guard let pasted = workflowClipboard?.pasted(dx: 32, dy: 32) else { return }
        mutateWorkflowGraph("Paste") { workflow in
            workflow.objects.append(contentsOf: pasted.objects)
            workflow.connections.append(contentsOf: pasted.connections)
        }
        selectedWorkflowObjectIDs = Set(pasted.objects.map(\.id))
        editor?.editSelectedObject = pasted.objects.last?.id
    }

    func duplicateSelectedWorkflowObjects() {
        let ids = selectedWorkflowObjectIDs.isEmpty
            ? Set(editor?.editSelectedObject.map { [$0] } ?? [])
            : selectedWorkflowObjectIDs
        duplicateWorkflowObjects(ids)
    }

    func duplicateWorkflowObjects(_ ids: Set<UUID>) {
        guard let workflow = currentEditingWorkflow() else { return }
        let objects = workflow.objects.filter { ids.contains($0.id) }
        guard !objects.isEmpty else { return }
        let pasted = WorkflowCanvasClipboard.copy(objects: objects, connections: workflow.connections).pasted(dx: 32, dy: 32)
        mutateWorkflowGraph("Duplicate") { workflow in
            workflow.objects.append(contentsOf: pasted.objects)
            workflow.connections.append(contentsOf: pasted.connections)
        }
        selectedWorkflowObjectIDs = Set(pasted.objects.map(\.id))
        editor?.editSelectedObject = pasted.objects.last?.id
    }

    func moveWorkflowObject(_ id: UUID, to position: WorkflowPoint) {
        mutateWorkflowGraph("Move") { workflow in
            guard let objectIndex = workflow.objects.firstIndex(where: { $0.id == id }) else { return }
            workflow.objects[objectIndex].position = position
        }
    }

    @discardableResult
    func connectWorkflowObject(_ source: UUID, to destination: UUID, modifiers: Int = 0, sourceOutputUID: String? = nil) -> Bool {
        guard let workflow = currentEditingWorkflow() else { return false }
        if WorkflowCanvasLogic.connectionIssue(
            source: source,
            destination: destination,
            modifiers: modifiers,
            sourceOutputUID: sourceOutputUID,
            existing: workflow.connections
        ) != nil {
            return false
        }
        mutateWorkflowGraph("Connect") { workflow in
            workflow.connect(source, destination, modifiers: modifiers, sourceOutputUID: sourceOutputUID)
        }
        return true
    }

    func disconnectWorkflowObject(_ source: UUID, destination: UUID) {
        mutateWorkflowGraph("Disconnect") { workflow in
            workflow.disconnect(source, destination)
        }
    }

    func updateWorkflowConnection(_ id: UUID, modifiers: Int, subtext: String) {
        mutateWorkflowGraph("Edit Connection") { workflow in
            guard let index = workflow.connections.firstIndex(where: { $0.id == id }) else { return }
            let link = workflow.connections[index]
            let others = workflow.connections.filter { $0.id != id }
            if WorkflowCanvasLogic.connectionIssue(
                source: link.source,
                destination: link.destination,
                modifiers: modifiers,
                sourceOutputUID: link.sourceOutputUID,
                existing: others
            ) != nil {
                return
            }
            workflow.connections[index].modifiers = modifiers
            workflow.connections[index].subtext = subtext
        }
    }

    func deleteWorkflowConnection(_ id: UUID) {
        mutateWorkflowGraph("Delete Connection") { workflow in
            workflow.connections.removeAll { $0.id == id }
        }
    }

    func setWorkflowDestination(source: UUID, modifiers: Int, destination: UUID?) {
        mutateWorkflowGraph(destination == nil ? "Disconnect" : "Connect") { workflow in
            workflow.connections.removeAll { $0.source == source && $0.modifiers == modifiers && ($0.sourceOutputUID ?? "").isEmpty }
            if let destination, destination != source {
                workflow.connections.append(WorkflowConnection(source: source, destination: destination, modifiers: modifiers))
            }
        }
    }

    func setWorkflowBranchDestination(source: UUID, sourceOutputUID: String, destination: UUID?) {
        mutateWorkflowGraph(destination == nil ? "Disconnect" : "Connect") { workflow in
            workflow.connections.removeAll { $0.source == source && $0.sourceOutputUID == sourceOutputUID }
            if let destination, destination != source {
                workflow.connections.append(WorkflowConnection(source: source, destination: destination, sourceOutputUID: sourceOutputUID))
            }
        }
    }

    func setWorkflowUserConfigurationOverrides(_ workflowID: UUID, values: [String: String]) {
        guard let editor else { return }
        var workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        for field in workflows[index].userConfigurationFields where !field.variable.isEmpty {
            workflows[index].settingConfigurationValue(values[field.variable], for: field.variable)
        }
        editor.editWorkflows = workflows
        editor.editGraphChanged()
        editor.editPersist()
    }

    func resetWorkflowUserConfiguration(_ workflowID: UUID) {
        guard let editor else { return }
        var workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        workflows[index].resettingConfigurationToDefaults()
        editor.editWorkflows = workflows
        editor.editGraphChanged()
        editor.editPersist()
    }

    static func defaultConfig(for kind: WorkflowObjectKind) -> [String: WorkflowValue] {
        switch kind {
        case .keyword:
            return ["keyword": .string("keyword"), "withspace": .boolean(true)]
        case .scriptFilter:
            return ["keyword": .string("keyword"), "script": .string("echo '{\"items\": []}'"), "type": .integer(0), "scriptargtype": .integer(0)]
        case .fileFilter:
            return ["keyword": .string("files"), "withspace": .boolean(true), "types": .string(""), "scopes": .string("")]
        case .runScript:
            return ["script": .string("echo \"{query}\""), "type": .integer(0), "scriptargtype": .integer(0)]
        case .openURL:
            return ["url": .string("https://www.google.com/search?q={query}")]
        case .clipboard:
            return ["clipboardtext": .string("{query}")]
        case .largeType:
            return ["text": .string("{query}")]
        case .notification:
            return ["title": .string("Jfred"), "text": .string("{query}")]
        case .argument:
            return ["argument": .string("{query}"), "passthroughargument": .boolean(false)]
        case .filter:
            return ["inputstring": .string("{query}"), "matchstring": .string(".*"), "matchmode": .integer(4)]
        case .delay:
            return ["seconds": .number(0.5)]
        case .universalAction:
            return [
                "name": .string("Universal Action"),
                "acceptsfiles": .boolean(false),
                "acceptsurls": .boolean(false),
                "acceptstext": .boolean(true),
                "acceptsmulti": .integer(0),
            ]
        case .hotkey:
            return [
                "action": .integer(0),
                "argument": .integer(0),
                "hotkey": .integer(0),
                "hotmod": .integer(0),
                "hotstring": .string(""),
                "relatedAppsMode": .integer(0),
                "focusedappvariable": .boolean(false),
                "focusedappvariablename": .string(""),
            ]
        case .textView:
            return [
                "text": .string("{query}"),
                "inputfile": .string(""),
                "footer": .string(""),
                "markdown": .boolean(true),
                "format": .string("markdown"),
                "rerun": .number(0),
            ]
        case .gridView:
            return ["columns": .integer(6), "items": .string(""), "script": .string(""), "folder": .string(""), "footer": .string("")]
        case .imageView:
            return ["path": .string(""), "title": .string(""), "footer": .string("")]
        case .pdfView:
            return ["path": .string(""), "page": .integer(1), "footer": .string("")]
        case .replace:
            return ["replacemode": .integer(0), "replacewhat": .string(""), "replacewith": .string(""), "casesensitive": .boolean(true)]
        case .transform:
            return ["mode": .integer(0)]
        case .split:
            return ["delimiter": .string(","), "trim": .boolean(true), "discardempty": .boolean(true), "output": .integer(0)]
        case .dispatchKeyCombo:
            return ["keychar": .string(""), "keycode": .integer(0), "keymod": .integer(0), "count": .integer(1)]
        case .debug:
            return ["text": .string("{query}"), "variablemode": .integer(1)]
        case .listFilter, .appleScript, .terminal, .openFile, .revealFile, .playSound, .speak,
             .conditional, .junction, .writeFile, .externalTrigger, .externalTriggerInput,
             .automationTask, .unknown:
            return [:]
        }
    }

    func clearWorkflowDebugger() {
        workflowDebugEntries = []
        workflowDebugLogs = []
        editor?.editReplaceDebugLines([])
        editor?.editSetDebugLine("Debugger Stopped")
    }

    func beginDebuggerSession(message: String, workflowID: UUID) {
        workflowDebugEntries = []
        workflowDebugLogs = []
        editor?.editReplaceDebugLines([])
        appendDebuggerNote(message, workflowID: workflowID)
    }

    func appendDebuggerNote(_ message: String, workflowID: UUID) {
        editor?.editAppendDebugLine(message)
        let entry = WorkflowDebugEntry(
            workflowID: workflowID,
            objectID: workflowID,
            objectTitle: "Debugger",
            message: message,
            query: editor?.editDebugQuery ?? "",
            variables: [:]
        )
        workflowDebugEntries.append(entry)
        workflowDebugLogs.append(entry.formatted)
    }

    func recordWorkflowDebugLogs(_ logs: [WorkflowLogEntry], workflowID: UUID, query: String) {
        for entry in logs {
            let output = entry.output.isEmpty ? "" : "  ↳ " + entry.output.replacingOccurrences(of: "\n", with: " ")
            editor?.editAppendDebugLine("\(entry.isError ? "⚠︎" : "•") \(entry.title): \(entry.detail)\(output)")
            let covered = workflowDebugEntries.contains { item in
                item.objectID == entry.objectID && (entry.detail == item.formatted || entry.detail == item.message)
            }
            if covered { continue }
            let message = [entry.detail, entry.output].filter { !$0.isEmpty }.joined(separator: "\n")
            let trace = WorkflowDebugEntry(
                workflowID: workflowID,
                objectID: entry.objectID,
                objectTitle: entry.title,
                message: entry.isError ? "⚠︎ \(message)" : message,
                query: query,
                variables: [:]
            )
            workflowDebugEntries.append(trace)
            workflowDebugLogs.append(trace.formatted)
        }
    }

    func handleWorkflowEffect(_ effect: WorkflowEffect) {
        switch effect {
        case .debugLog(let entry):
            workflowDebugEntries.append(entry)
            workflowDebugLogs.append(entry.formatted)
            editor?.editAppendDebugLine(entry.formatted)
            editor?.editRevealDebugger()
            editor?.editSelectWorkflowIfNeeded(entry.workflowID)
        case .presentView(let presentation):
            presentWorkflowView(presentation)
        case .dispatchKeyCombo(let keyCode, let modifiers, let keyChar, let count):
            dispatchKeyCombo(keyCode: keyCode, modifiers: modifiers, keyChar: keyChar, count: count)
        case .runExternalTrigger(let workflowID, let triggerID, let argument):
            _ = runExternalTrigger(workflowID: workflowID, triggerID: triggerID, argument: argument)
        default:
            break
        }
    }

    func presentWorkflowView(_ presentation: WorkflowViewPresentation) {
        cancelWorkflowViewWork()
        let presentation = presentationWithObjectRerun(presentation)
        activeWorkflowView = presentation
        workflowGridFilter = ""
        workflowGridSelection = 0
        workflowImageScale = 1
        workflowImageOffsetWidth = 0
        workflowImageOffsetHeight = 0
        workflowImageFit = true
        workflowPDFContinuous = true
        workflowPDFZoom = 0
        workflowPDFPageCount = 1
        if case .pdf(let state) = presentation {
            workflowPDFPage = max(1, state.initialPage)
        } else {
            workflowPDFPage = 1
        }
        editor?.editOrderLauncher()
        armWorkflowViewRerun()
    }

    func dismissWorkflowView() {
        guard activeWorkflowView != nil else { return }
        cancelWorkflowViewWork()
        activeWorkflowView = nil
        editor?.editLayoutLauncher(animated: true)
    }

    func cancelWorkflowViewWork() {
        workflowViewRerun?.cancel()
        workflowViewRerun = nil
        workflowViewRerunDeadline = nil
        workflowViewRefreshing = false
    }

    func triggerWorkflowViewRefresh() {
        Task { await self.reloadActiveTextView(manual: true) }
    }

    func commitActiveWorkflowView(modifier: WorkflowModifier = WorkflowModifier()) {
        guard let presentation = activeWorkflowView else { return }
        switch presentation {
        case .text(let state):
            commitWorkflowViewSelection(arg: state.text, variables: state.variables, modifier: modifier)
        case .grid(let state):
            let items = filteredGridItems(state)
            guard items.indices.contains(workflowGridSelection) else { return }
            let item = items[workflowGridSelection]
            commitWorkflowViewSelection(arg: item.arg.isEmpty ? item.title : item.arg, variables: item.variables, modifier: modifier)
        case .image(let state):
            commitWorkflowViewSelection(arg: state.path, variables: [:], modifier: modifier)
        case .pdf(let state):
            commitWorkflowViewSelection(arg: state.path, variables: [:], modifier: modifier)
        }
    }

    func commitWorkflowViewSelection(arg: String, variables: [String: String], modifier: WorkflowModifier = WorkflowModifier()) {
        guard let presentation = activeWorkflowView, let editor else { return }
        let workflowID = presentation.workflowID
        let objectID = presentation.objectID
        var merged = presentation.storedVariables
        merged.merge(variables) { _, new in new }
        guard let workflow = editor.editWorkflows.first(where: { $0.id == workflowID }) else {
            dismissWorkflowView()
            return
        }
        let links = Self.workflowViewLinks(in: workflow, from: objectID, modifier: modifier)
        if links.isEmpty {
            if openWorkflowArgument(arg) { dismissWorkflowView() }
            return
        }
        dismissWorkflowView()
        let running = workflow
        let allWorkflows = editor.editWorkflows
        let destinations = links.map(\.destination)
        Task {
            let engine = WorkflowRuntime.engine(for: running, workflows: allWorkflows)
            var effects: [WorkflowEffect] = []
            var logs: [WorkflowLogEntry] = []
            for destination in destinations {
                let invocation = WorkflowInvocation(
                    workflowID: running.id,
                    inputID: destination,
                    keyword: "",
                    argument: arg,
                    variables: merged
                )
                let state = await engine.run(invocation: invocation)
                effects.append(contentsOf: state.effects)
                logs.append(contentsOf: state.logs)
            }
            await MainActor.run {
                self.recordWorkflowDebugLogs(logs, workflowID: workflowID, query: arg)
                editor.editApplyEffects(effects)
            }
        }
    }

    /// Alfred view semantics: the modifier link that matches the pressed flags, otherwise the default outgoing edge.
    static func workflowViewLinks(in workflow: Workflow, from objectID: UUID, modifier: WorkflowModifier) -> [WorkflowConnection] {
        let links = workflow.outgoing(from: objectID).filter { ($0.sourceOutputUID ?? "").isEmpty }
        let pressed = modifier.rawValue
        if pressed != 0 {
            let modifierLinks = links.filter { $0.modifiers != 0 && ($0.modifiers & pressed) == $0.modifiers }
            if let exact = modifierLinks.first(where: { $0.modifiers == pressed }) {
                return [exact]
            }
            if let best = modifierLinks.max(by: { $0.modifiers.nonzeroBitCount < $1.modifiers.nonzeroBitCount }) {
                return [best]
            }
        }
        if let fallback = workflow.defaultOutgoing(from: objectID) {
            return [fallback]
        }
        return []
    }

    func filteredGridItems(_ state: WorkflowGridViewState) -> [WorkflowGridViewItem] {
        let query = workflowGridFilter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return state.items }
        return state.items.filter {
            $0.title.lowercased().contains(query)
                || $0.subtitle.lowercased().contains(query)
                || $0.arg.lowercased().contains(query)
        }
    }

    func nudgeWorkflowView(dx: Int, dy: Int) {
        switch activeWorkflowView {
        case .grid(let state):
            let items = filteredGridItems(state)
            guard !items.isEmpty else { return }
            let columns = WorkflowGridColumns.effectiveCount(requested: state.columns, width: workflowGridWidth)
            var index = workflowGridSelection
            if dx != 0 { index += dx }
            if dy != 0 { index += dy * columns }
            workflowGridSelection = min(max(0, index), items.count - 1)
        case .image:
            workflowImageFit = false
            workflowImageOffsetWidth += Double(dx) * -40
            workflowImageOffsetHeight += Double(dy) * -40
        case .pdf:
            if dx < 0 || dy < 0 { stepWorkflowPDF(by: -1) }
            if dx > 0 || dy > 0 { stepWorkflowPDF(by: 1) }
        default:
            break
        }
    }

    func stepWorkflowPDF(by delta: Int) {
        let last = max(workflowPDFPageCount, 1)
        workflowPDFPage = min(max(1, workflowPDFPage + delta), last)
    }

    func zoomWorkflowView(by delta: Double) {
        switch activeWorkflowView {
        case .image:
            let current = workflowImageFit ? 1 : workflowImageScale
            workflowImageFit = false
            workflowImageScale = min(5, max(0.25, current + delta))
        case .pdf:
            let current = workflowPDFZoom == 0 ? 1 : workflowPDFZoom
            workflowPDFZoom = min(5, max(0.25, current + delta))
        default:
            break
        }
    }

    func fitWorkflowView() {
        switch activeWorkflowView {
        case .image:
            workflowImageFit = true
            workflowImageScale = 1
            workflowImageOffsetWidth = 0
            workflowImageOffsetHeight = 0
        case .pdf:
            workflowPDFZoom = 0
        default:
            break
        }
    }

    func actualSizeWorkflowView() {
        switch activeWorkflowView {
        case .image:
            workflowImageFit = false
            workflowImageScale = 1
            workflowImageOffsetWidth = 0
            workflowImageOffsetHeight = 0
        case .pdf:
            workflowPDFZoom = 1
        default:
            break
        }
    }

    @discardableResult
    func runExternalTrigger(workflowID: String, triggerID: String, argument: String) -> String? {
        guard let workflow = workflowMatching(workflowID) else {
            let message = "No workflow matches \"\(workflowID)\"."
            noteWorkflowEffectError(message, title: "External Trigger")
            return message
        }
        guard let trigger = externalTrigger(workflow, named: triggerID) else {
            let message = "No external trigger \"\(triggerID)\" in \(workflow.name)."
            noteWorkflowEffectError(message, title: "External Trigger")
            return message
        }
        var variables = workflow.resolvedVariables
        let triggerName = trigger.config[string: "triggerid"]
        variables["alfred_workflow_keyword"] = triggerName
        let invocation = WorkflowInvocation(
            workflowID: workflow.id,
            inputID: trigger.id,
            keyword: triggerName,
            argument: argument,
            variables: variables
        )
        let running = workflow
        let allWorkflows = editor?.editWorkflows ?? [running]
        Task {
            let state = await WorkflowRuntime.engine(for: running, workflows: allWorkflows).run(invocation: invocation)
            await MainActor.run {
                self.recordWorkflowDebugLogs(state.logs, workflowID: running.id, query: argument)
                self.editor?.editApplyEffects(state.effects)
                self.editor?.editSetDebugLine(state.logs.last.map { "\($0.title): \($0.detail)" } ?? "Workflow finished")
            }
        }
        return nil
    }

    func performScriptSearch(query: String, show: Bool) -> String? {
        editor?.editSearch(query: query, show: show)
        return nil
    }

    func performScriptRunTrigger(name: String, workflow: String, argument: String) -> String? {
        let trigger = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let workflowName = workflow.trimmingCharacters(in: .whitespacesAndNewlines)
        if trigger.isEmpty { return "A trigger name is required." }
        if workflowName.isEmpty { return "A workflow is required." }
        return runExternalTrigger(workflowID: workflowName, triggerID: trigger, argument: argument)
    }

    func showSnippetBrowser() {
        editor?.editShowSnippets()
    }

    private func mutateWorkflowGraph(_ actionName: String, _ body: (inout Workflow) -> Void) {
        guard let editor, let workflowID = editor.editWorkflowID else { return }
        var workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        let previousObjects = workflows[index].objects
        let previousConnections = workflows[index].connections
        body(&workflows[index])
        guard workflows[index].objects != previousObjects || workflows[index].connections != previousConnections else { return }
        editor.editWorkflows = workflows
        if editor.editConfigPresented {
            editor.editGraphChanged()
            return
        }
        registerGraphUndo(workflowID: workflowID, objects: previousObjects, connections: previousConnections, actionName: actionName)
        editor.editGraphChanged()
    }

    /// Live drag update. The gesture calls `noteGraphUndo` once when it ends.
    private func mutateFocused(_ body: (inout Workflow) -> Void) {
        guard let editor, let workflowID = editor.editWorkflowID else { return }
        var workflows = editor.editWorkflows
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else { return }
        body(&workflows[index])
        editor.editWorkflows = workflows
    }

    private func registerGraphUndo(workflowID: UUID, objects: [WorkflowObject], connections: [WorkflowConnection], actionName: String) {
        let manager = workflowUndoManager
        manager.registerUndo(withTarget: self) { target in
            MainActor.assumeIsolated {
                target.replaceWorkflowGraph(workflowID: workflowID, objects: objects, connections: connections, actionName: actionName)
            }
        }
        if !manager.isUndoing && !manager.isRedoing {
            manager.setActionName(actionName)
        }
        workflowUndoGeneration &+= 1
    }

    private func presentationWithObjectRerun(_ presentation: WorkflowViewPresentation) -> WorkflowViewPresentation {
        guard case .text(var state) = presentation, state.rerun <= 0,
              let workflow = editor?.editWorkflows.first(where: { $0.id == state.workflowID }),
              let object = workflow.object(id: state.objectID),
              let rerun = object.config["rerun"]?.doubleValue, rerun > 0 else { return presentation }
        state.rerun = rerun
        return .text(state)
    }

    private func armWorkflowViewRerun() {
        workflowViewRerun?.cancel()
        workflowViewRerun = nil
        workflowViewRerunDeadline = nil
        guard case .text(let state) = activeWorkflowView, state.rerun > 0 else { return }
        let interval = state.rerun
        workflowViewRerunDeadline = Date().addingTimeInterval(interval)
        workflowViewRerun = Task { [weak self] in
            while !Task.isCancelled {
                let wait = await MainActor.run { () -> Double in
                    guard let self, case .text(let current) = self.activeWorkflowView else { return 0 }
                    return current.rerun
                }
                if wait <= 0 || Task.isCancelled { return }
                do {
                    try await Task.sleep(for: .seconds(wait))
                } catch {
                    return
                }
                if Task.isCancelled { return }
                await self?.reloadActiveTextView(manual: false)
                await MainActor.run {
                    guard let self, case .text(let current) = self.activeWorkflowView, current.rerun > 0 else { return }
                    self.workflowViewRerunDeadline = Date().addingTimeInterval(current.rerun)
                }
            }
        }
    }

    private func reloadActiveTextView(manual: Bool) async {
        let snapshot: WorkflowTextViewState? = await MainActor.run {
            guard case .text(let state) = self.activeWorkflowView else { return nil }
            self.workflowViewRefreshing = true
            return state
        }
        guard let snapshot else { return }
        let updated = await refreshedTextView(snapshot)
        await MainActor.run {
            self.workflowViewRefreshing = false
            guard case .text(let current) = self.activeWorkflowView, current.objectID == snapshot.objectID else { return }
            self.activeWorkflowView = .text(updated)
            if manual { self.armWorkflowViewRerun() }
        }
    }

    private func refreshedTextView(_ state: WorkflowTextViewState) async -> WorkflowTextViewState {
        let context: (Workflow, WorkflowObject)? = await MainActor.run {
            guard let workflow = self.editor?.editWorkflows.first(where: { $0.id == state.workflowID }),
                  let object = workflow.object(id: state.objectID) else { return nil }
            return (workflow, object)
        }
        guard let (workflow, object) = context else { return reloadTextFile(state) }
        let script = object.script.trimmingCharacters(in: .whitespacesAndNewlines)
        let scriptFile = object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines)
        if !script.isEmpty || !scriptFile.isEmpty {
            let engine = WorkflowRuntime.engine(for: workflow)
            let request = engine.scriptRequest(for: object, arguments: [state.query], variables: state.variables, keyword: workflow.keyword)
            let output = await engine.runner.run(request)
            let stdout = output.stdout.trimmingCharacters(in: .newlines)
            if stdout.isEmpty { return state }
            return applyingScriptOutput(stdout, to: state)
        }
        if !state.inputFile.isEmpty { return reloadTextFile(state, workflowRoot: workflow.rootPath) }
        let root = workflow.rootPath.map { URL(fileURLWithPath: $0, isDirectory: true) }
        let expanded = WorkflowTemplate.expand(object.config[string: "text"], query: state.query, variables: state.variables, rootURL: root)
        var copy = state
        if !expanded.isEmpty { copy.text = expanded }
        return copy
    }

    private func reloadTextFile(_ state: WorkflowTextViewState, workflowRoot: String? = nil) -> WorkflowTextViewState {
        let expanded = (state.inputFile as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return state }
        let path: String
        if expanded.hasPrefix("/") {
            path = expanded
        } else if let workflowRoot, !workflowRoot.isEmpty {
            path = URL(fileURLWithPath: workflowRoot, isDirectory: true).appendingPathComponent(expanded).path
        } else {
            path = expanded
        }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return state }
        var copy = state
        copy.text = text
        return copy
    }

    private func applyingScriptOutput(_ stdout: String, to state: WorkflowTextViewState) -> WorkflowTextViewState {
        var copy = state
        if let data = stdout.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           json["response"] != nil || json["rerun"] != nil || json["footer"] != nil || json["variables"] != nil {
            if let response = json["response"] {
                copy.text = workflowJSONString(response)
            }
            if let footer = json["footer"] as? String { copy.footer = footer }
            if let rerun = json["rerun"] as? Double {
                copy.rerun = rerun
            } else if let rerun = json["rerun"] as? Int {
                copy.rerun = Double(rerun)
            } else if let rerun = json["rerun"] as? NSNumber {
                copy.rerun = rerun.doubleValue
            }
            if let vars = json["variables"] as? [String: Any] {
                for (key, value) in vars {
                    copy.variables[key] = workflowJSONString(value)
                }
            }
            return copy
        }
        copy.text = stdout
        return copy
    }

    private func workflowJSONString(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return String(describing: value)
    }

    private func dispatchKeyCombo(keyCode: Int, modifiers: UInt, keyChar: String, count: Int) {
        guard AXIsProcessTrusted() else {
            noteWorkflowEffectError(
                "Dispatch Key Combo needs Accessibility permission. Enable Jfred in System Settings → Privacy & Security → Accessibility, then run the workflow again.",
                title: "Dispatch Key Combo"
            )
            return
        }
        let repeats = max(1, count)
        if activeWorkflowView == nil {
            let previousPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
            editor?.editActivatePreviousApp()
            Task { @MainActor in
                await self.waitForKeyTarget(previousPID: previousPID)
                self.postKeyCombo(keyCode: keyCode, modifiers: modifiers, keyChar: keyChar, count: repeats)
            }
            return
        }
        postKeyCombo(keyCode: keyCode, modifiers: modifiers, keyChar: keyChar, count: repeats)
    }

    /// Gives the previous app time to become key. Returns early once it is frontmost, otherwise waits ~80ms.
    private func waitForKeyTarget(previousPID: pid_t?) async {
        let deadline = Date().addingTimeInterval(0.08)
        while Date() < deadline {
            if let previousPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != previousPID {
                try? await Task.sleep(for: .milliseconds(20))
                return
            }
            try? await Task.sleep(for: .milliseconds(15))
        }
    }

    private func postKeyCombo(keyCode: Int, modifiers: UInt, keyChar: String, count: Int) {
        guard let plan = KeyComboPosting.plan(keyCode: keyCode, modifiers: modifiers, keyChar: keyChar) else { return }
        let source = CGEventSource(stateID: .hidSystemState)
        let key = CGKeyCode(truncatingIfNeeded: plan.virtualKey)
        let flags = eventFlags(for: modifiers)
        for _ in 0..<count {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { continue }
            down.flags = flags
            up.flags = flags
            if plan.injectUnicode {
                let units = Array(keyChar.utf16)
                units.withUnsafeBufferPointer { buffer in
                    if let base = buffer.baseAddress {
                        down.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: base)
                    }
                }
            }
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }

    private func eventFlags(for modifiers: UInt) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers & Hotkey.command != 0 { flags.insert(.maskCommand) }
        if modifiers & Hotkey.shift != 0 { flags.insert(.maskShift) }
        if modifiers & Hotkey.option != 0 { flags.insert(.maskAlternate) }
        if modifiers & Hotkey.control != 0 { flags.insert(.maskControl) }
        return flags
    }

    private func noteWorkflowEffectError(_ message: String, title: String) {
        let id = editor?.editWorkflowID ?? UUID()
        let entry = WorkflowDebugEntry(
            workflowID: id,
            objectID: id,
            objectTitle: title,
            message: message,
            query: editor?.editDebugQuery ?? "",
            variables: [:]
        )
        workflowDebugEntries.append(entry)
        workflowDebugLogs.append(entry.formatted)
        editor?.editAppendDebugLine(entry.formatted)
        editor?.editSetDebugLine(message)
    }

    private func workflowMatching(_ identifier: String) -> Workflow? {
        let needle = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty, let workflows = editor?.editWorkflows else { return nil }
        if let uuid = UUID(uuidString: needle), let found = workflows.first(where: { $0.id == uuid }) {
            return found
        }
        if let found = workflows.first(where: { $0.bundleID.caseInsensitiveCompare(needle) == .orderedSame }) {
            return found
        }
        return workflows.first { $0.name.compare(needle, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
    }

    private func externalTrigger(_ workflow: Workflow, named needle: String) -> WorkflowObject? {
        let name = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let triggers = workflow.objects.filter { $0.kind == .externalTriggerInput }
        if let exact = triggers.first(where: { object in
            object.config[string: "triggerid"] == name
                || object.config[string: "triggername"] == name
                || object.config[string: "name"] == name
                || object.title == name
        }) {
            return exact
        }
        return triggers.first { object in
            object.config[string: "triggerid"].caseInsensitiveCompare(name) == .orderedSame
                || object.config[string: "triggername"].caseInsensitiveCompare(name) == .orderedSame
                || object.config[string: "name"].caseInsensitiveCompare(name) == .orderedSame
                || object.title.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    @discardableResult
    private func openWorkflowArgument(_ arg: String) -> Bool {
        let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https" || scheme == "file" || scheme == "mailto" {
            NSWorkspace.shared.open(url)
            return true
        }
        let path = (trimmed as NSString).expandingTildeInPath
        if path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
            return true
        }
        return false
    }
}
