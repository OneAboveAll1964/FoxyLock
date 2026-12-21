import AppKit
import Carbon.HIToolbox

/// A key with modifiers, such as ⌃⌥⌘L.
nonisolated struct KeyCombo: Codable, Equatable, Hashable, Sendable {
    /// The virtual key code (layout independent, kVK_* values).
    var keyCode: UInt32
    /// `NSEvent.ModifierFlags` raw value, limited to ⌘ ⌥ ⌃ ⇧.
    var modifiers: UInt

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifiers = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// The way macOS writes shortcuts in menus, e.g. "⌃⌥⌘L".
    var displayString: String {
        var text = ""
        if flags.contains(.control) { text += "⌃" }
        if flags.contains(.option) { text += "⌥" }
        if flags.contains(.shift) { text += "⇧" }
        if flags.contains(.command) { text += "⌘" }
        return text + KeyNames.name(for: keyCode)
    }

    /// The character an `NSMenuItem` needs to show this shortcut.
    var menuKeyEquivalent: String? {
        if let special = KeyNames.menuEquivalents[Int(keyCode)] { return special }
        let character = KeyNames.character(for: keyCode)
        return character?.lowercased()
    }

    /// Shortcuts need ⌘, ⌥ or ⌃, unless they use a function key.
    var isAllowed: Bool {
        if KeyNames.functionKeys.contains(Int(keyCode)) { return true }
        return !flags.intersection([.command, .option, .control]).isEmpty
    }

    static let defaultLockAll = KeyCombo(keyCode: UInt32(kVK_ANSI_L), modifiers: [.control, .option, .command])
}

/// Names of keys as macOS shows them.
nonisolated enum KeyNames {
    static let functionKeys: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let special: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_Escape: "⎋",
        kVK_ForwardDelete: "⌦", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑",
        kVK_DownArrow: "↓", kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_Help: "?⃝", kVK_ANSI_KeypadEnter: "⌤", kVK_ANSI_KeypadClear: "⌧",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    static let menuEquivalents: [Int: String] = {
        func key(_ value: Int) -> String {
            guard let scalar = Unicode.Scalar(value) else { return "" }
            return String(Character(scalar))
        }
        var map: [Int: String] = [
            kVK_Return: "\r", kVK_Tab: "\t", kVK_Space: " ", kVK_Delete: "\u{8}", kVK_Escape: "\u{1b}",
            kVK_ForwardDelete: key(NSDeleteFunctionKey), kVK_LeftArrow: key(NSLeftArrowFunctionKey),
            kVK_RightArrow: key(NSRightArrowFunctionKey), kVK_UpArrow: key(NSUpArrowFunctionKey),
            kVK_DownArrow: key(NSDownArrowFunctionKey), kVK_Home: key(NSHomeFunctionKey),
            kVK_End: key(NSEndFunctionKey), kVK_PageUp: key(NSPageUpFunctionKey),
            kVK_PageDown: key(NSPageDownFunctionKey),
        ]
        let functionCodes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                             kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        for (index, code) in functionCodes.enumerated() {
            map[code] = key(NSF1FunctionKey + index)
        }
        return map
    }()

    static func name(for keyCode: UInt32) -> String {
        if let name = special[Int(keyCode)] { return name }
        return character(for: keyCode)?.uppercased() ?? "Key \(keyCode)"
    }

    /// The character the key types in the current keyboard layout.
    static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
                ?? TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let data = Unmanaged<CFData>.fromOpaque(pointer).takeUnretainedValue() as Data
        return data.withUnsafeBytes { raw -> String? in
            guard let layout = raw.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return nil }
            var deadKeys: UInt32 = 0
            var length = 0
            var characters = [UniChar](repeating: 0, count: 4)
            let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                        UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                        &deadKeys, characters.count, &length, &characters)
            guard status == noErr, length > 0 else { return nil }
            let text = String(utf16CodeUnits: characters, count: length)
            return text.trimmingCharacters(in: .controlCharacters).isEmpty ? nil : text
        }
    }
}

/// Things you can give a global keyboard shortcut.
nonisolated enum ShortcutAction: String, CaseIterable, Identifiable, Sendable {
    case lockAll
    case lockCurrentApp
    case togglePause
    case showMenu
    case openSettings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lockAll: "Lock All Apps"
        case .lockCurrentApp: "Lock the App in Front"
        case .togglePause: "Pause or Resume Protection"
        case .showMenu: "Show the FoxyLock Menu"
        case .openSettings: "Open FoxyLock Settings"
        }
    }

    var defaultCombo: KeyCombo? {
        self == .lockAll ? .defaultLockAll : nil
    }
}
