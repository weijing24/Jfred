import AppKit
import Combine
import JfredCore
import QuartzCore
import QuickLookUI
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// `LauncherPlacement.placedFrame` already clamps to the target screen's
    /// visibleFrame. Returning the rect unchanged stops AppKit from clamping a
    /// cross-display `setFrame` against a stale screen, often `NSScreen.main`.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class LauncherController {
    let model: AppModel
    private var panel: LauncherPanel?
    private var largePanel: NSPanel?
    nonisolated(unsafe) private var keyMonitor: Any?
    nonisolated(unsafe) private var mouseMonitor: Any?
    nonisolated(unsafe) private var globalMonitor: Any?
    nonisolated(unsafe) private var scrollMonitor: Any?
    private var quickLookPath: String?
    private var quickLookController: QuickLookPreviewController?
    /// The user's position. Layout reads these and does not write them, so a
    /// temporary slide away from the Dock is not the next summon's position.
    private var pinnedTop: CGFloat?
    private var pinnedCenterX: CGFloat?
    private var hasPlaced = false
    /// Bumped by show, hide, and layout so a superseded height animation does not
    /// count as the current placement.
    private var layoutToken = 0
    private var localDrag: (mouse: NSPoint, origin: NSPoint)?

    init(model: AppModel) {
        self.model = model
        if let anchor = LauncherAnchorStore.load() {
            pinnedTop = anchor.top
            pinnedCenterX = anchor.centerX
        }
    }

    func install() {
        let panel = LauncherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 760, height: 120),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        // Ordering the panel on or off must not slide it in from the last frame.
        panel.animationBehavior = .none
        // The mouse monitors move the panel. Window-background dragging applies
        // the same drag a second time, so a small movement throws the panel.
        panel.isMovableByWindowBackground = false
        let host = NSHostingView(rootView: LauncherRoot(model: model))
        host.frame = panel.contentView?.bounds ?? .zero
        host.autoresizingMask = [.width, .height]
        host.sizingOptions = []
        panel.contentView = host
        self.panel = panel
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.launcherDragActive, self.panel?.isVisible == false else { return }
                self.panel?.orderFrontRegardless()
            }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.localMouse(event) ?? event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            self?.globalMouse(event)
        }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.localScroll(event) ?? event
        }
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
    }

    func showQuickLook(path: String) {
        quickLookPath = path
        let controller = quickLookController ?? QuickLookPreviewController()
        quickLookController = controller
        controller.path = path
        guard let preview = QLPreviewPanel.shared() else { return }
        preview.dataSource = controller
        preview.delegate = controller
        preview.reloadData()
        if let panel, let screen = panel.screen ?? NSScreen.main {
            var frame = preview.frame
            if frame.width < 480 { frame.size.width = 640 }
            if frame.height < 320 { frame.size.height = 480 }
            frame.origin.x = panel.frame.midX - frame.width / 2
            frame.origin.y = max(screen.visibleFrame.minY + 40, panel.frame.minY - frame.height - 12)
            preview.setFrame(frame, display: false)
        }
        preview.makeKeyAndOrderFront(nil)
    }

    func show() {
        guard let panel else { return }
        localDrag = nil
        let placement = summonPlacement()
        pin(top: placement.top, centerX: placement.centerX)
        hasPlaced = true
        let frame = panelFrame(for: panel)
        layoutToken += 1
        // Always place, including when the rect already matches. A hidden panel
        // can report the target frame while WindowServer still has it elsewhere.
        panel.setFrame(frame, display: true, animate: false)
        // A nonactivating panel can take keystrokes without pulling other
        // Jfred windows, such as Preferences, in front of Finder.
        // Ordering across a Space or fullscreen app can shift the panel after
        // the first setFrame, so put the computed frame back if it moved.
        panel.orderFrontRegardless()
        if panel.frame != frame {
            panel.setFrame(frame, display: true, animate: false)
        }
        panel.makeKey()
        panel.invalidateShadow()
    }

    func invalidateShadow() {
        panel?.invalidateShadow()
    }

    func cancelPanelDrag() {
        localDrag = nil
    }

    func hide() {
        localDrag = nil
        layoutToken += 1
        panel?.orderOut(nil)
    }

    /// `animated` only eases a height change of a panel that is already on screen.
    /// The hotkey path passes false so the window appears where it will stay.
    /// Hidden panels are left alone; `show` places them when they open.
    func layout(animated: Bool = true) {
        guard let panel, panel.isVisible, hasPlaced || pinnedTop != nil else { return }
        let frame = panelFrame(for: panel)
        guard frame != panel.frame else { return }
        let heightDelta = abs(frame.height - panel.frame.height)
        let centerStable = abs(frame.midX - panel.frame.midX) < 0.5
        layoutToken += 1
        let token = layoutToken
        if animated && panel.isVisible && heightDelta > 0.5 && centerStable {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.08
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                panel.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.layoutToken == token else { return }
                    self.panel?.invalidateShadow()
                }
            }
            return
        }
        panel.setFrame(frame, display: true, animate: false)
        panel.invalidateShadow()
    }

    private func panelFrame(for panel: NSPanel) -> NSRect {
        if model.activeWorkflowView != nil {
            let current = panel.frame
            let placement = LauncherPlacement(
                top: pinnedTop ?? current.maxY,
                centerX: pinnedCenterX ?? current.midX
            )
            return workflowFrame(placement)
        }
        let theme = LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes)
        let rows = min(listRowCount(), LauncherMetrics.visibleRows)
        let listHeight = LauncherMetrics.listHeight(rows: rows, rowHeight: theme.rowHeight)
        let buffer: CGFloat = model.fileBuffer.isEmpty ? 0 : 34
        let header = theme.paddingV + theme.queryBoxHeight + (rows > 0 ? 6 : theme.paddingV)
        let height = header + buffer + listHeight + (rows > 0 ? theme.paddingV : 0)
        let preview = model.isClipboardViewerVisible
            ? LauncherMetrics.clipboardPreviewWidth
            : 0
        let width = theme.width + preview
        let current = panel.frame
        let placement = LauncherPlacement(
            top: pinnedTop ?? current.maxY,
            centerX: pinnedCenterX ?? current.midX
        )
        // `panel.screen` is nil while the panel is ordered out. Falling back to
        // the main display clamped every summon onto that display.
        return placement.placedFrame(width: width, height: height, visibleFrames: visibleFrames())
    }

    private func visibleFrames() -> [CGRect] {
        NSScreen.screens.map(\.visibleFrame)
    }

    private func listRowCount() -> Int {
        if model.actionPanelVisible {
            return max(model.launcherActions.count, 1)
        }
        if model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !model.isClipboardViewerVisible {
            return 0
        }
        return max(model.results.count, 1)
    }

    func showLarge(_ text: String, size: Double, font: String) {
        let mouseScreen = screenUnderMouse()
        let target = model.preferences.largeTypeShowOnMouseScreen ? (mouseScreen ?? NSScreen.main) : NSScreen.main
        let panel = NSPanel(
            contentRect: target?.frame ?? NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: LargeTypeView(text: text, size: size, fontName: font, fitBackground: model.preferences.largeTypeBackgroundMode == "fit") { [weak self] in
            self?.largePanel?.orderOut(nil)
            self?.largePanel = nil
        })
        panel.contentView = host
        if let screen = target ?? NSScreen.screens.first {
            panel.setFrame(screen.frame, display: true)
        }
        panel.makeKeyAndOrderFront(nil)
        largePanel = panel
    }

    private func isOnVisibleScreen(_ frame: NSRect) -> Bool {
        LauncherPlacement.isOnScreen(frame, visibleFrames: visibleFrames())
    }

    private func globalMouse(_ event: NSEvent) {
        guard model.launcherVisible, let panel else { return }
        if model.launcherDragActive { return }
        let loc = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown, .rightMouseDown:
            // Clicks that miss the panel dismiss it. Overlapping frames from
            // overlays are not a drag; only the local monitor moves the panel.
            if !panel.frame.contains(loc) {
                model.hideLauncher(reactivate: false)
            }
        default:
            break
        }
    }

    private func localMouse(_ event: NSEvent) -> NSEvent? {
        guard let panel else { return event }
        if !model.launcherVisible || !panel.isVisible {
            localDrag = nil
            return event
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            let inside = event.window === panel && panel.frame.contains(NSEvent.mouseLocation)
            if !inside {
                model.hideLauncher(reactivate: false)
                return event
            }
        }
        guard event.window === panel else { return event }
        let loc = NSEvent.mouseLocation
        switch event.type {
        case .leftMouseDown:
            if model.activeWorkflowView != nil || hitIsDragSource(event) || hitIsTextControl(event) {
                localDrag = nil
                return event
            }
            localDrag = (loc, panel.frame.origin)
            return event
        case .leftMouseDragged:
            if model.launcherDragActive { return event }
            guard let drag = localDrag else { return event }
            let dx = loc.x - drag.mouse.x
            let dy = loc.y - drag.mouse.y
            guard hypot(dx, dy) >= 3 else { return event }
            panel.setFrameOrigin(NSPoint(x: drag.origin.x + dx, y: drag.origin.y + dy))
            rememberDraggedFrame(of: panel)
            return nil
        case .leftMouseUp:
            localDrag = nil
            return event
        default:
            return event
        }
    }

    private func rememberDraggedFrame(of panel: NSPanel) {
        pin(top: panel.frame.maxY, centerX: panel.frame.midX)
    }

    private func pin(top: CGFloat, centerX: CGFloat) {
        pinnedTop = top
        pinnedCenterX = centerX
        guard model.preferences.launcherScreenPolicy == .rememberPosition else { return }
        LauncherAnchorStore.save(top: top, centerX: centerX)
    }

    /// The query field is first responder, so the wheel can miss the result
    /// list. Forward the event to the scroll view under the pointer (or the
    /// clipboard history list) without changing the selection or hiding.
    private func localScroll(_ event: NSEvent) -> NSEvent? {
        guard model.launcherVisible, event.window === panel, let panel, let content = panel.contentView else { return event }
        let point = content.convert(event.locationInWindow, from: nil)
        let hit = content.hitTest(point)
        if let scroll = enclosingScrollView(hit) {
            scroll.scrollWheel(with: event)
            return nil
        }
        let viewer = model.isClipboardViewerVisible
        if viewer, let scroll = resultsScrollView(), pointerIsOverResultList(point, in: content) {
            scroll.scrollWheel(with: event)
            return nil
        }
        return event
    }

    private func enclosingScrollView(_ view: NSView?) -> NSScrollView? {
        var current = view
        while let view = current {
            if let scroll = view as? NSScrollView { return scroll }
            current = view.superview
        }
        return nil
    }

    private func resultsScrollView() -> NSScrollView? {
        guard let content = panel?.contentView else { return nil }
        let views = scrollViews(in: content)
        guard !views.isEmpty else { return nil }
        return views.min { lhs, rhs in
            lhs.convert(lhs.bounds, to: content).minX < rhs.convert(rhs.bounds, to: content).minX
        }
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        var found: [NSScrollView] = []
        if let scroll = view as? NSScrollView { found.append(scroll) }
        for child in view.subviews {
            found.append(contentsOf: scrollViews(in: child))
        }
        return found
    }

    private func pointerIsOverResultList(_ point: NSPoint, in content: NSView) -> Bool {
        let theme = LauncherTheme.by(id: model.preferences.themeID, custom: model.preferences.customThemes)
        let bounds = content.bounds
        let listMaxX = bounds.minX + theme.width
        if point.x < bounds.minX || point.x > listMaxX { return false }
        if content.isFlipped {
            let queryBottom = bounds.minY + theme.paddingV + theme.queryBoxHeight + 6
            return point.y >= queryBottom
        }
        let queryBottom = bounds.maxY - (theme.paddingV + theme.queryBoxHeight + 6)
        return point.y <= queryBottom
    }

    /// Return, Escape, Tab and the arrows confirm, cancel or move an IME
    /// candidate. While the field editor has marked text, those keys belong to
    /// the input method. Swallowing them searches or dismisses the launcher
    /// before the candidate is committed.
    private func defersToInputMethod(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 36, 76, 53, 48, 123, 124, 125, 126:
            break
        default:
            return false
        }
        return editingTextView()?.hasMarkedText() == true
    }

    private func editingTextView() -> NSTextView? {
        guard let responder = panel?.firstResponder else { return nil }
        if let editor = responder as? NSTextView { return editor }
        if let field = responder as? NSTextField { return field.currentEditor() as? NSTextView }
        return nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard model.launcherVisible, panel?.isKeyWindow == true else { return event }
        if defersToInputMethod(event) { return event }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if event.type == .flagsChanged {
            model.setWorkflowModifiers(flags)
            return event
        }
        model.setWorkflowModifiers(flags)
        if model.activeWorkflowView != nil {
            return handleWorkflowViewKey(event, flags: flags)
        }
        if model.actionPanelVisible {
            if flags.contains(.command),
               let chars = event.charactersIgnoringModifiers,
               let number = Int(chars),
               (1...9).contains(number) {
                model.commitAction(at: number - 1)
                return nil
            }
            switch event.keyCode {
            case 125: model.moveAction(1); return nil
            case 126: model.moveAction(-1); return nil
            case 36, 76: model.commitAction(); return nil
            case 53, 123: model.backActions(); return nil
            default: model.closeActions()
            }
        }
        switch event.keyCode {
        case 125:
            model.move(1)
            return nil
        case 126:
            if flags.contains(.option) {
                model.addBuffer()
                return nil
            }
            model.move(-1)
            return nil
        case 36, 76:
            model.commit(flags: flags)
            return nil
        case 53:
            model.hideLauncher(reactivate: true)
            return nil
        case 48:
            model.completeSelected()
            return nil
        case 124:
            if showsActions(flags) { model.showActions() }
            return nil
        case 63 where model.preferences.uaShowFunction:
            model.showActions()
            return nil
        case 59 where model.preferences.uaShowControl:
            model.showActions()
            return nil
        case 62 where model.preferences.uaShowControl:
            model.showActions()
            return nil
        case 54 where model.preferences.uaShowCommand:
            model.showActions()
            return nil
        case 55 where model.preferences.uaShowCommand:
            model.showActions()
            return nil
        default:
            break
        }
        if flags.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if let number = Int(chars), (1...9).contains(number) {
                model.commitIndex(number - 1)
                return nil
            }
            if chars == "c" { model.copySelected(); return nil }
            if chars == "l" { model.largeTypeSelected(); return nil }
            if chars == "y" { model.quickLookSelected(); return nil }
            if chars == "k" { model.showActions(); return nil }
        }
        return event
    }

    private func handleWorkflowViewKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> NSEvent? {
        if flags.contains(.command), let chars = event.charactersIgnoringModifiers?.lowercased() {
            if chars == "r" {
                model.triggerWorkflowViewRefresh()
                return nil
            }
            if chars == "0" {
                model.fitWorkflowView()
                return nil
            }
            if chars == "1" {
                model.actualSizeWorkflowView()
                return nil
            }
        }
        switch event.keyCode {
        case 53:
            model.dismissWorkflowView()
            return nil
        case 36, 76:
            model.commitActiveWorkflowView(modifier: WorkflowCoordinator.workflowModifier(flags))
            return nil
        case 123:
            if case .grid = model.activeWorkflowView, panel?.firstResponder is NSTextView, !model.workflowGridFilter.isEmpty {
                return event
            }
            model.nudgeWorkflowView(dx: -1, dy: 0)
            return nil
        case 124:
            if case .grid = model.activeWorkflowView, panel?.firstResponder is NSTextView, !model.workflowGridFilter.isEmpty {
                return event
            }
            model.nudgeWorkflowView(dx: 1, dy: 0)
            return nil
        case 125:
            model.nudgeWorkflowView(dx: 0, dy: 1)
            return nil
        case 126:
            model.nudgeWorkflowView(dx: 0, dy: -1)
            return nil
        case 116:
            if case .pdf = model.activeWorkflowView {
                model.stepWorkflowPDF(by: -1)
                return nil
            }
            return event
        case 121:
            if case .pdf = model.activeWorkflowView {
                model.stepWorkflowPDF(by: 1)
                return nil
            }
            return event
        case 27, 78:
            if case .text = model.activeWorkflowView { return event }
            if case .grid = model.activeWorkflowView { return event }
            model.zoomWorkflowView(by: -0.25)
            return nil
        case 24, 69:
            if case .text = model.activeWorkflowView { return event }
            if case .grid = model.activeWorkflowView { return event }
            model.zoomWorkflowView(by: 0.25)
            return nil
        default:
            return event
        }
    }

    private func summonPlacement() -> LauncherPlacement {
        let policy = model.preferences.launcherScreenPolicy
        let remembered: LauncherPlacement?
        if policy == .rememberPosition, let pinnedTop, let pinnedCenterX {
            remembered = LauncherPlacement(top: pinnedTop, centerX: pinnedCenterX)
        } else {
            remembered = nil
        }
        let mouse = screenUnderMouse()?.visibleFrame
        let active = policy == .activeWindowScreen ? screenOfActiveWindow()?.visibleFrame : nil
        let primary = NSScreen.screens.first?.visibleFrame ?? mouse ?? .zero
        return LauncherPlacement.resolved(
            policy: policy,
            remembered: remembered,
            mouseVisible: mouse,
            activeWindowVisible: active,
            defaultVisible: primary,
            visibleFrames: visibleFrames()
        )
    }

    private func workflowFrame(_ placement: LauncherPlacement) -> NSRect {
        var width: CGFloat = 720
        var height: CGFloat = 520
        let frames = visibleFrames()
        let proposed = placement.frame(width: width, height: height)
        let visible = LauncherPlacement.screen(containing: proposed, visibleFrames: frames)
            ?? screenUnderMouse()?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
        guard let visible else { return proposed }
        width = min(width, max(visible.width, 1))
        height = min(height, max(visible.height, 1))
        return LauncherPlacement.clamp(placement.frame(width: width, height: height), to: visible)
    }

    private func screenUnderMouse() -> NSScreen? {
        let screens = NSScreen.screens
        guard let index = LauncherPlacement.screenIndex(forPoint: NSEvent.mouseLocation, in: screens.map(\.frame)) else {
            return nil
        }
        return screens[index]
    }

    /// Frontmost non-Jfred window. CGWindow bounds are top-left global; Cocoa is bottom-left.
    private func screenOfActiveWindow() -> NSScreen? {
        let options = CGWindowListOption(arrayLiteral: .optionOnScreenOnly, .excludeDesktopElements)
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return NSScreen.main
        }
        let ownPID = Int(ProcessInfo.processInfo.processIdentifier)
        let front = NSWorkspace.shared.frontmostApplication
        let frontPID: Int? = {
            if let front, front.bundleIdentifier != Bundle.main.bundleIdentifier {
                return Int(front.processIdentifier)
            }
            if let previous = model.previousApp {
                return Int(previous.processIdentifier)
            }
            return nil
        }()
        let screens = NSScreen.screens
        let frames = screens.map(\.frame)
        var fallback: NSScreen?
        for window in windows {
            if cgInt(window[kCGWindowIsOnscreen as String]) == 0 { continue }
            let layer = cgInt(window[kCGWindowLayer as String]) ?? 0
            if layer != 0 { continue }
            let pid = cgInt(window[kCGWindowOwnerPID as String]) ?? -1
            if pid == ownPID { continue }
            let alpha = cgDouble(window[kCGWindowAlpha as String]) ?? 1
            if alpha < 0.01 { continue }
            guard let cocoa = cocoaFrame(fromCGWindow: window), cocoa.width >= 40, cocoa.height >= 40 else { continue }
            guard let index = LauncherPlacement.screenIndex(containing: cocoa, in: frames) else { continue }
            let screen = screens[index]
            if let frontPID, pid == frontPID { return screen }
            if fallback == nil { fallback = screen }
        }
        return fallback ?? NSScreen.main
    }

    private func cocoaFrame(fromCGWindow window: [String: Any]) -> CGRect? {
        guard let bounds = window[kCGWindowBounds as String] as? [String: Any] else { return nil }
        guard let x = cgFloat(bounds["X"]), let y = cgFloat(bounds["Y"]),
              let width = cgFloat(bounds["Width"]), let height = cgFloat(bounds["Height"]) else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: x, y: primaryHeight - y - height, width: width, height: height)
    }

    private func cgFloat(_ value: Any?) -> CGFloat? {
        if let number = value as? CGFloat { return number }
        if let number = value as? Double { return CGFloat(number) }
        if let number = value as? NSNumber { return CGFloat(number.doubleValue) }
        return nil
    }

    private func cgDouble(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let number = value as? NSNumber { return number.doubleValue }
        return nil
    }

    private func cgInt(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return nil
    }

    private func hitIsDragSource(_ event: NSEvent) -> Bool {
        guard let content = panel?.contentView else { return false }
        let point = content.convert(event.locationInWindow, from: nil)
        var view = content.hitTest(point)
        while let current = view {
            if current is LauncherDragSourceView { return true }
            view = current.superview
        }
        return false
    }

    /// Query field and preview text keep their own drag, which selects text.
    private func hitIsTextControl(_ event: NSEvent) -> Bool {
        guard let content = panel?.contentView else { return false }
        let point = content.convert(event.locationInWindow, from: nil)
        var view = content.hitTest(point)
        while let current = view {
            if current is NSTextView || current is NSTextField { return true }
            view = current.superview
        }
        return false
    }

    private func showsActions(_ flags: NSEvent.ModifierFlags) -> Bool {
        if model.preferences.uaShowRightArrow { return true }
        if flags.contains(.function), model.preferences.uaShowFunction { return true }
        if flags.contains(.control), model.preferences.uaShowControl { return true }
        if flags.contains(.command), model.preferences.uaShowCommand { return true }
        return false
    }
}

