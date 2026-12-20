import AppKit
import SwiftUI
import JfredCore

enum WorkflowNodeMetrics {
    static let nodeWidth: CGFloat = 120
    static let nodeHeight: CGFloat = 100
}

struct WorkflowCanvasView: View {
    var model: AppModel
    var workflowID: UUID
    @Environment(\.workflowPalette) private var palette

    @State private var viewport = CanvasViewport()
    @State private var canvasSize = CGSize(width: 800, height: 600)
    @State private var spaceDown = false
    @State private var pinchBase: CanvasViewport?
    @State private var backgroundDrag: BackgroundDrag?
    @State private var marquee: CGRect?
    @State private var linkDrag: LinkDrag?
    @State private var linkStatus = ""
    @State private var hoveredNodeID: UUID?
    @State private var hoveredPortObjectID: UUID?
    @State private var dragBase: [WorkflowObject]?
    @State private var dragPreviewObjects: [WorkflowObject]?
    @State private var dragConnections: [WorkflowConnection] = []
    @State private var dragIDs: Set<UUID> = []
    @GestureState private var isNodeDragging = false
    @State private var editingConnection: UUID?
    @State private var draftModifiers = 0
    @State private var draftSubtext = ""
    @State private var monitor = CanvasMonitorBox()

    private var workflow: Workflow? {
        model.workflows.first { $0.id == workflowID }
    }

    private var activeObjects: [WorkflowObject] {
        dragPreviewObjects ?? workflow?.objects ?? []
    }

    private func activeObject(id: UUID) -> WorkflowObject? {
        activeObjects.first { $0.id == id }
    }

    var body: some View {
        GeometryReader { geometry in
            canvas(in: geometry.size)
                .onAppear { canvasSize = geometry.size }
                .onChange(of: geometry.size) { _, size in canvasSize = size }
        }
        .onAppear { monitor.start() }
        .onDisappear { monitor.stop() }
        .onChange(of: workflowID) { _, _ in
            viewport = CanvasViewport()
            monitor.viewport = viewport
            dragBase = nil
            dragPreviewObjects = nil
            dragIDs = []
            linkDrag = nil
            linkStatus = ""
            marquee = nil
            hoveredNodeID = nil
            hoveredPortObjectID = nil
        }
        .onChange(of: isNodeDragging) { _, dragging in
            if !dragging {
                DispatchQueue.main.async {
                    if !isNodeDragging {
                        dragPreviewObjects = nil
                        dragBase = nil
                        dragIDs = []
                    }
                }
            }
        }
    }

