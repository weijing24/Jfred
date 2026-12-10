import AppKit
import SwiftUI
import JfredCore
import UniformTypeIdentifiers

struct ScriptFilePreview: NSViewRepresentable {
    var text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = Self.fill
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        configure(textView)
        textView.string = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        scroll.backgroundColor = Self.fill
        guard let textView = scroll.documentView as? NSTextView else { return }
        configure(textView)
        if textView.string != text { textView.string = text }
    }

    private func configure(_ textView: NSTextView) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.textColor = .secondaryLabelColor
        textView.backgroundColor = Self.fill
        textView.drawsBackground = true
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
    }

    private static let fill = NSColor(white: 0.94, alpha: 1)
}

struct WorkflowConfigSheet: View {
    var model: AppModel
    var workflowID: UUID
    @Environment(\.workflowPalette) private var palette

    private var workflow: Workflow? {
        model.workflows.first { $0.id == workflowID }
    }

    private var selectedObject: WorkflowObject? {
        guard let id = model.selectedWorkflowObject else { return nil }
        return workflow?.object(id: id)
    }

    var body: some View {
        Group {
            if model.workflowConfigEditsMetadata {
                metadataSheet
            } else if model.workflowConfigShowsWorkflow {
                if workflow?.userConfigurationFields.isEmpty == false {
                    WorkflowUserConfigSheet(model: model, workflowID: workflowID)
                } else {
                    noConfigurationSheet
                }
            } else if let object = selectedObject {
                objectSheet(object)
            } else {
                metadataSheet
            }
        }
    }

