import AppKit
import Carbon.HIToolbox

/// Registers system-wide hotkeys with the Carbon event manager, which is
/// built into macOS and needs no permission.
final class HotKeyCenter {
    static let shared = HotKeyCenter()

    private struct Registration {
        let ref: EventHotKeyRef
        let action: () -> Void
    }

    private var registrations: [UInt32: Registration] = [:]
    private var handler: EventHandlerRef?
    private var nextID: UInt32 = 1
    private static let signature: OSType = 0x4658_4C4B // "FXLK"

    private init() {}

    /// Registers `combo`; returns `false` when macOS or another app already uses it.
    @discardableResult
    func register(_ combo: KeyCombo, action: @escaping () -> Void) -> Bool {
        installHandler()
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: nextID)
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id,
                                         GetEventDispatcherTarget(), 0, &ref)
        guard status == noErr, let ref else { return false }
        registrations[nextID] = Registration(ref: ref, action: action)
        nextID += 1
        return true
    }

    func unregisterAll() {
        for registration in registrations.values {
            UnregisterEventHotKey(registration.ref)
        }
        registrations.removeAll()
    }

    /// Whether `combo` is free: not one of the system's own shortcuts
    /// (Spotlight, Mission Control, screenshots…) and not refused by macOS.
    func isAvailable(_ combo: KeyCombo) -> Bool {
        if Self.systemShortcuts().contains(where: { $0.keyCode == combo.keyCode && $0.carbonModifiers == combo.carbonModifiers }) {
            return false
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: 0)
        let status = RegisterEventHotKey(combo.keyCode, combo.carbonModifiers, id,
                                         GetEventDispatcherTarget(), 0, &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return status == noErr
    }

    /// The shortcuts macOS itself has turned on in System Settings › Keyboard.
    private static func systemShortcuts() -> [KeyCombo] {
        var unmanaged: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&unmanaged) == noErr,
              let list = unmanaged?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard (entry[kHISymbolicHotKeyEnabled as String] as? Bool) == true,
                  let code = entry[kHISymbolicHotKeyCode as String] as? Int,
                  let carbon = entry[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            var flags: NSEvent.ModifierFlags = []
            if carbon & cmdKey != 0 { flags.insert(.command) }
            if carbon & optionKey != 0 { flags.insert(.option) }
            if carbon & controlKey != 0 { flags.insert(.control) }
            if carbon & shiftKey != 0 { flags.insert(.shift) }
            return KeyCombo(keyCode: UInt32(code), modifiers: flags)
        }
    }

    fileprivate func fire(_ id: UInt32) {
        registrations[id]?.action()
    }

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), hotKeyEventHandler, 1, &spec, nil, &handler)
    }
}

private let hotKeyEventHandler: EventHandlerUPP = { _, event, _ in
    guard let event else { return OSStatus(eventNotHandledErr) }
    var hotKeyID = EventHotKeyID()
    let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                   nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
    guard status == noErr else { return status }
    let id = hotKeyID.id
    MainActor.assumeIsolated {
        HotKeyCenter.shared.fire(id)
    }
    return noErr
}
