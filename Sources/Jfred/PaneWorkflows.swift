import AppKit
import SwiftUI
import JfredCore
import UniformTypeIdentifiers

func artworkPath(from ref: WorkflowIconRef) -> String? {
    switch ref {
    case .image(let path):
        return path
    default:
        return nil
    }
}

func workflowArtworkPath(_ workflow: Workflow) -> String? {
    artworkPath(from: workflow.resolvedIcon())
}

func objectArtworkPath(_ object: WorkflowObject, workflow: Workflow?) -> String? {
    guard let workflow else { return nil }
    let configured = object.config[string: "icon"]
    if !configured.isEmpty {
        if let path = artworkPath(from: WorkflowIcon.resolve(
            path: configured,
            workflowRoot: workflow.rootPath,
            workflowSymbol: workflow.symbol,
            objectUID: object.alfredUID
        )) {
            return path
        }
    }
    return artworkPath(from: workflow.resolvedIcon(objectUID: object.alfredUID))
}

/// Renders a workflow or object artwork icon via `IconCache` without doing
/// synchronous disk decodes inside SwiftUI `body`.
struct WorkflowArtworkIcon<Fallback: View>: View {
    var path: String?
    var side: CGFloat
    var cornerRadius: CGFloat
    @ViewBuilder var fallback: () -> Fallback

    @State private var loaded: NSImage?
    @State private var loadedKey: String?

    private var currentRequest: IconCache.Request? {
        guard let path, !path.isEmpty else { return nil }
        return IconCache.Request(path: path, style: .artwork, pointSide: IconCache.bucketSide(side))
    }

    var body: some View {
        let image = currentImage
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: side, height: side)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            } else {
                fallback()
            }
        }
        .task(id: currentRequest) {
            guard let request = currentRequest else {
                loaded = nil
                loadedKey = nil
                return
            }
            if let cached = IconCache.shared.image(for: request) {
                loaded = cached
                loadedKey = request.key
                return
            }
            let targetKey = request.key
            _ = IconCache.shared.image(for: request, priority: .high) { image in
                guard currentRequest?.key == targetKey else { return }
                loaded = image
                loadedKey = targetKey
            }
        }
    }

    private var currentImage: NSImage? {
        guard let request = currentRequest else { return nil }
        if loadedKey == request.key, let loaded { return loaded }
        return IconCache.shared.image(for: request)
    }
}

struct WorkflowsPane: View {
    var model: AppModel
    @Environment(\.workflowPalette) private var palette

    @State private var dropTargeted = false