    private var noConfigurationSheet: some View {
        VStack(spacing: 14) {
            if let workflow, let icon = workflowIconImage(workflow) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 34))
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 12).fill(palette.iconWell))
            }
            Text("No Workflow Configuration")
                .font(.system(size: 15, weight: .semibold))
            Text("There is no User Configuration or\nReadme prepared for this workflow.")
                .font(.system(size: 11.5))
                .multilineTextAlignment(.center)
            Text("Workflows can be set up to have easy configuration for users of the workflow, including a custom configuration UI.")
                .font(.system(size: 11.5))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Close") { model.dismissWorkflowConfig() }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x1FB6D1)))
                .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 320, height: 360)
        .background(palette.sidebar)
        .foregroundStyle(palette.primary)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .presentationBackground(palette.sidebar)
    }

    private var metadataSheet: some View {
        VStack(spacing: 0) {
            ScrollView { workflowInspector.padding(20) }
            sheetFooter(help: nil)
        }
        .frame(width: 620, height: 680)
        .background(palette.sidebar)
        .foregroundStyle(palette.primary)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .presentationBackground(palette.sidebar)
    }

    @ViewBuilder
    private func objectSheet(_ object: WorkflowObject) -> some View {
        if object.kind == .universalAction {
            configuredSheet(width: 640, height: 520, object: object) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        universalActionForm(object)
                        connectionEditor(object)
                    }
                    .padding(20)
                }
            }
        } else if object.kind == .hotkey {
            configuredSheet(width: 560, height: 640, object: object) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HotkeyTriggerForm(model: model, workflowID: workflowID, objectID: object.id)
                        connectionEditor(object)
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                }
            }
        } else {
            configuredSheet(width: 720, height: 680, object: object) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if object.kind.isSearchInput {
                            HStack(spacing: 12) {
                                field("Keyword", model.bindWorkflowString(workflowID, object.id, "keyword"))
                                field("Placeholder Title", model.bindWorkflowString(workflowID, object.id, "title"))
                            }
                            HStack(spacing: 12) {
                                field("Placeholder Subtext", model.bindWorkflowString(workflowID, object.id, "subtext"))
                                Toggle("Keyword requires a space", isOn: model.bindWorkflowBool(workflowID, object.id, "withspace", default: true))
                                    .toggleStyle(.checkbox)
                            }
                        }
                        if object.kind == .scriptFilter || object.kind == .runScript || object.kind == .appleScript {
                            scriptForm(object)
                        } else {
                            objectFields(object)
                        }
                        connectionEditor(object)
                    }
                    .padding(20)
                }
            }
        }
    }

    private func configuredSheet<Content: View>(width: CGFloat, height: CGFloat, object: WorkflowObject, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            content()
            sheetFooter(help: object)
        }
        .frame(width: width, height: height)
        .background(palette.sidebar)
        .foregroundStyle(palette.primary)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .presentationBackground(palette.sidebar)
    }

    private func sheetFooter(help object: WorkflowObject?) -> some View {
        HStack(spacing: 10) {
            Button { model.section = .help } label: { Image(systemName: "questionmark.circle") }
                .buttonStyle(.plain)
                .help("Help")
            if object != nil, let directory = workflowDirectory {
                Button { NSWorkspace.shared.open(directory) } label: { Image(systemName: "folder") }
                    .buttonStyle(.plain)
                    .help("Open workflow folder")
            }
            Spacer()
            Button("Cancel") { model.cancelWorkflowConfig() }
                .frame(width: 80)
            Button("Save") { model.saveWorkflowConfig() }
                .frame(width: 80)
                .keyboardShortcut(.defaultAction)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(palette.footer)
        .overlay(alignment: .top) { Rectangle().fill(palette.hairline).frame(height: 1) }
    }

    private var workflowDirectory: URL? {
        guard let workflow, let root = workflow.rootPath else { return nil }
        return URL(fileURLWithPath: root, isDirectory: true)
    }

    @ViewBuilder
    private var workflowInspector: some View {
        Text("Details, variables and hotkey. Select an object to edit its configuration.")
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
        field("Name", model.bindWorkflow(workflowID, \.name, default: ""))
        Toggle("Enabled", isOn: model.bindWorkflow(workflowID, \.enabled, default: true))
            .toggleStyle(.switch)
            .controlSize(.small)
        field("Keyword", model.bindWorkflow(workflowID, \.keyword, default: ""))
        field("Author", model.bindWorkflow(workflowID, \.author, default: ""))
        field("Description", model.bindWorkflow(workflowID, \.details, default: ""))
        field("SF Symbol", model.bindWorkflow(workflowID, \.symbol, default: "puzzlepiece.extension"))
        field("Tint (hex)", model.bindWorkflow(workflowID, \.tint, default: "561D7E"))
        field("Category", model.bindWorkflow(workflowID, \.category, default: "Uncategorised"))
        field("Website", model.bindWorkflow(workflowID, \.website, default: ""))
        field("Version", model.bindWorkflow(workflowID, \.version, default: "1.0"))
        VStack(alignment: .leading, spacing: 3) {
            Text("Workflow Variables").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            Text("One key=value per line; available as {var:key} and as environment variables.")
                .font(.system(size: 9)).foregroundStyle(.secondary)
            TextEditor(text: model.bindWorkflowVariables(workflowID))
                .font(.system(size: 10, design: .monospaced))
                .frame(height: 70)
                .padding(3)
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white))
        }
        VStack(alignment: .leading, spacing: 3) {
            Text("Hotkey").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                ZStack {
                    if let hotkey = workflow?.hotkey {
                        HotkeyGlyphs(hotkey: hotkey, prominent: false)
                    } else {
                        Text("Click to record").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    HotkeyCapture(
                        onSet: { code, flags in model.setWorkflowHotkey(workflowID, keyCode: code, modifiers: flags) },
                        onFocus: { focused in
                            if focused { HotkeyCenter.shared.suspend() } else { model.applyHotkeys() }
                        }
                    )
                }
                .frame(width: 145, height: 24)
                .padding(.horizontal, 5)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                if workflow?.hotkey != nil {
                    Button("Clear") { model.clearWorkflowHotkey(workflowID) }.controlSize(.small)
                }
            }
        }
        if let workflow, !workflow.website.isEmpty, let url = URL(string: workflow.website) {
            Button("Open Website") { NSWorkspace.shared.open(url) }.controlSize(.small)
        }
        if let workflow, let bundle = workflow.builtin {
            Text("Imported from Alfred · \(bundle)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func scriptForm(_ object: WorkflowObject) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text("Language:").font(.system(size: 11.5)).frame(width: 64, alignment: .trailing)
                Picker("", selection: model.bindWorkflowInt(workflowID, object.id, "type", default: 0)) {
                    Text("Bash").tag(0)
                    Text("PHP").tag(1)
                    Text("Ruby").tag(2)
                    Text("Python").tag(3)
                    Text("Perl").tag(4)
                    Text("Zsh").tag(5)
                    Text("AppleScript").tag(6)
                    Text("Swift").tag(7)
                    Text("External Script").tag(8)
                }
                .labelsHidden()
                .frame(width: 160)
                Picker("", selection: model.bindWorkflowInt(workflowID, object.id, "scriptargtype", default: 0)) {
                    Text("with input as {query}").tag(0)
                    Text("with input as argv").tag(1)
                }
                .labelsHidden()
                .frame(width: 180)
                if object.kind == .runScript {
                    Picker("", selection: concurrencyBinding(object)) {
                        Text("Sequentially").tag(0)
                        Text("Concurrently").tag(1)
                    }
                    .labelsHidden()
                    .frame(width: 135)
                }
                Spacer(minLength: 0)
            }
            let hasScriptFile = !object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || object.scriptType == 8
            if hasScriptFile {
                scriptFilePreview(object)
            } else {
                HStack(alignment: .top, spacing: 10) {
                    Text("Script:").font(.system(size: 11.5)).frame(width: 64, alignment: .trailing).padding(.top, 2)
                    TextEditor(text: model.bindWorkflowString(workflowID, object.id, "script"))
                        .font(.system(size: 11, design: .monospaced))
                        .frame(minHeight: 220)
                        .padding(3)
                        .scrollContentBackground(.hidden)
                        .background(RoundedRectangle(cornerRadius: 3).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.18)))
                }
            }
            if object.kind == .scriptFilter {
                Toggle("Alfred filters results", isOn: model.bindWorkflowBool(workflowID, object.id, "alfredfiltersresults"))
                    .toggleStyle(.checkbox)
                if object.filtersResults { matchModePicker(object).frame(width: 280) }
                Picker("Argument requirement", selection: model.bindWorkflowInt(workflowID, object.id, "argumenttype", default: 0)) {
                    Text("Optional").tag(0)
                    Text("Required").tag(1)
                    Text("No argument").tag(2)
                }
                .frame(width: 320)
            }
            Text("Environment includes alfred_workflow_* and workflow variables. Relative paths start at the workflow folder.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func scriptFilePreview(_ object: WorkflowObject) -> some View {
        let url = resolvedScriptFileURL(object)
        HStack(spacing: 8) {
            Text("Script File:").font(.system(size: 11.5)).frame(width: 78, alignment: .trailing)
            TextField("Script file", text: model.bindWorkflowString(workflowID, object.id, "scriptfile"))
                .textFieldStyle(.roundedBorder)
            Button("Open File") { if let url { NSWorkspace.shared.open(url) } }
                .disabled(url == nil)
        }
        Text(object.scriptArgumentType == 1 ? "The input is passed to the script as argv." : "The {query} placeholder is replaced with the input.")
            .font(.system(size: 10.5))
            .foregroundStyle(.secondary)
        ScriptFilePreview(text: scriptFileContents(at: url))
            .frame(minHeight: 220)
    }

    private func resolvedScriptFileURL(_ object: WorkflowObject) -> URL? {
        let raw = object.scriptFile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let expanded = (raw as NSString).expandingTildeInPath
        let url: URL
        if expanded.hasPrefix("/") {
            url = URL(fileURLWithPath: expanded)
        } else if let directory = workflowDirectory {
            url = directory.appendingPathComponent(expanded)
        } else {
            return nil
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { return nil }
        return url
    }

    private func scriptFileContents(at url: URL?) -> String {
        guard let url, let data = try? Data(contentsOf: url) else { return "" }
        if let text = String(data: data, encoding: .utf8) { return text }
        return String(data: data, encoding: .utf16) ?? ""
    }

    private func concurrencyBinding(_ object: WorkflowObject) -> Binding<Int> {
        let binding = model.bindWorkflowBool(workflowID, object.id, "concurrently")
        return Binding(get: { binding.wrappedValue ? 1 : 0 }, set: { binding.wrappedValue = ($0 == 1) })
    }

    @ViewBuilder
    private func objectFields(_ object: WorkflowObject) -> some View {
        switch object.kind {
        case .keyword, .listFilter, .externalTriggerInput:
            if object.kind == .listFilter {
                editor("Items JSON", model.bindWorkflowString(workflowID, object.id, "items"), height: 150)
            }
            if object.kind == .externalTriggerInput {
                field("Trigger ID", model.bindWorkflowString(workflowID, object.id, "triggerid"))
            }
        case .scriptFilter, .runScript, .appleScript:
            editor("Script", model.bindWorkflowString(workflowID, object.id, "script"), height: 170)
            field("Script file", model.bindWorkflowString(workflowID, object.id, "scriptfile"))
        case .openURL:
            field("URL", model.bindWorkflowString(workflowID, object.id, "url"))
        case .openFile, .revealFile:
            pathField("Path", model.bindWorkflowString(workflowID, object.id, "path"), directories: false)
        case .clipboard:
            field("Text", model.bindWorkflowString(workflowID, object.id, "clipboardtext"))
            Toggle("Auto-paste after copying", isOn: model.bindWorkflowBool(workflowID, object.id, "autopaste"))
                .toggleStyle(.checkbox)
        case .largeType, .speak:
            field("Text", model.bindWorkflowString(workflowID, object.id, "text"))
        case .notification:
            field("Title", model.bindWorkflowString(workflowID, object.id, "title"))
            field("Text", model.bindWorkflowString(workflowID, object.id, "text"))
        case .playSound:
            pathField("Sound file", model.bindWorkflowString(workflowID, object.id, "path"), directories: false)
        case .terminal:
            field("Command", model.bindWorkflowString(workflowID, object.id, "command"))
        case .argument:
            field("Argument", model.bindWorkflowString(workflowID, object.id, "argument"))
            Toggle("Pass through incoming argument", isOn: model.bindWorkflowBool(workflowID, object.id, "passthroughargument"))
                .toggleStyle(.checkbox)
            editor("Variables", model.bindWorkflowVariables(workflowID, object.id), height: 82)
        case .filter:
            field("Input", model.bindWorkflowString(workflowID, object.id, "inputstring"))
            field("Match", model.bindWorkflowString(workflowID, object.id, "matchstring"))
            matchModePicker(object)
        case .conditional:
            conditionalFields(object)
        case .delay:
            HStack {
                Text("Seconds").font(.system(size: 11))
                TextField("0.5", value: Binding(
                    get: { object.config["seconds"]?.doubleValue ?? 0.5 },
                    set: { model.setWorkflowDelay(object.id, $0) }
                ), format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 80)
            }
        case .debug:
            field("Text / template", model.bindWorkflowString(workflowID, object.id, "text"))
            Picker("Variables", selection: model.bindWorkflowInt(workflowID, object.id, "variablemode", default: 1)) {
                Text("None").tag(0)
                Text("Useful").tag(1)
                Text("All").tag(2)
            }
            .frame(width: 280)
            Text("Useful hides alfred_* variables. The message is a template and {query} is the current argument.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        case .writeFile:
            pathField("Path", model.bindWorkflowString(workflowID, object.id, "path"), directories: false)
            field("Content", model.bindWorkflowString(workflowID, object.id, "text"))
        case .hotkey, .universalAction:
            EmptyView()
        case .junction:
            Text("Passes its input to every connected object.").font(.system(size: 11)).foregroundStyle(.secondary)
        case .externalTrigger:
            field("Trigger ID", model.bindWorkflowString(workflowID, object.id, "triggerid"))
        case .automationTask:
            Text("Alfred Automation Task").font(.system(size: 12, weight: .semibold))
            Text(object.config[string: "taskuid"]).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
            Text("Jfred keeps this object in the graph. Alfred's private Automation Task runtime is not available.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        case .textView:
            editor("Text", model.bindWorkflowString(workflowID, object.id, "text"), height: 90)
            pathField("Input file", model.bindWorkflowString(workflowID, object.id, "inputfile"), directories: false)
            field("Footer", model.bindWorkflowString(workflowID, object.id, "footer"))
            Picker("Format", selection: model.bindWorkflowBool(workflowID, object.id, "markdown", default: true)) {
                Text("Markdown").tag(true)
                Text("Plain text").tag(false)
            }
            .pickerStyle(.segmented)
            .frame(width: 260)
            .onChange(of: object.config["markdown"]?.boolValue ?? true) { _, markdown in
                model.bindWorkflowString(workflowID, object.id, "format").wrappedValue = markdown ? "markdown" : "plain"
            }
            field("Rerun interval (seconds)", Binding(
                get: { object.config["rerun"].map { String($0.doubleValue ?? 0) } ?? "0" },
                set: { model.bindWorkflowNumber(workflowID, object.id, "rerun").wrappedValue = Double($0) ?? 0 }
            ))
        case .gridView:
            Stepper("Columns: \(max(1, object.config["columns"]?.intValue ?? 6))", value: model.bindWorkflowInt(workflowID, object.id, "columns", default: 6), in: 1...12)
            editor("Items JSON", model.bindWorkflowString(workflowID, object.id, "items"), height: 120)
            editor("Script", model.bindWorkflowString(workflowID, object.id, "script"), height: 80)
            pathField("Folder", model.bindWorkflowString(workflowID, object.id, "folder"), directories: true)
            field("Footer", model.bindWorkflowString(workflowID, object.id, "footer"))
        case .imageView:
            pathField("Path", model.bindWorkflowString(workflowID, object.id, "path"), directories: false)
            field("Title", model.bindWorkflowString(workflowID, object.id, "title"))
            field("Footer", model.bindWorkflowString(workflowID, object.id, "footer"))
        case .pdfView:
            pathField("Path", model.bindWorkflowString(workflowID, object.id, "path"), directories: false)
            Stepper("Page: \(max(1, object.config["page"]?.intValue ?? 1))", value: model.bindWorkflowInt(workflowID, object.id, "page", default: 1), in: 1...999)
            field("Footer", model.bindWorkflowString(workflowID, object.id, "footer"))
        case .replace:
            Picker("Mode", selection: model.bindWorkflowInt(workflowID, object.id, "replacemode", default: 0)) {
                Text("Plain text").tag(0)
                Text("Regular expression").tag(1)
            }
            .frame(width: 280)
            field("Find", model.bindWorkflowString(workflowID, object.id, "replacewhat"))
            field("Replace with", model.bindWorkflowString(workflowID, object.id, "replacewith"))
            Toggle("Case sensitive", isOn: model.bindWorkflowBool(workflowID, object.id, "casesensitive", default: true))
                .toggleStyle(.checkbox)
        case .transform:
            Picker("Transform", selection: model.bindWorkflowInt(workflowID, object.id, "mode", default: 0)) {
                Text("Trim").tag(0)
                Text("Uppercase").tag(1)
                Text("Lowercase").tag(2)
                Text("Capitalize").tag(3)
                Text("Strip diacritics").tag(4)
                Text("Strip non-alphanumeric").tag(5)
                Text("Reverse").tag(6)
                Text("URL encode").tag(7)
                Text("URL decode").tag(8)
                Text("HTML/XML escape").tag(9)
            }
            .frame(width: 320)
        case .split:
            field("Delimiter", model.bindWorkflowString(workflowID, object.id, "delimiter"))
            Toggle("Trim whitespace", isOn: model.bindWorkflowBool(workflowID, object.id, "trim", default: true))
                .toggleStyle(.checkbox)
            Toggle("Discard empty pieces", isOn: model.bindWorkflowBool(workflowID, object.id, "discardempty", default: true))
                .toggleStyle(.checkbox)
            Picker("Output", selection: model.bindWorkflowInt(workflowID, object.id, "output", default: 0)) {
                Text("Arguments").tag(0)
                Text("Variables").tag(1)
            }
            .frame(width: 280)
            Text("Variables are named split1, split2, and so on. Arguments replace the downstream query.")
                .font(.system(size: 10)).foregroundStyle(.secondary)
        case .dispatchKeyCombo:
            dispatchForm(object)
        case .fileFilter:
            field("Keyword", model.bindWorkflowString(workflowID, object.id, "keyword"))
            Toggle("Require space", isOn: model.bindWorkflowBool(workflowID, object.id, "withspace", default: true))
                .toggleStyle(.checkbox)
            field("File types", model.bindWorkflowString(workflowID, object.id, "types"))
            field("Scopes", model.bindWorkflowString(workflowID, object.id, "scopes"))
        case .unknown:
            Text("This object type is preserved but not executable in Jfred.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func dispatchForm(_ object: WorkflowObject) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Record").font(.system(size: 11)).frame(width: 64, alignment: .trailing)
                ZStack {
                    let code = object.config["keycode"]?.intValue ?? 0
                    let modifiers = UInt(object.config["keymod"]?.intValue ?? 0)
                    if code != 0 {
                        HotkeyGlyphs(hotkey: Hotkey(keyCode: UInt16(code), modifiers: modifiers), prominent: false)
                    } else {
                        Text("Click to record").font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    HotkeyCapture(
                        onSet: { keyCode, flags in
                            model.bindWorkflowInt(workflowID, object.id, "keycode").wrappedValue = Int(keyCode)
                            model.bindWorkflowInt(workflowID, object.id, "keymod").wrappedValue = Int(flags)
                            model.bindWorkflowString(workflowID, object.id, "keychar").wrappedValue = keyDisplayName(keyCode)
                        },
                        onFocus: { focused in
                            if focused { HotkeyCenter.shared.suspend() } else { model.applyHotkeys() }
                        }
                    )
                }
                .frame(height: 26)
                .padding(.horizontal, 8)
                .background(RoundedRectangle(cornerRadius: 5).fill(palette.elevated))
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(palette.hairline, lineWidth: 1))
            }
            field("Key character", model.bindWorkflowString(workflowID, object.id, "keychar"))
            field("Key code", Binding(
                get: { String(object.config["keycode"]?.intValue ?? 0) },
                set: { model.bindWorkflowInt(workflowID, object.id, "keycode").wrappedValue = Int($0) ?? 0 }
            ))
            HStack(spacing: 12) {
                Text("Modifiers").font(.system(size: 11)).frame(width: 72, alignment: .trailing)
                Toggle("⌘", isOn: keyModifierBinding(object.id, bit: Hotkey.command)).toggleStyle(.checkbox)
                Toggle("⌥", isOn: keyModifierBinding(object.id, bit: Hotkey.option)).toggleStyle(.checkbox)
                Toggle("⌃", isOn: keyModifierBinding(object.id, bit: Hotkey.control)).toggleStyle(.checkbox)
                Toggle("⇧", isOn: keyModifierBinding(object.id, bit: Hotkey.shift)).toggleStyle(.checkbox)
            }
            Stepper("Count: \(max(1, object.config["count"]?.intValue ?? 1))", value: model.bindWorkflowInt(workflowID, object.id, "count", default: 1), in: 1...50)
        }
    }

    private func keyModifierBinding(_ objectID: UUID, bit: UInt) -> Binding<Bool> {
        Binding(
            get: {
                let mask = UInt(model.workflows.first { $0.id == workflowID }?.object(id: objectID)?.config["keymod"]?.intValue ?? 0)
                return mask & bit != 0
            },
            set: { on in
                var mask = UInt(model.workflows.first { $0.id == workflowID }?.object(id: objectID)?.config["keymod"]?.intValue ?? 0)
                if on { mask |= bit } else { mask &= ~bit }
                model.bindWorkflowInt(workflowID, objectID, "keymod").wrappedValue = Int(mask)
            }
        )
    }

    @ViewBuilder
    private func matchModePicker(_ object: WorkflowObject) -> some View {
        Picker("Match mode", selection: model.bindWorkflowInt(workflowID, object.id, "alfredfiltersresultsmatchmode", default: 0)) {
            Text("Exact from word start").tag(0)
            Text("Exact from start").tag(1)
            Text("Words, any order").tag(2)
            Text("Words, sequential").tag(3)
        }
        .font(.system(size: 11))
    }

    @ViewBuilder
    private func conditionalFields(_ object: WorkflowObject) -> some View {
        let conditions = object.config["conditions"]?.arrayValue ?? []
        if conditions.isEmpty {
            Text("No conditions. This object acts as a pass-through.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        } else {
            ForEach(Array(conditions.indices), id: \.self) { index in
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.workflowConditionLabel(workflowID, object.id, index))
                        .font(.system(size: 11, weight: .semibold))
                    TextField("Input", text: model.bindWorkflowConditionString(workflowID, object.id, index, "inputstring"))
                        .textFieldStyle(.roundedBorder)
                    TextField("Match", text: model.bindWorkflowConditionString(workflowID, object.id, index, "matchstring"))
                        .textFieldStyle(.roundedBorder)
                    Picker("Go to", selection: branchBinding(source: object.id, sourceOutputUID: conditions[index].objectValue?[string: "uid"] ?? "")) {
                        Text("None").tag(UUID?.none)
                        ForEach(destinations(for: object), id: \.id) { destination in
                            Text(destination.title).tag(Optional(destination.id))
                        }
                    }
                }
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 5).fill(.white))
            }
        }
    }

    @ViewBuilder
    private func connectionEditor(_ object: WorkflowObject) -> some View {
        Text("Connections").font(.system(size: 12, weight: .semibold))
        Picker(object.kind == .conditional ? "Otherwise" : "Next", selection: destinationBinding(source: object.id, modifiers: 0)) {
            Text("None").tag(UUID?.none)
            ForEach(destinations(for: object), id: \.id) { destination in
                Text(destination.title).tag(Optional(destination.id))
            }
        }
        if object.kind != .conditional {
            ForEach(modifierOptions, id: \.0) { modifier, label in
                Picker(label, selection: destinationBinding(source: object.id, modifiers: modifier)) {
                    Text("None").tag(UUID?.none)
                    ForEach(destinations(for: object), id: \.id) { destination in
                        Text(destination.title).tag(Optional(destination.id))
                    }
                }
            }
        }
    }

    private var modifierOptions: [(Int, String)] {
        [
            (Int(Hotkey.command), "⌘ Next"),
            (Int(Hotkey.option), "⌥ Next"),
            (Int(Hotkey.control), "⌃ Next"),
            (Int(Hotkey.shift), "⇧ Next"),
        ]
    }

    private func destinations(for object: WorkflowObject) -> [WorkflowObject] {
        (workflow?.objects ?? []).filter { $0.id != object.id }
    }

    private func destinationBinding(source: UUID, modifiers: Int) -> Binding<UUID?> {
        Binding(
            get: { model.workflowDestination(source: source, modifiers: modifiers) },
            set: { model.setWorkflowDestination(source: source, modifiers: modifiers, destination: $0) }
        )
    }

    private func branchBinding(source: UUID, sourceOutputUID: String) -> Binding<UUID?> {
        Binding(
            get: { model.workflowBranchDestination(source: source, sourceOutputUID: sourceOutputUID) },
            set: { model.setWorkflowBranchDestination(source: source, sourceOutputUID: sourceOutputUID, destination: $0) }
        )
    }

    private func field(_ title: String, _ binding: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            TextField(title, text: binding).textFieldStyle(.roundedBorder)
        }
    }

    private func editor(_ title: String, _ binding: Binding<String>, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            TextEditor(text: binding)
                .font(.system(size: 11, design: .monospaced))
                .frame(height: height)
                .padding(3)
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.12)))
        }
    }

    private func pathField(_ title: String, _ binding: Binding<String>, directories: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            HStack {
                TextField(title, text: binding).textFieldStyle(.roundedBorder)
                Button("Browse") { browse(into: binding, directories: directories) }
            }
        }
    }

    private func browse(into binding: Binding<String>, directories: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directories
        panel.canChooseDirectories = directories
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        binding.wrappedValue = url.path
    }

    private func universalActionForm(_ object: WorkflowObject) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 10) {
                field("Name", model.bindWorkflowString(workflowID, object.id, "name"))
                Text("The searchable name for the Universal Actions view.")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: 0x6E6E73))
                HStack(spacing: 10) {
                    Text("Show for:").frame(width: 72, alignment: .trailing)
                    Toggle("Files", isOn: model.bindWorkflowBool(workflowID, object.id, "acceptsfiles")).toggleStyle(.checkbox)
                    Toggle("URLs", isOn: model.bindWorkflowBool(workflowID, object.id, "acceptsurls")).toggleStyle(.checkbox)
                    Toggle("Text", isOn: model.bindWorkflowBool(workflowID, object.id, "acceptstext")).toggleStyle(.checkbox)
                }
                Picker("Input Arguments", selection: model.bindWorkflowInt(workflowID, object.id, "acceptsmulti")) {
                    ForEach(Array(WorkflowTriggerLabels.universalArgumentCounts.enumerated()), id: \.offset) { index, title in
                        Text(title).tag(index)
                    }
                }
                .frame(width: 320)
            }
            VStack(spacing: 6) {
                universalActionIconWell(object)
                Text("Drop an icon above.").font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 80)
            }
        }
    }

    private func universalActionIconWell(_ object: WorkflowObject) -> some View {
        let configured = object.config[string: "icon"]
        let image: NSImage? = {
            guard !configured.isEmpty, let workflow else { return nil }
            return artworkImage(from: WorkflowIcon.resolve(path: configured, workflowRoot: workflow.rootPath, workflowSymbol: workflow.symbol, objectUID: object.alfredUID))
        }()
        return ZStack {
            RoundedRectangle(cornerRadius: 4).fill(palette.elevated)
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit().padding(6)
            }
        }
        .frame(width: 70, height: 70)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.hairline))
        .onTapGesture { chooseUniversalActionIcon(object) }
        .onDrop(of: [.fileURL, .image], isTargeted: nil) { providers in
            loadUniversalActionIcon(object, providers)
            return true
        }
    }

    private func chooseUniversalActionIcon(_ object: WorkflowObject) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .icns]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.setWorkflowObjectIcon(workflowID, object.id, from: url)
    }

    private func loadUniversalActionIcon(_ object: WorkflowObject, _ providers: [NSItemProvider]) {
        guard let provider = providers.first else { return }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            let url: URL?
            if let item = item as? URL { url = item }
            else if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
            else { url = nil }
            guard let url else { return }
            DispatchQueue.main.async { model.setWorkflowObjectIcon(workflowID, object.id, from: url) }
        }
    }
}

