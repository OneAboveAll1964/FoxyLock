import AppKit
import Combine

/// The lock screen of one locked app, shared by all of the app's covers.
final class UnlockModel: ObservableObject {
    let bundleID: String

    @Published private(set) var appName: String
    @Published private(set) var icon: NSImage
    @Published private(set) var reason: LockReason?
    @Published var password = ""
    @Published private(set) var message: String?
    @Published private(set) var isChecking = false
    @Published private(set) var isPrompting = false
    /// When the last Touch ID prompt closed.
    private(set) var promptEndedAt: Date?
    /// Whether you closed it yourself, with Cancel or Use Password.
    private(set) var promptEndedByUser = false
    /// Bumped on every failed attempt; drives the shake animation.
    @Published private(set) var failureCount = 0
    /// Bumped to move keyboard focus into the password field.
    @Published private(set) var focusRequest = 0
    @Published private(set) var failedAttempts = 0

    // Snapshot of what this Mac can do, refreshed whenever the lock screen shows.
    @Published private(set) var showsBiometricButton = false
    @Published private(set) var showsPasswordField = true
    @Published private(set) var biometricTitle = "Unlock with Touch ID"
    @Published private(set) var biometricSymbol = "touchid"
    @Published private(set) var isBlocked = false

    var onUnlocked: ((UnlockMethod) -> Void)?

    private var blockTimer: Timer?
    private let authenticator = Authenticator.shared

    init(bundleID: String, appName: String, icon: NSImage) {
        self.bundleID = bundleID
        self.appName = appName
        self.icon = icon
        refresh()
    }

    func refresh() {
        let store = SettingsStore.shared
        if let app = store.app(bundleID), app.name != appName { appName = app.name }
        reason = LockEngine.shared.lockReasons[bundleID]
        showsBiometricButton = authenticator.canUseBiometricPrompt
        showsPasswordField = authenticator.acceptsTypedPassword || !showsBiometricButton
        biometricTitle = authenticator.biometricTitle
        biometricSymbol = authenticator.biometricSymbol
        updateBlocked()
    }

    // MARK: Unlocking

    /// Shows the Touch ID or Apple Watch prompt.
    func unlockWithBiometrics(automatic: Bool = false) {
        guard !isPrompting, !isChecking else { return }
        // You just closed the prompt: it doesn't open again by itself as the
        // lock screen takes the front back.
        if automatic, promptEndedByUser, let ended = promptEndedAt, Date().timeIntervalSince(ended) < 2 {
            requestPasswordFocus()
            return
        }
        guard showsBiometricButton else {
            if !automatic { requestPasswordFocus() }
            return
        }
        if let blocked = authenticator.throttle.blockedMessage {
            if !automatic { message = blocked }
            updateBlocked()
            return
        }
        isPrompting = true
        if !automatic { message = nil }
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.authenticator.evaluateBiometrics(reason: "unlock \(self.appName)")
            self.isPrompting = false
            self.promptEndedAt = Date()
            self.promptEndedByUser = outcome == .cancelled || outcome == .fallback
            self.handle(outcome, automatic: automatic)
        }
    }

    func submitPassword() {
        guard !isChecking, !password.isEmpty else { return }
        let typed = password
        isChecking = true
        message = nil
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.authenticator.verifyTypedPassword(typed)
            self.isChecking = false
            self.handle(outcome, automatic: false)
        }
    }

    /// Dismisses a Touch ID prompt that is still showing.
    func cancelPrompt() {
        guard isPrompting else { return }
        authenticator.cancel()
    }

    /// Shows a note under the password field.
    func show(_ text: String) {
        message = text
    }

    func requestPasswordFocus() {
        guard showsPasswordField else { return }
        focusRequest += 1
    }

    private func handle(_ outcome: AuthOutcome, automatic: Bool) {
        switch outcome {
        case .success(let method):
            password = ""
            message = nil
            failedAttempts = 0
            onUnlocked?(method)
        case .cancelled, .interrupted:
            requestPasswordFocus()
        case .fallback:
            requestPasswordFocus()
        case .rejected(let text):
            password = ""
            message = text
            failureCount += 1
            failedAttempts += 1
            recordFailedAttempt()
            requestPasswordFocus()
        case .unavailable(let text):
            if !automatic || showsPasswordField == false { message = text }
            requestPasswordFocus()
        }
        updateBlocked()
    }

    private func recordFailedAttempt() {
        let settings = SettingsStore.shared.settings
        ActivityLog.shared.record(ActivityEvent(kind: .failedAttempt, appName: appName, bundleIdentifier: bundleID))
        if settings.playSoundOnFailure {
            NSSound(named: NSSound.Name("Basso"))?.play()
        }
        if settings.notifyOnFailedAttempt {
            Notifier.shared.failedAttempt(appName: appName)
        }
        Log.auth.notice("Failed attempt to unlock \(self.bundleID, privacy: .public)")
    }

    // MARK: Waiting after too many attempts

    private func updateBlocked() {
        let blocked = authenticator.throttle.isBlocked
        if isBlocked != blocked { isBlocked = blocked }
        if blocked {
            message = authenticator.throttle.blockedMessage
            guard blockTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] timer in
                MainActor.assumeIsolated {
                    guard let self else {
                        timer.invalidate()
                        return
                    }
                    self.updateBlocked()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            blockTimer = timer
        } else if let timer = blockTimer {
            timer.invalidate()
            blockTimer = nil
            message = nil
        }
    }
}
