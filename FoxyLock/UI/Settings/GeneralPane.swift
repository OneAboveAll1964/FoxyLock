import SwiftUI

struct GeneralPane: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var engine = LockEngine.shared
    @State private var launchAtLogin = LoginItem.isEnabled
    @State private var loginMessage: String?

    var body: some View {
        Form {
            Section {
                ProtectionStatusRow()
            }

            Section {
                Toggle("Open FoxyLock at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, enabled in
                        loginMessage = LoginItem.set(enabled)
                        launchAtLogin = LoginItem.isEnabled
                    }
                if LoginItem.needsApproval {
                    LabeledContent("Allow FoxyLock in Login Items to open it at login.") {
                        Button("Open Login Items") { LoginItem.openSystemSettings() }
                    }
                    .foregroundStyle(.secondary)
                }
                if let loginMessage {
                    Text(loginMessage).foregroundStyle(.red)
                }
                Toggle(isOn: $store.settings.showMenuBarIcon) {
                    Text("Show FoxyLock in the menu bar")
                    Text("When it's hidden, open FoxyLock again from Applications to see these settings.")
                }
            } header: {
                Text("Startup")
            }

            Section {
                Toggle("Ask before opening these settings", isOn: $store.settings.requireAuthForSettings)
                Toggle("Ask before pausing or turning off protection", isOn: $store.settings.requireAuthToPause)
                Toggle("Ask before quitting FoxyLock", isOn: $store.settings.requireAuthToQuit)
            } header: {
                Text("Protect FoxyLock")
            } footer: {
                Text("FoxyLock asks for Touch ID, your Apple Watch or your Mac password.")
            }

            Section {
                Toggle(isOn: notifyBinding) {
                    Text("Notify me about failed unlock attempts")
                    Text("Shows a notification with the app's name and the time.")
                }
                Toggle("Play a sound when a password is wrong", isOn: $store.settings.playSoundOnFailure)
            } header: {
                Text("Alerts")
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = LoginItem.isEnabled }
    }

    private var notifyBinding: Binding<Bool> {
        Binding {
            store.settings.notifyOnFailedAttempt
        } set: { enabled in
            store.settings.notifyOnFailedAttempt = enabled
            if enabled {
                Task { _ = await Notifier.shared.requestAuthorization() }
            }
        }
    }
}

/// The shield at the top of General: whether apps are protected, with the
/// switch and pause menu.
struct ProtectionStatusRow: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var engine = LockEngine.shared

    var body: some View {
        let settings = store.settings
        HStack(spacing: 14) {
            Image(systemName: symbol(settings))
                .font(.system(size: 30, weight: .medium))
                .foregroundStyle(color(settings).gradient)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(title(settings)).font(.headline)
                Text(subtitle(settings))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if settings.isPaused() {
                Button("Resume") { engine.resume() }
            } else if settings.isProtectionEnabled {
                Menu("Pause") {
                    pauseButton("For 5 Minutes", 5 * 60)
                    pauseButton("For 15 Minutes", 15 * 60)
                    pauseButton("For 1 Hour", 3600)
                    pauseButton("For 4 Hours", 4 * 3600)
                    Divider()
                    Button("Until Tomorrow") { AppDelegate.shared?.pause(until: Self.tomorrowMorning) }
                    Button("Until I Resume") { AppDelegate.shared?.pause(until: .distantFuture) }
                }
                .fixedSize()
            }
            Toggle("Protect apps", isOn: protectionBinding)
                .labelsHidden()
                .toggleStyle(.switch)
        }
        .padding(.vertical, 4)
    }

    private var protectionBinding: Binding<Bool> {
        Binding {
            store.settings.isProtectionEnabled
        } set: { enabled in
            if enabled {
                engine.setProtectionEnabled(true)
                return
            }
            Task {
                let required = store.settings.requireAuthToPause
                guard await AuthGate.shared.authorize("turn off app protection", required: required) else { return }
                engine.setProtectionEnabled(false)
            }
        }
    }

    private func pauseButton(_ title: String, _ seconds: TimeInterval) -> some View {
        Button(title) { AppDelegate.shared?.pause(until: Date().addingTimeInterval(seconds)) }
    }

    static var tomorrowMorning: Date {
        let calendar = Calendar.current
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        return calendar.date(bySettingHour: 8, minute: 0, second: 0, of: tomorrow) ?? tomorrow
    }

    private func symbol(_ settings: AppSettings) -> String {
        if !settings.isProtectionEnabled { return "shield.slash.fill" }
        if settings.isPaused() { return "pause.circle.fill" }
        return "checkmark.shield.fill"
    }

    private func color(_ settings: AppSettings) -> Color {
        if !settings.isProtectionEnabled { return .secondary }
        if settings.isPaused() { return .yellow }
        return .green
    }

    private func title(_ settings: AppSettings) -> String {
        if !settings.isProtectionEnabled { return "Protection is off" }
        if settings.isPaused() { return "Protection is paused" }
        return "Your apps are protected"
    }

    private func subtitle(_ settings: AppSettings) -> String {
        if !settings.isProtectionEnabled { return "Protected apps open without asking." }
        if let until = settings.pausedUntil, settings.isPaused() {
            if until == .distantFuture { return "Until you resume." }
            return "Until \(until.formatted(date: Calendar.current.isDateInToday(until) ? .omitted : .abbreviated, time: .shortened))."
        }
        let count = store.apps.filter(\.isEnabled).count
        switch count {
        case 0: return "Add apps to lock them."
        case 1: return "1 app asks for Touch ID or a password to open."
        default: return "\(count) apps ask for Touch ID or a password to open."
        }
    }
}
