import AppKit
import JfredCore
import SwiftUI

/// Builds the pasteboard payload for a launcher row drag.
enum LauncherDragItems {
    static func pasteboardItem(for item: SearchResult, clips: [ClipItem], snippetText: String?) -> NSPasteboardItem {
        let board = NSPasteboardItem()
        switch item.kind {
        case "file", "folder", "app", "place":
            let expanded = (item.payload as NSString).expandingTildeInPath
            if isImagePath(expanded), FileManager.default.fileExists(atPath: expanded), let image = NSImage(contentsOfFile: expanded) {
                writeImage(image, file: URL(fileURLWithPath: expanded), to: board)
                return board
            }
            if writeFile(item.payload, to: board) { return board }
        case "url":
            if writeURL(item.payload, to: board) { return board }
        case "clipboard":
            if let clip = clips.first(where: { $0.id.uuidString == item.payload }) {
                if clip.kind == "image", let file = clip.imageFile {
                    let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
                    if let image = NSImage(contentsOf: url) {
                        writeImage(image, file: url, to: board)
                        return board
                    }
                }
                if clip.kind == "file", let path = clip.filePaths?.first, writeFile(path, to: board) {
                    return board
                }
                board.setString(clip.text.isEmpty ? item.title : clip.text, forType: .string)
                return board
            }
        case "snippet":
            board.setString(snippetText ?? item.title, forType: .string)
            return board
        default:
            break
        }
        let path = (item.payload as NSString).expandingTildeInPath
        if isImagePath(path), FileManager.default.fileExists(atPath: path), let image = NSImage(contentsOfFile: path) {
            writeImage(image, file: URL(fileURLWithPath: path), to: board)
            return board
        }
        if writeFile(item.payload, to: board) { return board }
        if writeURL(item.payload, to: board) { return board }
        if item.kind == "workflow" {
            if let payload = WorkflowRunPayload.decode(item.payload), !payload.argument.isEmpty {
                let arg = payload.argument
                let expandedArg = (arg as NSString).expandingTildeInPath
                if isImagePath(expandedArg), FileManager.default.fileExists(atPath: expandedArg), let image = NSImage(contentsOfFile: expandedArg) {
                    writeImage(image, file: URL(fileURLWithPath: expandedArg), to: board)
                    return board
                }
                if writeFile(arg, to: board) { return board }
                if writeURL(arg, to: board) { return board }
                board.setString(arg, forType: .string)
                return board
            }
            let text = item.subtitle.isEmpty ? item.title : "\(item.title)\n\(item.subtitle)"
            board.setString(text, forType: .string)
            return board
        }
        let text = item.payload.isEmpty ? item.title : item.payload
        board.setString(text, forType: .string)
        return board
    }

    private static func writeFile(_ path: String, to item: NSPasteboardItem) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/"), FileManager.default.fileExists(atPath: expanded) else { return false }
        let url = URL(fileURLWithPath: expanded)
        item.setString(url.absoluteString, forType: .fileURL)
        return true
    }

    private static func writeURL(_ text: String, to item: NSPasteboardItem) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" || scheme == "file" || scheme == "mailto" else { return false }
        item.setString(url.absoluteString, forType: .URL)
        item.setString(url.absoluteString, forType: .string)
        return true
    }

    private static func writeImage(_ image: NSImage, file: URL?, to item: NSPasteboardItem) {
        if let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
            if let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
            }
        }
        if let file {
            item.setString(file.absoluteString, forType: .fileURL)
        }
    }

    private static func isImagePath(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "gif", "tif", "tiff", "heic", "webp", "bmp"].contains(ext)
    }
}

extension AppModel {
    func launcherPasteboardItem(for item: SearchResult) -> NSPasteboardItem {
        let snippet = item.kind == "snippet" ? (snippets.first { $0.id.uuidString == item.payload }?.text ?? item.title) : nil
        return LauncherDragItems.pasteboardItem(for: item, clips: clips, snippetText: snippet)
    }
}

/// Transparent hit target over a launcher row. Clicks and hover stay intact; a
/// drag of at least 5 points starts an `NSDraggingSession`.
struct LauncherRowDragSource: NSViewRepresentable {
    var onClick: (Int) -> Void
    var onHover: (Bool) -> Void
    var onSessionChange: (Bool) -> Void
    var itemProvider: () -> NSPasteboardItem

    func makeNSView(context: Context) -> LauncherDragSourceView {
        let view = LauncherDragSourceView()
        apply(view)
        return view
    }

    func updateNSView(_ view: LauncherDragSourceView, context: Context) {
        apply(view)
    }

    private func apply(_ view: LauncherDragSourceView) {
        view.onClick = onClick
        view.onHover = onHover
        view.onSessionChange = onSessionChange
        view.itemProvider = itemProvider
    }
}

final class LauncherDragSourceView: NSView, NSDraggingSource {
    var onClick: (Int) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onSessionChange: (Bool) -> Void = { _ in }
    var itemProvider: () -> NSPasteboardItem = { NSPasteboardItem() }
    private var downLocation: NSPoint?
    private var didDrag = false
    private var tracking: NSTrackingArea?

    override var isOpaque: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard bounds.contains(point) else { return nil }
        switch NSApp.currentEvent?.type {
        case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
            return nil
        default:
            return super.hitTest(point)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    /// A row can appear under a still pointer; hover selection then waits for
    /// the pointer to move inside it.
    override func mouseMoved(with event: NSEvent) { onHover(true) }

    override func mouseDown(with event: NSEvent) {
        downLocation = event.locationInWindow
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = downLocation, !didDrag else { return }
        let dx = event.locationInWindow.x - origin.x
        let dy = event.locationInWindow.y - origin.y
        guard hypot(dx, dy) >= 5 else { return }
        let writer = itemProvider()
        downLocation = nil
        didDrag = true
        let icon = Self.previewIcon(for: writer)
        let dragItem = NSDraggingItem(pasteboardWriter: writer)
        dragItem.setDraggingFrame(NSRect(x: bounds.midX - 16, y: bounds.midY - 16, width: 32, height: 32), contents: icon)
        onSessionChange(true)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }

    private static func previewIcon(for item: NSPasteboardItem) -> NSImage {
        if let fileURLText = item.string(forType: .fileURL), let url = URL(string: fileURLText) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        if let png = item.data(forType: .png), let image = NSImage(data: png) {
            return image
        }
        if let tiff = item.data(forType: .tiff), let image = NSImage(data: tiff) {
            return image
        }
        if item.string(forType: .URL) != nil,
           let icon = NSImage(systemSymbolName: "link", accessibilityDescription: nil) {
            return icon
        }
        return NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil) ?? NSImage(size: NSSize(width: 32, height: 32))
    }

    override func mouseUp(with event: NSEvent) {
        defer { downLocation = nil }
        guard !didDrag else { return }
        onClick(max(1, event.clickCount))
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        didDrag = false
        onSessionChange(false)
        guard let panel = window as? NSPanel, panel.isVisible, NSApp.isActive else { return }
        panel.makeKey()
    }
}
