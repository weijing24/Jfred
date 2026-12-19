import SwiftUI
import JfredCore
import UniformTypeIdentifiers

struct AppearancePane: View {
    var model: AppModel

    private var themes: [LauncherTheme] {
        LauncherTheme.all + model.preferences.customThemes.map { LauncherTheme(custom: $0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(themes) { theme in
                        Button {
                            model.preferences.themeID = theme.id
                        } label: {
                            HStack(spacing: 10) {
                                ThemeThumbnail(theme: theme.id == "system" ? LauncherTheme.by(id: "system") : theme)
                                    .frame(width: 80, height: 50)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(theme.name).font(.system(size: 13, weight: .semibold))
                                    Text(theme.detail).font(.system(size: 11)).foregroundStyle(JfredColor.sub)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 2)
                            .frame(height: 54)
                            .foregroundStyle(JfredColor.ink)
                            .background(
                                RoundedRectangle(cornerRadius: JfredMetrics.controlRadius, style: .continuous)
                                    .fill(model.preferences.themeID == theme.id ? JfredColor.listSelection : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(width: 290)
            .jfredSystemSidebar()
            ZStack(alignment: .bottom) {
                WallpaperArt()
                PreviewLauncher(theme: LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes))
                    .padding(.top, 30)
                HStack(spacing: 10) {
                    Button("Options…") { model.showThemeEditor = true }
                        .controlSize(.small)
                    Button("Import…") { importTheme() }
                        .controlSize(.small)
                    Button("Export…") { exportTheme() }
                        .controlSize(.small)
                    if model.preferences.customThemes.contains(where: { $0.id == model.preferences.themeID }) {
                        Button("Remove") { removeTheme() }
                            .controlSize(.small)
                    }
                    Button("Help") { model.section = .help }
                        .controlSize(.small)
                    Spacer()
                    Text("Theme files are read/written locally; no assets are uploaded.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .padding(.horizontal, 12)
                .frame(height: 24)
                .background(.black.opacity(0.35))
            }
        }
        .sheet(isPresented: model.bind(\.showThemeEditor)) {
            ThemeEditorSheet(model: model)
        }
    }

    private func importTheme() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let type = UTType(filenameExtension: "alfredappearance") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url, let custom = ThemeFiles.read(url) else { return }
        model.preferences.customThemes.append(custom)
        model.preferences.themeID = custom.id
    }

    private func exportTheme() {
        let theme = LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = theme.name + ".alfredappearance"
        if let type = UTType(filenameExtension: "alfredappearance") {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        _ = ThemeFiles.write(theme, to: url)
    }

    private func removeTheme() {
        guard model.preferences.customThemes.contains(where: { $0.id == model.preferences.themeID }) else { return }
        model.preferences.customThemes.removeAll { $0.id == model.preferences.themeID }
        model.preferences.themeID = "system"
    }
}

struct ThemeEditorSheet: View {
    var model: AppModel

    private var index: Int? {
        model.preferences.customThemes.firstIndex { $0.id == model.preferences.themeID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Theme Options").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Done") { model.showThemeEditor = false }
                    .keyboardShortcut(.defaultAction)
            }
            if let index {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        field("Name", binding(index, \.name, default: ""))
                        numberField("Window width", binding(index, \.width, default: 0))
                        numberField("Corner radius", binding(index, \.radius, default: 0))
                        numberField("Horizontal padding", binding(index, \.paddingH, default: 0))
                        numberField("Vertical padding", binding(index, \.paddingV, default: 0))
                        numberField("Search size", binding(index, \.querySize, default: 0))
                        numberField("Result title size", binding(index, \.resultTextSize, default: 0))
                        numberField("Result subtitle size", binding(index, \.resultSubtextSize, default: 0))
                        numberField("Shortcut size", binding(index, \.shortcutSize, default: 0))
                        numberField("Icon size", binding(index, \.iconSize, default: 0))
                        Divider()
                        field("Background", binding(index, \.background, default: ""))
                        field("Search background", binding(index, \.searchBackground, default: ""))
                        field("Selected background", binding(index, \.selected, default: ""))
                        field("Border", binding(index, \.border, default: ""))
                        field("Query text", binding(index, \.query, default: ""))
                        field("Result text", binding(index, \.title, default: ""))
                        field("Result subtitle", binding(index, \.subtitle, default: ""))
                        field("Selected text", binding(index, \.selectedTitle, default: ""))
                        field("Selected subtitle", binding(index, \.selectedSubtitle, default: ""))
                        Text("Colours use #RRGGBBAA. Changes apply to the live launcher immediately.")
                            .font(.system(size: 11))
                            .foregroundStyle(JfredColor.sub)
                        HStack {
                            Button("Delete Theme", role: .destructive) {
                                model.preferences.customThemes.remove(at: index)
                                model.preferences.themeID = "system"
                                model.showThemeEditor = false
                            }
                            Spacer()
                            Button("Export…") {
                                let theme = LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes)
                                let panel = NSSavePanel()
                                panel.nameFieldStringValue = theme.name + ".alfredappearance"
                                if let type = UTType(filenameExtension: "alfredappearance") {
                                    panel.allowedContentTypes = [type]
                                }
                                if panel.runModal() == .OK, let url = panel.url { _ = ThemeFiles.write(theme, to: url) }
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("The selected theme is a built-in preset. Duplicate it to edit its metrics and colours.")
                        .font(.system(size: 12))
                        .foregroundStyle(JfredColor.sub)
                    Button("Duplicate as Custom Theme") {
                        let theme = LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes)
                        let custom = ThemeFiles.custom(from: theme)
                        model.preferences.customThemes.append(custom)
                        model.preferences.themeID = custom.id
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 580, height: 640)
        .preferencesSheetChrome()
    }

    private func field(_ title: String, _ binding: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 12)).frame(width: 160, alignment: .trailing)
            TextField("", text: binding).textFieldStyle(.roundedBorder)
        }
    }

    private func numberField(_ title: String, _ binding: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.system(size: 12)).frame(width: 160, alignment: .trailing)
            TextField("", value: binding, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
            Spacer()
        }
    }

    private func binding<T>(_ index: Int, _ keyPath: WritableKeyPath<CustomTheme, T>, default defaultValue: T) -> Binding<T> {
        Binding(
            get: {
                guard model.preferences.customThemes.indices.contains(index) else { return defaultValue }
                return model.preferences.customThemes[index][keyPath: keyPath]
            },
            set: { newValue in
                guard model.preferences.customThemes.indices.contains(index) else { return }
                model.preferences.customThemes[index][keyPath: keyPath] = newValue
            }
        )
    }
}

private struct ThemeThumbnail: View {
    var theme: LauncherTheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(theme.background)
            VStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(theme.searchBackground)
                    .frame(height: 9)
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                        .fill(index == 0 ? theme.selected : theme.title.opacity(0.22))
                        .frame(height: 8)
                }
            }
            .padding(4)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .stroke(Color.white.opacity(0.25), lineWidth: 0.7)
        )
    }
}

