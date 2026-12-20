import AppKit
import JfredCore
import PDFKit
import SwiftUI

extension WorkflowViewPresentation {
    var workflowID: UUID {
        switch self {
        case .text(let state): state.workflowID
        case .grid(let state): state.workflowID
        case .image(let state): state.workflowID
        case .pdf(let state): state.workflowID
        }
    }

    var objectID: UUID {
        switch self {
        case .text(let state): state.objectID
        case .grid(let state): state.objectID
        case .image(let state): state.objectID
        case .pdf(let state): state.objectID
        }
    }

    var footerText: String {
        switch self {
        case .text(let state): state.footer
        case .grid(let state): state.footer
        case .image(let state): state.footer
        case .pdf(let state): state.footer
        }
    }

    var storedVariables: [String: String] {
        if case .text(let state) = self { return state.variables }
        return [:]
    }
}

struct WorkflowPresentationView: View {
    var model: AppModel
    var presentation: WorkflowViewPresentation

    var body: some View {
        switch presentation {
        case .text(let state):
            WorkflowTextContainer(model: model, state: state)
        case .grid(let state):
            WorkflowGridContainer(model: model, state: state)
        case .image(let state):
            WorkflowImageContainer(model: model, state: state)
        case .pdf(let state):
            WorkflowPDFContainer(model: model, state: state)
        }
    }
}

private struct WorkflowStatusBar: View {
    var leading: String
    var footer: String
    var trailing: AnyView

