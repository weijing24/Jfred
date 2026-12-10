import SwiftUI
import JfredCore

struct WorkflowPaletteView: View {
    var model: AppModel
    @Environment(\.workflowPalette) private var palette

    private var sections: [(String, [WorkflowObjectKind])] {
        [
            ("Favourites", [.keyword, .scriptFilter, .runScript, .openURL, .clipboard]),
            ("Triggers", [.hotkey, .universalAction, .externalTriggerInput]),
            ("Inputs", [.keyword, .scriptFilter, .listFilter, .fileFilter]),
            ("Actions", [.runScript, .appleScript, .openURL, .openFile, .revealFile, .terminal]),
            ("Automations", [.automationTask]),
            ("User Interface", [.textView, .gridView, .imageView, .pdfView]),
            ("Utilities", [.argument, .conditional, .filter, .junction, .delay, .debug, .writeFile, .replace, .transform, .split, .dispatchKeyCombo]),
            ("Outputs", [.clipboard, .largeType, .notification, .playSound, .speak, .externalTrigger, .dispatchKeyCombo]),
        ]
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.secondary)
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.secondary)
                TextField("", text: model.bind(\.workflowPaletteFilter), prompt: Text("Search Objects").foregroundStyle(palette.secondary))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.primary)
                Button {
                    model.workflowPaletteExpanded = Set(sections.map(\.0))
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
                Button {
                    model.workflowPaletteExpanded = []
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(palette.rail)
            .overlay(alignment: .bottom) { Rectangle().fill(palette.hairline).frame(height: 1) }

            Color.clear.frame(height: 26)

            ScrollView {
                VStack(spacing: 0) {
                    headerRow("Getting Started", symbol: "rectangle.grid.2x2") { model.section = .help }
                    headerRow("Prefabs", symbol: "square.grid.2x2") { model.showTemplates = true }
                    ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                        sectionView(section.0, kinds: section.1)
                    }
                }
            }
        }
        .frame(width: 243)
        .background(palette.sidebar)
        .overlay(alignment: .leading) { Rectangle().fill(palette.hairline).frame(width: 1) }
    }

    private func headerRow(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 10)
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Image(systemName: symbol)
                    .font(.system(size: 9))
                    .foregroundStyle(palette.secondary)
            }
            .foregroundStyle(palette.primary)
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(palette.rail)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sectionView(_ title: String, kinds: [WorkflowObjectKind]) -> some View {
        let query = model.workflowPaletteFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        let visible = query.isEmpty ? kinds : kinds.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.symbol.localizedCaseInsensitiveContains(query)
                || $0.paletteDetail.localizedCaseInsensitiveContains(query)
        }
        if query.isEmpty || !visible.isEmpty {
            Button {
                model.togglePaletteSection(title)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: model.workflowPaletteExpanded.contains(title) || !query.isEmpty ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 10)
                    Text(title).font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Image(systemName: "rectangle.on.rectangle")
                        .font(.system(size: 9))
                        .foregroundStyle(palette.secondary)
                }
                .foregroundStyle(palette.primary)
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(title == "Favourites"
                    ? AnyShapeStyle(LinearGradient(colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.07)], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(palette.rail))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if model.workflowPaletteExpanded.contains(title) || !query.isEmpty {
                ForEach(visible, id: \.self) { kind in
                    item(kind)
                }
            }
        }
    }

    private func item(_ kind: WorkflowObjectKind) -> some View {
        Button {
            model.addWorkflowObject(kind)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: kind.symbol)
                    .font(.system(size: 12))
                    .foregroundStyle(palette.primary)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 4).fill(palette.iconWell))
                Text(kind.title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Image(systemName: sections[0].1.contains(kind) ? "star.fill" : "star")
                    .font(.system(size: 9))
                    .foregroundStyle(sections[0].1.contains(kind) ? Color.accentColor : palette.secondary)
            }
            .padding(.horizontal, 9)
            .frame(height: 27)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(kind.paletteDetail)
    }
}

private extension WorkflowObjectKind {
    var paletteDetail: String {
        switch self {
        case .keyword: return "Use a keyword to start a workflow."
        case .scriptFilter: return "Dynamically populate results with a script."
        case .listFilter: return "A fixed list filtered locally."
        case .fileFilter: return "Search files with a File Filter."
        case .runScript: return "Run commands in macOS using any language."
        case .appleScript: return "Control another app with AppleScript."
        case .terminal: return "Run a command in Terminal."
        case .openURL: return "Open a URL in the default browser."
        case .openFile: return "Open a file or application."
        case .revealFile: return "Reveal a file in Finder."
        case .clipboard: return "Copy text to the clipboard."
        case .largeType: return "Show text in large type."
        case .notification: return "Post a macOS notification."
        case .playSound: return "Play a sound file."
        case .speak: return "Speak text aloud."
        case .argument: return "Set the argument and workflow variables."
        case .conditional: return "Branch depending on a condition."
        case .filter: return "Filter the stream with a rule."
        case .junction: return "Combine or split workflow streams."
        case .delay: return "Pause before the next object."
        case .debug: return "Write a message to the debugger."
        case .writeFile: return "Write text to a file."
        case .externalTrigger: return "Call an external trigger."
        case .externalTriggerInput: return "Start with an external trigger."
        case .hotkey: return "Start with a keyboard shortcut."
        case .universalAction: return "Show this workflow in Universal Actions."
        case .automationTask: return "Run an Alfred Automation Task."
        case .textView: return "Show text in a window."
        case .gridView: return "Show items in a grid."
        case .imageView: return "Show an image."
        case .pdfView: return "Show a PDF."
        case .replace: return "Replace text in the argument."
        case .transform: return "Trim, change case, or encode the argument."
        case .split: return "Split the argument into pieces."
        case .dispatchKeyCombo: return "Type a key combination."
        case .unknown: return "Unknown object."
        }
    }
}
