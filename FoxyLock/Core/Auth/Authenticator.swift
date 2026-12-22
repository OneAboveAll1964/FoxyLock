import AppKit
import LocalAuthentication
import OpenDirectory

enum AuthOutcome: Equatable {
    case success(UnlockMethod)
    case cancelled
    case interrupted
    case fallback
    case rejected(String)
    case unavailable(String)

    var message: String? {
        switch self {
        case .rejected(let text), .unavailable(let text): return text
        default: return nil
        }
    }
}

final class Authenticator {
    static let shared = Authenticator()

    let throttle = AttemptThrottle()
    private var activeContext: LAContext?

    private var settings: AppSettings { SettingsStore.shared.settings }

    var biometryAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }

    var needsFingerprint: Bool {
        var error: NSError?
        let isAvailable = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return !isAvailable && error?.code == LAError.biometryNotEnrolled.rawValue
    }

    var hasBiometricHardware: Bool {
        let context = LAContext()
        var error: NSError?
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        return context.biometryType != .none
    }

    var watchAvailable: Bool {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithWatch, error: nil)
    }

    var hasAppPassword: Bool { PasswordStore.shared.isSet }

    var canUseBiometricPrompt: Bool {
        (settings.allowTouchID && biometryAvailable) || (settings.allowAppleWatch && watchAvailable)
    }

    var acceptsTypedPassword: Bool {
        hasAppPassword || acceptsMacPassword
    }

    var acceptsMacPassword: Bool {
        settings.allowMacPassword || (!hasAppPassword && !canUseBiometricPrompt)
    }

    var biometricTitle: String {
        let touchID = settings.allowTouchID && biometryAvailable
        let watch = settings.allowAppleWatch && watchAvailable
        switch (touchID, watch) {
        case (true, _): return "Unlock with Touch ID"
        case (false, true): return "Unlock with Apple Watch"
        default: return "Unlock"
        }
    }

    var biometricSymbol: String {
        settings.allowTouchID && biometryAvailable ? "touchid" : "applewatch"
    }

    func makeContext() -> LAContext {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        context.localizedFallbackTitle = acceptsTypedPassword ? "Use Password…" : ""
        return context
    }

    func evaluateBiometrics(reason: String, context: LAContext? = nil) async -> AuthOutcome {
        if let message = throttle.blockedMessage { return .unavailable(message) }

        let touchID = settings.allowTouchID && biometryAvailable
        let watch = settings.allowAppleWatch && watchAvailable
        let policy: LAPolicy
        switch (touchID, watch) {
        case (true, true): policy = .deviceOwnerAuthenticationWithBiometricsOrWatch
        case (true, false): policy = .deviceOwnerAuthenticationWithBiometrics
        case (false, true): policy = .deviceOwnerAuthenticationWithWatch
        default: return .unavailable("Touch ID isn't available. Enter your password.")
        }

        cancel()
        let context = context ?? makeContext()
        activeContext = context
        let (success, error) = await Self.evaluate(context, policy: policy, reason: reason)
        if activeContext === context { activeContext = nil }

        if success {
            throttle.recordSuccess()
            return .success(touchID ? .touchID : .appleWatch)
        }
        return outcome(for: error)
    }

    func evaluateDeviceOwner(reason: String) async -> AuthOutcome {
        let probe = LAContext()
        guard probe.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else {
            return .success(.systemPrompt)
        }
        cancel()
        let context = LAContext()
        activeContext = context
        let (success, error) = await Self.evaluate(context, policy: .deviceOwnerAuthentication, reason: reason)
        if activeContext === context { activeContext = nil }
        return success ? .success(.systemPrompt) : outcome(for: error)
    }

    func cancel() {
        activeContext?.invalidate()
        activeContext = nil
    }

    func verifyTypedPassword(_ password: String) async -> AuthOutcome {
        if let message = throttle.blockedMessage { return .unavailable(message) }
        guard !password.isEmpty else { return .unavailable("Enter your password.") }

        if hasAppPassword, await PasswordStore.shared.verify(password) {
            throttle.recordSuccess()
            return .success(.appPassword)
        }
        if acceptsMacPassword {
            let ok = await Task.detached(priority: .userInitiated) {
                Authenticator.verifyMacPassword(password)
            }.value
            if ok {
                throttle.recordSuccess()
                return .success(.macPassword)
            }
        }
        throttle.recordFailure(limit: settings.attemptsBeforeDelay)
        return .rejected(throttle.blockedMessage ?? "Incorrect password.")
    }

    nonisolated private static func evaluate(_ context: LAContext, policy: LAPolicy, reason: String) async -> (Bool, Error?) {
        await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { @Sendable success, error in
                continuation.resume(returning: (success, error))
            }
        }
    }

    nonisolated private static func verifyMacPassword(_ password: String) -> Bool {
        do {
            let node = try ODNode(session: ODSession.default(), type: ODNodeType(kODNodeTypeAuthentication))
            let record = try node.record(withRecordType: kODRecordTypeUsers, name: NSUserName(), attributes: nil)
            try record.verifyPassword(password)
            return true
        } catch {
            return false
        }
    }

    private func outcome(for error: Error?) -> AuthOutcome {
        guard let error = error as? LAError else {
            return .unavailable(error?.localizedDescription ?? "Authentication failed.")
        }
        switch error.code {
        case .userCancel:
            return .cancelled
        case .systemCancel, .appCancel:
            return .interrupted
        case .userFallback:
            return .fallback
        case .biometryLockout:
            return .unavailable("Touch ID is locked. Enter your password.")
        case .biometryNotEnrolled:
            return .unavailable("Add a fingerprint in System Settings to use Touch ID.")
        case .biometryNotAvailable:
            return .unavailable("Touch ID isn't available right now.")
        case .authenticationFailed:
            throttle.recordFailure(limit: settings.attemptsBeforeDelay)
            return .rejected(throttle.blockedMessage ?? "Not recognized. Try again.")
        default:
            return .unavailable(error.localizedDescription)
        }
    }
}