enum LauncherAnchorStore {
    static let topKey = "dev.jim.jfred.launcher.pinnedTop"
    static let centerKey = "dev.jim.jfred.launcher.pinnedCenterX"

    static func load(defaults: UserDefaults = .standard) -> (top: CGFloat, centerX: CGFloat)? {
        guard defaults.object(forKey: topKey) != nil, defaults.object(forKey: centerKey) != nil else { return nil }
        return (CGFloat(defaults.double(forKey: topKey)), CGFloat(defaults.double(forKey: centerKey)))
    }

    static func save(top: CGFloat, centerX: CGFloat, defaults: UserDefaults = .standard) {
        defaults.set(Double(top), forKey: topKey)
        defaults.set(Double(centerX), forKey: centerKey)
    }
}

struct LauncherRoot: View {
    var model: AppModel
    @State private var systemIsDark = WorkflowSystemAppearance.currentIsDark()

    private var launcherIsDark: Bool {
        WorkflowAppearance.isDark(
            themeID: model.preferences.themeID,
            customThemes: model.preferences.customThemes,
            systemIsDark: systemIsDark
        )
    }

    var body: some View {
        let theme = LauncherTheme.by(
            id: model.preferences.themeID,
            custom: model.preferences.customThemes,
            colorScheme: systemIsDark ? .dark : .light
        )
        let queryEmpty = model.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showList = model.isClipboardViewerVisible || !queryEmpty
        VStack(alignment: .leading, spacing: 0) {
            if let presentation = model.activeWorkflowView {
                WorkflowPresentationView(model: model, presentation: presentation)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            QueryField(
                text: model.query,
                token: model.focusToken,
                font: theme.queryNSFont,
                color: NSColor(theme.query),
                placeholder: model.clipboardViewerActive ? "Search Clipboard History..." : "",
                placeholderColor: NSColor(theme.subtitle.opacity(0.65)),
                selectAllOnFocus: model.selectAllOnFocus,
                onChange: { model.query = $0 }
            )
            .padding(.horizontal, 10)
            .frame(height: theme.queryBoxHeight)
            .overlay(alignment: .trailing) {
                if let busy = model.searchingSubtitle {
                    SearchActivityIndicator(label: busy)
                        .padding(.trailing, 10)
                }
            }
            .background { LauncherFieldBackground(color: theme.searchBackground, radius: theme.fieldRadius) }
            .padding(.horizontal, theme.paddingH)
            .padding(.top, theme.paddingV)
            .padding(.bottom, showList ? 6 : theme.paddingV)
            if !model.fileBuffer.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.fileBuffer) { item in
                            Text(item.title)
                                .font(.system(size: 11))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(Color.white.opacity(0.25)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
                }
            }
            if model.actionPanelVisible {
                actionList(theme)
                    .padding(.horizontal, theme.paddingH)
                    .padding(.bottom, theme.paddingV)
            } else if showList {
                if showsClipboardPreview {
                    clipboardHistoryBody(theme)
                } else {
                    resultList(theme)
                        .padding(.horizontal, theme.paddingH)
                        .padding(.bottom, theme.paddingV)
                }
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .jfredLauncherSurface(theme: theme, shadow: false)
        .onChange(of: model.preferences.themeID) { _, _ in
            model.launcher?.invalidateShadow()
        }
        .onChange(of: theme.radius) { _, _ in
            model.launcher?.invalidateShadow()
        }
        .onChange(of: model.query) { _, _ in
            model.closeActions()
            model.scheduleSearch()
        }
        .onChange(of: model.clipboardViewerActive) { _, _ in
            model.launcher?.layout(animated: false)
        }
        .onChange(of: model.activeWorkflowView != nil) { _, _ in
            model.launcher?.layout(animated: false)
        }
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))) { _ in
            systemIsDark = WorkflowSystemAppearance.currentIsDark()
        }
        .preferredColorScheme(launcherIsDark ? .dark : .light)
    }

    private var showsClipboardPreview: Bool {
        model.isClipboardViewerVisible
    }

    private func clipboardHistoryBody(_ theme: LauncherTheme) -> some View {
        let count = model.results.count
        let shown = min(max(count, 1), LauncherMetrics.visibleRows)
        let height = LauncherMetrics.listHeight(rows: shown, rowHeight: theme.rowHeight)
        return HStack(alignment: .top, spacing: 0) {
            resultList(theme)
                .frame(width: theme.width - theme.paddingH * 2)
                .padding(.leading, theme.paddingH)
            Rectangle()
                .fill(theme.border.opacity(0.45))
                .frame(width: 1)
                .padding(.vertical, 2)
            ClipboardPreviewPane(model: model, theme: theme)
                .frame(width: LauncherMetrics.clipboardPreviewWidth - theme.paddingH)
                .padding(.trailing, 4)
        }
        .frame(height: height)
        .padding(.bottom, theme.paddingV)
        .transaction { $0.animation = nil }
    }

    private func actionList(_ theme: LauncherTheme) -> some View {
        let count = model.launcherActions.count
        let shown = min(max(count, 1), LauncherMetrics.visibleRows)
        let height = LauncherMetrics.listHeight(rows: shown, rowHeight: theme.rowHeight)
        return Group {
            if count <= LauncherMetrics.visibleRows {
                actionRows(theme, lazy: false)
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        actionRows(theme, lazy: true)
                    }
                    .scrollIndicators(.visible)
                    .onChange(of: model.actionIndex) { _, newValue in
                        guard model.launcherActions.indices.contains(newValue) else { return }
                        proxy.scrollTo(model.launcherActions[newValue].id)
                    }
                }
            }
        }
        .frame(height: height)
        .transaction { $0.animation = nil }
    }

    private func actionRows(_ theme: LauncherTheme, lazy: Bool) -> some View {
        RowStack(lazy: lazy) {
            ForEach(Array(model.launcherActions.enumerated()), id: \.element.id) { index, action in
                LauncherActionRow(action: action, index: index, selected: index == model.actionIndex, theme: theme)
                    .id(action.id)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        model.actionIndex = index
                        model.commitAction()
                    }
            }
        }
        .animation(.none, value: model.actionIndex)
    }

    private func resultList(_ theme: LauncherTheme) -> some View {
        let count = model.results.count
        let shown = min(max(count, 1), LauncherMetrics.visibleRows)
        let height = LauncherMetrics.listHeight(rows: shown, rowHeight: theme.rowHeight)
        return Group {
            if count <= LauncherMetrics.visibleRows {
                resultRows(theme, lazy: false)
            } else {
                // Only rows scrolled into view are built, so a long list does
                // not lay out (or draw icons for) rows nobody sees.
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        resultRows(theme, lazy: true)
                    }
                    .scrollIndicators(.visible)
                    .onChange(of: model.selection) { _, newValue in
                        guard model.results.indices.contains(newValue) else { return }
                        proxy.scrollTo(model.results[newValue].id)
                    }
                }
            }
        }
        .frame(height: height)
        .transaction { $0.animation = nil }
    }

    private func resultRows(_ theme: LauncherTheme, lazy: Bool) -> some View {
        RowStack(lazy: lazy) {
            if model.results.isEmpty {
                Text("No matches")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.subtitle)
                    .frame(maxWidth: .infinity, minHeight: theme.rowHeight, maxHeight: theme.rowHeight, alignment: .leading)
                    .padding(.horizontal, 14)
            } else {
                ForEach(Array(model.results.enumerated()), id: \.element.id) { index, item in
                    resultRow(item, index: index, theme: theme)
                }
            }
        }
        .animation(.none, value: model.selection)
        .animation(.none, value: model.results.map(\.id))
    }

    @ViewBuilder
    private func resultRow(_ item: SearchResult, index: Int, theme: LauncherTheme) -> some View {
        let row = LauncherRow(item: item, index: index, selected: index == model.selection, theme: theme)
            .id(item.id)
            .contentShape(Rectangle())
        let clicked = resultClick(row, index: index, item: item)
        if item.kind == "app", item.payload.hasPrefix("/") {
            clicked.contextMenu { appFileMenu(item) }
        } else {
            clicked.contextMenu {
                ForEach(model.contextActions(for: item)) { action in
                    Button(action.title) { model.performContext(action, at: index) }
                }
            }
        }
    }

    @ViewBuilder
    private func resultClick(_ row: some View, index: Int, item: SearchResult) -> some View {
        row.overlay {
            LauncherRowDragSource(
                onClick: { count in
                    if self.showsClipboardPreview {
                        self.model.handleResultClick(index: index, clickCount: count)
                    } else if count == 1 {
                        self.model.commitIndex(index)
                    }
                },
                onHover: { hovering in
                    if hovering { self.model.hoverIndex(index) }
                },
                onSessionChange: { active in
                    self.model.launcherDragActive = active
                    if active { self.model.launcher?.cancelPanelDrag() }
                },
                itemProvider: { self.model.launcherPasteboardItem(for: item) }
            )
        }
    }

    @ViewBuilder
    private func appFileMenu(_ item: SearchResult) -> some View {
        ForEach(FileActions.items(kind: item.kind, path: item.payload)) { action in
            if action.id == .recentDocuments {
                Menu(action.title) {
                    recentDocumentMenu(item.payload)
                }
            } else {
                Button(action.title) {
                    model.perform(fileAction: action.id, on: item)
                }
            }
        }
    }

    @ViewBuilder
    private func recentDocumentMenu(_ path: String) -> some View {
        let documents = RecentDocuments.urls(forAppAt: path)
        if documents.isEmpty {
            Button("No Recent Documents") {}
                .disabled(true)
        } else {
            ForEach(documents) { document in
                Button(document.name) {
                    model.openFile(document.path)
                }
                .help(document.path)
            }
        }
    }
}