    private var visible: [Workflow] {
        let query = model.workflowFilter.trimmingCharacters(in: .whitespaces)
        return model.workflows.filter { workflow in
            if model.hideDisabledWorkflows && !workflow.enabled { return false }
            if query.isEmpty { return true }
            return workflow.name.localizedCaseInsensitiveContains(query)
                || workflow.keyword.localizedCaseInsensitiveContains(query)
                || workflow.author.localizedCaseInsensitiveContains(query)
                || workflow.bundleID.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            if let id = model.selectedWorkflow, model.workflows.contains(where: { $0.id == id }) {
                WorkflowEditor(model: model, workflowID: id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyState
            }
        }
        .sheet(isPresented: model.bind(\.showTemplates)) { templateSheet }
        .background(palette.canvas)
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: handleWorkflowDrop)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(Color.accentColor, lineWidth: 3)
                    .padding(3)
                    .allowsHitTesting(false)
            }
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondary)
                ZStack(alignment: .leading) {
                    if model.workflowFilter.isEmpty {
                        Text("Filter").font(.system(size: 12)).foregroundStyle(palette.secondary)
                    }
                    TextField("", text: model.bind(\.workflowFilter))
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(palette.primary)
                }
                Menu {
                    workflowGearMenu
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11))
                        .foregroundStyle(palette.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Workflow options")
            }
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(palette.filterFill))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(palette.filterStroke, lineWidth: 1))
            .padding(.horizontal, 8)
            .padding(.top, 8)
            .padding(.bottom, 6)

            if !model.workflowImportStatus.isEmpty {
                Text(model.workflowImportStatus)
                    .font(.system(size: 10.5))
                    .foregroundStyle(model.workflowImportStatus.hasPrefix("Could not") ? Color.orange : palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }
            if !model.workflowHotkeyWarnings.isEmpty {
                Text(model.workflowHotkeyWarnings.joined(separator: "\n"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 4)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(visible) { workflow in
                        workflowRow(workflow)
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                Button("Browse Gallery") {
                    if let url = URL(string: "https://alfred.app/") { NSWorkspace.shared.open(url) }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .padding(.horizontal, 6)
                .frame(height: 24)
                Button("Help") { model.section = .help }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .padding(.horizontal, 6)
                Spacer()
                Button {
                    chooseWorkflowToImport()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Import a workflow")
                Menu {
                    Button("New Workflow") { model.beginWorkflowEdit(blank()) }
                    Button("New from Template…") { model.showTemplates = true }
                    Divider()
                    Button("Import Workflow…") { chooseWorkflowToImport() }
                } label: {
                    Text("+")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .help("Add or import a workflow")
                Button("−") {
                    guard let id = model.selectedWorkflow else { return }
                    model.removeWorkflow(id)
                }
                .buttonStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .frame(width: 24)
            }
            .foregroundStyle(palette.primary)
            .padding(.horizontal, 6)
            .frame(height: 32)
            .background(palette.footer)
            .overlay(alignment: .top) { Rectangle().fill(palette.footerHairline).frame(height: 1) }
        }
        .frame(width: 253)
        .background(palette.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(palette.hairline).frame(width: 1) }
    }

    private func workflowRow(_ workflow: Workflow) -> some View {
        Button {
            if model.editingWorkflowID != nil { model.saveWorkflowEdit() }
            model.beginWorkflowEdit(workflow)
            model.selectedWorkflowObject = workflow.searchInputs.first?.id
        } label: {
            HStack(spacing: 8) {
                WorkflowArtworkIcon(path: workflowArtworkPath(workflow), side: 28, cornerRadius: 6) {
                    Image(systemName: workflow.symbol)
                        .font(.system(size: 12))
                        .frame(width: 28, height: 28)
                        .background(RoundedRectangle(cornerRadius: 6).fill(tintColor(workflow.tint)))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(workflow.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(workflow.isMissingBundle ? "Missing on disk" : (workflow.author.isEmpty ? "by You" : "by \(workflow.author)"))
                        .font(.system(size: 10.5))
                        .foregroundStyle(workflow.isMissingBundle ? Color.orange.opacity(0.95) : palette.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40, alignment: .leading)
            .foregroundStyle(palette.primary)
            .opacity(workflow.enabled ? 1 : 0.45)
            .saturation(workflow.enabled ? 1 : 0.2)
            .background {
                if model.selectedWorkflow == workflow.id {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.selectedRow)
                        .padding(.horizontal, 6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { workflowMenu(workflow) }
    }

    @ViewBuilder
    private func workflowMenu(_ workflow: Workflow) -> some View {
        Toggle("Enabled", isOn: model.bindWorkflow(workflow.id, \.enabled, default: false))
        Divider()
        Button("Configure…") { model.beginWorkflowEdit(workflow) }
        Button("Show in Finder") {
            guard let directory = model.workflowDirectory(workflow) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([directory])
        }
        .disabled(model.workflowDirectory(workflow) == nil)
        Button("Open in Terminal") {
            guard let directory = model.workflowDirectory(workflow) else { return }
            if let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") {
                NSWorkspace.shared.open([directory], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
            }
        }
        .disabled(model.workflowDirectory(workflow) == nil)
        Divider()
        Button("Duplicate") { model.duplicateWorkflow(workflow.id) }
        Button("Export Workflow…") { export(workflow, metadataOnly: false) }
        Button("Export Metadata…") { export(workflow, metadataOnly: true) }
        Button("Reload Workflows") { model.reloadWorkflowsFromAlfred() }
        Divider()
        Button("Import Workflow…") { chooseWorkflowToImport() }
        Button("Import from Alfred Library…") { model.importAlfredLibrary() }
        Button("Delete", role: .destructive) {
            model.removeWorkflow(workflow.id)
        }
    }

    @ViewBuilder
    private var workflowGearMenu: some View {
        Button("Import Workflow…") { chooseWorkflowToImport() }
        Button("Import from Alfred Library…") { model.importAlfredLibrary() }
        Divider()
        Button("Reload from Disk") { model.reloadWorkflowsFromAlfred() }
        Button("Reveal Workflows Folder") { model.revealImportedWorkflowsFolder() }
        Divider()
        Button("Export Selected…") {
            guard let id = model.selectedWorkflow, let workflow = model.workflows.first(where: { $0.id == id }) else { return }
            export(workflow, metadataOnly: false)
        }
        .disabled(model.selectedWorkflow == nil)
        Toggle("Hide Disabled Workflows", isOn: model.bind(\.hideDisabledWorkflows))
    }

    private func chooseWorkflowToImport() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsOtherFileTypes = true
        panel.treatsFilePackagesAsDirectories = false
        panel.title = "Import Alfred Workflow"
        panel.message = "Choose a .alfredworkflow file."
        panel.prompt = "Import"
        panel.allowedContentTypes = WorkflowImportPanel.allowedTypes
        presentFilePanel(panel) { url in
            if !WorkflowPackage.isImportableFile(url) && url.pathExtension.lowercased() != "zip" {
                let message = "Could not import \(url.lastPathComponent). It is not an Alfred workflow."
                model.workflowImportStatus = message
                model.presentWorkflowImportAlert(title: "Workflow import failed", message: message)
                return
            }
            model.importWorkflow(at: url)
        }
    }

    private func presentFilePanel(_ panel: NSSavePanel, onOK: @escaping (URL) -> Void) {
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            panel.level = .modalPanel
            let window = NSApp.windows.first(where: { $0.identifier?.rawValue == "preferences" })
            window?.makeKeyAndOrderFront(nil)
            let handle: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let url = panel.url else { return }
                onOK(url)
            }
            if let window, window.isVisible {
                panel.beginSheetModal(for: window, completionHandler: handle)
            } else {
                handle(panel.runModal())
            }
        }
    }

    private func handleWorkflowDrop(_ providers: [NSItemProvider]) -> Bool {
        let importable = providers.filter { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
        }
        guard !importable.isEmpty else { return false }
        for provider in importable {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                DispatchQueue.main.async {
                    if WorkflowPackage.isImportableFile(url) {
                        model.importWorkflow(at: url)
                    } else {
                        let message = "Could not import \(url.lastPathComponent). It is not an Alfred workflow."
                        model.workflowImportStatus = message
                        model.presentWorkflowImportAlert(title: "Workflow import failed", message: message)
                    }
                }
            }
        }
        return true
    }

    private func export(_ workflow: Workflow, metadataOnly: Bool) {
        let panel = NSSavePanel()
        let base = workflow.name.replacingOccurrences(of: "/", with: "-")
        if metadataOnly {
            panel.nameFieldStringValue = base + " Metadata.json"
            panel.allowedContentTypes = [.json]
        } else {
            panel.nameFieldStringValue = base + ".alfredworkflow"
            var types: [UTType] = []
            if let type = UTType("com.runningwithcrayons.alfred.workflow") {
                types.append(type)
            }
            if let type = UTType(filenameExtension: "alfredworkflow"), !types.contains(type) {
                types.append(type)
            }
            if types.isEmpty == false {
                panel.allowedContentTypes = types
            }
        }
        presentFilePanel(panel) { url in
            writeExportedWorkflow(workflow, metadataOnly: metadataOnly, to: url)
        }
    }

    private func writeExportedWorkflow(_ workflow: Workflow, metadataOnly: Bool, to url: URL) {
        if metadataOnly {
            let metadata: [String: Any] = [
                "name": workflow.name,
                "bundleid": workflow.bundleID,
                "keyword": workflow.keyword,
                "author": workflow.author,
                "version": workflow.version,
                "description": workflow.details,
                "website": workflow.website,
                "objects": workflow.objects.count,
                "connections": workflow.connections.count,
            ]
            guard let data = try? JSONSerialization.data(withJSONObject: metadata, options: [.prettyPrinted, .sortedKeys]) else {
                let message = "Could not export metadata for \(workflow.name)."
                model.workflowImportStatus = message
                model.presentWorkflowImportAlert(title: "Workflow export failed", message: message)
                return
            }
            do {
                try data.write(to: url, options: .atomic)
                model.workflowImportStatus = "Exported metadata for \(workflow.name)."
            } catch {
                let message = "Could not write \(url.lastPathComponent)."
                model.workflowImportStatus = message
                model.presentWorkflowImportAlert(title: "Workflow export failed", message: message)
            }
            return
        }

        let destination = url.pathExtension.lowercased() == "alfredworkflow" ? url : url.appendingPathExtension("alfredworkflow")
        do {
            try WorkflowPackage.export(workflow: workflow, directory: model.workflowDirectory(workflow), to: destination)
            model.workflowImportStatus = "Exported \(workflow.name)."
        } catch let error as WorkflowPackage.ExportError {
            let message = "Could not export \(workflow.name). \(error.errorDescription)"
            model.workflowImportStatus = message
            model.presentWorkflowImportAlert(title: "Workflow export failed", message: message)
        } catch {
            let message = "Could not export \(workflow.name)."
            model.workflowImportStatus = message
            model.presentWorkflowImportAlert(title: "Workflow export failed", message: message)
        }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 12) {
                card("sparkles", "Browse Gallery", "Browse community workflows, then import a workflow package.") {
                    if let url = URL(string: "https://alfred.app/") { NSWorkspace.shared.open(url) }
                }
                card("book", "Getting Started Guide", "Learn how objects, connections and variables fit together.") { model.section = .help }
                card("point.3.connected.trianglepath.dotted", "Create a Workflow", "Start with a Keyword and build a graph of actions.") { model.beginWorkflowEdit(blank()) }
                card("square.on.square", "Create from a Template", "Start with a Script Filter, a web search or a shell action.") { model.showTemplates = true }
                card("square.and.arrow.down", "Import a Workflow", "Choose a workflow package, or drag one onto this pane.") { chooseWorkflowToImport() }
            }
            .frame(maxWidth: 650)
            .padding(40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ symbol: String, _ title: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 34, weight: .light))
                    .frame(width: 70)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.primary)
                    Text(text).font(.system(size: 12)).foregroundStyle(palette.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
            .frame(height: 90)
            .background(RoundedRectangle(cornerRadius: JfredMetrics.cardRadius, style: .continuous).fill(palette.elevated))
            .overlay(RoundedRectangle(cornerRadius: JfredMetrics.cardRadius, style: .continuous).stroke(palette.hairline))
        }
        .buttonStyle(.plain)
    }

    private func blank() -> Workflow {
        Workflow(name: "Untitled Workflow", keyword: "do", author: "You", symbol: "bolt.fill", tint: "561D7E", actions: [
            WorkflowAction(kind: .copy, value: "{query}")
        ])
    }

    private var templateSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Templates").font(.title3)
            Text("Each template is a real object graph you can edit and extend.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            template("Script Filter", "A script returns JSON results; Enter runs the connected action.", .scriptFilter)
            template("Web Search", "Keyword opens a URL with the typed query.", .openURL)
            template("Shell Script", "Keyword runs a shell command with the query.", .runScript)
            template("List Filter", "A static list filtered by Alfred-style matching.", .listFilter)
            Button("Close") { model.showTemplates = false }
        }
        .padding(20)
        .frame(width: 500)
    }

    private func template(_ name: String, _ detail: String, _ kind: WorkflowObjectKind) -> some View {
        Button {
            let workflow = makeTemplate(name: name, kind: kind)
            model.showTemplates = false
            model.beginWorkflowEdit(workflow)
            model.selectedWorkflowObject = workflow.searchInputs.first?.id
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func makeTemplate(name: String, kind: WorkflowObjectKind) -> Workflow {
        let keywordObject: WorkflowObject
        let action: WorkflowObject
        switch kind {
        case .scriptFilter:
            keywordObject = WorkflowObject(kind: .scriptFilter, config: [
                "keyword": .string("demo"),
                "title": .string("Demo..."),
                "subtext": .string("Script Filter"),
                "script": .string("""
                cat <<'JSON'
                {"items":[
                  {"title":"First result","subtitle":"Press Enter","arg":"first"},
                  {"title":"Second result","subtitle":"Press Enter","arg":"second"}
                ]}
                JSON
                """),
                "type": .integer(0),
                "scriptargtype": .integer(1),
                "withspace": .boolean(true),
            ])
            action = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])
        case .openURL:
            keywordObject = WorkflowObject(kind: .keyword, config: ["keyword": .string("web"), "withspace": .boolean(true)])
            action = WorkflowObject(kind: .openURL, config: ["url": .string("https://www.google.com/search?q={query}")])
        case .listFilter:
            keywordObject = WorkflowObject(kind: .listFilter, config: [
                "keyword": .string("pick"),
                "withspace": .boolean(true),
                "items": .string("""
                [{"title":"Red","subtitle":"A colour","arg":"red"},{"title":"Green","subtitle":"A colour","arg":"green"},{"title":"Blue","subtitle":"A colour","arg":"blue"}]
                """),
            ])
            action = WorkflowObject(kind: .clipboard, config: ["clipboardtext": .string("{query}")])
        default:
            keywordObject = WorkflowObject(kind: .keyword, config: ["keyword": .string("run"), "withspace": .boolean(true)])
            action = WorkflowObject(kind: .runScript, config: [
                "script": .string("echo \"query: {query}\""),
                "type": .integer(0),
                "scriptargtype": .integer(0),
            ])
        }
        let workflow = Workflow(
            name: name,
            author: "You",
            symbol: kind.symbol,
            tint: "561D7E",
            enabled: true,
            builtin: nil,
            objects: [keywordObject, action],
            connections: [WorkflowConnection(source: keywordObject.id, destination: action.id)]
        )
        return workflow
    }

    private func tintColor(_ tint: String) -> Color {
        Color(hex: UInt32(tint, radix: 16) ?? 0x561D7E)
    }
}

struct WorkflowEditor: View {
    var model: AppModel
    var workflowID: UUID
    @Environment(\.workflowPalette) private var palette

    private var workflow: Workflow? {
        model.workflows.first { $0.id == workflowID }
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                WorkflowCanvasView(model: model, workflowID: workflowID)
                WorkflowDebuggerView(model: model, workflowID: workflowID)
            }
            if model.workflowPaletteVisible {
                WorkflowPaletteView(model: model)
            }
        }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 520, maxHeight: .infinity)
        .background(palette.canvas)
        .onAppear {
            if model.selectedWorkflowObject == nil {
                let first = workflow?.searchInputs.first?.id
                model.selectedWorkflowObject = first
                model.selectedWorkflowObjectIDs = Set(first.map { [$0] } ?? [])
            }
        }
        .sheet(isPresented: model.bind(\.workflowConfigPresented)) {
            WorkflowConfigSheet(model: model, workflowID: workflowID)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            WorkflowArtworkIcon(path: workflow.flatMap(workflowArtworkPath), side: 38, cornerRadius: 8) {
                Image(systemName: workflow?.symbol ?? "bolt.fill")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tintColor))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text((workflow?.name ?? "Workflow") + (workflow?.enabled == false ? " - disabled" : ""))
                    .font(.system(size: 15.5, weight: .semibold))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                HStack(spacing: 8) {
                    Button("Configure Workflow...") {
                        model.openWorkflowConfig(showsWorkflow: true)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.configureText)
                    .padding(.horizontal, 8)
                    .frame(height: 20)
                    .contentShape(Rectangle())
                    .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(palette.configureFill))
                    Text(workflow?.details.isEmpty == false ? workflow!.details : "Workflow \(workflow?.version ?? "")")
                        .font(.system(size: 10.5))
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 13) {
                headerButton("keyboard") { model.openWorkflowMetadata() }
                    .help("Workflow hotkey and details")
                headerButton("square.and.arrow.up") { exportCurrentWorkflow() }
                    .help("Export")
                headerButton("ladybug", active: model.debuggerVisible) { model.debuggerVisible.toggle() }
                    .help("Debugger")
                headerButton("list.bullet.rectangle", active: model.workflowPaletteVisible) { model.workflowPaletteVisible.toggle() }
                    .help("Objects palette")
                Menu {
                    Button("Workflow Details...") { model.openWorkflowMetadata() }
                    Button("Duplicate Workflow") { model.duplicateWorkflow(workflowID) }
                    Button("Reload Workflows") { model.reloadWorkflowsFromAlfred() }
                    Divider()
                    Button("Delete Workflow", role: .destructive) {
                        model.removeWorkflow(workflowID)
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14))
                        .foregroundStyle(palette.headerIcon)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 18)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
        .background(palette.header)
    }

    private func headerButton(_ symbol: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: active ? .semibold : .regular))
                .foregroundStyle(active ? (palette.isDark ? Color.white : Color.accentColor) : palette.headerIcon)
                .frame(width: 22, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? (palette.isDark ? Color.white.opacity(0.12) : Color.accentColor.opacity(0.14)) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var tintColor: Color {
        Color(hex: UInt32(workflow?.tint ?? "561D7E", radix: 16) ?? 0x561D7E)
    }

    private func exportCurrentWorkflow() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (workflow?.name ?? "Workflow").replacingOccurrences(of: "/", with: "-") + ".jfred-workflow.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let workflow else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(workflow) else { return }
        try? data.write(to: url, options: .atomic)
    }

}

private enum WorkflowImportPanel {
    static var allowedTypes: [UTType] {
        var types: [UTType] = [.zip]
        if let type = UTType("com.runningwithcrayons.alfred.workflow") {
            types.insert(type, at: 0)
        }
        if let type = UTType(filenameExtension: "alfredworkflow") {
            types.insert(type, at: 0)
        }
        return types
    }
}
