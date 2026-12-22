import Foundation

nonisolated struct LockRules: Codable, Equatable, Hashable, Sendable {
    var afterSwitchingAway: Delay = .never

    var afterIdle: Delay = .minutes(5)

    var unlockLimit: Delay = .never

    var whenWindowsClosed = true

    var whenHidden = false

    var onSleep = true

    var onScreenLock = true

    var onUserSwitch = true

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

nonisolated enum LockStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case windows
    case hideApp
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

nonisolated enum CoverMaterial: String, Codable, CaseIterable, Identifiable, Sendable {
    case frosted
    case dark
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
