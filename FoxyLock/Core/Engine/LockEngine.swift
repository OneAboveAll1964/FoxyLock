import AppKit
import Combine

/// What FoxyLock knows about one protected app right now.
enum AppLockState: Equatable {
    case notRunning
    case locked(LockReason)
    case unlocked(since: Date, method: UnlockMethod)
    case disabled
    case paused
    case protectionOff
}

/// Decides which protected apps are locked.
///
/// Every protected app counts as locked until it is unlocked, and an unlock
/// only lasts while the app keeps running. Quitting the app always ends it,
/// so the next time the app opens it asks again; the lock rules add the
/// other moments (switching away, inactivity, closing its windows, sleep…).
final class LockEngine: ObservableObject {
    static let shared = LockEngine()

    struct Session: Equatable {
        var since: Date
        var method: UnlockMethod
        /// When the app stopped being the frontmost app; `nil` while it's in front.
        var leftAt: Date?
    }

    /// Unlocked apps by bundle ID. Every running protected app that isn't
    /// here is locked.
    @Published private(set) var sessions: [String: Session] = [:]
    /// Running protected apps by bundle ID.
    @Published private(set) var runningPIDs: [String: [pid_t]] = [:]
    @Published private(set) var lockReasons: [String: LockReason] = [:]
    @Published private(set) var lockedAt: [String: Date] = [:]

    private(set) var frontmostBundleID: String?
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private static let ownBundleID = Bundle.main.bundleIdentifier ?? "FoxyLock"

    /// Called after anything that changes which apps are locked or running.
    var onChange: (() -> Void)?
    /// Asked before quitting a locked app automatically; return `true` to wait
    /// (for example while someone is unlocking it).
    var shouldDeferAutoQuit: ((String) -> Bool)?

    let systemEvents = SystemEventMonitor()

    private let store = SettingsStore.shared
    private var settings: AppSettings { store.settings }
    private var tokens: [NSObjectProtocol] = []
    private var runningObservation: NSKeyValueObservation?
    private var cancellables: Set<AnyCancellable> = []
    private var tick: Timer?
    private var started = false
    private var lastSettings = AppSettings()
    private var lastProtected: Set<String> = []

    /// The windows each running app showed on screen at the last check.
    private var shownWindows: [String: Set<CGWindowID>] = [:]
    /// When an unlocked app's last window disappeared.
    private var windowsGoneAt: [String: Date] = [:]
    /// The windows an unlocked app showed just before they all went away.
    private var goneWindows: [String: Set<CGWindowID>] = [:]
    /// How long an app whose windows were closed for good gets to show a new
    /// one before it locks, for apps that swap one window for another.
    private static let closeConfirmation: TimeInterval = 0.25
    /// How long windows that still exist somewhere (minimized, hidden, kept by
    /// the app or on another Space) must stay away before the app locks.
    private static let goneGrace: TimeInterval = 1
    /// An app opened this recently may still swap a splash or sign-in window
    /// for its main one, so its closed windows get the longer wait.
    private static let launchSettling: TimeInterval = 15
    /// Apps that locked after being used and may be quit automatically.
    private var autoQuitCandidates: Set<String> = []

    /// Processes that come to the front without the user leaving the app they
    /// were using: system dialogs, Spotlight, the screenshot tool and so on.
    static let passThroughApps: Set<String> = [
        "com.apple.screencaptureui",
        "com.apple.LocalAuthentication.UIAgent",
        "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent",
        "com.apple.Spotlight",
        "com.apple.UserNotificationCenter",
        "com.apple.universalcontrol",
        "com.apple.notificationcenterui",
        "com.apple.controlcenter",
        "com.apple.WindowManager",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.ScreenContinuity",
        "com.apple.CoreLocationAgent",
        "com.apple.accessibility.universalAccessAuthWarn",
    ]

    private init() {}

    // MARK: Start

    func start() {
        guard !started else { return }
        started = true
        lastSettings = settings
        lastProtected = protectedIDs()

        let center = NSWorkspace.shared.notificationCenter
        observe(center, NSWorkspace.didActivateApplicationNotification) { $0.didActivate($1) }
        observe(center, NSWorkspace.didHideApplicationNotification) { $0.didHide($1) }
        observe(center, NSWorkspace.didLaunchApplicationNotification) { engine, _ in engine.refreshRunning() }
        observe(center, NSWorkspace.didTerminateApplicationNotification) { engine, _ in engine.refreshRunning() }

        // Fires as soon as an app registers, before it has drawn any window.
        runningObservation = NSWorkspace.shared.observe(\.runningApplications, options: [.new, .old]) { @Sendable [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.refreshRunning() }
            }
        }