final class AttemptThrottle {
    private(set) var consecutiveFailures = 0
    private(set) var blockedUntil: Date?

    private static let waits: [TimeInterval] = [30, 60, 300, 900]

    func recordFailure(limit: Int) {
        consecutiveFailures += 1
        let over = consecutiveFailures - max(limit, 1)
        if over >= 0 {
            let wait = Self.waits[min(over, Self.waits.count - 1)]
            blockedUntil = Date().addingTimeInterval(wait)
        }
    }

    func recordSuccess() {
        consecutiveFailures = 0
        blockedUntil = nil
    }

    var isBlocked: Bool {
        guard let blockedUntil else { return false }
        return blockedUntil > Date()
    }

    var blockedMessage: String? {
        guard let blockedUntil, blockedUntil > Date() else { return nil }
        let seconds = Int(blockedUntil.timeIntervalSinceNow.rounded(.up))
        if seconds >= 60 {
            let minutes = Int((Double(seconds) / 60).rounded(.up))
            return "Too many attempts. Try again in \(minutes) minute\(minutes == 1 ? "" : "s")."
        }
        return "Too many attempts. Try again in \(seconds) seconds."
    }
}

final class AuthGate {
    static let shared = AuthGate()

    private var lastSuccess: Date?
    private let grace: TimeInterval = 90

    var isWithinGrace: Bool {
        guard let lastSuccess else { return false }
        return Date().timeIntervalSince(lastSuccess) < grace
    }

    func authorize(_ reason: String, required: Bool = true) async -> Bool {
        guard required else { return true }
        if isWithinGrace { return true }
        NSApp.activate()
        let outcome = await Authenticator.shared.evaluateDeviceOwner(reason: reason)
        if case .success = outcome {
            lastSuccess = Date()
            return true
        }
        return false
    }

    func revoke() {
        lastSuccess = nil
    }
}
