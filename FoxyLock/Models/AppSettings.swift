import Foundation

/// Everything the user can set, saved as one JSON document.
nonisolated struct AppSettings: Codable, Equatable, Sendable {
    // MARK: Protection

    /// The master switch.
    var isProtectionEnabled = true

    /// Protection is paused until this moment. `Date.distantFuture` pauses
    /// until the user resumes.
    var pausedUntil: Date?

    // MARK: Locking

    var defaultLockStyle: LockStyle = .windows
    var defaultRules = LockRules()
    /// Hide locked apps while they're in the background, leaving their lock
    /// screens where their windows were.
    var keepLockedAppsHidden = true

    // MARK: Unlocking

    var allowTouchID = true
    var allowAppleWatch = true
    /// Accept the Mac login password in the lock screen's password field.
    var allowMacPassword = true
    /// Start Touch ID as soon as you open a locked app.
    var promptTouchIDAutomatically = true
    /// Unlocking one app unlocks every locked app.
    var unlockAllTogether = false
    /// Failed attempts in a row before FoxyLock makes you wait.
    var attemptsBeforeDelay = 5

    // MARK: Cover appearance

    var coverMaterial: CoverMaterial = .frosted
    var coverShowsAppIcon = true
    var coverShowsAppName = true
    /// Close, hide and zoom buttons on lock screens, and moving them by their top edge.
    var showWindowControls = true

    // MARK: Security

    var requireAuthForSettings = true
    var requireAuthToPause = true
    var requireAuthToQuit = true

    // MARK: Menu bar & notifications

    var showMenuBarIcon = true
    var notifyOnFailedAttempt = true
    var playSoundOnFailure = true

    // MARK: Activity

    var keepActivityLog = true

    // MARK: Apple Watch proximity (experimental)

    var useWatchProximity = false
    var watchRSSIThreshold = -70
    /// The Bluetooth identifier and name of the watch you chose.
    var watchIdentifier: UUID?
    var watchName: String?

    // MARK: Keyboard shortcuts

    /// Shortcuts you changed, by action. A stored `nil` means you removed it;
    /// actions not listed use their default.
    var shortcuts: [String: KeyCombo?] = [:]

    // MARK: First run

    var hasCompletedOnboarding = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case isProtectionEnabled, pausedUntil, defaultLockStyle, defaultRules, keepLockedAppsHidden
        case allowTouchID, allowAppleWatch, allowMacPassword, promptTouchIDAutomatically
        case unlockAllTogether, attemptsBeforeDelay
        case coverMaterial, coverShowsAppIcon, coverShowsAppName, showWindowControls
        case requireAuthForSettings, requireAuthToPause, requireAuthToQuit
        case showMenuBarIcon, notifyOnFailedAttempt, playSoundOnFailure
        case keepActivityLog, useWatchProximity, watchRSSIThreshold, watchIdentifier, watchName
        case shortcuts, hasCompletedOnboarding
    }

    init(from decoder: Decoder) throws {
        let d = AppSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isProtectionEnabled = c.value(.isProtectionEnabled, default: d.isProtectionEnabled)
        pausedUntil = c.value(.pausedUntil, default: d.pausedUntil)
        defaultLockStyle = c.value(.defaultLockStyle, default: d.defaultLockStyle)
        defaultRules = c.value(.defaultRules, default: d.defaultRules)
        keepLockedAppsHidden = c.value(.keepLockedAppsHidden, default: d.keepLockedAppsHidden)
        allowTouchID = c.value(.allowTouchID, default: d.allowTouchID)
        allowAppleWatch = c.value(.allowAppleWatch, default: d.allowAppleWatch)
        allowMacPassword = c.value(.allowMacPassword, default: d.allowMacPassword)
        promptTouchIDAutomatically = c.value(.promptTouchIDAutomatically, default: d.promptTouchIDAutomatically)
        unlockAllTogether = c.value(.unlockAllTogether, default: d.unlockAllTogether)
        attemptsBeforeDelay = c.value(.attemptsBeforeDelay, default: d.attemptsBeforeDelay)
        coverMaterial = c.value(.coverMaterial, default: d.coverMaterial)
        coverShowsAppIcon = c.value(.coverShowsAppIcon, default: d.coverShowsAppIcon)
        coverShowsAppName = c.value(.coverShowsAppName, default: d.coverShowsAppName)
        showWindowControls = c.value(.showWindowControls, default: d.showWindowControls)
        requireAuthForSettings = c.value(.requireAuthForSettings, default: d.requireAuthForSettings)
        requireAuthToPause = c.value(.requireAuthToPause, default: d.requireAuthToPause)
        requireAuthToQuit = c.value(.requireAuthToQuit, default: d.requireAuthToQuit)
        showMenuBarIcon = c.value(.showMenuBarIcon, default: d.showMenuBarIcon)
        notifyOnFailedAttempt = c.value(.notifyOnFailedAttempt, default: d.notifyOnFailedAttempt)
        playSoundOnFailure = c.value(.playSoundOnFailure, default: d.playSoundOnFailure)
        keepActivityLog = c.value(.keepActivityLog, default: d.keepActivityLog)
        useWatchProximity = c.value(.useWatchProximity, default: d.useWatchProximity)
        watchRSSIThreshold = c.value(.watchRSSIThreshold, default: d.watchRSSIThreshold)
        watchIdentifier = c.value(.watchIdentifier, default: d.watchIdentifier)
        watchName = c.value(.watchName, default: d.watchName)
        shortcuts = c.value(.shortcuts, default: d.shortcuts)
        hasCompletedOnboarding = c.value(.hasCompletedOnboarding, default: d.hasCompletedOnboarding)
    }

    func shortcut(for action: ShortcutAction) -> KeyCombo? {
        if let stored = shortcuts[action.rawValue] { return stored }
        return action.defaultCombo
    }

    mutating func setShortcut(_ combo: KeyCombo?, for action: ShortcutAction) {
        shortcuts.updateValue(combo, forKey: action.rawValue)
    }

    /// Whether protection is paused right now.
    func isPaused(at date: Date = Date()) -> Bool {
        guard let pausedUntil else { return false }
        return pausedUntil > date
    }
}