    private func canvas(in size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            palette.canvas
                .contentShape(Rectangle())
                .gesture(backgroundGesture)
                .onTapGesture { clearSelection() }
                .contextMenu { canvasMenu }
            if !palette.isDark {
                WorkflowCanvasDotGrid(viewport: viewport)
            }
            ForEach(workflow?.connections ?? []) { connection in
                connectionLayer(connection)
            }
            if let linkDrag, let source = activeObject(id: linkDrag.source) {
                curve(from: outputCenter(source, sourceOutputUID: linkDrag.sourceOutputUID), to: linkDrag.point)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [6, 4]))
                    .allowsHitTesting(false)
            }
            ForEach(activeObjects) { object in
                nodeView(object)
            }
            ForEach(activeObjects) { object in
                inputPort(object)
            }
            ForEach(canvasOutputPorts()) { port in
                outputPort(port)
            }
            if let marquee {
                Rectangle()
                    .fill(Color.accentColor.opacity(0.14))
                    .overlay(Rectangle().stroke(Color.accentColor.opacity(0.85), lineWidth: 1))
                    .frame(width: marquee.width, height: marquee.height)
                    .position(x: marquee.midX, y: marquee.midY)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: size.width, height: size.height)
        .coordinateSpace(name: "workflow-canvas")
        .clipped()
        .overlay(alignment: .bottom) { linkToast }
        .overlay(alignment: .bottomTrailing) { zoomBadge }
        .background(CanvasMonitorHost(box: monitor, viewport: viewport, onViewport: { viewport = $0 }, onSpace: { spaceDown = $0 }, onKey: handleKey))
        .simultaneousGesture(magnification)
        .popover(isPresented: connectionPresented, arrowEdge: .bottom) {
            connectionPopover
        }
    }

    private var connectionPresented: Binding<Bool> {
        Binding(get: { editingConnection != nil }, set: { if !$0 { editingConnection = nil } })
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                let base = pinchBase ?? viewport
                if pinchBase == nil { pinchBase = viewport }
                let center = WorkflowPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                viewport = base.zoomAround(center, to: base.scale * value)
            }
            .onEnded { _ in
                pinchBase = nil
            }
    }

    private var backgroundGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .named("workflow-canvas"))
            .onChanged { value in
                if backgroundDrag == nil {
                    let pan = spaceDown || NSEvent.modifierFlags.contains(.option)
                    backgroundDrag = pan ? .pan(viewport.offset) : .marquee(value.startLocation)
                }
                switch backgroundDrag {
                case .pan(let origin):
                    viewport.offset = WorkflowPoint(
                        x: origin.x + value.translation.width,
                        y: origin.y + value.translation.height
                    )
                case .marquee(let start):
                    marquee = rect(from: start, to: value.location)
                case nil:
                    break
                }
            }
            .onEnded { value in
                if case .marquee(let start) = backgroundDrag {
                    select(marquee: rect(from: start, to: value.location))
                }
                backgroundDrag = nil
                marquee = nil
            }
    }

    @ViewBuilder
    private func nodeView(_ object: WorkflowObject) -> some View {
        let selected = model.selectedWorkflowObjectIDs.contains(object.id)
        let size = nodeSize(object)
        let scale = viewport.scale
        let origin = viewOrigin(object)
        let breakpoint = workflow?.objects.firstIndex(where: { $0.id == object.id }).map { model.debugBreakpoints.contains($0) } ?? false
        let note = object.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let shape = nodeShape(object.kind, scale: scale)
        VStack(spacing: 0) {
            nodeFace(object, size: size, scale: scale)
            if object.kind != .argument, !note.isEmpty {
                Text(note)
                    .font(.system(size: 8.5 * scale))
                    .foregroundStyle(palette.noteText)
                    .multilineTextAlignment(.center)
                    .lineLimit(4)
                    .padding(.horizontal, 7 * scale)
                    .padding(.vertical, 6 * scale)
                    .frame(width: size.width * scale)
                    .background(palette.noteBand)
                    .overlay(alignment: .top) { Rectangle().fill(palette.noteSeparator).frame(height: 1) }
            }
        }
        .clipShape(shape)
        .overlay(shape.stroke(selected ? palette.nodeSelectedStroke : palette.nodeStroke, lineWidth: selected ? 2 : 1))
        .shadow(color: .black.opacity(palette.nodeShadowOpacity), radius: 6, y: palette.nodeShadowY)
        .overlay(alignment: .topLeading) {
            if breakpoint {
                Circle().fill(Color.red).frame(width: 7 * scale, height: 7 * scale).padding(5 * scale)
            }
        }
        .offset(x: origin.x, y: origin.y)
        .onHover { hovering in
            if hovering {
                hoveredNodeID = object.id
            } else if hoveredNodeID == object.id {
                hoveredNodeID = nil
            }
        }
        .onTapGesture(count: 2) { open(object) }
        .onTapGesture { toggleSelection(object.id) }
        .contextMenu { nodeMenu(object) }
        .highPriorityGesture(nodeDrag(object))
    }

    @ViewBuilder
    private func nodeFace(_ object: WorkflowObject, size: CGSize, scale: CGFloat) -> some View {
        let width = size.width * scale
        let height = size.height * scale
        let ink = textColor(for: object.kind)
        if object.kind == .argument {
            Image(systemName: "chevron.right")
                .font(.system(size: 14 * scale, weight: .medium))
                .foregroundStyle(ink)
                .frame(width: width, height: height)
                .background(palette.argumentCard)
        } else {
            let caption = object.triggerCaption
            let imageSide = (caption.isEmpty ? 38 : 32) * scale
            let symbolSize = (caption.isEmpty ? 30 : 26) * scale
            VStack(spacing: caption.isEmpty ? 6 * scale : 3 * scale) {
                if !caption.isEmpty {
                    Text(caption)
                        .font(.system(size: 9.5 * scale, weight: .medium))
                        .foregroundStyle(ink)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .padding(.horizontal, 6 * scale)
                        .padding(.top, 4 * scale)
                }
                WorkflowArtworkIcon(path: objectArtworkPath(object, workflow: workflow), side: imageSide, cornerRadius: 6 * scale) {
                    nodeSymbol(object.kind, size: symbolSize, ink: ink, scale: scale)
                }
                Text(object.kind.title)
                    .font(.system(size: 10 * scale, weight: .medium))
                    .foregroundStyle(ink)
                    .lineLimit(1)
                    .padding(.horizontal, 4 * scale)
                    .padding(.bottom, caption.isEmpty ? 2 * scale : 4 * scale)
            }
            .frame(width: width, height: height)
            .background(object.kind == .automationTask ? palette.automationCard : palette.nodeCard)
        }
    }

    private func nodeSymbol(_ kind: WorkflowObjectKind, size: CGFloat, ink: Color, scale: CGFloat) -> some View {
        ZStack(alignment: .topTrailing) {
            Image(systemName: kind.symbol)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(ink)
            if kind == .notification {
                Circle()
                    .fill(Color(hex: 0x9F7AEA))
                    .frame(width: max(5, 6.5 * scale), height: max(5, 6.5 * scale))
                    .overlay(Circle().stroke(palette.nodeCard, lineWidth: max(0.6, scale)))
                    .offset(x: 2 * scale, y: -1 * scale)
            }
        }
    }

    private func nodeShape(_ kind: WorkflowObjectKind, scale: CGFloat) -> UnevenRoundedRectangle {
        let radii = WorkflowNodeCorners.radii(for: kind, scale: scale)
        return UnevenRoundedRectangle(
            topLeadingRadius: radii.topLeading,
            bottomLeadingRadius: radii.bottomLeading,
            bottomTrailingRadius: radii.bottomTrailing,
            topTrailingRadius: radii.topTrailing,
            style: .continuous
        )
    }

    @ViewBuilder
    private func inputPort(_ object: WorkflowObject) -> some View {
        if let drag = linkDrag {
            let valid = WorkflowCanvasLogic.connectionIssue(
                source: drag.source,
                destination: object.id,
                sourceOutputUID: storedOutputUID(drag.sourceOutputUID),
                existing: workflow?.connections ?? []
            ) == nil
            let hot = valid && nearestTarget(to: drag.point, source: drag.source, sourceOutputUID: drag.sourceOutputUID) == object.id
            if valid {
                portDot(highlighted: hot)
                    .position(inputCenter(object))
                    .allowsHitTesting(false)
            }
        }
    }

    private func outputPort(_ port: CanvasOutputPort) -> some View {
        guard let object = activeObject(id: port.objectID) else { return AnyView(EmptyView()) }
        let center = outputCenter(object, sourceOutputUID: port.sourceOutputUID)
        let revealed = hoveredNodeID == object.id || hoveredPortObjectID == object.id || linkDrag?.source == object.id
        let hot = linkDrag?.source == object.id && linkDrag?.sourceOutputUID == port.sourceOutputUID
        let size = nodeSize(object)
        let slices = CGFloat(max(WorkflowConditionalPorts.outputs(for: object).count, 1))
        let hitHeight = object.kind == .conditional ? size.height * viewport.scale / slices : size.height * viewport.scale
        return AnyView(
            ZStack {
                Color.clear
                    .frame(width: 18, height: max(hitHeight, 16))
                    .contentShape(Rectangle())
                if revealed {
                    portDot(highlighted: hot)
                    if !port.label.isEmpty {
                        Text(port.label)
                            .font(.system(size: max(7, 8 * viewport.scale), weight: .medium))
                            .foregroundStyle(palette.nodeInk)
                            .lineLimit(1)
                            .frame(width: 52, alignment: .trailing)
                            .offset(x: -38)
                            .allowsHitTesting(false)
                    }
                }
            }
            .position(center)
            .onHover { inside in
                if inside {
                    hoveredPortObjectID = object.id
                } else if hoveredPortObjectID == object.id {
                    hoveredPortObjectID = nil
                }
            }
            .onTapGesture(count: 2) { open(object) }
            .onTapGesture { toggleSelection(object.id) }
            .contextMenu { nodeMenu(object) }
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("workflow-canvas"))
                    .onChanged { value in
                        linkStatus = ""
                        linkDrag = LinkDrag(source: object.id, sourceOutputUID: port.sourceOutputUID, point: value.location)
                    }
                    .onEnded { value in
                        finishLink(from: object.id, sourceOutputUID: port.sourceOutputUID, at: value.location)
                    }
            )
        )
    }

    private func portDot(highlighted: Bool) -> some View {
        let diameter: CGFloat = highlighted ? 9 : 8
        return Circle()
            .fill(highlighted ? Color.accentColor : Color.white.opacity(0.94))
            .overlay(Circle().stroke(highlighted ? Color.white.opacity(0.95) : Color.black.opacity(0.22), lineWidth: 1))
            .frame(width: diameter, height: diameter)
            .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var canvasMenu: some View {
        let undoGeneration = model.workflowUndoGeneration
        Button("Undo") { model.undoWorkflowGraph() }
            .disabled(undoGeneration < 0 || !model.workflowUndoManager.canUndo)
        Button("Redo") { model.redoWorkflowGraph() }
            .disabled(undoGeneration < 0 || !model.workflowUndoManager.canRedo)
        Button("Paste") { model.pasteWorkflowObjects() }
            .disabled(model.workflowClipboard == nil)
        Divider()
        Button("Reset Zoom 100%") { resetZoom() }
        Button("Fit to Canvas") { fit() }
    }

    @ViewBuilder
    private func nodeMenu(_ object: WorkflowObject) -> some View {
        Button("Configure...") { open(object) }
        Button("Copy") {
            focusNodeForEdit(object)
            model.copySelectedWorkflowObjects()
        }
        Button("Duplicate") {
            focusNodeForEdit(object)
            model.duplicateSelectedWorkflowObjects()
        }
        Button("Delete", role: .destructive) {
            focusNodeForEdit(object)
            model.deleteWorkflowObjects(model.selectedWorkflowObjectIDs)
        }
    }

    @ViewBuilder
    private var linkToast: some View {
        if !linkStatus.isEmpty {
            Text(linkStatus)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(palette.primary)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(palette.elevated))
                .overlay(Capsule().stroke(palette.hairline, lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                .padding(.bottom, 12)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder
    private var zoomBadge: some View {
        if abs(viewport.scale - 1.0) > 0.005 {
            Button(action: resetZoom) {
                Text("\(Int((viewport.scale * 100).rounded()))% · Reset")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.black.opacity(0.28)))
            }
            .buttonStyle(.plain)
            .padding(10)
        }
    }

    private func focusNodeForEdit(_ object: WorkflowObject) {
        if !model.selectedWorkflowObjectIDs.contains(object.id) {
            model.selectedWorkflowObjectIDs = [object.id]
        }
        model.selectedWorkflowObject = object.id
    }

    private func connectionLayer(_ connection: WorkflowConnection) -> some View {
        let ends = connectionEnds(connection)
        return ZStack {
            if let ends {
                let path = curve(from: ends.start, to: ends.end)
                path.stroke(connectionColor(connection), style: StrokeStyle(lineWidth: max(1.5, 2.2 * viewport.scale), lineCap: .round))
                    .allowsHitTesting(false)
                path.stroke(Color.clear, lineWidth: 16)
                    .contentShape(path.strokedPath(StrokeStyle(lineWidth: 16, lineCap: .round)))
                    .onTapGesture { beginEditing(connection) }
                Circle()
                    .fill(palette.canvas)
                    .frame(width: 9, height: 9)
                    .overlay(Circle().stroke(connectionColor(connection), lineWidth: 1.6))
                    .position(x: (ends.start.x + ends.end.x) / 2, y: (ends.start.y + ends.end.y) / 2)
                    .onTapGesture { beginEditing(connection) }
                let label = connection.subtext.isEmpty ? modifierLabel(connection.modifiers) : connection.subtext
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: max(8, 8 * viewport.scale), weight: .medium))
                        .foregroundStyle(palette.secondary)
                        .padding(.horizontal, 3)
                        .background(Capsule().fill(palette.canvas))
                        .position(x: (ends.start.x + ends.end.x) / 2, y: (ends.start.y + ends.end.y) / 2 - 10)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var connectionPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Connection")
                .font(.system(size: 13, weight: .semibold))
            Picker("Modifier", selection: $draftModifiers) {
                Text("None").tag(0)
                Text("⌘ Command").tag(Int(Hotkey.command))
                Text("⌥ Option").tag(Int(Hotkey.option))
                Text("⌃ Control").tag(Int(Hotkey.control))
                Text("⇧ Shift").tag(Int(Hotkey.shift))
            }
            .labelsHidden()
            TextField("Label", text: $draftSubtext)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Delete", role: .destructive) {
                    if let editingConnection {
                        model.deleteWorkflowConnection(editingConnection)
                    }
                    editingConnection = nil
                }
                Spacer()
                Button("Cancel") { editingConnection = nil }
                Button("Save") { saveConnectionEdit() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func nodeDrag(_ object: WorkflowObject) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("workflow-canvas"))
            .updating($isNodeDragging) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard let workflow else { return }
                if dragBase == nil {
                    let ids = model.selectedWorkflowObjectIDs.contains(object.id) ? model.selectedWorkflowObjectIDs : [object.id]
                    if !model.selectedWorkflowObjectIDs.contains(object.id) {
                        model.selectedWorkflowObjectIDs = ids
                        model.selectedWorkflowObject = object.id
                    }
                    dragIDs = ids
                    dragBase = workflow.objects
                    dragConnections = workflow.connections
                }
                guard let base = dragBase else { return }
                let dx = value.translation.width / viewport.scale
                let dy = value.translation.height / viewport.scale
                var moved = WorkflowCanvasLogic.translated(objects: base, ids: dragIDs, dx: dx, dy: dy)
                for index in moved.indices where dragIDs.contains(moved[index].id) {
                    moved[index].position.x = max(0, moved[index].position.x)
                    moved[index].position.y = max(0, moved[index].position.y)
                }
                dragPreviewObjects = moved
            }
            .onEnded { _ in
                if let base = dragBase, let moved = dragPreviewObjects {
                    model.applyWorkflowGraph(objects: moved, connections: dragConnections)
                    model.noteGraphUndo(previousObjects: base, previousConnections: dragConnections, actionName: "Move")
                }
                dragPreviewObjects = nil
                dragBase = nil
                dragIDs = []
            }
    }

    private func finishLink(from source: UUID, sourceOutputUID: String?, at point: CGPoint) {
        defer { linkDrag = nil }
        guard let destination = nearestTarget(to: point, source: source, sourceOutputUID: sourceOutputUID) else { return }
        if let branch = storedOutputUID(sourceOutputUID) {
            if source == destination {
                linkStatus = "Objects cannot connect to themselves"
                return
            }
            model.setWorkflowBranchDestination(source: source, sourceOutputUID: branch, destination: destination)
            linkStatus = ""
            return
        }
        let existing = workflow?.connections ?? []
        if let issue = WorkflowCanvasLogic.connectionIssue(source: source, destination: destination, sourceOutputUID: nil, existing: existing) {
            linkStatus = issue == .selfLoop ? "Objects cannot connect to themselves" : "That connection already exists"
            return
        }
        if model.connectWorkflowObject(source, to: destination, sourceOutputUID: nil) {
            linkStatus = ""
        }
    }

    private func beginEditing(_ connection: WorkflowConnection) {
        editingConnection = connection.id
        draftModifiers = connection.modifiers
        draftSubtext = connection.subtext
    }

    private func saveConnectionEdit() {
        guard let editingConnection, let link = workflow?.connections.first(where: { $0.id == editingConnection }) else {
            self.editingConnection = nil
            return
        }
        let others = (workflow?.connections ?? []).filter { $0.id != link.id }
        if WorkflowCanvasLogic.connectionIssue(
            source: link.source,
            destination: link.destination,
            modifiers: draftModifiers,
            sourceOutputUID: link.sourceOutputUID,
            existing: others
        ) != nil {
            linkStatus = "That connection already exists"
            return
        }
        model.updateWorkflowConnection(editingConnection, modifiers: draftModifiers, subtext: draftSubtext)
        self.editingConnection = nil
    }

    private func select(marquee viewRect: CGRect) {
        guard let workflow else { return }
        let hits = WorkflowCanvasLogic.hitTest(marquee: canvasRect(from: viewRect), nodes: nodeFrames(workflow))
        if NSEvent.modifierFlags.contains(.shift) {
            model.selectedWorkflowObjectIDs.formUnion(hits)
        } else {
            model.selectedWorkflowObjectIDs = Set(hits)
        }
        model.selectedWorkflowObject = hits.first ?? model.selectedWorkflowObjectIDs.first
    }

    private func toggleSelection(_ id: UUID) {
        if NSEvent.modifierFlags.contains(.shift) {
            if model.selectedWorkflowObjectIDs.contains(id) {
                model.selectedWorkflowObjectIDs.remove(id)
            } else {
                model.selectedWorkflowObjectIDs.insert(id)
            }
        } else {
            model.selectedWorkflowObjectIDs = [id]
        }
        model.selectedWorkflowObject = id
    }

    private func clearSelection() {
        linkStatus = ""
        model.selectedWorkflowObjectIDs = []
        model.selectedWorkflowObject = nil
    }

    private func open(_ object: WorkflowObject) {
        model.selectedWorkflowObject = object.id
        model.selectedWorkflowObjectIDs = [object.id]
        model.openWorkflowConfig(showsWorkflow: false)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window = monitor.view?.window, event.window == window, window.attachedSheet == nil else { return false }
        if CanvasMonitorBox.isTextInput(window) { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let canvasFocused = monitor.isCanvasActive || monitor.isPointerInsideCanvas
        if flags.contains(.command) {
            switch chars {
            case "z":
                if flags.contains(.shift) { model.redoWorkflowGraph() } else { model.undoWorkflowGraph() }
                return true
            case "c":
                guard canvasFocused, !model.selectedWorkflowObjectIDs.isEmpty else { return false }
                model.copySelectedWorkflowObjects()
                return true
            case "v":
                guard canvasFocused else { return false }
                model.pasteWorkflowObjects()
                return true
            case "d":
                guard canvasFocused, !model.selectedWorkflowObjectIDs.isEmpty else { return false }
                model.duplicateSelectedWorkflowObjects()
                return true
            case "=", "+":
                guard canvasFocused else { return false }
                zoom(by: 1.15)
                return true
            case "-":
                guard canvasFocused else { return false }
                zoom(by: 1 / 1.15)
                return true
            case "0":
                guard canvasFocused else { return false }
                resetZoom()
                return true
            default:
                break
            }
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            guard canvasFocused, !model.selectedWorkflowObjectIDs.isEmpty else { return false }
            model.deleteWorkflowObjects(model.selectedWorkflowObjectIDs)
            return true
        }
        return false
    }

    private func zoom(by factor: Double) {
        let center = WorkflowPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        viewport = viewport.zoomAround(center, to: viewport.scale * factor)
    }

    private func resetZoom() {
        let center = WorkflowPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        viewport = viewport.zoomAround(center, to: 1)
    }

    private func fit() {
        guard let workflow, !workflow.objects.isEmpty else {
            viewport = CanvasViewport()
            return
        }
        let frames = nodeFrames(workflow).map(\.frame)
        let minX = frames.map(\.minX).min() ?? 0
        let minY = frames.map(\.minY).min() ?? 0
        let maxX = frames.map(\.maxX).max() ?? 1
        let maxY = frames.map(\.maxY).max() ?? 1
        let contentWidth = max(1, maxX - minX)
        let contentHeight = max(1, maxY - minY)
        let padding = 48.0
        let scale = CanvasViewport.clamped(min(
            (canvasSize.width - padding) / contentWidth,
            (canvasSize.height - padding) / contentHeight
        ))
        viewport = CanvasViewport(
            scale: scale,
            offset: WorkflowPoint(
                x: (canvasSize.width - contentWidth * scale) / 2 - minX * scale,
                y: (canvasSize.height - contentHeight * scale) / 2 - minY * scale
            )
        )
    }

    private func nodeFrames(_ workflow: Workflow) -> [CanvasNodeFrame] {
        workflow.objects.map { object in
            let size = nodeSize(object)
            return CanvasNodeFrame(
                id: object.id,
                frame: CGRect(x: object.position.x, y: object.position.y, width: size.width, height: size.height)
            )
        }
    }

    private func nodeSize(_ object: WorkflowObject) -> CGSize {
        object.kind == .argument
            ? CGSize(width: 40, height: 40)
            : CGSize(width: WorkflowNodeMetrics.nodeWidth, height: WorkflowNodeMetrics.nodeHeight)
    }

    private func viewOrigin(_ object: WorkflowObject) -> CGPoint {
        let point = viewport.canvasToView(object.position)
        return CGPoint(x: point.x, y: point.y)
    }

    private func outputCenter(_ object: WorkflowObject, sourceOutputUID: String? = nil) -> CGPoint {
        let size = nodeSize(object)
        let origin = viewOrigin(object)
        let x = origin.x + size.width * viewport.scale
        let ports = WorkflowConditionalPorts.outputs(for: object)
        guard object.kind == .conditional, !ports.isEmpty else {
            return CGPoint(x: x, y: origin.y + size.height * viewport.scale / 2)
        }
        let needle = sourceOutputUID ?? ""
        let index = ports.firstIndex { ($0.uid ?? "") == needle } ?? (ports.count - 1)
        let y = origin.y + size.height * viewport.scale * (CGFloat(index) + 0.5) / CGFloat(ports.count)
        return CGPoint(x: x, y: y)
    }

    private func inputCenter(_ object: WorkflowObject) -> CGPoint {
        let size = nodeSize(object)
        let origin = viewOrigin(object)
        return CGPoint(x: origin.x, y: origin.y + size.height * viewport.scale / 2)
    }

    private func nearestTarget(to point: CGPoint, source: UUID, sourceOutputUID: String? = nil) -> UUID? {
        guard let workflow else { return nil }
        var best: (UUID, CGFloat)?
        let output = storedOutputUID(sourceOutputUID)
        for object in workflow.objects {
            guard WorkflowCanvasLogic.connectionIssue(source: source, destination: object.id, sourceOutputUID: output, existing: workflow.connections) == nil else { continue }
            let center = inputCenter(object)
            let distance = hypot(center.x - point.x, center.y - point.y)
            guard distance <= max(24, 22 * viewport.scale) else { continue }
            if best == nil || distance < best!.1 {
                best = (object.id, distance)
            }
        }
        return best?.0
    }

    private func connectionEnds(_ connection: WorkflowConnection) -> (start: CGPoint, end: CGPoint)? {
        guard let source = activeObject(id: connection.source),
              let destination = activeObject(id: connection.destination) else { return nil }
        return (outputCenter(source, sourceOutputUID: connection.sourceOutputUID), inputCenter(destination))
    }

    private func canvasOutputPorts() -> [CanvasOutputPort] {
        activeObjects.flatMap { object in
            WorkflowConditionalPorts.outputs(for: object).map { port in
                CanvasOutputPort(objectID: object.id, sourceOutputUID: port.uid, label: port.label)
            }
        }
    }

    private func storedOutputUID(_ uid: String?) -> String? {
        guard let uid, !uid.isEmpty else { return nil }
        return uid
    }

    private func curve(from start: CGPoint, to end: CGPoint) -> Path {
        let bend = max(40, abs(end.x - start.x) * 0.45)
        var path = Path()
        path.move(to: start)
        path.addCurve(to: end, control1: CGPoint(x: start.x + bend, y: start.y), control2: CGPoint(x: end.x - bend, y: end.y))
        return path
    }

    private func canvasRect(from viewRect: CGRect) -> CGRect {
        let start = viewport.viewToCanvas(WorkflowPoint(x: viewRect.minX, y: viewRect.minY))
        let end = viewport.viewToCanvas(WorkflowPoint(x: viewRect.maxX, y: viewRect.maxY))
        return CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
    }

    private func textColor(for kind: WorkflowObjectKind) -> Color {
        kind == .automationTask ? .white : palette.nodeInk
    }

    private func connectionColor(_ connection: WorkflowConnection) -> Color {
        palette.connectionColor(modifiers: connection.modifiers, branched: connection.sourceOutputUID != nil)
    }

    private func modifierLabel(_ modifiers: Int) -> String {
        if modifiers == 0 { return "" }
        var parts: [String] = []
        if modifiers & Int(Hotkey.command) != 0 { parts.append("⌘") }
        if modifiers & Int(Hotkey.option) != 0 { parts.append("⌥") }
        if modifiers & Int(Hotkey.control) != 0 { parts.append("⌃") }
        if modifiers & Int(Hotkey.shift) != 0 { parts.append("⇧") }
        return parts.joined()
    }
}

