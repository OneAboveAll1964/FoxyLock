import Foundation

/// When an unlocked app locks itself again.
///
/// Quitting a protected app always ends its session, so the next launch asks
/// again; these rules add the other moments.
nonisolated struct LockRules: Codable, Equatable, Hashable, Sendable {
    /// Lock after you switch to another app and stay away this long.
    var afterSwitchingAway: Delay = .never

    /// Lock after the Mac has had no keyboard or mouse input this long.
    var afterIdle: Delay = .minutes(5)

    /// Lock this long after unlocking, however the app is used.
    var unlockLimit: Delay = .never

    /// Lock when every window of the app is closed or minimized
    /// (the app keeps running, for example WhatsApp after its window is closed).
    var whenWindowsClosed = true

    /// Lock when the app is hidden (⌘H).
    var whenHidden = false

    /// Lock when the Mac goes to sleep or the lid is closed.
    var onSleep = true

    /// Lock when the screen locks, the screen saver starts or the displays sleep.
    var onScreenLock = true

    /// Lock when you switch to another user account.
    var onUserSwitch = true

    /// Lock when your Apple Watch moves away (only with Apple Watch proximity on).
    var whenWatchLeaves = true

    init() {}

    private enum CodingKeys: String, CodingKey {
        case afterSwitchingAway, afterIdle, unlockLimit, whenWindowsClosed, whenHidden
        case onSleep, onScreenLock, onUserSwitch, whenWatchLeaves
    }

    init(from decoder: Decoder) throws {
        let defaults = LockRules()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        afterSwitchingAway = c.value(.afterSwitchingAway, default: defaults.afterSwitchingAway)
        afterIdle = c.value(.afterIdle, default: defaults.afterIdle)
        unlockLimit = c.value(.unlockLimit, default: defaults.unlockLimit)
        whenWindowsClosed = c.value(.whenWindowsClosed, default: defaults.whenWindowsClosed)
        whenHidden = c.value(.whenHidden, default: defaults.whenHidden)
        onSleep = c.value(.onSleep, default: defaults.onSleep)
        onScreenLock = c.value(.onScreenLock, default: defaults.onScreenLock)
        onUserSwitch = c.value(.onUserSwitch, default: defaults.onUserSwitch)
        whenWatchLeaves = c.value(.whenWatchLeaves, default: defaults.whenWatchLeaves)
    }
}

/// How a locked app is kept out of sight.
nonisolated enum LockStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    /// A lock screen in place of each of the app's windows; everything else stays usable.
    case windows
    /// Keep the app out of sight until you unlock it; its lock screen shows
    /// when you open the app.
    case hideApp
    /// Blur the whole screen while you unlock the app.
    case fullScreen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .windows: return "Cover Windows"
        case .hideApp: return "Hide App"
        case .fullScreen: return "Cover Screen"
        }
    }

    var summary: String {
        switch self {
        case .windows: return "Shows a lock screen in place of each of the app's windows. Everything else stays usable."
        case .hideApp: return "Hides the app until you unlock it. Its lock screen shows when you open the app."
        case .fullScreen: return "Blurs the whole screen while you unlock the app."
        }
    }

    var symbol: String {
        switch self {
        case .windows: return "macwindow"
        case .hideApp: return "eye.slash"
        case .fullScreen: return "display"
        }
    }
}

/// The look of the cover drawn over a locked window.
nonisolated enum CoverMaterial: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Frosted glass that follows Light and Dark mode.
    case frosted
    /// Dark smoked glass.
    case dark
    /// Opaque window background with no blur at all.
    case solid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frosted: return "Frosted"
        case .dark: return "Dark"
        case .solid: return "Solid"
        }
    }
}