/// A plain stack for lists that fit on screen; a lazy one inside a scroll view.
/// Rows have a fixed height, so the lazy stack sizes its content without
/// building every row, and `ScrollViewReader` can still scroll to any row.
private struct RowStack<Content: View>: View {
    var lazy: Bool
    @ViewBuilder var content: Content

    var body: some View {
        if lazy {
            LazyVStack(spacing: LauncherMetrics.rowGap) { content }
        } else {
            VStack(spacing: LauncherMetrics.rowGap) { content }
        }
    }
}

/// A small spinner at the end of the query field while a file search or
/// Script Filter is still working and older rows are on screen. It fades in
/// after a short wait, so queries that answer at once do not flash it.
private struct SearchActivityIndicator: View {
    var label: String
    @State private var visible = false

    var body: some View {
        ProgressView()
            .controlSize(.small)
            .scaleEffect(0.8)
            .frame(width: 16, height: 16)
            .opacity(visible ? 1 : 0)
            .help(label)
            .accessibilityLabel(label)
            .allowsHitTesting(false)
            .task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                withAnimation(.easeIn(duration: 0.12)) { visible = true }
            }
    }
}

struct QueryField: NSViewRepresentable {
    var text: String
    var token: Int
    var font: NSFont
    var color: NSColor
    var placeholder: String = ""
    var placeholderColor: NSColor = .placeholderTextColor
    var selectAllOnFocus: Bool = false
    var onChange: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.textColor = color
        field.placeholderString = ""
        field.appearance = NSAppearance(named: .aqua)
        let cell = VerticallyCenteredTextFieldCell(textCell: text)
        cell.font = font
        cell.textColor = color
        cell.isEditable = true
        cell.isSelectable = true
        cell.isBordered = false
        cell.drawsBackground = false
        cell.focusRingType = .none
        cell.usesSingleLineMode = true
        field.cell = cell
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.onChange = onChange
        if let editor = field.currentEditor() as? NSTextView {
            // Reflect programmatic changes (workflow completion, history, URL
            // queries) in the active field editor, but never while an IME is
            // composing text.
            if !editor.hasMarkedText(), editor.string != text {
                editor.string = text
                editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            }
        } else if field.stringValue != text {
            field.stringValue = text
        }
        field.font = font
        field.textColor = color
        if context.coordinator.lastPlaceholder != placeholder
            || context.coordinator.lastPlaceholderColor != placeholderColor
            || context.coordinator.lastFont != font {
            context.coordinator.lastPlaceholder = placeholder
            context.coordinator.lastPlaceholderColor = placeholderColor
            context.coordinator.lastFont = font
            if placeholder.isEmpty {
                field.placeholderAttributedString = nil
                field.placeholderString = ""
            } else {
                field.placeholderAttributedString = NSAttributedString(
                    string: placeholder,
                    attributes: [
                        .font: font,
                        .foregroundColor: placeholderColor,
                    ]
                )
            }
        }
        if context.coordinator.token != token {
            context.coordinator.token = token
            let selectAll = selectAllOnFocus
            DispatchQueue.main.async {
                if field.window?.firstResponder !== field.currentEditor() {
                    field.window?.makeFirstResponder(field)
                }
                guard let editor = field.currentEditor() as? NSTextView else { return }
                let length = (editor.string as NSString).length
                if selectAll {
                    editor.setSelectedRange(NSRange(location: 0, length: length))
                } else {
                    editor.setSelectedRange(NSRange(location: length, length: 0))
                }
            }
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var onChange: (String) -> Void
        var token = -1
        var lastPlaceholder: String?
        var lastPlaceholderColor: NSColor?
        var lastFont: NSFont?
        init(onChange: @escaping (String) -> Void) { self.onChange = onChange }
        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            onChange(field.stringValue)
        }
    }
}