private struct WorkflowCanvasDotGrid: View {
    var viewport: CanvasViewport

    var body: some View {
        Canvas { context, size in
            let spacing = 18 * viewport.scale
            guard spacing >= 2 else { return }
            func phase(_ value: Double) -> CGFloat {
                let remainder = CGFloat(value).truncatingRemainder(dividingBy: spacing)
                return remainder < 0 ? remainder + spacing : remainder
            }
            let radius = max(0.45, 0.6 * viewport.scale)
            let diameter = radius * 2
            let shading = GraphicsContext.Shading.color(Color.black.opacity(0.065))
            var x = phase(viewport.offset.x)
            while x < size.width + diameter {
                var y = phase(viewport.offset.y)
                while y < size.height + diameter {
                    let rect = CGRect(x: x - radius, y: y - radius, width: diameter, height: diameter)
                    context.fill(Path(ellipseIn: rect), with: shading)
                    y += spacing
                }
                x += spacing
            }
        }
        .allowsHitTesting(false)
    }
}

private enum BackgroundDrag {
    case pan(WorkflowPoint)
    case marquee(CGPoint)
}

private struct LinkDrag {
    var source: UUID
    var sourceOutputUID: String?
    var point: CGPoint
}

struct WorkflowCanvasPort: Identifiable {
    var uid: String?
    var label: String
    var id: String { uid ?? "default" }
}

