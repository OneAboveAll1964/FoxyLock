import Carbon.HIToolbox
import SwiftUI

/// The white-on-colour rounded square System Settings uses for its icons.
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }
}

/// An app's icon from its bundle.
struct AppIconView: View {
    let bundleID: String
    let path: String?
    var size: CGFloat = 32

    var body: some View {
        Image(nsImage: AppIcons.icon(bundleID: bundleID, path: path))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// A menu of delays such as "After 5 minutes", keeping an unusual stored
/// value selectable.
struct DelayPicker: View {
    let title: String
    let choices: [Delay]
    @Binding var selection: Delay
    var zeroLabel = "Immediately"
    var neverLabel = "Never"

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(Delay.choices(choices, including: selection), id: \.self) { delay in
                Text(delay.label(zero: zeroLabel, never: neverLabel)).tag(delay)
            }
        }
    }
}

/// A small coloured capsule such as "Locked".
struct StatusBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
    }
}

extension AppLockState {
    var badge: (text: String, color: Color) {
        switch self {
        case .notRunning: ("Not Open", .secondary)
        case .locked: ("Locked", .orange)
        case .unlocked: ("Unlocked", .green)
        case .disabled: ("Off", .secondary)
        case .paused: ("Paused", .yellow)
        case .protectionOff: ("Protection Off", .secondary)
        }
    }
}

/// Records a global shortcut: click, then press the keys. Escape cancels,
/// Delete removes the shortcut.
struct ShortcutRecorder: View {
    let action: ShortcutAction

    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var shortcuts = Shortcuts.shared
    @State private var isRecording = false
    @State private var monitor: Any?
    @State private var message: String?

    private var combo: KeyCombo? { store.settings.shortcut(for: action) }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 4) {
                Button(action: toggleRecording) {
                    Text(isRecording ? "Type Shortcut…" : (combo?.displayString ?? "Record Shortcut"))
                        .foregroundStyle(combo == nil && !isRecording ? .secondary : .primary)
                        .frame(minWidth: 104)
                }
                .buttonStyle(.bordered)
                .tint(isRecording ? .accentColor : nil)

                if combo != nil && !isRecording {
                    Button {
                        store.settings.setShortcut(nil, for: action)
                        message = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove Shortcut")
                    .accessibilityLabel("Remove Shortcut")
                }
            }
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
            } else if shortcuts.unavailable.contains(action) {
                Text("Another app is using this shortcut.")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .onDisappear(perform: stopRecording)
    }

    private func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    private func startRecording() {
        message = nil
        isRecording = true
        Shortcuts.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard isRecording else { return }
        isRecording = false
        Shortcuts.shared.resume()
    }

    private func handle(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(KeyCombo.relevantModifiers)
        let code = Int(event.keyCode)
        if flags.isEmpty && code == kVK_Escape {
            stopRecording()
            return
        }
        if flags.isEmpty && (code == kVK_Delete || code == kVK_ForwardDelete) {
            store.settings.setShortcut(nil, for: action)
            stopRecording()
            return
        }
        let candidate = KeyCombo(keyCode: UInt32(code), modifiers: flags)
        guard candidate.isAllowed else {
            message = "Use at least one of ⌘, ⌥ or ⌃."
            NSSound.beep()
            return
        }
        if let conflict = Shortcuts.shared.conflict(for: candidate, action: action) {
            message = conflict
            NSSound.beep()
            return
        }
        message = nil
        store.settings.setShortcut(candidate, for: action)
        stopRecording()
    }
}