struct WorkflowUserConfigSheet: View {
    var model: AppModel
    var workflowID: UUID
    @Environment(\.workflowPalette) private var palette
    @State private var values: [String: String] = [:]
    @State private var loaded = false

    private var workflow: Workflow? { model.workflows.first { $0.id == workflowID } }
    private var fields: [WorkflowUserConfigField] { workflow?.userConfigurationFields ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(workflow?.name ?? "Workflow Configuration")
                    .font(.system(size: 16, weight: .semibold))
                Text("Values are stored on the workflow and replace the defaults with the same name.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(fields) { field in
                        fieldView(field)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 12)
            }
            HStack {
                Button("Reset to Defaults") { reset() }
                Spacer()
                Button("Cancel") { model.dismissWorkflowConfig() }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .frame(height: 46)
            .background(palette.footer)
            .overlay(alignment: .top) { Rectangle().fill(palette.hairline).frame(height: 1) }
        }
        .frame(width: 520, height: 620)
        .background(palette.sidebar)
        .foregroundStyle(palette.primary)
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .presentationBackground(palette.sidebar)
        .onAppear {
            guard !loaded, let workflow else { return }
            loaded = true
            load(from: workflow)
        }
    }

    @ViewBuilder
    private func fieldView(_ field: WorkflowUserConfigField) -> some View {
        let title = field.label.isEmpty ? field.variable : field.label
        VStack(alignment: .leading, spacing: 4) {
            if field.type != .checkbox {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 12, weight: .semibold))
                    if field.required { Text("*").foregroundStyle(.red) }
                }
            }
            if !field.description.isEmpty {
                Text(field.description).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            control(field, title: title)
        }
    }

    @ViewBuilder
    private func control(_ field: WorkflowUserConfigField, title: String) -> some View {
        switch field.type {
        case .textfield:
            TextField(field.placeholder, text: textBinding(field))
                .textFieldStyle(.roundedBorder)
        case .textarea:
            TextEditor(text: textBinding(field))
                .font(.system(size: 12))
                .frame(height: max(72, CGFloat(field.verticalSize) * 18))
                .padding(4)
                .scrollContentBackground(.hidden)
                .background(RoundedRectangle(cornerRadius: 4).fill(.white))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.12)))
        case .checkbox:
            Toggle(isOn: checkboxBinding(field)) {
                HStack(spacing: 4) {
                    Text(field.checkboxText.isEmpty ? title : field.checkboxText)
                    if field.required { Text("*").foregroundStyle(.red) }
                }
            }
            .toggleStyle(.checkbox)
        case .popupbutton:
            let current = values[field.id] ?? ""
            let known = field.pairs.contains { $0.value == current }
            Picker(title, selection: textBinding(field)) {
                if !known {
                    Text(current.isEmpty ? "Select…" : current).tag(current)
                }
                ForEach(Array(field.pairs.enumerated()), id: \.offset) { _, pair in
                    Text(pair.label.isEmpty ? pair.value : pair.label).tag(pair.value)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 320, alignment: .leading)
        case .filepicker:
            HStack {
                TextField(field.placeholder.isEmpty ? "Path" : field.placeholder, text: textBinding(field))
                    .textFieldStyle(.roundedBorder)
                Button("Browse") { browse(field) }
            }
        case .slider:
            slider(field)
        }
    }

    private func slider(_ field: WorkflowUserConfigField) -> some View {
        let lower = min(field.minValue, field.maxValue)
        let upper = max(field.minValue, field.maxValue)
        let spanUpper = upper == lower ? lower + 1 : upper
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Slider(value: sliderBinding(field, lower: lower, upper: spanUpper), in: lower...spanUpper)
                Text(values[field.id] ?? numberString(lower))
                    .font(.system(size: 12, design: .monospaced))
                    .frame(width: 56, alignment: .trailing)
            }
            if field.markerCount > 1 && field.markerCount <= 13 && upper > lower {
                HStack {
                    ForEach(0..<field.markerCount, id: \.self) { index in
                        Text(numberString(lower + (upper - lower) * Double(index) / Double(max(field.markerCount - 1, 1))))
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func textBinding(_ field: WorkflowUserConfigField) -> Binding<String> {
        Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 })
    }

    private func checkboxBinding(_ field: WorkflowUserConfigField) -> Binding<Bool> {
        Binding(
            get: {
                let value = values[field.id] ?? "0"
                return value == "1" || value.lowercased() == "true"
            },
            set: { values[field.id] = $0 ? "1" : "0" }
        )
    }

    private func sliderBinding(_ field: WorkflowUserConfigField, lower: Double, upper: Double) -> Binding<Double> {
        Binding(
            get: { Double(values[field.id] ?? "") ?? lower },
            set: { newValue in
                var snapped = min(max(newValue, lower), upper)
                if field.onlyStopOnMarkers, field.markerCount > 1, upper > lower {
                    let steps = Double(field.markerCount - 1)
                    let unit = (upper - lower) / steps
                    snapped = lower + ((snapped - lower) / unit).rounded() * unit
                }
                values[field.id] = numberString(snapped)
            }
        )
    }

    private func browse(_ field: WorkflowUserConfigField) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        switch field.filterMode {
        case 1:
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
        case 2:
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
        default:
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        values[field.id] = url.path
    }

    private func load(from workflow: Workflow) {
        var next: [String: String] = [:]
        for field in workflow.userConfigurationFields {
            var value = workflow.effectiveConfigurationValue(for: field.variable) ?? field.environmentDefault ?? field.defaultValue
            if field.type == .popupbutton, value.isEmpty, let first = field.pairs.first {
                value = first.value
            }
            next[field.id] = value
        }
        values = next
    }

    private func reset() {
        model.resetWorkflowUserConfiguration(workflowID)
        if let workflow = model.workflows.first(where: { $0.id == workflowID }) {
            load(from: workflow)
        }
    }

    private func save() {
        var payload: [String: String] = [:]
        for field in fields where !field.variable.isEmpty {
            var value = values[field.id] ?? ""
            if field.trim {
                value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if field.type == .checkbox {
                value = (value == "1" || value.lowercased() == "true") ? "1" : "0"
            }
            payload[field.variable] = value
        }
        model.setWorkflowUserConfigurationOverrides(workflowID, values: payload)
        model.dismissWorkflowConfig()
    }

    private func numberString(_ value: Double) -> String {
        if value.rounded() == value, abs(value) < Double(Int.max) {
            return String(Int(value))
        }
        return String(value)
    }
}

private struct HotkeyTriggerForm: View {
    var model: AppModel
    var workflowID: UUID
    var objectID: UUID
    @Environment(\.workflowPalette) private var palette
    @State private var tab = 0
    @State private var selectedBundle = ""

    private var object: WorkflowObject? {
        model.workflows.first { $0.id == workflowID }?.object(id: objectID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $tab) {
                Text("Hotkey Settings").tag(0)
                Text("Related Apps").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 16)
            if tab == 0 { settings } else { relatedApps }
        }
    }

    private var settings: some View {
        let code = object?.config["hotkey"]?.intValue ?? 0
        let modifiers = UInt(truncatingIfNeeded: object?.config["hotmod"]?.intValue ?? 0)
        let argument = object?.config[integer: "argument"] ?? 0
        let action = object?.config[integer: "action"] ?? 0
        return VStack(alignment: .leading, spacing: 8) {
            labeled("Hotkey:") {
                HStack(spacing: 6) {
                    ZStack {
                        if code != 0 {
                            HotkeyGlyphs(hotkey: Hotkey(keyCode: UInt16(truncatingIfNeeded: code), modifiers: modifiers), prominent: false)
                        } else {
                            Text("Click to record").font(.system(size: 12)).foregroundStyle(Color(hex: 0x8E8E93))
                        }
                        HotkeyCapture(
                            onSet: { keyCode, flags in
                                model.setWorkflowObjectHotkey(workflowID, objectID, keyCode: keyCode, modifiers: flags, display: keyDisplayName(keyCode))
                            },
                            onFocus: { focused in
                                if focused { HotkeyCenter.shared.suspend() } else { model.applyHotkeys() }
                            }
                        )
                    }
                    .frame(maxWidth: .infinity, minHeight: 26, maxHeight: 26)
                    .padding(.horizontal, 8)
                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.elevated))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color(hex: 0x8AB4F8), lineWidth: 1))
                    if code != 0 {
                        Button("Clear") { model.clearWorkflowObjectHotkey(workflowID, objectID) }.controlSize(.small)
                    }
                }
            }
            labeled("Action:") { menuPicker(WorkflowTriggerLabels.hotkeyActions, model.bindWorkflowInt(workflowID, objectID, "action")) }
            labeled("Argument:") { menuPicker(WorkflowTriggerLabels.hotkeyArguments, model.bindWorkflowInt(workflowID, objectID, "argument", default: 1)) }
            if argument != 0 {
                labeled(argument == 4 ? "Text:" : "Prefix:") {
                    TextField("", text: model.bindWorkflowString(workflowID, objectID, "argumenttext"))
                        .textFieldStyle(.roundedBorder)
                }
            }
            if action == 1 {
                labeled("Cursor:") {
                    Picker("", selection: model.bindWorkflowBool(workflowID, objectID, "leftcursor")) {
                        Text("Right").tag(false)
                        Text("Left").tag(true)
                    }
                    .labelsHidden()
                    .frame(width: 120)
                }
            }
        }
    }

    private var relatedApps: some View {
        let apps = object?.relatedApps ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Hotkey is only active when the following apps")
                    .font(.system(size: 12))
                menuPicker(WorkflowTriggerLabels.relatedAppModes, model.bindWorkflowInt(workflowID, objectID, "relatedAppsMode"))
                    .frame(width: 160)
            }
            HStack(alignment: .top, spacing: 8) {
                ScrollView {
                    VStack(spacing: 0) {
                        if apps.isEmpty {
                            Text("Drop apps here, or use + to add them.")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .padding(8)
                        }
                        ForEach(apps) { app in
                            HStack(spacing: 6) {
                                Image(nsImage: applicationIcon(app.bundleID)).resizable().frame(width: 16, height: 16)
                                Text(app.name).font(.system(size: 12)).lineLimit(1)
                                Spacer()
                                Text(app.bundleID).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .frame(height: 24)
                            .background(selectedBundle == app.bundleID ? palette.selectedRow : palette.elevated)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedBundle = app.bundleID }
                        }
                    }
                }
                .frame(height: 140)
                .background(palette.elevated)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(palette.hairline))
                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                    loadDroppedApps(providers)
                    return true
                }
                VStack(spacing: 6) {
                    Button { chooseApps() } label: { Image(systemName: "plus").frame(width: 22, height: 22) }
                    Button { removeSelectedApp() } label: { Image(systemName: "minus").frame(width: 22, height: 22) }
                        .disabled(selectedBundle.isEmpty)
                }
            }
            Toggle("Focused App Variable", isOn: model.bindWorkflowBool(workflowID, objectID, "focusedappvariable"))
                .toggleStyle(.checkbox)
            TextField("focusedapp", text: model.bindWorkflowString(workflowID, objectID, "focusedappvariablename"))
                .textFieldStyle(.roundedBorder)
                .disabled(!(object?.config["focusedappvariable"]?.boolValue ?? false))
        }
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 72, alignment: .trailing)
            content()
        }
    }

    private func menuPicker(_ titles: [String], _ selection: Binding<Int>) -> some View {
        Picker("", selection: selection) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                Text(title).tag(index)
            }
        }
        .labelsHidden()
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        guard panel.runModal() == .OK else { return }
        addApps(panel.urls)
    }

    private func loadDroppedApps(_ providers: [NSItemProvider]) {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let item = item as? URL { url = item }
                else if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
                else { url = nil }
                guard let url else { return }
                DispatchQueue.main.async { addApps([url]) }
            }
        }
    }

    private func addApps(_ urls: [URL]) {
        var apps = object?.relatedApps ?? []
        for url in urls {
            guard let bundleID = Bundle(url: url)?.bundleIdentifier, !bundleID.isEmpty, !apps.contains(where: { $0.bundleID == bundleID }) else { continue }
            apps.append(WorkflowRelatedApp(name: FileManager.default.displayName(atPath: url.path), bundleID: bundleID))
        }
        model.setWorkflowRelatedApps(workflowID, objectID, apps)
    }

    private func removeSelectedApp() {
        guard !selectedBundle.isEmpty else { return }
        let apps = (object?.relatedApps ?? []).filter { $0.bundleID != selectedBundle }
        selectedBundle = ""
        model.setWorkflowRelatedApps(workflowID, objectID, apps)
    }

    private func applicationIcon(_ bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
