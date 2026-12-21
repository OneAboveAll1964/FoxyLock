import SwiftUI

/// The first-run setup: what FoxyLock does, which apps to lock, how to unlock
/// and when apps lock again.
struct OnboardingView: View {
    private enum Step: Int, CaseIterable {
        case welcome, apps, unlocking, rules, done
    }

    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var accessibility = AccessibilityStatus.shared
    @State private var step: Step = .welcome
    @State private var installed: [InstalledApp] = []
    @State private var chosen: Set<String> = []
    @State private var preset: RulesPreset = .balanced
    @State private var launchAtLogin = true
    @State private var settingPassword = false
    @State private var hasAppPassword = Authenticator.shared.hasAppPassword
    @State private var movingForward = true

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                page
                    .id(step)
                    .transition(.asymmetric(
                        insertion: .move(edge: movingForward ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: movingForward ? .leading : .trailing).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Divider()
            HStack {
                if step != .welcome {
                    Button("Back") { go(to: Step(rawValue: step.rawValue - 1) ?? .welcome) }
                }
                Spacer()
                PageDots(count: Step.allCases.count, current: step.rawValue)
                Spacer()
                Button(primaryTitle, action: next)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding(16)
        }
        .frame(width: 600, height: 520)
        .task { await loadApps() }
        .sheet(isPresented: $settingPassword) {
            PasswordSheet(mode: .create) { hasAppPassword = Authenticator.shared.hasAppPassword }
        }
    }

    @ViewBuilder
    private var page: some View {
        switch step {
        case .welcome: welcome
        case .apps: apps
        case .unlocking: unlocking
        case .rules: rules
        case .done: done
        }
    }

    private var primaryTitle: String {
        switch step {
        case .welcome: return "Get Started"
        case .apps: return chosen.isEmpty ? "Skip" : "Continue"
        case .done: return "Start Protecting"
        default: return "Continue"
        }
    }

    private func go(to target: Step) {
        movingForward = target.rawValue > step.rawValue
        withAnimation(.smooth(duration: 0.35)) { step = target }
    }

    private func next() {
        switch step {
        case .apps:
            for app in installed where chosen.contains(app.bundleID) {
                _ = store.addApp(bundleIdentifier: app.bundleID, name: app.name, path: app.path)
            }
        case .rules:
            store.settings.defaultRules = preset.rules
        case .done:
            finish()
            return
        default:
            break
        }
        go(to: Step(rawValue: step.rawValue + 1) ?? .done)
    }

    private func finish() {
        if launchAtLogin != LoginItem.isEnabled { _ = LoginItem.set(launchAtLogin) }
        store.settings.hasCompletedOnboarding = true
        WindowCoordinator.shared.closeOnboarding()
    }

    // MARK: Pages

    private var welcome: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.15), radius: 10, y: 5)
            VStack(spacing: 8) {
                Text("Welcome to FoxyLock")
                    .font(.largeTitle.weight(.semibold))
                Text("Lock WhatsApp and any other app with Touch ID, your Apple Watch or a password.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(alignment: .leading, spacing: 12) {
                Feature(symbol: "macwindow", color: .blue,
                        text: "Covers only the locked app's windows. The rest of your screen stays usable.")
                Feature(symbol: "arrow.clockwise", color: .orange,
                        text: "Locks again when you quit the app, walk away or stop using it.")
                Feature(symbol: "wifi.slash", color: .green,
                        text: "Works entirely offline. Nothing ever leaves this Mac.")
            }
            .frame(maxWidth: 420)
        }
        .padding(32)
    }

    private var apps: some View {
        VStack(spacing: 14) {
            header("Choose Apps to Lock", "They'll ask for Touch ID or a password every time they open. You can change this later.")
            List {
                ForEach(onboardingApps) { app in
                    Toggle(isOn: Binding {
                        chosen.contains(app.bundleID) || store.isAdded(app.bundleID)
                    } set: { on in
                        if on { chosen.insert(app.bundleID) } else { chosen.remove(app.bundleID) }
                    }) {
                        HStack(spacing: 8) {
                            AppIconView(bundleID: app.bundleID, path: app.path, size: 26)
                            Text(app.name)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .disabled(store.isAdded(app.bundleID))
                }
            }
            .listStyle(.bordered(alternatesRowBackgrounds: false))
            .frame(maxWidth: 420)
            .overlay {
                if installed.isEmpty { ProgressView().controlSize(.small) }
            }
            Text("More apps can be added in Settings › Apps.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }

    /// Suggested apps that are installed, then everything else.
    private var onboardingApps: [InstalledApp] {
        let byID = Dictionary(installed.map { ($0.bundleID, $0) }, uniquingKeysWith: { first, _ in first })
        let suggested = SuggestedApps.bundleIDs.compactMap { byID[$0] }
        let suggestedIDs = Set(suggested.map(\.bundleID))
        return suggested + installed.filter { !suggestedIDs.contains($0.bundleID) }
    }

    private var unlocking: some View {
        VStack(spacing: 16) {
            header("How You'll Unlock", "Touch ID is fastest. A separate FoxyLock password keeps your Mac password private.")
            Form {
                Section {
                    Toggle(isOn: $store.settings.allowTouchID) {
                        Label("Touch ID", systemImage: "touchid")
                    }
                    .disabled(!Authenticator.shared.hasBiometricHardware)
                    Toggle(isOn: $store.settings.allowAppleWatch) {
                        Label("Apple Watch", systemImage: "applewatch")
                    }
                    Toggle(isOn: $store.settings.allowMacPassword) {
                        Label("Mac login password", systemImage: "key")
                    }
                    LabeledContent {
                        if hasAppPassword {
                            Label("Set", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Set Password…") { settingPassword = true }
                        }
                    } label: {
                        Label("FoxyLock password", systemImage: "lock.rectangle.stack")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(maxWidth: 460, maxHeight: 250)
        }
        .padding(28)
    }

    private var rules: some View {
        VStack(spacing: 16) {
            header("When Should Apps Lock Again?", "Quitting an app always locks it. Pick how strict FoxyLock should be the rest of the time.")
            VStack(spacing: 10) {
                ForEach(RulesPreset.allCases) { option in
                    Button {
                        preset = option
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.symbol)
                                .font(.title2)
                                .foregroundStyle(option == preset ? Color.white : Color.accentColor)
                                .frame(width: 38, height: 38)
                                .background(option == preset ? Color.accentColor : Color.accentColor.opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title).font(.headline)
                                Text(option.detail)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: option == preset ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(option == preset ? Color.accentColor : Color.secondary)
                        }
                        .padding(12)
                        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(option == preset ? Color.accentColor : .clear, lineWidth: 2)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 460)
            Text("Fine-tune these, or set them for each app, in Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(28)
    }

    private var done: some View {
        VStack(spacing: 18) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 64))
                .foregroundStyle(.green.gradient)
            header("You're All Set", "FoxyLock lives in the menu bar. Click its lock to see what's locked, lock everything or pause.")
            Form {
                Section {
                    Toggle("Open FoxyLock at login", isOn: $launchAtLogin)
                    LabeledContent("Lock all apps from anywhere") {
                        Text(store.settings.shortcut(for: .lockAll)?.displayString ?? "No shortcut")
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent {
                        if accessibility.isTrusted {
                            Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        } else {
                            Button("Allow…") { AccessibilityAccess.request() }
                        }
                    } label: {
                        Text("Accessibility (optional)")
                        Text("Covers windows the instant they open or move.")
                    }
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(maxWidth: 460, maxHeight: 200)
        }
        .padding(28)
    }

    private func header(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 6) {
            Text(title)
                .font(.title.weight(.semibold))
            Text(subtitle)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 440)
        }
    }

    private func loadApps() async {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> InstalledApp? in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, let url = app.bundleURL else {
                return nil
            }
            return InstalledApp(bundleID: id, name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
                                path: url.path)
        }
        let apps = await Task.detached(priority: .userInitiated) { InstalledApps.scan(running: running) }.value
        installed = apps
        // WhatsApp is what most people lock first.
        for id in ["net.whatsapp.WhatsApp", "desktop.WhatsApp"] where apps.contains(where: { $0.bundleID == id }) {
            if !store.isAdded(id) { chosen.insert(id) }
        }
    }
}

/// Starting points for the relock rules.
private enum RulesPreset: String, CaseIterable, Identifiable {
    case strict, balanced, relaxed
    var id: String { rawValue }

    var title: String {
        switch self {
        case .strict: return "As Soon as I Leave"
        case .balanced: return "When I Step Away"
        case .relaxed: return "Only When I Close It"
        }
    }

    var detail: String {
        switch self {
        case .strict: return "Locks the moment you switch to another app, and after 1 minute without input."
        case .balanced: return "Locks after 5 minutes without input, and when you close its windows."
        case .relaxed: return "Locks when you quit the app or close its windows, and when the Mac sleeps."
        }
    }

    var symbol: String {
        switch self {
        case .strict: return "bolt.shield.fill"
        case .balanced: return "figure.walk"
        case .relaxed: return "xmark.app.fill"
        }
    }

    var rules: LockRules {
        var rules = LockRules()
        switch self {
        case .strict:
            rules.afterSwitchingAway = .immediately
            rules.afterIdle = .minutes(1)
            rules.whenHidden = true
        case .balanced:
            break
        case .relaxed:
            rules.afterIdle = .never
        }
        return rules
    }
}

private struct Feature: View {
    let symbol: String
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 28)
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct PageDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<count, id: \.self) { index in
                Circle()
                    .fill(index == current ? Color.primary : Color.secondary.opacity(0.35))
                    .frame(width: 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}
