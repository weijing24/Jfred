import AppKit
import Foundation
import JfredCore
import UniformTypeIdentifiers

/// Side effects of a file action. The live type talks to Finder and the
/// pasteboard; tests record the call and leave the disk alone.
@MainActor
protocol FileActionPerforming: AnyObject {
    func showPackageContents(_ path: String)
    func openWith(_ paths: [String])
    func reveal(_ paths: [String])
    func getInfo(_ paths: [String])
    func transfer(_ paths: [String], move: Bool, replace: Bool)
    func trash(_ paths: [String])
    func browseEnclosing(_ path: String)
    func openTerminal(at path: String)
    func copyPaths(_ paths: [String])
    func copyFiles(_ paths: [String])
    func recentDocuments(appAt path: String) -> [RecentDocuments.Item]
}

/// Buffer timeout, multi-file path choice, and whether an action clears the buffer.
enum FileBufferRules {
    static func paths(buffer: [SearchResult], payload: String, action: FileActionID) -> [String] {
        switch action {
        case .recentDocuments, .showPackageContents, .open, .browseFolder:
            return split(payload)
        default:
            let buffered = buffer.map(\.payload).filter { $0.hasPrefix("/") }
            if !buffered.isEmpty { return buffered }
            return split(payload)
        }
    }

    static func split(_ payload: String) -> [String] {
        payload.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix("/") }
    }

    static func isExpired(lastUsed: Date?, now: Date, timeoutMinutes: Int, enabled: Bool, isEmpty: Bool) -> Bool {
        guard enabled, !isEmpty, let lastUsed else { return false }
        let timeout = TimeInterval(max(1, timeoutMinutes) * 60)
        return now.timeIntervalSince(lastUsed) >= timeout
    }

    /// Single-item inspection/open and launcher browsing do not consume the multi-file buffer.
    static func shouldClear(after action: FileActionID, preference: Bool) -> Bool {
        guard preference else { return false }
        switch action {
        case .open, .recentDocuments, .browseFolder, .showPackageContents:
            return false
        default:
            return true
        }
    }
}

/// Action panel, file buffer, universal-action rows and multi-file execution.
@MainActor
@Observable
final class UniversalActionsCoordinator {
    var actionPanelVisible = false
    var actionIndex = 0
    var launcherActions: [LauncherAction] = []
    var fileBuffer: [SearchResult] = []

    @ObservationIgnored private var actionRoot: [LauncherAction] = []
    @ObservationIgnored private var actionDrilled = false
    @ObservationIgnored var fileBufferLastUsed: Date?
    @ObservationIgnored var fileActions: any FileActionPerforming
    @ObservationIgnored weak var host: UniversalActionsHost?
    @ObservationIgnored var clock: @MainActor () -> Date = { Date() }

    init(fileActions: any FileActionPerforming = LiveFileActionPerformer()) {
        self.fileActions = fileActions
    }

    func showActions() {
        guard let host, host.uaResults.indices.contains(host.uaSelection) else { return }
        let item = host.uaResults[host.uaSelection]
        var actions = actions(for: item)
        if host.uaPreferences.uaSortByUsage, item.kind != "app" {
            let knowledge = host.uaKnowledge
            actions.sort { lhs, rhs in
                let left = Int(knowledge["ua.\(lhs.kind.rawValue)"] ?? "") ?? 0
                let right = Int(knowledge["ua.\(rhs.kind.rawValue)"] ?? "") ?? 0
                return left > right
            }
        }
        guard !actions.isEmpty else { return }
        actionDrilled = false
        actionRoot = actions
        launcherActions = actions
        actionPanelVisible = true
        actionIndex = 0
        host.uaLayout()
    }

    func contextActions(for item: SearchResult) -> [LauncherAction] {
        actions(for: item)
    }

