import CoreGraphics
import Foundation

/// Zoom and pan for the workflow canvas. `scale` stays inside 0.35...2.5.
/// A view point is `offset + canvasPoint * scale`.
public struct CanvasViewport: Sendable, Equatable {
    public static let minimumScale = 0.35
    public static let maximumScale = 2.5

    public var scale: Double
    public var offset: WorkflowPoint

    public init(scale: Double = 1, offset: WorkflowPoint = WorkflowPoint()) {
        self.scale = Self.clamped(scale)
        self.offset = offset
    }

    public static func clamped(_ scale: Double) -> Double {
        min(maximumScale, max(minimumScale, scale))
    }

    public func canvasToView(_ point: WorkflowPoint) -> WorkflowPoint {
        WorkflowPoint(x: offset.x + point.x * scale, y: offset.y + point.y * scale)
    }

    public func viewToCanvas(_ point: WorkflowPoint) -> WorkflowPoint {
        guard scale != 0 else { return point }
        return WorkflowPoint(x: (point.x - offset.x) / scale, y: (point.y - offset.y) / scale)
    }

    /// Changes the scale while keeping the canvas point under `viewPoint` fixed.
    public func zoomAround(_ viewPoint: WorkflowPoint, to newScale: Double) -> CanvasViewport {
        let canvasPoint = viewToCanvas(viewPoint)
        let scale = Self.clamped(newScale)
        return CanvasViewport(
            scale: scale,
            offset: WorkflowPoint(
                x: viewPoint.x - canvasPoint.x * scale,
                y: viewPoint.y - canvasPoint.y * scale
            )
        )
    }
}

public struct CanvasNodeFrame: Sendable, Equatable, Identifiable {
    public var id: UUID
    public var frame: CGRect

    public init(id: UUID, frame: CGRect) {
        self.id = id
        self.frame = frame
    }
}

public enum WorkflowCanvasConnectionIssue: Sendable, Equatable {
    case selfLoop
    case duplicate
}

/// Objects and the connections that stay inside that set, with fresh ids.
public struct WorkflowCanvasClipboard: Sendable, Equatable, Codable {
    public var objects: [WorkflowObject]
    public var connections: [WorkflowConnection]

    public init(objects: [WorkflowObject], connections: [WorkflowConnection]) {
        self.objects = objects
        self.connections = connections
    }

    /// Copies `objects` and only the connections whose ends are both selected.
    /// Node ids are already remapped, so the clipboard does not alias the canvas.
    public static func copy(objects: [WorkflowObject], connections: [WorkflowConnection]) -> WorkflowCanvasClipboard {
        let selected = Set(objects.map(\.id))
        let kept = connections.filter { selected.contains($0.source) && selected.contains($0.destination) }
        return WorkflowCanvasClipboard(objects: objects, connections: kept).remapped(dx: 0, dy: 0)
    }

    /// A second remap, shifted by `dx`/`dy`, so each paste is a new subgraph.
    public func pasted(dx: Double = 32, dy: Double = 32) -> WorkflowCanvasClipboard {
        remapped(dx: dx, dy: dy)
    }

    private func remapped(dx: Double, dy: Double) -> WorkflowCanvasClipboard {
        var idMap: [UUID: UUID] = [:]
        var copied: [WorkflowObject] = []
        copied.reserveCapacity(objects.count)
        for var object in objects {
            let newID = UUID()
            idMap[object.id] = newID
            object.id = newID
            object.alfredUID = newID.uuidString
            object.position.x += dx
            object.position.y += dy
            copied.append(object)
        }
        let links = connections.compactMap { link -> WorkflowConnection? in
            guard let source = idMap[link.source], let destination = idMap[link.destination] else { return nil }
            var copy = link
            copy.id = UUID()
            copy.source = source
            copy.destination = destination
            return copy
        }
        return WorkflowCanvasClipboard(objects: copied, connections: links)
    }
}

public enum WorkflowCanvasLogic {
    /// Nodes whose frame overlaps the marquee, in the order given.
    public static func hitTest(marquee: CGRect, nodes: [CanvasNodeFrame]) -> [UUID] {
        nodes.filter { $0.frame.intersects(marquee) }.map(\.id)
    }

    public static func translated(objects: [WorkflowObject], ids: Set<UUID>, dx: Double, dy: Double) -> [WorkflowObject] {
        objects.map { object in
            guard ids.contains(object.id) else { return object }
            var copy = object
            copy.position.x += dx
            copy.position.y += dy
            return copy
        }
    }

    /// Rejects a connection from a node to itself, and a connection that
    /// matches an existing one on source, destination, modifiers and output.
    public static func connectionIssue(
        source: UUID,
        destination: UUID,
        modifiers: Int = 0,
        sourceOutputUID: String? = nil,
        existing: [WorkflowConnection]
    ) -> WorkflowCanvasConnectionIssue? {
        if source == destination { return .selfLoop }
        let output = sourceOutputUID ?? ""
        let duplicate = existing.contains { link in
            link.source == source
                && link.destination == destination
                && link.modifiers == modifiers
                && (link.sourceOutputUID ?? "") == output
        }
        return duplicate ? .duplicate : nil
    }
}