enum LauncherMetrics {
    static let visibleRows = 9
    static let rowGap: CGFloat = 2
    /// Right-hand preview column shown in the clipboard viewer.
    static let clipboardPreviewWidth: CGFloat = 360

    static func listHeight(rows: Int, rowHeight: CGFloat) -> CGFloat {
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * rowHeight + CGFloat(rows - 1) * rowGap
    }
}

/// Search field: a slightly recessed rounded rectangle that sits
/// inside the panel, rather than a bright capsule floating over it. Because
/// the panel is always drawn, the field has the same backdrop and colour in
/// the empty and expanded states.
struct LauncherFieldBackground: View {
    var color: Color = Color.black.opacity(0.10)
    var radius: CGFloat = 4
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(color)
    }
}

final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        let original = super.drawingRect(forBounds: rect)
        let textHeight = cellSize(forBounds: rect).height
        let y = rect.origin.y + (rect.height - textHeight) / 2
        return NSRect(x: original.origin.x, y: y, width: original.width, height: textHeight)
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        let inset = drawingRect(forBounds: rect)
        super.select(withFrame: inset, in: controlView, editor: textObj, delegate: delegate, start: selStart, length: selLength)
    }
}

struct LauncherRow: View {
    var item: SearchResult
    var index: Int
    var selected: Bool
    var theme: LauncherTheme