    func performContext(_ action: LauncherAction, at index: Int) {
        guard let host, host.uaResults.indices.contains(index) else { return }
        host.uaSelection = index
        launcherActions = [action]
        actionRoot = [action]
        actionDrilled = false
        actionIndex = 0
        actionPanelVisible = true
        commitAction(at: 0)
    }

    func closeActions() {
        guard actionPanelVisible else { return }
        actionPanelVisible = false
        actionDrilled = false
        actionIndex = 0
        host?.uaLayout()
    }

    /// Hides the panel without asking the launcher to layout. Used when the
    /// launcher itself is appearing or disappearing.
    func resetActionPanel() {
        actionPanelVisible = false
        actionDrilled = false
    }

    func backActions() {
        guard actionDrilled else {
            closeActions()
            return
        }
        actionDrilled = false
        launcherActions = actionRoot
        actionIndex = 0
        host?.uaLayout()
    }

    func moveAction(_ delta: Int) {
        guard actionPanelVisible, !launcherActions.isEmpty else { return }
        actionIndex = (actionIndex + delta + launcherActions.count) % launcherActions.count
    }

    func commitAction(at index: Int? = nil) {
        let index = index ?? actionIndex
        guard let host, actionPanelVisible, launcherActions.indices.contains(index), host.uaResults.indices.contains(host.uaSelection) else { return }
        let item = host.uaResults[host.uaSelection]
        let action = launcherActions[index]
        switch action.kind {
        case .recentDocuments:
            noteActionUse(FileActionID.recentDocuments.rawValue)
            showRecentDocuments(item.payload)
            return
        case .unavailable:
            return
        case .openPath:
            noteActionUse("openPath")
            let path = action.argument
            closeActions()
            host.uaOpenFile(path)
            return
        default:
            break
        }
        if item.kind == "app", let fileAction = action.fileActionID {
            closeActions()
            perform(fileAction: fileAction, on: item)
            return
        }
        noteActionUse(action.kind.rawValue)
        let value = item.payload.isEmpty ? item.title : item.payload
        closeActions()
        switch action.kind {
        case .open:
            host.uaRun(item, forced: "primary")
        case .reveal:
            host.uaReveal(item)
            host.uaHideLauncher(reactivate: false)
        case .copyPath:
            let paths = FileBufferRules.split(value)
            if paths.isEmpty { fileActions.copyPaths([value]) } else { fileActions.copyPaths(paths) }
        case .copyName:
            host.uaWriteClipboard(item.title)
            host.uaHideLauncher(reactivate: false)
        case .copyValue:
            host.uaWriteClipboard(item.kind == "snippet" ? host.uaSnippetPlainText(item) : value)
            host.uaHideLauncher(reactivate: false)
        case .openBrowser:
            if let url = URL(string: value) { host.uaOpenURL(url) }
            host.uaHideLauncher(reactivate: false)
        case .quickLook:
            host.uaQuickLook()
        case .largeType:
            host.uaLargeType()
        case .pasteClipboard:
            if let clip = host.uaClip(id: item.payload) { host.uaPasteClipboard(clip) }
        case .pasteValue:
            if item.kind == "snippet" {
                host.uaPasteSnippet(item)
            } else {
                host.uaPasteText(value)
            }
        case .searchWeb:
            let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            if let url = URL(string: "https://www.google.com/search?q=\(encoded)") {
                host.uaOpenURL(url)
            }
            host.uaHideLauncher(reactivate: false)
        case .workflowUniversal:
            host.uaRunWorkflow(payloadText: action.argument)
        case .recentDocuments, .showPackageContents, .openWith, .getInfo, .copyTo, .moveTo, .delete, .copyReplacing, .moveReplacing, .browseFolder, .openTerminal, .copyFile, .openPath, .unavailable:
            break
        }
    }