struct AdvancedPane: View {
    var model: AppModel
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(spacing: 4) {
                    Text("General and global tweaking of Jfred").font(.system(size: 16, weight: .semibold))
                    Text("Mostly because you won't be touching this stuff much, and it doesn't fit elsewhere in Jfred's preferences ;)")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        labeled("Files / Apps:") {
                            HStack {
                                Button("Clear Application Cache") { model.clearAppCache() }
                                Button("Rebuild macOS Metadata") { model.rebuildMetadata() }
                            }
                        }
                        note("Applications are cached for the fastest possible response. The cache manages itself, but if something funny is going on, clearing the cache may help. Reindex macOS rebuilds your Mac's low level file index.")
                        labeled("History:") {
                            VStack(alignment: .leading) {
                                Toggle("Store typed query", isOn: model.bindPref(\.storeTypedQuery))
                                Toggle("Show latest query if within 5 minutes", isOn: model.bindPref(\.showLatestQuery))
                            }
                        }
                        note("Press the up arrow with an empty query field to view up to 20 of your last typed queries.")
                        labeled("Learning:") {
                            HStack {
                                Toggle("Top Result Keyword Latching", isOn: model.bindPref(\.topResultLatching))
                                Button("Clear Knowledge") { model.clearKnowledge() }
                            }
                        }
                        labeled("Selection Hotkeys:") {
                            Picker("", selection: model.bindPref(\.selectionHotkeyMode)) {
                                Text("Leave selected item in clipboard").tag("leave")
                                Text("Restore previous clipboard").tag("restore")
                            }
                            .labelsHidden()
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        note("Jfred uses the clipboard when pasting the selected item. You can restore the previous clipboard contents afterwards.")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 16) {
                        labeled("Action Modifier:") {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("⌘ + number to action result items").font(.system(size: 12))
                                modifierRow("ctrl", model.bindPref(\.modifierControl))
                                modifierRow("option", model.bindPref(\.modifierOption))
                                modifierRow("cmd", model.bindPref(\.modifierCommand))
                            }
                        }
                        note("Perform actions on core results using modifiers. Reveal in Finder works for local files and apps.")
                        labeled("Syncing:") {
                            Text(model.preferences.syncFolder.isEmpty ? supportLabel : model.preferences.syncFolder)
                                .font(.system(size: 12, design: .monospaced))
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        note("This folder can be local or under the control of a syncing service. Jfred keeps its own JfredLocal folder inside it, separate from the official Jfred preferences.")
                        HStack {
                            Button("Set preferences folder...") { model.chooseSupportFolder() }
                            Button("Reveal in Finder") { model.revealSupportFolder() }
                        }
                        .padding(.leading, 126)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var supportLabel: String {
        SupportPaths.directory(syncFolder: "").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).frame(width: 118, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 126)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func modifierRow(_ name: String, _ selection: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(name).frame(width: 44, alignment: .trailing)
            Picker("", selection: selection) {
                Text("Search with default web search").tag("web")
                Text("Search with Finder").tag("finder")
                Text("Reveal in Finder (if local)").tag("reveal")
                Text("Primary action").tag("primary")
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct UsagePane: View {
    var model: AppModel
    var body: some View {
        let stats = UsageMath.counts(events: model.usage, days: 28)
        VStack(spacing: 8) {
            HStack {
                Text(headline(stats))
                    .font(.system(size: 14))
                Spacer()
                Button("Copy Stats") {
                    let board = NSPasteboard.general
                    board.clearContents()
                    board.setString(headline(stats), forType: .string)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            legend
            UsageChart(series: stats.series)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
        }
        .background(JfredColor.pageFill)
    }

    private func headline(_ stats: (days: [Date], series: [String: [Int]], total: Int, average: Double, since: Date?)) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        let since = stats.since.map { formatter.string(from: $0) } ?? "today"
        return "Since \(since), Jfred has been used \(stats.total) times. Average \(String(format: "%.1f", stats.average)) times per day."
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(UsageEvent.categories, id: \.self) { category in
                HStack(spacing: 4) {
                    Circle().fill(usageColor(category)).frame(width: 8, height: 8)
                    Text(category.capitalized).font(.system(size: 11))
                }
            }
        }
    }
}

struct UsageChart: View {
    var series: [String: [Int]]
    private let order = UsageEvent.categories

    var body: some View {
        Canvas { context, size in
            let days = series[order[0]]?.count ?? 28
            guard days > 1 else { return }
            var stacked = Array(repeating: 0.0, count: days)
            var layers: [[Double]] = []
            for category in order {
                let values = series[category] ?? Array(repeating: 0, count: days)
                var next = stacked
                for index in 0..<days {
                    next[index] += Double(values.indices.contains(index) ? values[index] : 0)
                }
                layers.append(next)
                stacked = next
            }
            let peak = max(stacked.max() ?? 1, 1)
            func point(_ index: Int, _ value: Double) -> CGPoint {
                let x = size.width * CGFloat(index) / CGFloat(days - 1)
                let y = size.height - 18 - (size.height - 28) * CGFloat(value / peak)
                return CGPoint(x: x, y: y)
            }
            for (layerIndex, layer) in layers.enumerated().reversed() {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: size.height - 18))
                for index in 0..<days { path.addLine(to: point(index, layer[index])) }
                path.addLine(to: CGPoint(x: size.width, y: size.height - 18))
                path.closeSubpath()
                context.fill(path, with: .color(usageColor(order[layerIndex]).opacity(0.9)))
            }
            let label = Text("28 days ago").font(.system(size: 11)).foregroundColor(.secondary)
            context.draw(label, at: CGPoint(x: 36, y: size.height - 8))
            context.draw(Text("Now").font(.system(size: 11)).foregroundColor(.secondary), at: CGPoint(x: size.width - 16, y: size.height - 8))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JfredColor.pageFill)
    }
}

func usageColor(_ category: String) -> Color {
    switch category {
    case "general": Color(hex: 0x7B3FA0)
    case "expansion": Color(hex: 0x2BB3C7)
    case "clipboard": Color(hex: 0xC47A4A)
    case "navigation": Color(hex: 0xD15BA0)
    case "action": Color(hex: 0xC6C14A)
    default: Color(hex: 0x8FCE4A)
    }
}

struct UpdatePane: View {
    var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(headerText)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(model.updateReady ? JfredColor.updateBannerReady : JfredColor.updateBannerIdle)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Change Log").font(.system(size: 28, weight: .bold))
                    Text("Checks public GitHub releases for weijing24/Jfred and can replace this copy in place. The request includes only the app version.")
                        .foregroundStyle(.secondary)
                    if case .failed(let message) = model.updatePhase {
                        Text(message)
                            .foregroundStyle(JfredColor.danger)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    Text(changelog)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                HStack {
                    Text("Automatically check for")
                    Picker("", selection: model.bindPref(\.autoUpdateCheck)) {
                        Text("updates").tag("updates")
                        Text("pre-releases").tag("prereleases")
                    }
                    .labelsHidden()
                    .frame(width: 140)
                    .disabled(model.updatePhase == .downloading || model.updatePhase == .installing)
                }
                Spacer()
                Button(buttonTitle) { buttonTapped() }
                    .disabled(buttonDisabled)
            }
            .padding(12)
            .background(JfredColor.updateFooter)
        }
        .background(JfredColor.pageFill)
        .onAppear { model.checkForUpdates(userInitiated: false) }
    }

    private var headerText: String {
        switch model.updatePhase {
        case .checking:
            return "Checking for updates…"
        case .available, .downloading, .installing, .failed:
            if let version = model.pendingUpdate?.version {
                return "Jfred \(version) is available — you have \(AppRelease.version)"
            }
            return "You are using Jfred \(AppRelease.version)"
        case .idle, .current:
            return "You are using Jfred \(AppRelease.version)"
        }
    }

    private var changelog: String {
        switch model.updatePhase {
        case .idle, .checking:
            return "Checking GitHub releases…"
        case .available, .downloading, .installing:
            let version = model.pendingUpdate?.version ?? ""
            if model.updateNotes.isEmpty { return "Jfred \(version) is ready to install." }
            return "Jfred \(version)\n\n\(model.updateNotes)"
        case .current:
            return model.updateNotes.isEmpty ? "You're on the latest release." : model.updateNotes
        case .failed:
            return model.updateNotes
        }
    }

    private var buttonTitle: String {
        switch model.updatePhase {
        case .checking: "Checking…"
        case .downloading: "Downloading…"
        case .installing: "Installing…"
        case .available: "Install and Relaunch"
        case .failed where model.pendingUpdate != nil: "Install and Relaunch"
        case .failed: "Check Again"
        case .idle, .current: "Check Now"
        }
    }

    private var buttonDisabled: Bool {
        switch model.updatePhase {
        case .checking, .downloading, .installing: true
        default: false
        }
    }

    private func buttonTapped() {
        switch model.updatePhase {
        case .available:
            model.installAvailableUpdate()
        case .failed where model.pendingUpdate != nil:
            model.installAvailableUpdate()
        default:
            model.checkForUpdates(userInitiated: true)
        }
    }
}

struct HelpPane: View {
    var model: AppModel