    private var shortcut: String {
        if index == 0 && selected { return "↩" }
        guard index < 9 else { return "" }
        return "⌘\(index + 1)"
    }

    var body: some View {
        HStack(spacing: theme.iconPadding + 4) {
            ResultIcon(icon: item.icon, tint: selected ? theme.selectedTitle : theme.title, size: theme.iconSize)
            VStack(alignment: .leading, spacing: theme.textSpacing) {
                Text(item.title)
                    .font(theme.font(size: theme.resultTextSize, weight: .regular))
                    .foregroundStyle(selected ? theme.selectedTitle : theme.title)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.system(size: theme.resultSubtextSize))
                    .foregroundStyle(selected ? theme.selectedSubtitle : theme.subtitle)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if item.badge.isEmpty {
                Text(shortcut)
                    .font(.system(size: theme.shortcutSize, weight: .regular))
                    .foregroundStyle(selected ? theme.selectedSubtitle : theme.subtitle)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                VStack(alignment: .trailing, spacing: 2) {
                    ResultIcon(icon: item.badge, size: 16)
                        .frame(width: 16, height: 16)
                        .help(item.badgeName)
                    Spacer(minLength: 0)
                    Text(shortcut)
                        .font(.system(size: theme.shortcutSize, weight: .regular))
                        .foregroundStyle(selected ? theme.selectedSubtitle : theme.subtitle)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .frame(height: theme.rowHeight - theme.rowPaddingV * 2)
            }
        }
        .padding(.horizontal, theme.paddingH)
        .frame(maxWidth: .infinity, minHeight: theme.rowHeight, maxHeight: theme.rowHeight, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.rowHighlightRadius, style: .continuous)
                .fill(selected ? theme.selected : Color.clear)
        )
    }
}