    var body: some View {
        HStack(spacing: 10) {
            Text(leading)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if !footer.isEmpty {
                Text(footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            trailing
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.black.opacity(0.18))
    }
}

private struct WorkflowTextContainer: View {
    var model: AppModel
    var state: WorkflowTextViewState
    @State private var showMarkdown: Bool

    init(model: AppModel, state: WorkflowTextViewState) {
        self.model = model
        self.state = state
        _showMarkdown = State(initialValue: state.isMarkdown)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(rendered)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            HStack(spacing: 10) {
                statusLabel
                Spacer(minLength: 8)
                if !state.footer.isEmpty {
                    Text(state.footer)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    Button(showMarkdown ? "Raw" : "Markdown") { showMarkdown.toggle() }
                    Button("Refresh") { model.triggerWorkflowViewRefresh() }
                        .keyboardShortcut("r", modifiers: .command)
                    Button("Copy") { copy() }
                    Button("Back") { model.dismissWorkflowView() }
                }
                .font(.system(size: 12))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color.black.opacity(0.18))
        }
        .onChange(of: state.objectID) { _, _ in
            showMarkdown = state.isMarkdown
        }
    }

    private var rendered: AttributedString {
        let source = state.text
        guard showMarkdown else { return AttributedString(source) }
        if let parsed = try? AttributedString(
            markdown: source,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        ) {
            return parsed
        }
        return AttributedString(source)
    }

    private var status: String {
        if model.workflowViewRefreshing { return "Refreshing…" }
        guard state.rerun > 0 else { return "Text" }
        return "Rerun \(formatted(state.rerun))s"
    }

    @ViewBuilder
    private var statusLabel: some View {
        if state.rerun > 0, let deadline = model.workflowViewRerunDeadline, !model.workflowViewRefreshing {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let remaining = max(0, deadline.timeIntervalSince(context.date))
                Text("\(status) · \(String(format: "%.1f", remaining))s")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } else {
            Text(status)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private func formatted(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }

    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(state.text, forType: .string)
    }
}

private struct WorkflowGridContainer: View {
    var model: AppModel
    var state: WorkflowGridViewState

    var body: some View {
        let items = model.filteredGridItems(state)
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Filter", text: model.bind(\.workflowGridFilter))
                    .textFieldStyle(.plain)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Color.black.opacity(0.12))
            .padding(10)
            GeometryReader { geo in
                let columns = WorkflowGridColumns.effectiveCount(requested: state.columns, width: geo.size.width)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.flexible(), spacing: WorkflowGridColumns.spacing), count: columns),
                            spacing: WorkflowGridColumns.spacing
                        ) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                gridCard(item, index: index, selected: index == model.workflowGridSelection, ratio: state.aspectRatio)
                                    .id(index)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 12)
                    }
                    .onChange(of: model.workflowGridSelection) { _, selected in
                        withAnimation(.easeOut(duration: 0.12)) {
                            proxy.scrollTo(selected, anchor: .center)
                        }
                    }
                }
                .onAppear { model.noteWorkflowGridWidth(geo.size.width) }
                .onChange(of: geo.size.width) { _, width in
                    model.noteWorkflowGridWidth(width)
                }
            }
            WorkflowStatusBar(
                leading: "\(items.count) items",
                footer: state.footer,
                trailing: AnyView(Button("Back") { model.dismissWorkflowView() }.font(.system(size: 12)))
            )
        }
        .onChange(of: model.workflowGridFilter) { _, _ in
            let count = model.filteredGridItems(state).count
            if model.workflowGridSelection >= count {
                model.workflowGridSelection = max(0, count - 1)
            }
        }
    }

    private func gridCard(_ item: WorkflowGridViewItem, index: Int, selected: Bool, ratio: Double) -> some View {
        Button {
            model.workflowGridSelection = index
            let arg = item.arg.isEmpty ? item.title : item.arg
            model.commitWorkflowViewSelection(
                arg: arg,
                variables: item.variables,
                modifier: WorkflowCoordinator.workflowModifier(NSEvent.modifierFlags)
            )
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                WorkflowGridThumbnail(iconPath: item.iconPath)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(CGFloat(max(ratio, 0.2)), contentMode: .fit)
                    .background(Color.black.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(item.title.isEmpty ? item.arg : item.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                if !item.subtitle.isEmpty {
                    Text(item.subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.28) : Color.white.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selected ? Color.accentColor : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct WorkflowGridThumbnail: View {
    var iconPath: String

    private static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "webp", "bmp",
    ]

    var body: some View {
        let expanded = (iconPath as NSString).expandingTildeInPath
        let symbolName = expanded.hasPrefix("symbol:") ? String(expanded.dropFirst("symbol:".count)) : expanded
        Group {
            if expanded.isEmpty {
                symbolView("photo")
            } else if !symbolName.contains("/"), !symbolName.contains("."), NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
                symbolView(symbolName)
            } else if expanded.contains("/") {
                let ext = (expanded as NSString).pathExtension.lowercased()
                AppIcon(path: expanded, preview: Self.imageExtensions.contains(ext), side: 192, flexible: true)
            } else if NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) != nil {
                symbolView(symbolName)
            } else {
                symbolView("doc")
            }
        }
        .padding(8)
    }

    private func symbolView(_ name: String) -> some View {
        Image(systemName: name)
            .resizable()
            .scaledToFit()
            .foregroundStyle(.secondary)
    }
}

private struct UncheckedImagePayload: @unchecked Sendable {
    var image: NSImage?
    var dimensions: String
}

private struct UncheckedPDFBox: @unchecked Sendable {
    var document: PDFDocument?
}

private struct WorkflowImageContainer: View {
    var model: AppModel
    var state: WorkflowImageViewState
    @State private var magnifyStart: CGFloat?
    @State private var dragOrigin: CGSize?
    @State private var loadedImage: NSImage?
    @State private var loadedDimensions = ""
    @State private var loadingImage = true

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { _ in
                ZStack {
                    if let image = loadedImage, image.isValid {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .scaleEffect(model.workflowImageFit ? 1 : model.workflowImageScale)
                            .offset(x: model.workflowImageOffsetWidth, y: model.workflowImageOffsetHeight)
                            .gesture(drag)
                            .simultaneousGesture(magnify)
                    } else if loadingImage {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Can't open \(fileName)")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                Button("−") { model.zoomWorkflowView(by: -0.25) }
                Slider(value: Binding(
                    get: { model.workflowImageFit ? 1 : model.workflowImageScale },
                    set: { value in
                        model.workflowImageFit = false
                        model.workflowImageScale = value
                    }
                ), in: 0.25...5)
                Button("+") { model.zoomWorkflowView(by: 0.25) }
                Button("Fit") { model.fitWorkflowView() }
                Button("100%") { model.actualSizeWorkflowView() }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
            WorkflowStatusBar(
                leading: loadedDimensions.isEmpty ? fileName : "\(loadedDimensions)  \(fileName)",
                footer: state.footer,
                trailing: AnyView(HStack(spacing: 8) {
                    Button("Reveal") { reveal() }
                    Button("Copy Image") { copyImage() }
                    Button("Back") { model.dismissWorkflowView() }
                }.font(.system(size: 12)))
            )
        }
        .task(id: expandedPath) {
            loadingImage = true
            loadedImage = nil
            loadedDimensions = ""
            let targetPath = expandedPath
            let payload = await Task.detached(priority: .userInitiated) {
                Self.decodeImage(at: targetPath)
            }.value
            guard !Task.isCancelled else { return }
            loadedImage = payload.image
            loadedDimensions = payload.dimensions
            loadingImage = false
        }
    }

    private var expandedPath: String { (state.path as NSString).expandingTildeInPath }
    private var fileName: String { URL(fileURLWithPath: expandedPath).lastPathComponent }

    nonisolated private static func decodeImage(at path: String) -> UncheckedImagePayload {
        let image = NSImage(contentsOfFile: path)
        let dimensions: String
        if let rep = image?.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            dimensions = "\(rep.pixelsWide) × \(rep.pixelsHigh)"
        } else if let size = image?.size, size.width > 0, size.height > 0 {
            dimensions = "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
        } else {
            dimensions = ""
        }
        return UncheckedImagePayload(image: image, dimensions: dimensions)
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                if dragOrigin == nil {
                    dragOrigin = CGSize(width: model.workflowImageOffsetWidth, height: model.workflowImageOffsetHeight)
                }
                model.workflowImageFit = false
                let origin = dragOrigin ?? .zero
                model.workflowImageOffsetWidth = origin.width + value.translation.width
                model.workflowImageOffsetHeight = origin.height + value.translation.height
            }
            .onEnded { _ in dragOrigin = nil }
    }

    private var magnify: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                if magnifyStart == nil {
                    magnifyStart = model.workflowImageFit ? 1 : model.workflowImageScale
                }
                model.workflowImageFit = false
                model.workflowImageScale = min(5, max(0.25, (magnifyStart ?? 1) * value))
            }
            .onEnded { _ in magnifyStart = nil }
    }

    private func reveal() {
        let url = URL(fileURLWithPath: expandedPath)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    private func copyImage() {
        if let image = loadedImage, image.isValid {
            let board = NSPasteboard.general
            board.clearContents()
            board.writeObjects([image])
            return
        }
        let targetPath = expandedPath
        Task.detached(priority: .userInitiated) {
            let payload = Self.decodeImage(at: targetPath)
            await MainActor.run {
                guard let image = payload.image, image.isValid else { return }
                let board = NSPasteboard.general
                board.clearContents()
                board.writeObjects([image])
            }
        }
    }
}