    private struct Topic: Identifiable {
        var id: String { title }
        var title: String
        var detail: String
    }

    private let topics: [Topic] = [
        Topic(title: "Updating Jfred", detail: "The Update page checks public GitHub releases and replaces this Jfred.app in place, then relaunches. Move the app to the Applications folder first. Pre-releases are included only when Automatically check for pre-releases is selected. The check does not send usage data."),
        Topic(title: "Permissions", detail: "Accessibility is needed for snippets, window commands and global hotkeys. Automation is needed for Finder, Terminal and browsers. Full Disk Access improves file search completeness."),
        Topic(title: "Hotkey does not open the launcher", detail: "Another app may already own the shortcut. Open General, click the hotkey field and press a different combination. Jfred keeps running as a menu bar accessory even when the settings window closes."),
        Topic(title: "Clipboard history is empty", detail: "Check that Clipboard History is enabled, that the source app is not in Ignore Apps, and that the item was not marked Concealed or Auto Generated. Password managers are deliberately excluded."),
        Topic(title: "Snippets do not expand", detail: "Auto expansion needs Accessibility permission. Keep the snippet keyword unique and make sure the snippet is enabled and its collection is not filtered out."),
        Topic(title: "A workflow does not run", detail: "Imported workflows run their own scripts with the same permissions as Jfred. Check the workflow's script interpreter, its working directory, and the shell PATH. Use the workflow Debugger to see the first failing action."),
        Topic(title: "How to import an Alfred workflow", detail: "In Workflows, use Import an Alfred Workflow, the download button, the Filter gear, or the + menu, and choose a .alfredworkflow file. You can also drag the file onto the Workflows pane. Success or failure is shown in the sidebar; failures also show an alert."),
        Topic(title: "Theme import or export failed", detail: "Theme files are .alfredappearance JSON. Jfred reads the window/search/result fields and ignores unknown keys. Export produces a compatible file; importing a broken file leaves the current theme unchanged."),
        Topic(title: "File search is slow", detail: "Reduce Search Scope, turn off Search all file types, or disable unnecessary Extras. Use the open, find, in and tags keywords instead of searching every file in the default results."),
    ]