struct LauncherActionRow: View {
    var action: LauncherAction
    var index: Int
    var selected: Bool
    var theme: LauncherTheme

    private var shortcut: String {
        if selected { return "↩" }
        guard index < 9 else { return "" }
        return "⌘\(index + 1)"
    }

    var body: some View {
        HStack(spacing: theme.iconPadding + 4) {
            Image(systemName: action.symbol)
                .font(.system(size: theme.iconSize * 0.45))
                .foregroundStyle(selected ? theme.selectedTitle : theme.title)
                .frame(width: theme.iconSize)
            VStack(alignment: .leading, spacing: theme.textSpacing) {
                Text(action.title)
                    .font(theme.font(size: theme.resultTextSize, weight: .regular))
                    .foregroundStyle(selected ? theme.selectedTitle : theme.title)
                    .lineLimit(1)
                Text(action.subtitle)
                    .font(.system(size: theme.resultSubtextSize))
                    .foregroundStyle(selected ? theme.selectedSubtitle : theme.subtitle)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(shortcut)
                .font(.system(size: theme.shortcutSize))
                .foregroundStyle(selected ? theme.selectedSubtitle : theme.subtitle)
        }
        .padding(.horizontal, theme.paddingH)
        .frame(maxWidth: .infinity, minHeight: theme.rowHeight, maxHeight: theme.rowHeight, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.rowHighlightRadius, style: .continuous)
                .fill(selected ? theme.selected : Color.clear)
        )
    }
}