    func perform(fileAction: FileActionID, on item: SearchResult) {
        let paths = FileBufferRules.paths(buffer: fileBuffer, payload: item.payload, action: fileAction)
        guard let path = paths.first else { return }
        noteActionUse(fileAction.rawValue)
        switch fileAction {
        case .recentDocuments:
            showRecentDocuments(path)
        case .showPackageContents:
            fileActions.showPackageContents(path)
        case .open:
            host?.uaRun(item, forced: "primary")
        case .openWith:
            fileActions.openWith(paths)
        case .reveal:
            fileActions.reveal(paths)
            host?.uaHideLauncher(reactivate: false)
        case .getInfo:
            fileActions.getInfo(paths)
        case .copyTo:
            fileActions.transfer(paths, move: false, replace: false)
        case .moveTo:
            fileActions.transfer(paths, move: true, replace: false)
        case .delete:
            fileActions.trash(paths)
        case .copyReplacing:
            fileActions.transfer(paths, move: false, replace: true)
        case .moveReplacing:
            fileActions.transfer(paths, move: true, replace: true)
        case .browseFolder:
            fileActions.browseEnclosing(path)
        case .openTerminal:
            fileActions.openTerminal(at: path)
        case .copyPath:
            fileActions.copyPaths(paths)
        case .copyFile:
            fileActions.copyFiles(paths)
        }
        if FileBufferRules.shouldClear(after: fileAction, preference: host?.uaPreferences.fileClearBufferAfterAction ?? false) {
            clearFileBuffer()
        }
    }

