import SwiftUI

struct AppsPane: View {
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var engine = LockEngine.shared

    var body: some View {
        NavigationStack(path: $navigation.appPath) {
            Form {
                if store.apps.isEmpty {
                    Section {
                        ContentUnavailableView {
                            Label("No Protected Apps", systemImage: "lock.app.dashed")
                        } description: {
                            Text("Add WhatsApp, Messages or any other app, and it will ask for Touch ID or a password every time it opens.")
                        } actions: {
                            Button("Add Apps…") { navigation.isAddingApps = true }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(.vertical, 24)
                    }
                } else {
                    Section {
                        ForEach(sortedApps) { app in
                            NavigationLink(value: app.bundleIdentifier) {
                                ProtectedAppRow(app: app, state: engine.state(for: app.bundleIdentifier))
                            }
                            .contextMenu { contextMenu(for: app) }
                        }
                    } header: {
                        Text("Protected Apps")
                    } footer: {
                        HStack {
                            Text("Quitting a protected app always locks it.")
                            Spacer()
                            Button("Add Apps…") { navigation.isAddingApps = true }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationDestination(for: String.self) { id in
                AppDetailView(bundleID: id, navigation: navigation)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        navigation.isAddingApps = true
                    } label: {
                        Label("Add Apps", systemImage: "plus")
                    }
                    .help("Add Apps")
                }
            }
        }
        .sheet(isPresented: $navigation.isAddingApps) {
            AppPickerView()
        }
    }

    private var sortedApps: [ProtectedApp] {
        store.apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    @ViewBuilder
    private func contextMenu(for app: ProtectedApp) -> some View {
        let id = app.bundleIdentifier
        switch engine.state(for: id) {
        case .unlocked:
            Button("Lock Now") { engine.lock(id, reason: .lockApp) }
        case .notRunning:
            Button("Open \(app.name)") { AppLauncher.open(app) }
        default:
            EmptyView()
        }
        Toggle("Protect \(app.name)", isOn: Binding {
            store.app(id)?.isEnabled ?? false
        } set: { enabled in
            store.updateApp(id) { $0.isEnabled = enabled }
        })
        Divider()
        Button("Remove from FoxyLock", role: .destructive) { store.removeApp(id) }
    }
}

/// A protected app in the list: icon, name, a summary of its rules and its state.
struct ProtectedAppRow: View {
    let app: ProtectedApp
    let state: AppLockState
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(bundleID: app.bundleIdentifier, path: app.path, size: 30)
                .opacity(app.isEnabled ? 1 : 0.5)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            let badge = state.badge
            StatusBadge(text: badge.text, color: badge.color)
        }
        .padding(.vertical, 1)
    }

    private var summary: String {
        guard app.isEnabled else { return "Not protected" }
        let style = store.lockStyle(for: app.bundleIdentifier)
        let rules = store.rules(for: app.bundleIdentifier)
        return "\(style.title) · \(rules.summary)"
    }
}

/// One protected app's settings.
struct AppDetailView: View {
    let bundleID: String
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var engine = LockEngine.shared
    @State private var confirmingRemoval = false

    var body: some View {
        Group {
            if let app = store.app(bundleID) {
                form(for: app)
                    .navigationTitle(app.name)
            } else {
                ContentUnavailableView("App Removed", systemImage: "app.dashed",
                                       description: Text("This app is no longer protected."))
            }
        }
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    if !navigation.appPath.isEmpty { navigation.appPath.removeLast() }
                } label: {
                    Label("Apps", systemImage: "chevron.left")
                }
                .help("Back to Apps")
            }
        }
    }

    private func form(for app: ProtectedApp) -> some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AppIconView(bundleID: app.bundleIdentifier, path: app.path, size: 54)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title3.weight(.semibold))
                        Text(app.path.isEmpty ? app.bundleIdentifier : app.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Toggle("Protect \(app.name)", isOn: binding(\.isEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .padding(.vertical, 4)
                StatusRow(app: app, state: engine.state(for: bundleID))
            }

            Section {
                Picker("Lock style", selection: styleBinding) {
                    Text("Default (\(store.settings.defaultLockStyle.title))").tag(LockStyle?.none)
                    Divider()
                    ForEach(LockStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(LockStyle?.some(style))
                    }
                }
            } footer: {
                Text(store.lockStyle(for: bundleID).summary)
            }

            Section {
                Toggle(isOn: customRulesBinding) {
                    Text("Use custom rules for \(app.name)")
                    Text(app.customRules == nil
                         ? "Follows the rules in Locking: \(store.settings.defaultRules.summary.lowercasedFirst)."
                         : "These rules apply only to \(app.name).")
                }
                if app.customRules == nil {
                    Button("Edit Shared Rules…") { navigation.selection = .locking }
                        .buttonStyle(.link)
                }
            } header: {
                Text("Relock Rules")
            }

            if app.customRules != nil {
                LockRulesSections(rules: rulesBinding, appName: app.name)
            }

            Section {
                DelayPicker(title: "Quit \(app.name) when it stays locked for",
                            choices: Delay.autoQuitChoices,
                            selection: binding(\.autoQuit),
                            zeroLabel: "As Soon as It Locks")
            } header: {
                Text("Quit Automatically")
            } footer: {
                Text("Quitting frees the app's memory and closes its windows, so nothing stays open behind the lock. The app may ask to save changes first.")
            }

            Section {
                LabeledContent {
                    Button("Notification Settings…") { AppLauncher.openNotificationSettings(for: bundleID) }
                } label: {
                    Text("Message previews")
                    Text("Banners from \(app.name) can show messages while it's locked. Set its previews to “When Unlocked” or “Never”.")
                }
            } header: {
                Text("Notifications")
            }

            Section {
                Button("Remove \(app.name) from FoxyLock…", role: .destructive) {
                    confirmingRemoval = true
                }
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Remove \(app.name) from FoxyLock?", isPresented: $confirmingRemoval) {
            Button("Remove", role: .destructive) {
                store.removeApp(bundleID)
                if !navigation.appPath.isEmpty { navigation.appPath.removeLast() }
            }
        } message: {
            Text("\(app.name) will open without asking for Touch ID or a password.")
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<ProtectedApp, Value>) -> Binding<Value> {
        Binding {
            store.app(bundleID)?[keyPath: keyPath] ?? ProtectedApp(bundleIdentifier: bundleID, name: "", path: "")[keyPath: keyPath]
        } set: { value in
            store.updateApp(bundleID) { $0[keyPath: keyPath] = value }
        }
    }

    private var styleBinding: Binding<LockStyle?> { binding(\.lockStyle) }

    private var customRulesBinding: Binding<Bool> {
        Binding {
            store.app(bundleID)?.customRules != nil
        } set: { custom in
            let shared = store.settings.defaultRules
            store.updateApp(bundleID) { $0.customRules = custom ? ($0.customRules ?? shared) : nil }
        }
    }

    private var rulesBinding: Binding<LockRules> {
        Binding {
            store.app(bundleID)?.customRules ?? store.settings.defaultRules
        } set: { rules in
            store.updateApp(bundleID) { $0.customRules = rules }
        }
    }
}

/// What an app is doing right now, with the action that fits.
private struct StatusRow: View {
    let app: ProtectedApp
    let state: AppLockState
    @ObservedObject private var engine = LockEngine.shared

    var body: some View {
        LabeledContent {
            switch state {
            case .unlocked:
                Button("Lock Now") { engine.lock(app.bundleIdentifier, reason: .lockApp) }
            case .locked:
                Button("Show Lock Screen") {
                    engine.runningApplications(for: app.bundleIdentifier).first?.activate(options: [])
                }
            case .notRunning:
                Button("Open \(app.name)") { AppLauncher.open(app) }
            default:
                EmptyView()
            }
        } label: {
            Text("Status")
            Text(description)
        }
    }

    private var description: String {
        switch state {
        case .notRunning:
            return "Not open. It will be locked when it opens."
        case .locked(let reason):
            if let date = engine.lockedAt[app.bundleIdentifier] {
                return "\(reason.coverCaption), at \(date.shortRelativeDescription)."
            }
            return "\(reason.coverCaption)."
        case .unlocked(let since, let method):
            return "Unlocked at \(since.shortRelativeDescription) with \(method.title)."
        case .disabled:
            return "Not protected. It opens without asking."
        case .paused:
            return "Protection is paused."
        case .protectionOff:
            return "Protection is off."
        }
    }
}

/// The relock rules, shared by the Locking pane and apps with custom rules.
struct LockRulesSections: View {
    @Binding var rules: LockRules
    var appName: String?
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        Section {
            DelayPicker(title: "After switching to another app",
                        choices: Delay.switchAwayChoices,
                        selection: $rules.afterSwitchingAway)
            DelayPicker(title: "After this Mac is inactive for",
                        choices: Delay.idleChoices,
                        selection: $rules.afterIdle)
            DelayPicker(title: "Unlock lasts at most",
                        choices: Delay.unlockLimitChoices,
                        selection: $rules.unlockLimit,
                        neverLabel: "No Limit")
        } header: {
            Text("Lock Again")
        } footer: {
            Text("Inactive means no keyboard, mouse or trackpad input. Watching a video counts as inactive.")
        }

        Section {
            Toggle(isOn: $rules.whenWindowsClosed) {
                Text("When all of \(appName ?? "its") windows are closed")
                Text("For apps that keep running without windows, like WhatsApp.")
            }
            Toggle("When \(appName ?? "it") is hidden", isOn: $rules.whenHidden)
        } header: {
            Text("When You Leave")
        }

        Section {
            Toggle("When the Mac goes to sleep", isOn: $rules.onSleep)
            Toggle("When the screen locks or the screen saver starts", isOn: $rules.onScreenLock)
            Toggle("When you switch to another user", isOn: $rules.onUserSwitch)
            Toggle(isOn: $rules.whenWatchLeaves) {
                Text("When your Apple Watch moves away")
                if !store.settings.useWatchProximity {
                    Text("Turn on walk-away locking in Apple Watch settings to use this.")
                }
            }
        } header: {
            Text("System Events")
        }
    }
}

