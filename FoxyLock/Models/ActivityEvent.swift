import Foundation

/// How an app was unlocked.
nonisolated enum UnlockMethod: String, Codable, Sendable {
    case touchID
    case appleWatch
    case appPassword
    case macPassword
    case systemPrompt
    case watchProximity
    case unlockedTogether

    var title: String {
        switch self {
        case .touchID: return "Touch ID"
        case .appleWatch: return "Apple Watch"
        case .appPassword: return "FoxyLock password"
        case .macPassword: return "Mac password"
        case .systemPrompt: return "Touch ID or Mac password"
        case .watchProximity: return "Apple Watch nearby"
        case .unlockedTogether: return "Unlocked with another app"
        }
    }
}

/// Why an app was locked.
nonisolated enum LockReason: String, Codable, Sendable {
    case launched
    case quit
    case windowsClosed
    case hidden
    case switchedAway
    case idle
    case unlockExpired
    case sleep
    case screenLocked
    case userSwitched
    case watchLeft
    case lockAll
    case lockApp
    case protectionResumed
    case started
    case added

    var title: String {
        switch self {
        case .launched: return "App opened"
        case .quit: return "App quit"
        case .windowsClosed: return "Windows closed"
        case .hidden: return "App hidden"
        case .switchedAway: return "Switched away"
        case .idle: return "Mac idle"
        case .unlockExpired: return "Unlock time limit"
        case .sleep: return "Mac went to sleep"
        case .screenLocked: return "Screen locked"
        case .userSwitched: return "Switched user"
        case .watchLeft: return "Apple Watch moved away"
        case .lockAll: return "Lock All"
        case .lockApp: return "Locked manually"
        case .protectionResumed: return "Protection resumed"
        case .started: return "FoxyLock started"
        case .added: return "Added to FoxyLock"
        }
    }
}

/// One entry of the activity log.
nonisolated struct ActivityEvent: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case locked
        case unlocked
        case failedAttempt
        case paused
        case resumed
        case protectionOff
        case protectionOn
        case appAdded
        case appRemoved
        case settingsOpened
        case quitBlocked
        case appQuit
    }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var appName: String?
    var bundleIdentifier: String?
    var detail: String?

    init(kind: Kind, appName: String? = nil, bundleIdentifier: String? = nil, detail: String? = nil) {
        self.kind = kind
        self.appName = appName
        self.bundleIdentifier = bundleIdentifier
        self.detail = detail
    }

    var title: String {
        let name = appName ?? "App"
        switch kind {
        case .locked: return "\(name) locked"
        case .unlocked: return "\(name) unlocked"
        case .failedAttempt: return "Failed attempt to unlock \(name)"
        case .paused: return "Protection paused"
        case .resumed: return "Protection resumed"
        case .protectionOff: return "Protection turned off"
        case .protectionOn: return "Protection turned on"
        case .appAdded: return "\(name) added"
        case .appRemoved: return "\(name) removed"
        case .settingsOpened: return "Settings opened"
        case .quitBlocked: return "Quit attempt cancelled"
        case .appQuit: return "\(name) quit while locked"
        }
    }

    var symbol: String {
        switch kind {
        case .locked: return "lock.fill"
        case .unlocked: return "lock.open.fill"
        case .failedAttempt: return "exclamationmark.triangle.fill"
        case .paused: return "pause.circle.fill"
        case .resumed, .protectionOn: return "checkmark.shield.fill"
        case .protectionOff: return "shield.slash.fill"
        case .appAdded: return "plus.circle.fill"
        case .appRemoved: return "minus.circle.fill"
        case .settingsOpened: return "gearshape.fill"
        case .quitBlocked: return "xmark.octagon.fill"
        case .appQuit: return "power.circle.fill"
        }
    }
}