    func actions(for item: SearchResult) -> [LauncherAction] {
        let appActions = FileActions.items(kind: item.kind, path: item.payload).map { action in
            launcherAction(for: action, result: item)
        }
        let workflowActions = workflowUniversalActions(for: item)
        if !appActions.isEmpty { return appActions + workflowActions }
        var actions: [LauncherAction] = []
        switch item.kind {
        case "app", "file", "place":
            actions.append(LauncherAction(kind: .open, title: "Open", subtitle: item.title, symbol: "arrow.up.forward.app"))
            if item.payload.hasPrefix("/") {
                actions.append(LauncherAction(kind: .reveal, title: "Reveal in Finder", subtitle: item.payload, symbol: "folder"))
                actions.append(LauncherAction(kind: .copyPath, title: "Copy Path", subtitle: item.payload, symbol: "doc.on.doc"))
                actions.append(LauncherAction(kind: .quickLook, title: "Quick Look", subtitle: "Preview the selected item", symbol: "eye"))
            }
            actions.append(LauncherAction(kind: .copyName, title: "Copy Name", subtitle: item.title, symbol: "textformat"))
            actions.append(LauncherAction(kind: .largeType, title: "Large Type", subtitle: item.title, symbol: "textformat.size"))
        case "url":
            actions.append(LauncherAction(kind: .open, title: "Open URL", subtitle: item.payload, symbol: "safari"))
            actions.append(LauncherAction(kind: .openBrowser, title: "Open in Default Browser", subtitle: item.payload, symbol: "globe"))
            actions.append(LauncherAction(kind: .copyValue, title: "Copy URL", subtitle: item.payload, symbol: "doc.on.doc"))
            actions.append(LauncherAction(kind: .largeType, title: "Large Type", subtitle: item.title, symbol: "textformat.size"))
        case "clipboard":
            actions.append(LauncherAction(kind: .pasteClipboard, title: "Paste", subtitle: item.title, symbol: "doc.on.clipboard"))
            actions.append(LauncherAction(kind: .copyName, title: "Copy", subtitle: item.title, symbol: "doc.on.doc"))
            actions.append(LauncherAction(kind: .largeType, title: "Large Type", subtitle: item.title, symbol: "textformat.size"))
        case "text":
            actions.append(LauncherAction(kind: .copyValue, title: "Copy", subtitle: item.title, symbol: "doc.on.doc"))
            actions.append(LauncherAction(kind: .largeType, title: "Large Type", subtitle: item.title, symbol: "textformat.size"))
            if let url = URL(string: item.payload), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                actions.append(LauncherAction(kind: .openBrowser, title: "Open as URL", subtitle: item.payload, symbol: "safari"))
            } else {
                actions.append(LauncherAction(kind: .searchWeb, title: "Search the Web", subtitle: "Google", symbol: "magnifyingglass"))
            }
        default:
            if item.kind == "calculation" || item.kind == "copy" || item.kind == "snippet" {
                actions.append(LauncherAction(kind: .pasteValue, title: "Paste", subtitle: item.title, symbol: "doc.on.clipboard"))
                actions.append(LauncherAction(kind: .copyValue, title: "Copy", subtitle: item.title, symbol: "doc.on.doc"))
            } else {
                actions.append(LauncherAction(kind: .open, title: "Run", subtitle: item.title, symbol: "return"))
                actions.append(LauncherAction(kind: .copyName, title: "Copy", subtitle: item.title, symbol: "doc.on.doc"))
            }
            actions.append(LauncherAction(kind: .largeType, title: "Large Type", subtitle: item.title, symbol: "textformat.size"))
        }
        actions.append(contentsOf: workflowActions)
        return actions
    }

    func addBuffer(_ item: SearchResult, enabled: Bool) {
        guard enabled, item.kind == "file" || item.kind == "app" else { return }
        if !fileBuffer.contains(where: { $0.id == item.id }) { fileBuffer.append(item) }
        fileBufferLastUsed = clock()
    }

    func removeBufferedFile(id: String) {
        fileBuffer.removeAll { $0.id == id }
        fileBufferLastUsed = fileBuffer.isEmpty ? nil : clock()
    }

    func clearFileBuffer() {
        fileBuffer = []
        fileBufferLastUsed = nil
    }

    func replaceFileBuffer(_ items: [SearchResult]) {
        fileBuffer = items
        fileBufferLastUsed = items.isEmpty ? nil : clock()
    }

    func pruneFileBuffer(enabled: Bool, timeoutMinutes: Int, now: Date? = nil) {
        let stamp = now ?? clock()
        guard FileBufferRules.isExpired(
            lastUsed: fileBufferLastUsed,
            now: stamp,
            timeoutMinutes: timeoutMinutes,
            enabled: enabled,
            isEmpty: fileBuffer.isEmpty
        ) else { return }
        clearFileBuffer()
    }

    func bufferedFilePaths(fallback payload: String) -> [String] {
        let buffered = fileBuffer.map(\.payload).filter { $0.hasPrefix("/") }
        if !buffered.isEmpty { return buffered }
        return FileBufferRules.split(payload)
    }

    private func workflowUniversalActions(for item: SearchResult) -> [LauncherAction] {
        guard let host else { return [] }
        let (kind, values) = universalInput(for: item)
        guard !values.isEmpty else { return [] }
        let hits = WorkflowEngine.matchingUniversalActions(workflows: host.uaWorkflows, inputKind: kind, itemCount: values.count)
        return hits.compactMap { hit in
            let name = hit.object.universalActionConfig?.name
            let title = (name?.isEmpty == false ? name! : hit.object.title)
            let shown = title.isEmpty ? hit.workflow.name : title
            let invocation = WorkflowInvocation(
                workflowID: hit.workflow.id,
                inputID: hit.object.id,
                keyword: "",
                argument: values.joined(separator: "\n"),
                variables: hit.workflow.resolvedVariables
            )
            guard let json = WorkflowRunPayload(invocation: invocation).json else { return nil }
            return LauncherAction(kind: .workflowUniversal, title: shown, subtitle: hit.workflow.name, symbol: "bolt.fill", argument: json)
        }
    }

    private func universalInput(for item: SearchResult) -> (WorkflowUniversalInputKind, [String]) {
        switch item.kind {
        case "file", "folder", "app":
            return (.file, bufferedFilePaths(fallback: item.payload).filter { $0.hasPrefix("/") })
        case "url":
            return (.url, item.payload.isEmpty ? [] : [item.payload])
        default:
            let text = item.payload.isEmpty ? item.title : item.payload
            if let url = URL(string: text), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" || scheme == "file" {
                return scheme == "file" ? (.file, [url.path]) : (.url, [text])
            }
            return (.text, text.isEmpty ? [] : [text])
        }
    }

    private func launcherAction(for action: FileActionItem, result: SearchResult) -> LauncherAction {
        let subtitle: String
        switch action.id {
        case .reveal, .copyPath, .copyFile:
            subtitle = result.payload
        case .open:
            subtitle = result.title
        default:
            subtitle = action.subtitle
        }
        return LauncherAction(kind: action.id.actionKind, title: action.title, subtitle: subtitle, symbol: action.id.symbol)
    }

    private func noteActionUse(_ key: String) {
        guard let host else { return }
        var knowledge = host.uaKnowledge
        knowledge["ua.\(key)"] = String((Int(knowledge["ua.\(key)"] ?? "") ?? 0) + 1)
        host.uaKnowledge = knowledge
        host.uaScheduleSave()
    }

    private func showRecentDocuments(_ path: String) {
        let documents = fileActions.recentDocuments(appAt: path)
        if documents.isEmpty {
            launcherActions = [LauncherAction(kind: .unavailable, title: "No Recent Documents", subtitle: "Show recent documents for application", symbol: "doc")]
        } else {
            launcherActions = documents.map { document in
                LauncherAction(kind: .openPath, title: document.name, subtitle: document.path, symbol: "doc", argument: document.path)
            }
        }
        actionDrilled = true
        actionIndex = 0
        actionPanelVisible = true
        host?.uaLayout()
    }
}