enum WorkflowConditionalPorts {
    static func outputs(for object: WorkflowObject) -> [WorkflowCanvasPort] {
        guard object.kind == .conditional else {
            return [WorkflowCanvasPort(uid: nil, label: "")]
        }
        var ports: [WorkflowCanvasPort] = []
        for condition in object.config["conditions"]?.arrayValue ?? [] {
            guard let bits = condition.objectValue else { continue }
            let uid = bits[string: "uid"].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !uid.isEmpty else { continue }
            let label = bits[string: "outputlabel"].trimmingCharacters(in: .whitespacesAndNewlines)
            ports.append(WorkflowCanvasPort(uid: uid, label: label.isEmpty ? uid : label))
        }
        ports.append(WorkflowCanvasPort(uid: "", label: "else"))
        return ports
    }
}

private struct CanvasOutputPort: Identifiable {
    var objectID: UUID
    var sourceOutputUID: String?
    var label: String
    var id: String { "\(objectID.uuidString)|\(sourceOutputUID ?? "default")" }
}

@MainActor
final class CanvasMonitorBox {
    var viewport = CanvasViewport()
    var onViewport: ((CanvasViewport) -> Void)?
    var onSpace: ((Bool) -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    weak var view: NSView?
    var isCanvasActive = true
    private var tokens: [Any] = []
    private var middleLast: NSPoint?

    func start() {
        guard tokens.isEmpty else { return }
        let mask: NSEvent.EventTypeMask = [.scrollWheel, .keyDown, .keyUp, .otherMouseDown, .otherMouseDragged, .otherMouseUp, .leftMouseDown, .rightMouseDown]
        let token = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.handle(event) ?? event
        }
        if let token {
            tokens.append(token)
        }
    }

