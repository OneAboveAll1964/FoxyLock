import SwiftUI

struct UnlockingPane: View {
    @ObservedObject private var store = SettingsStore.shared
    @State private var hasAppPassword = Authenticator.shared.hasAppPassword
    @State private var passwordSheet: PasswordSheet.Mode?
    @State private var confirmingRemoval = false

    private var auth: Authenticator { .shared }

    var body: some View {
        Form {
            Section {
                MethodRow(symbol: "touchid", color: .pink, title: "Touch ID",
                          detail: touchIDDetail, isOn: $store.settings.allowTouchID)
                    .disabled(!auth.hasBiometricHardware)
                if auth.hasBiometricHardware && !auth.biometryAvailable && store.settings.allowTouchID {
                    LabeledContent("Add a fingerprint to use Touch ID with FoxyLock.") {
                        Button("Touch ID & Password…") { SystemSettingsLink.touchID() }
                    }
                    .foregroundStyle(.secondary)
                }
                MethodRow(symbol: "applewatch", color: .green, title: "Apple Watch",
                          detail: "Double-click the side button of your unlocked Apple Watch.",
                          isOn: $store.settings.allowAppleWatch)
                Toggle(isOn: $store.settings.promptTouchIDAutomatically) {
                    Text("Ask as soon as a locked app comes forward")
                    Text("Otherwise, click the Touch ID button on the lock screen.")
                }
                .disabled(!store.settings.allowTouchID && !store.settings.allowAppleWatch)
            } header: {
                Text("Touch ID and Apple Watch")
            }

            Section {
                MethodRow(symbol: "key.fill", color: .gray, title: "Mac login password",
                          detail: "Type the password you use to log in to this Mac.",
                          isOn: $store.settings.allowMacPassword)
                LabeledContent {
                    if hasAppPassword {
                        HStack {
                            Button("Change…") { authorize { passwordSheet = .change } }
                            Button("Remove…") { confirmingRemoval = true }
                        }
                    } else {
                        Button("Set Password…") { authorize { passwordSheet = .create } }
                    }
                } label: {
                    HStack(spacing: 10) {
                        SettingsIcon(symbol: "lock.rectangle.stack.fill", color: .orange, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("FoxyLock password")
                            Text(hasAppPassword
                                 ? "Set. Use it instead of your Mac password when others can see your screen."
                                 : "A separate password just for your locked apps.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("Passwords")
            } footer: {
                Text("The FoxyLock password is never stored, only a salted hash of it, on this Mac. If nothing else can unlock, for example with the lid closed, your Mac password always works.")
            }

            Section {
                Toggle(isOn: $store.settings.unlockAllTogether) {
                    Text("Unlock all locked apps together")
                    Text("One Touch ID or password unlocks every locked app at once.")
                }
                Picker("Wait after wrong passwords", selection: $store.settings.attemptsBeforeDelay) {
                    ForEach(Array(Set([3, 5, 10, store.settings.attemptsBeforeDelay])).sorted(), id: \.self) { count in
                        Text("After \(count) Attempts").tag(count)
                    }
                }
            } header: {
                Text("Security")
            } footer: {
                Text("After too many wrong passwords in a row, the lock screen makes you wait before trying again, longer each time.")
            }
        }
        .formStyle(.grouped)
        .sheet(item: $passwordSheet) { mode in
            PasswordSheet(mode: mode) { hasAppPassword = Authenticator.shared.hasAppPassword }
        }
        .confirmationDialog("Remove the FoxyLock password?", isPresented: $confirmingRemoval) {
            Button("Remove Password", role: .destructive) {
                authorize {
                    PasswordStore.shared.removePassword()
                    hasAppPassword = Authenticator.shared.hasAppPassword
                }
            }
        } message: {
            Text(store.settings.allowMacPassword
                 ? "Locked apps will still open with Touch ID, your Apple Watch or your Mac password."
                 : "Locked apps will open with Touch ID or your Apple Watch, or with your Mac password when neither is available.")
        }
        .onAppear { hasAppPassword = Authenticator.shared.hasAppPassword }
    }

    private var touchIDDetail: String {
        if !auth.hasBiometricHardware { return "This Mac has no Touch ID sensor." }
        if !auth.biometryAvailable { return "No fingerprints added, or the lid is closed." }
        return "Touch the sensor to unlock. Fastest and most private."
    }

    private func authorize(_ action: @escaping () -> Void) {
        Task {
            guard await AuthGate.shared.authorize("change how locked apps are unlocked") else { return }
            action()
        }
    }
}

/// A way to unlock, with its icon, a description and its switch.
private struct MethodRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 10) {
                SettingsIcon(symbol: symbol, color: color, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .toggleStyle(.switch)
    }
}

/// Sets or changes the FoxyLock password.
struct PasswordSheet: View {
    enum Mode: String, Identifiable {
        case create
        case change
        var id: String { rawValue }
    }

    let mode: Mode
    var onDone: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var error: String?
    @FocusState private var focus: Field?

    private enum Field { case password, confirmation }

    var body: some View {
        VStack(spacing: 16) {
            SettingsIcon(symbol: "lock.rectangle.stack.fill", color: .orange, size: 52)
            VStack(spacing: 4) {
                Text(mode == .create ? "Set a FoxyLock Password" : "Change the FoxyLock Password")
                    .font(.headline)
                Text("Use it on the lock screen instead of your Mac password. It works only for apps locked by FoxyLock.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 8) {
                SecureField("New password", text: $password)
                    .focused($focus, equals: .password)
                    .onSubmit { focus = .confirmation }
                SecureField("Verify", text: $confirmation)
                    .focused($focus, equals: .confirmation)
                    .onSubmit(save)
            }
            .textFieldStyle(.roundedBorder)
            .frame(width: 260)

            Text(error ?? strength)
                .font(.caption)
                .foregroundStyle(error == nil ? Color.secondary : Color.red)
                .frame(height: 14)

            HStack {
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(mode == .create ? "Set Password" : "Change Password", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(password.isEmpty || confirmation.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 360)
        .onAppear { focus = .password }
    }

    private var strength: String {
        switch password.count {
        case 0: return "At least 4 characters."
        case 1..<4: return "Too short."
        case 4..<8: return "OK. Longer is stronger."
        default: return "Strong length."
        }
    }

    private func save() {
        guard password.count >= 4 else {
            error = "Use at least 4 characters."
            return
        }
        guard password == confirmation else {
            error = "The passwords don't match."
            confirmation = ""
            focus = .confirmation
            return
        }
        if let message = PasswordStore.shared.setPassword(password) {
            error = message
            return
        }
        password = ""
        confirmation = ""
        onDone()
        dismiss()
    }
}

/// Links into System Settings.
enum SystemSettingsLink {
    static func touchID() {
        open("x-apple.systempreferences:com.apple.Touch-ID-Settings.extension")
    }

    static func accessibility() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    static func bluetoothPrivacy() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth")
    }

    static func notifications() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    private static func open(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