@MainActor
protocol UniversalActionsHost: AnyObject {
    var uaPreferences: Preferences { get }
    var uaWorkflows: [Workflow] { get }
    var uaKnowledge: [String: String] { get set }
    var uaResults: [SearchResult] { get }
    var uaSelection: Int { get set }
    func uaScheduleSave()
    func uaLayout()
    func uaRun(_ item: SearchResult, forced: String)
    func uaReveal(_ item: SearchResult)
    func uaHideLauncher(reactivate: Bool)
    func uaQuickLook()
    func uaLargeType()
    func uaPasteClipboard(_ clip: ClipItem)
    func uaPasteSnippet(_ item: SearchResult)
    func uaPasteText(_ text: String)
    func uaWriteClipboard(_ text: String)
    func uaSnippetPlainText(_ item: SearchResult) -> String
    func uaOpenURL(_ url: URL)
    func uaRunWorkflow(payloadText: String)
    func uaOpenFile(_ path: String)
    func uaClip(id: String) -> ClipItem?
}

/// Finder, Workspace and pasteboard implementation of `FileActionPerforming`.
@MainActor
final class LiveFileActionPerformer: FileActionPerforming {
    struct Services {
        var escapePathForTerminal: () -> Bool = { false }
        var hideLauncher: (Bool) -> Void = { _ in }
        var resignDialog: () -> Void = {}
        var writeClipboard: (String) -> Void = { _ in }
        var browse: (String) -> Void = { _ in }
        var runTerminal: (String) -> Void = { _ in }
    }

    var services = Services()

    func showPackageContents(_ path: String) {
        let contents = URL(fileURLWithPath: path).appendingPathComponent("Contents", isDirectory: true)
        services.hideLauncher(false)
        guard FileManager.default.fileExists(atPath: contents.path) else { return }
        NSWorkspace.shared.open(contents)
    }

    func openWith(_ paths: [String]) {
        let urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Open"
        panel.message = "Choose an application."
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if let appType = UTType(filenameExtension: "app") {
            panel.allowedContentTypes = [appType]
        }
        services.resignDialog()
        guard panel.runModal() == .OK, let app = panel.url else { return }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(urls, withApplicationAt: app, configuration: config)
    }

