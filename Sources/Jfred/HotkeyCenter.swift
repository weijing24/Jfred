import Carbon
import Foundation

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