extension LockRules {
    /// "Locks when you switch away, after 5 min inactive".
    var summary: String {
        var parts: [String] = []
        if afterSwitchingAway.isImmediate {
            parts.append("when you switch away")
        } else if !afterSwitchingAway.isNever {
            parts.append("\(afterSwitchingAway.shortLabel) after you switch away")
        }
        if !afterIdle.isNever {
            parts.append("after \(afterIdle.shortLabel) inactive")
        }
        if parts.count < 2, whenWindowsClosed {
            parts.append("when its windows close")
        }
        if parts.isEmpty, !unlockLimit.isNever {
            parts.append("after \(unlockLimit.shortLabel) unlocked")
        }
        if parts.isEmpty { return "Locks when it quits" }
        return "Locks " + parts.prefix(2).joined(separator: ", ")
    }
}

extension Delay {
    /// "30 sec", "5 min", "1 hr".
    var shortLabel: String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .short
        formatter.maximumUnitCount = 1
        return formatter.string(from: TimeInterval(max(seconds, 0))) ?? "\(seconds) s"
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}

/// Opens protected apps and their notification settings.
enum AppLauncher {
    static func open(_ app: ProtectedApp) {
        let url: URL?
        if !app.path.isEmpty, FileManager.default.fileExists(atPath: app.path) {
            url = URL(fileURLWithPath: app.path)
        } else {
            url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier)
        }
        guard let url else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func openNotificationSettings(for bundleID: String) {
        let specific = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)")
        let general = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
        if let specific, NSWorkspace.shared.open(specific) { return }
        if let general { NSWorkspace.shared.open(general) }
    }
}