    func reveal(_ paths: [String]) {
        let urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func getInfo(_ paths: [String]) {
        services.hideLauncher(false)
        for path in paths where path.hasPrefix("/") {
            let quoted = Self.appleString(path)
            let script = """
            tell application "Finder"
              activate
              open information window of (POSIX file \(quoted) as alias)
            end tell
            """
            CommandQueue.run { _ = Shell.osascript(script) }
        }
    }

    func transfer(_ paths: [String], move: Bool, replace: Bool) {
        let sources = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
        guard !sources.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = move ? "Move" : "Copy"
        panel.message = replace
            ? "Choose a folder. An existing item with the same name is replaced."
            : (move ? "Choose a folder to move into." : "Choose a folder to copy into.")
        services.resignDialog()
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        for source in sources {
            let destination = folder.appendingPathComponent(source.lastPathComponent)
            if destination.standardizedFileURL.path == source.standardizedFileURL.path { continue }
            let exists = FileManager.default.fileExists(atPath: destination.path)
            if exists, !replace {
                let alert = NSAlert()
                alert.messageText = "\(source.lastPathComponent) already exists"
                alert.informativeText = destination.path
                alert.addButton(withTitle: "OK")
                alert.runModal()
                continue
            }
            let destinationName = source.lastPathComponent
            Task.detached {
                do {
                    if exists { try FileManager.default.removeItem(at: destination) }
                    if move {
                        try FileManager.default.moveItem(at: source, to: destination)
                    } else {
                        try FileManager.default.copyItem(at: source, to: destination)
                    }
                } catch {
                    let message = error.localizedDescription
                    await MainActor.run {
                        let alert = NSAlert()
                        alert.messageText = "Couldn't \(move ? "move" : "copy") \(destinationName)"
                        alert.informativeText = message
                        alert.runModal()
                    }
                }
            }
        }
    }

    func trash(_ paths: [String]) {
        let urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) }
        guard let first = urls.first else { return }
        let alert = NSAlert()
        if urls.count == 1 {
            alert.messageText = "Move “\(first.lastPathComponent)” to the Trash?"
            alert.informativeText = first.path
        } else {
            alert.messageText = "Move \(urls.count) items to the Trash?"
            alert.informativeText = urls.map(\.path).joined(separator: "\n")
        }
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        services.resignDialog()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for url in urls {
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }

    func browseEnclosing(_ path: String) {
        let parent = (path as NSString).deletingLastPathComponent
        guard parent.hasPrefix("/") else { return }
        services.browse(parent.hasSuffix("/") ? parent : parent + "/")
    }

    func openTerminal(at path: String) {
        let folder = (path as NSString).deletingLastPathComponent
        guard folder.hasPrefix("/") else { return }
        let quoted = "'" + folder.replacingOccurrences(of: "'", with: "'\\''") + "'"
        services.hideLauncher(false)
        services.runTerminal("cd \(quoted)")
    }

    func copyPaths(_ paths: [String]) {
        let escape = services.escapePathForTerminal()
        let text = paths.map { path -> String in
            if escape {
                return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
            }
            return path
        }.joined(separator: "\n")
        services.writeClipboard(text)
        services.hideLauncher(false)
    }

    func copyFiles(_ paths: [String]) {
        let urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0) as NSURL }
        guard !urls.isEmpty else { return }
        let board = NSPasteboard.general
        board.clearContents()
        board.writeObjects(urls)
        services.hideLauncher(false)
    }

    func recentDocuments(appAt path: String) -> [RecentDocuments.Item] {
        RecentDocuments.urls(forAppAt: path)
    }

    private static func appleString(_ text: String) -> String {
        let clean = text.replacingOccurrences(of: "\n", with: "").replacingOccurrences(of: "\r", with: "")
        let escaped = clean
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