struct LargeTypeView: View {
    var text: String
    var size: Double
    var fontName: String
    var fitBackground: Bool
    var dismiss: () -> Void

    var body: some View {
        ZStack {
            if !fitBackground {
                Color.black.opacity(0.28).ignoresSafeArea()
            }
            Text(text)
                .font(fontName == "System" ? .system(size: size, weight: .semibold) : .custom(fontName, size: size))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.2)
                .padding(.horizontal, fitBackground ? 64 : 48)
                .padding(.vertical, fitBackground ? 44 : 48)
                .background {
                    if fitBackground {
                        largeTypeBackdrop
                    }
                }
                .shadow(color: .black.opacity(0.45), radius: 12, y: 4)
        }
        .onTapGesture { dismiss() }
        .onExitCommand { dismiss() }
    }

    @ViewBuilder private var largeTypeBackdrop: some View {
        let shape = RoundedRectangle(cornerRadius: JfredMetrics.windowRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            shape.fill(Color.black.opacity(0.28)).glassEffect(.regular.tint(Color.black.opacity(0.45)), in: shape)
        } else {
            shape.fill(Color.black.opacity(0.60))
        }
    }
}

struct PreviewLauncher: View {
    var theme: LauncherTheme
    private let rows: [(String, String, String)] = [
        ("Computer", "Open Computer in Finder", "symbol:desktopcomputer"),
        ("Mission Control", "/Applications/Mission Control.app", "symbol:squares.below.rectangle"),
        ("Contacts", "/Applications/Contacts.app", "symbol:person.crop.circle"),
        ("Digital Colour Meter", "/Applications/Utilities/Digital Color Meter.app", "symbol:eyedropper"),
        ("Console", "/Applications/Utilities/Console.app", "symbol:terminal"),
        ("ColorSync Utility", "/Applications/Utilities/ColorSync Utility.app", "symbol:circle.hexagongrid"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Co")
                .font(theme.queryFont)
                .foregroundStyle(theme.query)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: theme.queryBoxHeight)
                .background { LauncherFieldBackground(color: theme.searchBackground, radius: theme.fieldRadius) }
                .padding(.horizontal, theme.paddingH)
                .padding(.top, theme.paddingV)
                .padding(.bottom, 6)
            VStack(spacing: 2) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: theme.iconPadding + 4) {
                        Image(systemName: String(row.2.dropFirst("symbol:".count)))
                            .font(.system(size: theme.iconSize * 0.62))
                            .frame(width: theme.iconSize)
                            .foregroundStyle(index == 0 ? theme.selectedTitle : theme.title)
                        VStack(alignment: .leading, spacing: theme.textSpacing) {
                            Text(row.0).font(theme.font(size: theme.resultTextSize, weight: .regular)).foregroundStyle(index == 0 ? theme.selectedTitle : theme.title)
                            Text(row.1).font(.system(size: theme.resultSubtextSize)).foregroundStyle(index == 0 ? theme.selectedSubtitle : theme.subtitle).lineLimit(1)
                        }
                        Spacer()
                        Text(index == 0 ? "↩" : "⌘\(index + 1)")
                            .font(.system(size: theme.shortcutSize))
                            .foregroundStyle(index == 0 ? theme.selectedSubtitle : theme.subtitle)
                    }
                    .padding(.horizontal, theme.paddingH)
                    .frame(height: theme.rowHeight)
                    .background(RoundedRectangle(cornerRadius: theme.rowHighlightRadius, style: .continuous).fill(index == 0 ? theme.selected : Color.clear))
                }
            }
            .padding(.horizontal, theme.paddingH)
            .padding(.bottom, theme.paddingV)
        }
        .frame(width: theme.width)
        .jfredLauncherSurface(theme: theme)
    }
}


final class QuickLookPreviewController: NSObject, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    var path: String?

    func numberOfPreviewItems(in panel: QLPreviewPanel) -> Int {
        path == nil ? 0 : 1
    }

    func previewPanel(_ panel: QLPreviewPanel, previewItemAt index: Int) -> (any QLPreviewItem)? {
        guard let path else { return nil }
        return URL(fileURLWithPath: path) as QLPreviewItem
    }
}