    private var visibleTopics: [Topic] {
        let query = model.helpQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return topics }
        return topics.filter { $0.title.localizedCaseInsensitiveContains(query) || $0.detail.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeaderBand(
                icon: "lifepreserver",
                tint: Color(hex: 0x4F217A),
                title: "Help",
                subtitle: "Troubleshooting, permissions and diagnostics for Jfred."
            )
            PageSurface {
                FormPanel {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Jfred \(AppRelease.version) [local]")
                            .font(.system(size: 18, weight: .semibold))
                        HStack(spacing: 10) {
                            Button("Request Permissions…") { model.requestPermissions() }
                            Button("Reveal Support Folder") { model.revealSupportFolder() }
                            Button("Copy Diagnostics") { copyDiagnostics() }
                            Button("Clear Clipboard History") { model.clearClipboardHistory() }
                            Button("Clear Usage Data") { model.clearUsageData() }
                        }
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            helpRow("Support folder", SupportPaths.directory(syncFolder: model.preferences.syncFolder).path)
                            helpRow("Workflows", "\(model.workflows.count)")
                            helpRow("Snippets", "\(model.snippets.count)")
                            helpRow("Clipboard items", "\(model.clips.count)")
                        }
                        Divider()
                        SettingsFilterField(placeholder: "Search Help", text: model.bind(\.helpQuery), width: 320)
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(visibleTopics) { topic in
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(topic.title)
                                        .font(.system(size: 13, weight: .semibold))
                                    Text(topic.detail)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(JfredColor.sub)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 6).fill(JfredColor.mutedSurface))
                            }
                        }
                        Divider()
                        Text("Alfred is a trademark of Running with Crayons Ltd. Jfred is not affiliated with or endorsed by Running with Crayons.")
                            .font(.system(size: 11))
                            .foregroundStyle(JfredColor.sub)
                    }
                }
            }
        }
    }

    private func copyDiagnostics() {
        let lines = [
            "Jfred \(AppRelease.version)",
            "Update: \(model.updateStatusLine)",
            "Support folder: \(SupportPaths.directory(syncFolder: model.preferences.syncFolder).path)",
            "Workflows: \(model.workflows.count)",
            "Snippets: \(model.snippets.count)",
            "Clipboard items: \(model.clips.count)",
        ]
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
    }

    private func helpRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 130, alignment: .trailing)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(JfredColor.sub)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
    }
}
