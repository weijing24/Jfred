import Carbon
import CoreGraphics
import Foundation
import JfredCore

enum HotkeyRegistration: Equatable, Sendable {
    case registered
    case conflictWithApp(existingLabel: String)
    case systemFailure
}

final class HotkeyCenter: @unchecked Sendable {
    static let shared = HotkeyCenter()
    private struct Record {
        var ref: EventHotKeyRef
        var keyCode: UInt32
        var modifiers: UInt32
        var label: String
        var handler: () -> Void
    }

    private var handlerRef: EventHandlerRef?
    private var records: [UInt32: Record] = [:]
    private let lock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var doubleTap = ModifierDoubleTapDetector(target: .none)
    private var doubleTapHandler: (() -> Void)?
    private var doubleTapWarningStorage = ""

    var doubleTapWarning: String {
        lock.lock()
        defer { lock.unlock() }
        return doubleTapWarningStorage
    }

    func register(id: UInt32, keyCode: UInt32, modifiers: UInt32, label: String, handler: @escaping () -> Void) -> HotkeyRegistration {
        installIfNeeded()
        unregister(id: id)
        lock.lock()
        if let existing = records.first(where: { $0.value.keyCode == keyCode && $0.value.modifiers == modifiers }) {
            let name = existing.value.label
            lock.unlock()
            return .conflictWithApp(existingLabel: name.isEmpty ? "another shortcut" : name)
        }
        lock.unlock()
        var ref: EventHotKeyRef?
        let hotkeyID = EventHotKeyID(signature: 0x4A4C4652, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotkeyID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            if status == eventHotKeyExistsErr {
                return .conflictWithApp(existingLabel: "another app")
            }
            return .systemFailure
        }
        lock.lock()
        records[id] = Record(ref: ref, keyCode: keyCode, modifiers: modifiers, label: label, handler: handler)
        lock.unlock()
        return .registered
    }

    func unregister(id: UInt32) {
        lock.lock()
        let ref = records.removeValue(forKey: id)?.ref
        lock.unlock()
        if let ref { UnregisterEventHotKey(ref) }
    }

    func suspend() {
        lock.lock()
        let current = records
        records.removeAll()
        lock.unlock()
        for (_, record) in current { UnregisterEventHotKey(record.ref) }
    }

    fileprivate func fire(_ id: UInt32) {
        lock.lock()
        let handler = records[id]?.handler
        lock.unlock()
        handler?()
    }

    private func installIfNeeded() {
        lock.lock()
        let already = handlerRef != nil
        lock.unlock()
        if already { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var installed: EventHandlerRef?
        InstallEventHandler(GetApplicationEventTarget(), hotkeyCallback, 1, &spec, nil, &installed)
        lock.lock()
        handlerRef = installed
        lock.unlock()
    }

    /// Listen-only modifier double-tap. Carbon hotkeys registered above are unchanged.
    func configureDoubleTap(modifier: DoubleTapModifier, threshold: TimeInterval, handler: (() -> Void)?) {
        lock.lock()
        doubleTap = ModifierDoubleTapDetector(target: modifier, threshold: max(0.05, threshold))
        doubleTapHandler = modifier == .none ? nil : handler
        if modifier == .none {
            doubleTapWarningStorage = ""
        }
        lock.unlock()
        if modifier == .none {
            removeDoubleTapTap()
            return
        }
        installDoubleTapTap()
    }

    func handleDoubleTap(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            lock.lock()
            let tap = eventTap
            lock.unlock()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let timestamp = TimeInterval(event.timestamp) / 1_000_000_000
        lock.lock()
        let handler = doubleTapHandler
        let fired: Bool
        if type == .keyDown || type == .leftMouseDown || type == .rightMouseDown {
            _ = doubleTap.keyDown(timestamp: timestamp)
            fired = false
        } else if type == .flagsChanged {
            fired = doubleTap.flagsChanged(modifiers: Self.modifierSet(event.flags), timestamp: timestamp)
        } else {
            fired = false
        }
        lock.unlock()
        if fired {
            handler?()
        }
    }

    private func installDoubleTapTap() {
        lock.lock()
        let existing = eventTap != nil
        lock.unlock()
        if existing { return }
        let mask = (CGEventMask(1) << CGEventType.flagsChanged.rawValue)
            | (CGEventMask(1) << CGEventType.keyDown.rawValue)
            | (CGEventMask(1) << CGEventType.leftMouseDown.rawValue)
            | (CGEventMask(1) << CGEventType.rightMouseDown.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, _ in
                HotkeyCenter.shared.handleDoubleTap(type: type, event: event)
                return Unmanaged.passUnretained(event)
            },
            userInfo: nil
        ) else {
            lock.lock()
            doubleTapWarningStorage = "Double-tap needs Input Monitoring or Accessibility permission. Open System Settings → Privacy & Security and allow Jfred."
            lock.unlock()
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        lock.lock()
        doubleTapWarningStorage = ""
        eventTap = tap
        runLoopSource = source
        lock.unlock()
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func removeDoubleTapTap() {
        lock.lock()
        let tap = eventTap
        let source = runLoopSource
        eventTap = nil
        runLoopSource = nil
        lock.unlock()
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
    }

    private static func modifierSet(_ flags: CGEventFlags) -> Set<DoubleTapModifier> {
        var set: Set<DoubleTapModifier> = []
        if flags.contains(.maskCommand) { set.insert(.command) }
        if flags.contains(.maskAlternate) { set.insert(.option) }
        if flags.contains(.maskControl) { set.insert(.control) }
        if flags.contains(.maskShift) { set.insert(.shift) }
        return set
    }
}

private let hotkeyCallback: EventHandlerUPP = { _, event, _ in
    guard let event else { return noErr }
    var hotkeyID = EventHotKeyID()
    let status = GetEventParameter(
        event,
        EventParamName(kEventParamDirectObject),
        EventParamType(typeEventHotKeyID),
        nil,
        MemoryLayout<EventHotKeyID>.size,
        nil,
        &hotkeyID
    )
    if status == noErr {
        let id = hotkeyID.id
        // Carbon delivers this on the main thread. Fire immediately so the
        // launcher appears without an extra MainActor Task hop.
        if Thread.isMainThread {
            HotkeyCenter.shared.fire(id)
        } else {
            DispatchQueue.main.async {
                HotkeyCenter.shared.fire(id)
            }
        }
    }
    return noErr
}