private struct WorkflowPDFContainer: View {
    var model: AppModel
    var state: WorkflowPDFViewState

    var body: some View {
        VStack(spacing: 0) {
            WorkflowPDFRepresentable(
                path: (state.path as NSString).expandingTildeInPath,
                initialPage: max(1, state.initialPage),
                page: model.workflowPDFPage,
                continuous: model.workflowPDFContinuous,
                zoom: model.workflowPDFZoom,
                onPageCount: { count in
                    if model.workflowPDFPageCount != count { model.workflowPDFPageCount = count }
                },
                onPageChange: { newPage in
                    if model.workflowPDFPage != newPage { model.workflowPDFPage = newPage }
                }
            )
            HStack(spacing: 8) {
                Button("Previous") { model.stepWorkflowPDF(by: -1) }
                    .disabled(model.workflowPDFPage <= 1)
                Button("Next") { model.stepWorkflowPDF(by: 1) }
                    .disabled(model.workflowPDFPage >= max(model.workflowPDFPageCount, 1))
                Text("Page \(model.workflowPDFPage) / \(max(model.workflowPDFPageCount, 1))")
                    .font(.system(size: 12))
                    .frame(minWidth: 90)
                Button("−") { model.zoomWorkflowView(by: -0.25) }
                Button("+") { model.zoomWorkflowView(by: 0.25) }
                Button("Fit") { model.fitWorkflowView() }
                Toggle("Continuous", isOn: model.bind(\.workflowPDFContinuous))
                    .toggleStyle(.checkbox)
                Spacer()
                Button("Open in Preview") { openPreview() }
                Button("Back") { model.dismissWorkflowView() }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            if !state.footer.isEmpty {
                Text(state.footer)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
            }
        }
    }

    private func openPreview() {
        let url = URL(fileURLWithPath: (state.path as NSString).expandingTildeInPath)
        let preview = URL(fileURLWithPath: "/System/Applications/Preview.app")
        NSWorkspace.shared.open([url], withApplicationAt: preview, configuration: NSWorkspace.OpenConfiguration())
    }
}

private struct WorkflowPDFRepresentable: NSViewRepresentable {
    var path: String
    var initialPage: Int
    var page: Int
    var continuous: Bool
    var zoom: Double
    var onPageCount: (Int) -> Void
    var onPageChange: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageCount: onPageCount, onPageChange: onPageChange)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayDirection = .vertical
        view.displayMode = continuous ? .singlePageContinuous : .singlePage
        view.backgroundColor = .clear
        context.coordinator.path = path
        context.coordinator.observe(view)
        load(view, context: context, page: initialPage)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        context.coordinator.onPageCount = onPageCount
        context.coordinator.onPageChange = onPageChange
        view.displayMode = continuous ? .singlePageContinuous : .singlePage
        if context.coordinator.path != path {
            context.coordinator.path = path
            context.coordinator.lastZoom = nil
            load(view, context: context, page: initialPage)
        }
        if context.coordinator.lastZoom != Optional(zoom) {
            context.coordinator.lastZoom = zoom
            if zoom <= 0 {
                view.autoScales = true
            } else {
                view.autoScales = false
                view.scaleFactor = zoom
            }
        }
        guard let document = view.document, document.pageCount > 0 else { return }
        let index = min(max(0, page - 1), document.pageCount - 1)
        let current = view.currentPage.flatMap { document.index(for: $0) }
        if current != index, let target = document.page(at: index) {
            context.coordinator.syncingPage = true
            view.go(to: target)
            context.coordinator.syncingPage = false
        }
    }

    static func dismantleNSView(_ nsView: PDFView, coordinator: Coordinator) {
        coordinator.stopObserving()
    }

    private func load(_ view: PDFView, context: Context, page: Int) {
        let targetPath = path
        let coordinator = context.coordinator
        coordinator.loadTask?.cancel()
        view.document = nil
        coordinator.loadTask = Task {
            let box = await Task.detached(priority: .userInitiated) {
                UncheckedPDFBox(document: PDFDocument(url: URL(fileURLWithPath: targetPath)))
            }.value
            guard !Task.isCancelled, coordinator.path == targetPath else { return }
            view.document = box.document
            let count = box.document?.pageCount ?? 0
            coordinator.noteCount(count)
            guard let document = box.document, count > 0 else { return }
            let index = min(max(0, page - 1), count - 1)
            if let target = document.page(at: index) {
                coordinator.syncingPage = true
                view.go(to: target)
                coordinator.syncingPage = false
            }
        }
    }

    @MainActor
    final class Coordinator {
        var path = ""
        var onPageCount: (Int) -> Void
        var onPageChange: (Int) -> Void
        var lastCount = -1
        var loadTask: Task<Void, Never>?
        var lastZoom: Double?
        var syncingPage = false
        nonisolated(unsafe) private var observer: NSObjectProtocol?

        init(onPageCount: @escaping (Int) -> Void, onPageChange: @escaping (Int) -> Void) {
            self.onPageCount = onPageCount
            self.onPageChange = onPageChange
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func observe(_ view: PDFView) {
            stopObserving()
            observer = NotificationCenter.default.addObserver(
                forName: Notification.Name.PDFViewPageChanged,
                object: view,
                queue: .main
            ) { [weak self, weak view] _ in
                MainActor.assumeIsolated {
                    guard let self, !self.syncingPage,
                          let view, let document = view.document,
                          let current = view.currentPage else { return }
                    let page = document.index(for: current) + 1
                    if page >= 1 {
                        self.onPageChange(page)
                    }
                }
            }
        }

        func stopObserving() {
            loadTask?.cancel()
            loadTask = nil
            if let observer {
                NotificationCenter.default.removeObserver(observer)
                self.observer = nil
            }
        }

        func noteCount(_ count: Int) {
            guard count != lastCount else { return }
            lastCount = count
            let callback = onPageCount
            Task { @MainActor in
                callback(count)
            }
        }
    }
}
