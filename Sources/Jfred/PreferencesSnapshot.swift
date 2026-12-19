import AppKit
import JfredCore
import SwiftUI

/// Offscreen Preferences captures used to verify layout. Never starts the
/// launcher, never installs hotkeys, and never reads the user's saved state.
enum PreferencesSnapshot {
    enum Failure: Error, CustomStringConvertible {
        case missingView
        case captureFailed(String)

        var description: String {
            switch self {
            case .missingView: "The snapshot window has no content view."
            case .captureFailed(let name): "Could not capture \(name)."
            }
        }
    }

    @MainActor
    private static func preferencesAreDark(_ model: AppModel) -> Bool {
        WorkflowAppearance.isDark(
            themeID: model.preferences.themeID,
            customThemes: model.preferences.customThemes,
            systemIsDark: WorkflowSystemAppearance.currentIsDark()
        )
    }

    @MainActor
    static func render(model: AppModel, directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let env = ProcessInfo.processInfo.environment
        if let themeID = env["JFRED_SNAPSHOT_THEME"], !themeID.isEmpty {
            model.preferences.themeID = themeID
        }
        let requestedSections: [PrefSection] = {
            if let raw = env["JFRED_SNAPSHOT_SECTIONS"], !raw.isEmpty {
                let parsed = raw
                    .split(separator: ",")
                    .compactMap { PrefSection(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
                if !parsed.isEmpty { return parsed }
            }
            return [PrefSection(rawValue: PreferencesSidebar.defaultSelection) ?? .general, .update]
        }()

        let window = NSWindow(
            contentRect: NSRect(x: -12_000, y: -12_000, width: 1180, height: 766),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.title = ""
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .none
        let isDark = preferencesAreDark(model)
        let canvas = JfredColor.canvasNS(dark: isDark)
        window.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
        window.backgroundColor = canvas
        window.isOpaque = true
        window.isRestorable = false
        window.animationBehavior = .none
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.transient, .ignoresCycle, .stationary]

        let host = NSHostingView(
            rootView: PreferencesShell(model: model)
                .frame(minWidth: 1180, minHeight: 766)
                .frame(width: 1180, height: 766)
        )
        host.wantsLayer = true
        host.layer?.backgroundColor = canvas.cgColor
        window.contentView = host
        window.setContentSize(NSSize(width: 1180, height: 766))
        window.orderBack(nil)
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))

        for section in requestedSections {
            model.section = section
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            try capture(window, to: directory.appendingPathComponent("prefs-\(section.rawValue).png"))
        }

        window.orderOut(nil)
        window.close()
    }

    @MainActor
    private static func capture(_ window: NSWindow, to url: URL) throws {
        if captureWithScreencapture(window, to: url) { return }

        // Fallback when window-server capture is unavailable.
        guard let view = window.contentView?.superview ?? window.contentView else {
            throw Failure.missingView
        }
        view.layoutSubtreeIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            throw Failure.captureFailed(url.lastPathComponent)
        }
        let isDark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        JfredColor.canvasNS(dark: isDark).setFill()
        bounds.fill()
        NSGraphicsContext.restoreGraphicsState()
        view.cacheDisplay(in: bounds, to: rep)
        guard let png = rep.representation(using: .png, properties: [:]) else {
            throw Failure.captureFailed(url.lastPathComponent)
        }
        try png.write(to: url, options: .atomic)
    }

    /// Capture the window as the window server composites it, including
    /// toolbar item glass that cacheDisplay does not paint.
    @MainActor
    private static func captureWithScreencapture(_ window: NSWindow, to url: URL) -> Bool {
        let previousOrigin = window.frame.origin
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            // Park at the far bottom-right for a brief, unfocused flash.
            let origin = NSPoint(
                x: max(visible.minX, visible.maxX - window.frame.width - 8),
                y: visible.minY + 8
            )
            window.setFrameOrigin(origin)
        }
        window.orderFrontRegardless()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-l", String(window.windowNumber), "-o", "-x", url.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            window.setFrameOrigin(previousOrigin)
            window.orderBack(nil)
            return false
        }

        window.setFrameOrigin(previousOrigin)
        window.orderBack(nil)

        guard process.terminationStatus == 0,
              FileManager.default.fileExists(atPath: url.path),
              (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) ?? 0 > 0 else {
            try? FileManager.default.removeItem(at: url)
            return false
        }
        return true
    }
}