        systemEvents.onEvent = { [weak self] event in self?.handle(event) }
        systemEvents.start()

        store.$settings
            .receive(on: DispatchQueue.main)
            .sink { [weak self] new in self?.settingsChanged(new) }
            .store(in: &cancellables)
        store.$apps
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.appsChanged() }
            .store(in: &cancellables)

        frontmostBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        refreshRunning(initial: true)
        updateTick()
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name,
                         _ handler: @escaping @MainActor (LockEngine, NSRunningApplication) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                handler(self, app)
            }
        })
    }

    // MARK: State

    var isProtectionActive: Bool {
        settings.isProtectionEnabled && !settings.isPaused()
    }

    func isLocked(_ id: String) -> Bool {
        isProtectionActive && runningPIDs[id] != nil && sessions[id] == nil
    }

    /// Running protected apps that are locked right now.
    var lockedRunningIDs: [String] {
        guard isProtectionActive else { return [] }
        return runningPIDs.keys.filter { sessions[$0] == nil }.sorted()
    }

    var hasLockedApps: Bool { !lockedRunningIDs.isEmpty }
    var hasUnlockedApps: Bool { isProtectionActive && !sessions.isEmpty }

    func pids(for id: String) -> [pid_t] {
        runningPIDs[id] ?? []
    }

    func runningApplications(for id: String) -> [NSRunningApplication] {
        pids(for: id).compactMap { NSRunningApplication(processIdentifier: $0) }
    }

    func state(for id: String) -> AppLockState {
        guard let app = store.app(id) else { return .notRunning }
        if !settings.isProtectionEnabled { return .protectionOff }
        if settings.isPaused() { return .paused }
        if !app.isEnabled { return .disabled }
        guard runningPIDs[id] != nil else { return .notRunning }
        if let session = sessions[id] { return .unlocked(since: session.since, method: session.method) }
        return .locked(lockReasons[id] ?? .launched)
    }

    // MARK: Locking

    /// Locks one app. Does nothing when it is already locked.
    func lock(_ id: String, reason: LockReason) {
        guard sessions[id] != nil else { return }
        endSession(id, reason: reason)
        AuthGate.shared.revoke()
        onChange?()
        updateTick()
    }

    /// Locks every unlocked app (the Lock All command and shortcut).
    func lockAll(reason: LockReason = .lockAll) {
        AuthGate.shared.revoke()
        let ids = Array(sessions.keys)
        guard !ids.isEmpty else { return }
        for id in ids { endSession(id, reason: reason) }
        onChange?()
        updateTick()
    }

    /// Locks the app in front, if it is protected.
    @discardableResult
    func lockFrontmost() -> Bool {
        guard let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, sessions[id] != nil else {
            return false
        }
        lock(id, reason: .lockApp)
        return true
    }

    private func lockApps(where rule: KeyPath<LockRules, Bool>, reason: LockReason) {
        let ids = sessions.keys.filter { store.rules(for: $0)[keyPath: rule] }
        guard !ids.isEmpty else { return }
        for id in ids { endSession(id, reason: reason) }
        AuthGate.shared.revoke()
        onChange?()
        updateTick()
    }

    private func endSession(_ id: String, reason: LockReason) {
        sessions[id] = nil
        markLocked(id, reason: reason)
        windowsGoneAt[id] = nil
        if let app = store.app(id), !app.autoQuit.isNever {
            autoQuitCandidates.insert(id)
        }
        record(.locked, id, detail: reason.title)
        Log.engine.info("Locked \(id, privacy: .public): \(reason.rawValue, privacy: .public)")
    }

    private func markLocked(_ id: String, reason: LockReason) {
        lockReasons[id] = reason
        lockedAt[id] = Date()
    }

    // MARK: Unlocking

    func unlock(_ id: String, method: UnlockMethod) {
        guard isProtectionActive, runningPIDs[id] != nil, sessions[id] == nil else { return }
        let now = Date()
        let inFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
        sessions[id] = Session(since: now, method: method, leftAt: inFront ? nil : now)
        clearLockState(id)
        record(.unlocked, id, detail: method.title)
        Log.engine.info("Unlocked \(id, privacy: .public) with \(method.rawValue, privacy: .public)")

        if settings.unlockAllTogether {
            for other in lockedRunningIDs where other != id {
                sessions[other] = Session(since: now, method: .unlockedTogether, leftAt: now)
                clearLockState(other)
                record(.unlocked, other, detail: UnlockMethod.unlockedTogether.title)
            }
        }
        onChange?()
        updateTick()
    }

    private func clearLockState(_ id: String) {
        lockReasons[id] = nil
        lockedAt[id] = nil
        windowsGoneAt[id] = nil
        autoQuitCandidates.remove(id)
    }

    // MARK: Pause and protection

    func pause(until date: Date) {
        store.settings.pausedUntil = date
        let detail = date == .distantFuture ? "Until resumed" : "Until \(date.shortRelativeDescription)"
        record(.paused, detail: detail)
        Log.engine.info("Protection paused")
        onChange?()
        updateTick()
    }

    func pause(for interval: TimeInterval) {
        pause(until: Date().addingTimeInterval(interval))
    }

    func resume() {
        guard store.settings.pausedUntil != nil else { return }
        store.settings.pausedUntil = nil
        relockEverything(reason: .protectionResumed)
        record(.resumed)
        Log.engine.info("Protection resumed")
        onChange?()
        updateTick()
    }

    func setProtectionEnabled(_ enabled: Bool) {
        store.settings.isProtectionEnabled = enabled
    }

    private func relockEverything(reason: LockReason) {
        sessions.removeAll()
        windowsGoneAt.removeAll()
        autoQuitCandidates.removeAll()
        for id in runningPIDs.keys { markLocked(id, reason: reason) }
    }

    // MARK: Settings

    private func protectedIDs() -> Set<String> {
        Set(store.apps.lazy.filter { $0.isEnabled && Safety.canLock($0.bundleIdentifier) }.map(\.bundleIdentifier))
    }

    private func settingsChanged(_ new: AppSettings) {
        let old = lastSettings
        lastSettings = new
        if old.isProtectionEnabled != new.isProtectionEnabled {
            relockEverything(reason: .protectionResumed)
            record(new.isProtectionEnabled ? .protectionOn : .protectionOff)
        }
        onChange?()
        updateTick()
    }

    private func appsChanged() {
        refreshRunning()
        for id in sessions.keys where runningPIDs[id] == nil {
            sessions[id] = nil
        }
        onChange?()
        updateTick()
    }

    // MARK: Running apps

    private func refreshRunning(initial: Bool = false) {
        let protected = protectedIDs()
        let newlyProtected = protected.subtracting(lastProtected)
        lastProtected = protected

        var next: [String: [pid_t]] = [:]
        for app in NSWorkspace.shared.runningApplications where !app.isTerminated {
            guard let id = app.bundleIdentifier, protected.contains(id) else { continue }
            next[id, default: []].append(app.processIdentifier)
        }
        for id in next.keys { next[id]?.sort() }
        guard next != runningPIDs else { return }

        let previous = runningPIDs
        runningPIDs = next

        for (id, oldPIDs) in previous {
            let remaining = Set(next[id] ?? [])
            // Any instance that quit ends the unlock, even if the app was
            // reopened so quickly that it never looked closed.
            guard !Set(oldPIDs).isSubset(of: remaining) else { continue }
            if sessions[id] != nil, store.isAdded(id) {
                record(.locked, id, detail: LockReason.quit.title)
            } else if lockReasons[id] == .windowsClosed, let at = lockedAt[id], Date().timeIntervalSince(at) < 2 {
                // It locked as its windows closed on the way out: it quit.
                ActivityLog.shared.amendLatest(for: id, detail: LockReason.windowsClosed.title, to: LockReason.quit.title)
            }
            sessions[id] = nil
            shownWindows[id] = nil
            goneWindows[id] = nil
            windowsGoneAt[id] = nil
            autoQuitCandidates.remove(id)
            if remaining.isEmpty {
                lockReasons[id] = nil
                lockedAt[id] = nil
            } else {
                markLocked(id, reason: .quit)
            }
        }
        for id in next.keys where previous[id] == nil {
            sessions[id] = nil
            let reason: LockReason = initial ? .started : (newlyProtected.contains(id) ? .added : .launched)
            markLocked(id, reason: reason)
            Log.engine.info("\(id, privacy: .public) is running and locked (\(reason.rawValue, privacy: .public))")
        }
        onChange?()
        updateTick()
    }

    private func isHidden(_ id: String) -> Bool {
        let apps = runningApplications(for: id)
        return !apps.isEmpty && apps.allSatisfy(\.isHidden)
    }

    // MARK: Workspace events

    private func didActivate(_ app: NSRunningApplication) {
        // FoxyLock itself counts only once one of its windows takes the
        // keyboard (see enteredOwnWindow), not for its menu or a system prompt.
        guard app.processIdentifier != ownPID,
              let id = app.bundleIdentifier, !Self.passThroughApps.contains(id) else { return }
        switched(to: id)
    }

    /// You're now using one of FoxyLock's windows: Settings, or the lock
    /// screen of `lockedApp`. Leaving an app for it counts as switching away.
    func enteredOwnWindow(lockScreenOf lockedApp: String? = nil) {
        switched(to: lockedApp ?? Self.ownBundleID)
    }

    private func switched(to id: String) {
        let previous = frontmostBundleID
        frontmostBundleID = id

        if let previous, previous != id, var session = sessions[previous] {
            if store.rules(for: previous).afterSwitchingAway.isImmediate {
                lock(previous, reason: .switchedAway)
            } else {
                session.leftAt = Date()
                sessions[previous] = session
                updateTick()
            }
        }
        if var session = sessions[id], session.leftAt != nil {
            session.leftAt = nil
            sessions[id] = session
        }
    }

    private func didHide(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, sessions[id] != nil else { return }
        if store.rules(for: id).whenHidden {
            lock(id, reason: .hidden)
        }
    }

    /// Called by the window tracker whenever windows change.
    func windowsChanged() {
        let tracker = WindowTracker.shared
        let now = Date()
        for (id, pids) in runningPIDs {
            let shown = Set(tracker.windows(for: pids).map(\.id))
            let before = shownWindows[id] ?? []
            shownWindows[id] = shown
            guard sessions[id] != nil else {
                windowsGoneAt[id] = nil
                continue
            }
            if !shown.isEmpty {
                windowsGoneAt[id] = nil
            } else if !before.isEmpty {
                windowsGoneAt[id] = now
                goneWindows[id] = before
                checkWindowsGone(id, after: Self.closeConfirmation)
            }
        }
        watchForClosing()
    }

    private func checkWindowsGone(_ id: String, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated { self?.windowsMayHaveClosed(id) }
        }
    }

    /// Locks an unlocked app whose windows all went away because you closed
    /// them. Windows that are gone for good lock it almost at once. Windows that
    /// still exist may only be hidden, minimized or on another Space, so those
    /// get a moment to tell.
    private func windowsMayHaveClosed(_ id: String, now: Date = Date()) {
        guard windowsGoneAt[id] != nil, sessions[id] != nil else { return }
        // The last poll can be up to half a second old: a window the app opened
        // since then means it swapped windows rather than closed them.
        WindowTracker.shared.refresh()
        guard let gone = windowsGoneAt[id], sessions[id] != nil else { return }
        guard store.rules(for: id).whenWindowsClosed, !isHidden(id) else {
            windowsGoneAt[id] = nil
            return
        }
        let waited = now.timeIntervalSince(gone)
        if waited >= Self.closeConfirmation - 0.02, windowsClosedForGood(id), !isLaunching(id, now: now) {
            windowsGoneAt[id] = nil
            lock(id, reason: .windowsClosed)
            return
        }
        guard waited >= Self.goneGrace - 0.02 else {
            checkWindowsGone(id, after: Self.goneGrace - waited)
            return
        }
        windowsGoneAt[id] = nil
        // Windows also vanish when you switch to another Space, which isn't closing them.
        guard abs(WindowTracker.shared.lastSpaceChange.timeIntervalSince(gone)) > 1.5 else { return }
        lock(id, reason: .windowsClosed)
    }

    /// Whether the windows an app last showed no longer exist anywhere: closed,
    /// rather than hidden, minimized, kept by the app or on another Space.
    private func windowsClosedForGood(_ id: String) -> Bool {
        guard let ids = goneWindows[id], !ids.isEmpty else { return false }
        return WindowTracker.shared.existingWindows(among: ids).isEmpty
    }

    /// Whether the app opened so recently that it may still be swapping a
    /// splash or sign-in window for its main one.
    private func isLaunching(_ id: String, now: Date) -> Bool {
        runningApplications(for: id).contains { ($0.launchDate ?? .distantPast) > now.addingTimeInterval(-Self.launchSettling) }
    }

    /// Has the window tracker look more often while closing an unlocked app's
    /// windows would lock it, so the lock follows the close at once.
    private func watchForClosing() {
        let watching = isProtectionActive && sessions.keys.contains { id in
            !(shownWindows[id] ?? []).isEmpty && store.rules(for: id).whenWindowsClosed
        }
        WindowTracker.shared.setAttentive(watching)
    }

    private func handle(_ event: SystemEvent) {
        switch event {
        case .willSleep:
            lockApps(where: \.onSleep, reason: .sleep)
        case .screenLocked, .screenSaverStarted, .displaysSlept:
            lockApps(where: \.onScreenLock, reason: .screenLocked)
        case .sessionResigned:
            lockApps(where: \.onUserSwitch, reason: .userSwitched)
        case .didWake, .screenUnlocked, .sessionActivated, .displaysWoke:
            onChange?()
        case .willPowerOff:
            break
        }
    }

    /// Locks apps whose rule says so when your Apple Watch moves away.
    func watchMovedAway() {
        lockApps(where: \.whenWatchLeaves, reason: .watchLeft)
    }

    // MARK: Timers

    private var needsTick: Bool {
        if let until = settings.pausedUntil, until != .distantFuture { return true }
        return isProtectionActive && (!sessions.isEmpty || !autoQuitCandidates.isEmpty)
    }

    private func updateTick() {
        watchForClosing()
        if needsTick {
            guard tick == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.evaluate() }
            }
            timer.tolerance = 0.25
            RunLoop.main.add(timer, forMode: .common)
            tick = timer
        } else {
            tick?.invalidate()
            tick = nil
        }
    }

    private func evaluate() {
        let now = Date()
        if let until = settings.pausedUntil, until <= now {
            resume()
            return
        }
        guard isProtectionActive else {
            updateTick()
            return
        }

        let idle = IdleMonitor.secondsSinceLastInput
        for (id, session) in sessions {
            let rules = store.rules(for: id)
            let unlockedFor = now.timeIntervalSince(session.since)

            if let limit = rules.unlockLimit.interval, limit > 0, unlockedFor >= limit {
                lock(id, reason: .unlockExpired)
                continue
            }
            if let limit = rules.afterIdle.interval, limit > 0, min(idle, unlockedFor) >= limit {
                lock(id, reason: .idle)
                continue
            }
            if let delay = rules.afterSwitchingAway.interval, let left = session.leftAt,
               now.timeIntervalSince(left) >= delay {
                lock(id, reason: .switchedAway)
                continue
            }
            if let gone = windowsGoneAt[id], now.timeIntervalSince(gone) >= Self.goneGrace {
                windowsMayHaveClosed(id, now: now)
            }
        }

        quitAppsLockedTooLong(now)
        updateTick()
    }

    private func quitAppsLockedTooLong(_ now: Date) {
        for id in autoQuitCandidates {
            guard sessions[id] == nil, let app = store.app(id), let delay = app.autoQuit.interval,
                  let since = lockedAt[id] else {
                autoQuitCandidates.remove(id)
                continue
            }
            guard now.timeIntervalSince(since) >= delay, shouldDeferAutoQuit?(id) != true else { continue }
            autoQuitCandidates.remove(id)
            for running in runningApplications(for: id) {
                running.terminate()
            }
            record(.appQuit, id, detail: "Locked for \(Delay(seconds: Int(now.timeIntervalSince(since))).label())")
            Log.engine.info("Quit \(id, privacy: .public) after staying locked")
        }
    }

    // MARK: Activity

    private func record(_ kind: ActivityEvent.Kind, _ id: String? = nil, detail: String? = nil) {
        let name = id.flatMap { store.app($0)?.name }
        ActivityLog.shared.record(ActivityEvent(kind: kind, appName: name, bundleIdentifier: id, detail: detail))
    }
}