    func stop() {
        for token in tokens { NSEvent.removeMonitor(token) }
        tokens.removeAll()
        middleLast = nil
    }

    func handle(_ event: NSEvent) -> NSEvent? {
        guard let view, let window = view.window else { return event }
        if window.attachedSheet != nil { return event }
        if let eventWindow = event.window, eventWindow != window { return event }
        switch event.type {
        case .scrollWheel:
            guard Self.contains(event, in: view) else { return event }
            let scale: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 14
            viewport.offset.x += event.scrollingDeltaX * scale
            viewport.offset.y += event.scrollingDeltaY * scale
            onViewport?(viewport)
            return nil
        case .otherMouseDown:
            guard event.buttonNumber == 2, Self.contains(event, in: view) else { return event }
            middleLast = event.locationInWindow
            return nil
        case .otherMouseDragged:
            guard let last = middleLast else { return event }
            viewport.offset.x += event.locationInWindow.x - last.x
            viewport.offset.y -= event.locationInWindow.y - last.y
            middleLast = event.locationInWindow
            onViewport?(viewport)
            return nil
        case .otherMouseUp:
            middleLast = nil
            return event
        case .leftMouseDown, .rightMouseDown:
            if event.window == window {
                isCanvasActive = isPointerInsideCanvas
            }
            return event
        case .keyDown:
            if event.keyCode == 49, !Self.isTextInput(window), isPointerInsideCanvas {
                onSpace?(true)
                return nil
            }
            if onKey?(event) == true { return nil }
            return event
        case .keyUp:
            if event.keyCode == 49 { onSpace?(false) }
            return event
        default:
            return event
        }
    }

    var isPointerInsideCanvas: Bool {
        guard let view, let window = view.window else { return false }
        let local = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return view.bounds.contains(local)
    }

    static func isTextInput(_ window: NSWindow?) -> Bool {
        let responder = window?.firstResponder
        return responder is NSTextView || responder is NSTextField
    }

    private static func contains(_ event: NSEvent, in view: NSView) -> Bool {
        let local = view.convert(event.locationInWindow, from: nil)
        return view.bounds.contains(local)
    }
}

private struct CanvasMonitorHost: NSViewRepresentable {
    var box: CanvasMonitorBox
    var viewport: CanvasViewport
    var onViewport: (CanvasViewport) -> Void
    var onSpace: (Bool) -> Void
    var onKey: (NSEvent) -> Bool

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        box.view = view
        box.start()
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        box.view = nsView
        box.onViewport = onViewport
        box.onSpace = onSpace
        box.onKey = onKey
        if box.viewport != viewport {
            box.viewport = viewport
        }
    }
}
