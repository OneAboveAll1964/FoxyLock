import AppKit
import QuartzCore
import Combine
import SwiftUI

/// Puts lock screens over the windows of locked apps and keeps them in place.
///
/// While a locked app is in the background FoxyLock hides it, and its covers
/// stand in for its windows, so nothing of the app is left on screen for
/// Mission Control, window previews or screen sharing to show. An app that
/// won't stay hidden keeps a cover directly above each window, at the
/// window's own level, so other apps' windows still pass over it. While a
/// locked app's windows are in front, its covers float above everything,
/// which keeps the app from bringing a window out from under them.
final class CoverController {
    static let shared = CoverController()

    /// An app's answer about the windows it has open.
    private struct Listing {
        let windows: [WindowActions.ListedWindow]
        /// When FoxyLock asked.
        let askedAt: Date
    }

    private final class Cover {
        let bundleID: String
        let panel: CoverPanel
        let layout: CoverLayout
        let background: CoverBackgroundView
        /// The window it covers; `nil` while it waits for the window to appear.
        var windowID: CGWindowID?
        var missingSince: Date?
        /// When FoxyLock last moved or reordered the panel.
        var lastPlaced = Date.distantPast
        /// The latest frames FoxyLock gave the panel, oldest first.
        var recentFrames: [(date: Date, frame: NSRect)] = []
        /// When a placeholder gives up waiting for its window.
        var expires: Date?
        var isCurtain = false
        var isRemoving = false
        /// Off screen while its window is hidden, kept for when it comes back.
        var isDormant = false
        /// The close, hide and zoom buttons.
        var controls: WindowControlsView?
        /// Where the window's own buttons are, from its top-left corner.
        var buttonOffset: CGPoint?
        var lookedUpButtons = false
        /// Being dragged by its top edge: FoxyLock leaves its frame alone.
        var isDragging = false
        var dragElement: AXUIElement?
        /// The frame to go back to when zoomed again.
        var unzoomedFrame: CGRect?
        /// The cover has been over its window on this Space, so Accessibility
        /// lists the window while it's open, also while its app is hidden.
        var sharesSpace = false
        /// When Accessibility stopped listing its window.
        var unlistedSince: Date?
        /// When it started covering its window.
        var coveringSince = Date.distantPast
        /// Where it waited for its window: a window that has just opened grows
        /// into place, and the lock screen keeps this frame meanwhile.
        var expectedFrame: NSRect?

        init(bundleID: String, panel: CoverPanel, layout: CoverLayout, background: CoverBackgroundView) {
            self.bundleID = bundleID
            self.panel = panel
            self.layout = layout
            self.background = background
        }

        func noteFrame(_ frame: NSRect, at date: Date) {
            recentFrames.append((date, frame))
            if recentFrames.count > 6 { recentFrames.removeFirst(recentFrames.count - 6) }
        }
    }

    /// The locked app you are unlocking, if any.
    private(set) var focusedApp: String?

    private var covers: [CGWindowID: Cover] = [:]
    private var placeholders: [String: [Cover]] = [:]
    private var curtains: [Cover] = []
    private var models: [String: UnlockModel] = [:]
    private var frontmostID: String?
    /// The app macOS last reported in front, system prompts included.
    private var lastActivatedID: String?
    /// The processes that show Touch ID and password prompts.
    private static let promptAgents: Set<String> = ["com.apple.LocalAuthentication.UIAgent", "com.apple.SecurityAgent"]
    /// Where the prompt was when you clicked it, if it was still on screen.
    private var clickedPromptFrame: CGRect?
    private var lastFrames: [String: [CGRect]] = [:]
    /// Locked apps FoxyLock hid, kept hidden until they're unlocked.
    private var parked: Set<String> = []
    /// When a parked app last showed itself again.
    private var unhiddenAt: [String: Date] = [:]
    /// When FoxyLock last asked each app to hide; apps take a moment to do it.
    private var hideRequestedAt: [String: Date] = [:]
    /// When each locked app last came forward (you opened it, or it opened itself).
    private var activatedAt: [String: Date] = [:]
    /// When parked apps showed themselves without coming forward, to catch
    /// apps that won't stay hidden.
    private var rehides: [String: [Date]] = [:]
    /// Apps that keep showing themselves; their windows stay up, under covers.
    private var unparkable: Set<String> = []
    /// Parked apps whose lock screens you put away (⌘H) until you open the app again.
    private var putAway: Set<String> = []
    /// Locked apps hidden while Mission Control or App Exposé is open.
    private var hiddenForOverview: Set<String> = []
    /// Apps shown again after an overview closed, until their windows are back.
    private var restoringFromOverview: [String: Date] = [:]
    private var overviewIsOpen = false
    /// Locked apps that were running at the last update, to spot apps launching.
    private var knownLocked: Set<String>?
    private var lastExistenceCheck = Date.distantPast
    /// When FoxyLock last came to the front, and last hid a locked app.
    private var becameActiveAt = Date.distantPast
    private var lastHideAt = Date.distantPast
    private var lastUnlockAt = Date.distantPast
    /// When each locked app last stopped being the app in front.
    private var deactivatedAt: [String: Date] = [:]
    /// Until when an app's windows are expected on screen: it just launched, or
    /// is showing itself again. Until then its placeholder lock screens wait for them.
    private var windowsExpectedUntil: [String: Date] = [:]
    /// Apps that didn't answer Accessibility, left alone for a moment.
    private var accessibilityQuietUntil: [String: Date] = [:]
    /// What each app last said, through Accessibility, about its open windows.
    private var listings: [String: Listing] = [:]
    /// When FoxyLock asked an app it hasn't heard back from yet.
    private var listingAskedAt: [String: Date] = [:]
    /// When Accessibility last said a locked app is showing itself, until
    /// macOS says so too.
    private var comingForwardSince: [String: Date] = [:]
    /// Apps take a moment to notice they're no longer in front; hiding one
    /// sooner makes it bring another app forward.
    private static let settleDelay: TimeInterval = 0.3
    private var lastAdoptionCheck = Date.distantPast
    private var tokens: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var scheduledSync: DispatchWorkItem?
    private var framesSaveWork: DispatchWorkItem?

    private let engine = LockEngine.shared
    private let tracker = WindowTracker.shared
    private let store = SettingsStore.shared
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private static let framesKey = "coverFrames.v1"
    /// How long an app you open from the Dock or ⌘-Tab stays up before
    /// FoxyLock hides it behind its lock screen again.
    private static let rehideDelay: TimeInterval = 0.35
    private static var cornerRadius: CGFloat {
        if #available(macOS 26.0, *) { return 16 }
        return 11
    }

    private init() {}

    // MARK: Start

    func start() {
        lastFrames = Self.loadFrames()
        frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        let workspace = NSWorkspace.shared.notificationCenter
        observeApp(workspace, NSWorkspace.didActivateApplicationNotification) { $0.appActivated($1) }
        observeApp(workspace, NSWorkspace.didDeactivateApplicationNotification) { $0.appDeactivated($1) }
        observeApp(workspace, NSWorkspace.didUnhideApplicationNotification) { $0.appUnhidden($1) }
        observeApp(workspace, NSWorkspace.didHideApplicationNotification) { $0.appHidden($1) }
        tokens.append(workspace.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceChanged() }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screensChanged() }
        })
        // Once FoxyLock is in front, the app you're unlocking can be hidden,
        // and its lock screen keeps the keyboard.
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.becameActiveAt = Date()
                self.sync()
                if let focused = self.focusedApp, let cover = self.keyCover(for: focused), !cover.panel.isKeyWindow {
                    cover.panel.makeKey()
                }
            }
        })
        // An app that hides while it still thinks it's in front hands focus on
        // to whatever is behind it; the lock screen you were using takes it back.
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resignedActive() }
        })
        // Any other FoxyLock window (Settings, onboarding) takes over from the lock screen.
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                             object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let window, !(window is CoverPanel) else { return }
                self?.yieldFocus(to: window)
            }
        })

        store.$settings
            .map { [$0.coverMaterial.rawValue, "\($0.allowTouchID)\($0.allowAppleWatch)\($0.allowMacPassword)"] }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.appearanceChanged() }
            .store(in: &cancellables)
        store.$settings
            .map(\.keepLockedAppsHidden)
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] keep in self?.hidingChanged(keep) }
            .store(in: &cancellables)

        MissionControlWatcher.shared.onChange = { [weak self] showing in
            self?.overviewChanged(showing)
            self?.showNow()
        }
        tracker.onAppShown = { [weak self] pid in
            self?.appShown(pid)
            self?.showNow()
        }

        engine.shouldDeferAutoQuit = { [weak self] id in
            self?.focusedApp == id || NSWorkspace.shared.frontmostApplication?.bundleIdentifier == id
        }
    }

    private func observeApp(_ center: NotificationCenter, _ name: Notification.Name,
                            _ handler: @escaping @MainActor (CoverController, NSRunningApplication) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self, let app else { return }
                handler(self, app)
                self.showNow()
            }
        })
    }

    /// macOS applies window levels and stacking with the next Core Animation
    /// commit, which comes once FoxyLock's main thread has caught up with its
    /// events. While an app comes forward, events keep arriving for tens of
    /// milliseconds: long enough for its window to show above a lock screen
    /// that's still on its way up. This hands the changes over at once.
    private func showNow() {
        CATransaction.flush()
    }

    // MARK: Lock state

    /// Brings covers in line with which apps are locked. Called by the engine.
    func update() {
        let locked = Set(engine.lockedRunningIDs)

        for cover in covers.values where !locked.contains(cover.bundleID) {
            remove(cover, animated: true)
        }
        for (id, list) in placeholders where !locked.contains(id) {
            list.forEach { remove($0, animated: true) }
            placeholders[id] = nil
        }
        if let curtainApp = curtains.first?.bundleID, !locked.contains(curtainApp) || curtainApp != focusedApp {
            removeCurtains(animated: true)
        }
        for (id, model) in models where !locked.contains(id) {
            model.cancelPrompt()
            models[id] = nil
        }
        if let focusedApp, !locked.contains(focusedApp) {
            self.focusedApp = nil
            // Quit from its lock screen (⌘Q): the front goes to the app you used before.
            if engine.runningApplications(for: focusedApp).isEmpty { handFrontOn() }
        }
        // Apps FoxyLock hid come back once they're unlocked.
        for id in parked where !locked.contains(id) {
            engine.runningApplications(for: id).forEach { if $0.isHidden { $0.unhide() } }
        }
        parked.formIntersection(locked)
        putAway.formIntersection(locked)
        unparkable.formIntersection(locked)
        unhiddenAt = unhiddenAt.filter { locked.contains($0.key) }
        hideRequestedAt = hideRequestedAt.filter { locked.contains($0.key) }
        activatedAt = activatedAt.filter { locked.contains($0.key) }
        deactivatedAt = deactivatedAt.filter { engine.runningPIDs[$0.key] != nil }
        windowsExpectedUntil = windowsExpectedUntil.filter { locked.contains($0.key) }
        accessibilityQuietUntil = accessibilityQuietUntil.filter { $0.value > Date() }
        listings = listings.filter { locked.contains($0.key) }
        listingAskedAt = listingAskedAt.filter { locked.contains($0.key) }
        comingForwardSince = comingForwardSince.filter { locked.contains($0.key) }
        rehides = rehides.filter { locked.contains($0.key) }
        hiddenForOverview.formIntersection(locked)
        restoringFromOverview = restoringFromOverview.filter { locked.contains($0.key) }

        for id in locked {
            if let model = models[id] {
                model.refresh()
            } else {
                models[id] = makeModel(id)
            }
        }

        // A locked app that just launched gets its lock screen before its first
        // window. One that locked for another reason, such as its last window
        // closing, has no window coming.
        if let known = knownLocked {
            for id in locked.subtracting(known) where engine.lockReasons[id] == .launched
                && !engine.runningApplications(for: id).contains(where: \.isHidden) {
                expectWindows(of: id)
                anticipateWindows(of: id)
            }
        }
        knownLocked = locked

        let watched = Set(engine.runningPIDs.values.flatMap { $0 })
        tracker.configure(watching: watched, intensive: !locked.isEmpty)
        if overviewIsOpen { hideLockedAppsForOverview(skipping: [frontmostID, focusedApp]) }

        // An app that locks while you're using it gets the lock screen at once,
        // unless nothing of it is on screen: then it steps aside instead.
        if let front = frontmostID, locked.contains(front), focusedApp == nil, isInUse(front) {
            if hasSomethingToCover(front) {
                raiseCovers(of: front)
                focus(front, prompt: false)
                return
            }
            stepAside(from: front)
        }
        sync()
    }

    /// Shows the apps FoxyLock hid. Called as FoxyLock quits.
    func releaseHiddenApps() {
        releaseHiddenApps(where: { _ in true })
    }

    private func releaseHiddenApps(where shouldRelease: (String) -> Bool) {
        for id in parked where shouldRelease(id) {
            engine.runningApplications(for: id).forEach { if $0.isHidden { $0.unhide() } }
            parked.remove(id)
        }
    }

    // MARK: Placing covers

    /// Matches covers to the windows on screen. Called whenever windows change.
    func sync() {
        defer { showNow() }
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncDeadline = nil
        let now = Date()
        var seen = Set<CGWindowID>()
        var showingWindows = false

        for id in engine.lockedRunningIDs {
            let windows = tracker.windows(for: engine.pids(for: id))
            let raised = isRaised(id)
            // Mission Control shrinks windows into thumbnails: their bounds
            // mean nothing until it closes.
            if !windows.isEmpty && !overviewIsOpen { rememberFrames(windows, for: id, now: now) }
            if !windows.isEmpty { showingWindows = true }

            for window in windows {
                seen.insert(window.id)
                let cover: Cover
                if let existing = covers[window.id] {
                    cover = existing
                } else {
                    let placeholder = takePlaceholder(for: id, near: window.bounds)
                    cover = placeholder ?? makeCover(for: id)
                    cover.windowID = window.id
                    cover.expires = nil
                    cover.coveringSince = now
                    cover.expectedFrame = placeholder?.panel.frame
                    covers[window.id] = cover
                }
                cover.missingSince = nil
                if cover.isDormant { wake(cover) }
                place(cover, over: window, raised: raised)
            }
            updatePlaceholders(for: id, hasWindows: !windows.isEmpty, now: now)
            if !windows.isEmpty { restoringFromOverview[id] = nil }
        }

        for (windowID, cover) in covers where !seen.contains(windowID) {
            handleMissing(cover, windowID: windowID, now: now)
        }
        adoptHiddenApps(now: now)
        arrangeStandIns(now: now)
        updateCurtainFrames()
        parkApps(now: now)
        if let focused = focusedApp, engine.isLocked(focused), !overviewIsOpen {
            // The app is hidden while you're at its lock screen, so closing one
            // of its windows changes nothing on screen: look twice a second.
            if !isShowingWindows(focused) {
                removeClosedWindows(ofFocused: focused)
                scheduleSync(after: 0.5)
            }
            // Its last window closed while you were at its lock screen (⌘W, or the
            // app closed it): nothing is left to unlock.
            if !hasSomethingToCover(focused) {
                leaveEmptyLockScreen(of: focused)
            }
        }

        // Only windows that are on screen can show up in Mission Control.
        MissionControlWatcher.shared.setActive(showingWindows || overviewIsOpen || !hiddenForOverview.isEmpty)
    }

    private func place(_ cover: Cover, over window: TrackedWindow, raised: Bool) {
        let panel = cover.panel
        let now = Date()
        cover.sharesSpace = true
        if cover.isDragging { return }
        defer {
            lookUpButtons(of: cover, over: window)
            updateControls(cover)
        }

        // Mission Control moves windows and covers by itself: a cover that's
        // up stays where it is until it closes.
        if overviewIsOpen && panel.isVisible { return }

        // While macOS slides a Space in or out, it moves the cover together
        // with its window; following the window as well would move it twice.
        if panel.isVisible, now.timeIntervalSince(cover.lastPlaced) > 0.25,
           let shown = tracker.ownBounds[CGWindowID(panel.windowNumber)],
           !ScreenGeometry.nearlyEqual(shown, ScreenGeometry.windowServerFrame(fromAppKit: panel.frame)) {
            scheduleSync(after: 0.1)
            return
        }

        var frame = ScreenGeometry.appKitFrame(fromWindowServer: window.bounds)
        if let expected = cover.expectedFrame {
            if now.timeIntervalSince(cover.coveringSince) < Self.openingTime, frame != expected,
               Self.isGrowing(frame, into: expected) {
                frame = expected
            } else {
                cover.expectedFrame = nil
            }
        }
        if panel.frame != frame {
            panel.setFrame(frame, display: true)
            cover.noteFrame(frame, at: now)
            cover.lastPlaced = now
        }
        cover.layout.update(for: frame.size)
        if panel.alphaValue != 1 { panel.alphaValue = 1 }
        // The window under it has a shadow of its own.
        if panel.hasShadow { panel.hasShadow = false }

        let level = raised ? max(NSWindow.Level.floating.rawValue, window.layer + 1) : window.layer
        if panel.level.rawValue != level {
            panel.level = NSWindow.Level(rawValue: level)
            cover.lastPlaced = now
        }

        // Shortly after a Space switch, leave covers on the Space they are on.
        let settlingSpaces = now.timeIntervalSince(tracker.lastSpaceChange) < 0.8
        if raised {
            if !panel.isVisible || (!panel.isOnActiveSpace && !settlingSpaces) {
                if panel.isVisible { panel.orderOut(nil) }
                panel.orderFrontRegardless()
                cover.lastPlaced = now
            }
        } else if !panel.isVisible
                    || (!panel.isOnActiveSpace && !settlingSpaces)
                    || !tracker.isDirectlyAbove(CGWindowID(panel.windowNumber), window.id) {
            // Ordered against a window that has just gone, such as one whose app
            // FoxyLock just hid, the lock screen would land in front of every
            // other window, over the app you switched to.
            guard tracker.isOnScreenNow(window.id) else {
                scheduleSync(after: 0.05)
                return
            }
            if panel.isVisible && !panel.isOnActiveSpace && !settlingSpaces { panel.orderOut(nil) }
            panel.order(.above, relativeTo: Int(window.id))
            cover.lastPlaced = now
        }
    }

    private func handleMissing(_ cover: Cover, windowID: CGWindowID, now: Date) {
        guard !cover.isRemoving else {
            covers[windowID] = nil
            return
        }
        let id = cover.bundleID
        // A hidden app's covers stand in for its windows (see arrangeStandIns),
        // also while Mission Control shows them.
        if parked.contains(id) && !isShowingWindows(id) { return }
        if hiddenForOverview.contains(id) { return }
        if let until = restoringFromOverview[id] {
            if until > now {
                scheduleSync(after: until.timeIntervalSince(now) + 0.05)
                return
            }
            restoringFromOverview[id] = nil
        }
        // Hidden by you: the cover waits off screen for the window to come back.
        if engine.runningApplications(for: id).contains(where: \.isHidden) {
            makeDormant(cover)
            return
        }
        let missingSince = cover.missingSince ?? now
        cover.missingSince = missingSince

        // A cover that went to another Space with its window stays with it.
        if cover.panel.isVisible && !cover.panel.isOnActiveSpace { return }

        let sinceSpaceChange = now.timeIntervalSince(tracker.lastSpaceChange)
        if sinceSpaceChange < 1.5 {
            scheduleSync(after: 1.55 - sinceSpaceChange)
            return
        }
        // Closed or minimized: wait a moment in case it was only redrawn.
        if now.timeIntervalSince(missingSince) < 0.3 {
            scheduleSync(after: 0.32)
            return
        }
        remove(cover, animated: true)
    }

    /// A lock screen has the keyboard: FoxyLock is the app in front, or a
    /// system prompt such as Touch ID's is, and no other FoxyLock window
    /// such as Settings is open.
    private var lockScreenIsInFront: Bool {
        guard focusedApp != nil else { return false }
        if !NSApp.isActive {
            guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
                  LockEngine.passThroughApps.contains(front) else { return false }
        }
        return !NSApp.windows.contains { !($0 is CoverPanel) && $0.isVisible && $0.level == .normal }
    }

    /// Covers float above everything while the app's windows are up and
    /// either in front or about to be hidden again.
    private func isRaised(_ id: String) -> Bool {
        id == focusedApp || id == frontmostID || (parked.contains(id) && isShowingWindows(id)) || isComingForward(id)
    }

    /// Accessibility said the app is showing itself, and macOS may not have
    /// caught up yet: it can still count the app as hidden and not in front.
    private func isComingForward(_ id: String) -> Bool {
        comingForwardSince[id].map { Date().timeIntervalSince($0) < 1 } ?? false
    }

    private func isShowingWindows(_ id: String) -> Bool {
        engine.runningApplications(for: id).contains { !$0.isHidden }
    }

    /// Shows a cover that was off screen again, above everything, before its
    /// window comes back.
    private func wake(_ cover: Cover) {
        cover.isDormant = false
        cover.panel.level = .floating
        cover.panel.alphaValue = 1
        cover.panel.orderFrontRegardless()
        cover.lastPlaced = Date()
    }

    private func makeDormant(_ cover: Cover) {
        guard !cover.isDormant else { return }
        cover.isDormant = true
        cover.sharesSpace = false
        cover.unlistedSince = nil
        cover.panel.orderOut(nil)
    }

    // MARK: Keeping locked apps hidden

    /// Hides locked apps once every window they show is covered, so their
    /// covers stand in for them. The app you're opening is hidden as soon as
    /// FoxyLock is in front.
    private func parkApps(now: Date) {
        guard !overviewIsOpen else { return }
        // Hiding the app you left for Settings or FoxyLock's menu makes macOS
        // give the front to yet another app: it waits until you leave them.
        // Mission Control still hides it while the overview is open.
        if NSApp.isActive && focusedApp == nil { return }
        for id in engine.lockedRunningIDs where !unparkable.contains(id) && keepsHidden(id) {
            let showing = engine.runningApplications(for: id).filter { !$0.isHidden }
            guard !showing.isEmpty else { continue }
            // Already asked, and it hasn't shown itself since: it's on its way out.
            if let requested = hideRequestedAt[id], (unhiddenAt[id] ?? .distantPast) <= requested,
               now.timeIntervalSince(requested) < 1 {
                scheduleSync(after: 1.02 - now.timeIntervalSince(requested))
                continue
            }
            // Hiding the app in front, or the one macOS is still handing over
            // from, would bring another app forward.
            if showing.contains(where: \.isActive) { continue }
            if let front = NSWorkspace.shared.frontmostApplication,
               showing.contains(where: { $0.processIdentifier == front.processIdentifier }) {
                scheduleSync(after: 0.05)
                continue
            }
            let windows = tracker.windows(for: engine.pids(for: id))
            if !parked.contains(id) && windows.isEmpty { continue }
            guard windows.allSatisfy(isCovered), !windows.contains(where: isFullScreen) else { continue }
            // Wait until the app has noticed it's in the background.
            let settledAt = [deactivatedAt[id], NSApp.isActive ? becameActiveAt : nil]
                .compactMap { $0 }.max() ?? .distantPast
            if now.timeIntervalSince(settledAt) < Self.settleDelay {
                scheduleSync(after: Self.settleDelay - now.timeIntervalSince(settledAt) + 0.02)
                continue
            }
            if parked.contains(id) {
                // Opened from the Dock or ⌘-Tab: wait until FoxyLock takes over.
                if let shown = unhiddenAt[id], now.timeIntervalSince(shown) < Self.rehideDelay {
                    scheduleSync(after: Self.rehideDelay - now.timeIntervalSince(shown) + 0.02)
                    continue
                }
                let shownAt = unhiddenAt[id] ?? now
                let cameForward = activatedAt[id].map { abs($0.timeIntervalSince(shownAt)) < 1 } ?? false
                if !cameForward { guard noteRehide(id, at: now) else { continue } }
            }
            parked.insert(id)
            hideRequestedAt[id] = now
            lastHideAt = now
            showing.forEach { $0.hide() }
        }
    }

    /// Hide App style always hides the app; the others do while the setting is on.
    private func keepsHidden(_ id: String) -> Bool {
        store.settings.keepLockedAppsHidden || store.lockStyle(for: id) == .hideApp
    }

    /// Counts how often an app showed itself again; one that keeps coming
    /// back stays up under its covers instead.
    private func noteRehide(_ id: String, at now: Date) -> Bool {
        var times = (rehides[id] ?? []).filter { now.timeIntervalSince($0) < 30 }
        times.append(now)
        rehides[id] = times
        guard times.count > 5 else { return true }
        unparkable.insert(id)
        parked.remove(id)
        Log.windows.info("\(id, privacy: .public) keeps showing itself; covering its windows instead of hiding it")
        return false
    }

    private func isCovered(_ window: TrackedWindow) -> Bool {
        guard let cover = covers[window.id], !cover.isRemoving, !cover.isDormant,
              cover.panel.isVisible, cover.panel.alphaValue > 0.99 else { return false }
        return ScreenGeometry.nearlyEqual(ScreenGeometry.windowServerFrame(fromAppKit: cover.panel.frame),
                                          window.bounds, tolerance: 2)
    }

    /// Hiding a full-screen app would leave its Space, so those stay up.
    private func isFullScreen(_ window: TrackedWindow) -> Bool {
        NSScreen.screens.contains { screen in
            ScreenGeometry.nearlyEqual(ScreenGeometry.windowServerFrame(fromAppKit: screen.frame), window.bounds, tolerance: 2)
        }
    }

    /// Whether a parked app's covers show where its windows were.
    private func showsStandIns(_ id: String) -> Bool {
        if putAway.contains(id) { return false }
        return store.lockStyle(for: id) != .hideApp || id == focusedApp
    }

    /// Keeps the covers of hidden apps in the stack like ordinary windows,
    /// or off screen when the app's lock style hides it altogether.
    private func arrangeStandIns(now: Date) {
        let hiddenApps = parked.filter { !isShowingWindows($0) }
        guard !hiddenApps.isEmpty else { return }
        removeClosedStandIns(of: hiddenApps, now: now)
        // At a lock screen nothing needs to show above the other hidden apps'
        // lock screens either, so they float too: an app that shows itself
        // without coming forward then comes back underneath its lock screen.
        let atLockScreen = lockScreenIsInFront
        let keyPanel = focusedApp.flatMap { keyCover(for: $0) }?.panel

        for id in hiddenApps {
            let list = covers.values
                .filter { $0.bundleID == id && !$0.isRemoving }
                .sorted { stackPosition($0) > stackPosition($1) }
            guard showsStandIns(id) else {
                list.forEach(makeDormant)
                continue
            }
            let focused = id == focusedApp
            let raised = focused || atLockScreen || isComingForward(id)
            // Above everything while you're at a lock screen, otherwise among
            // ordinary windows just behind the app you're using.
            let level: NSWindow.Level = raised ? .floating : .normal
            for cover in list {
                let panel = cover.panel
                updateControls(cover)
                if cover.isDragging { continue }
                if !panel.hasShadow { panel.hasShadow = true }
                if panel.alphaValue != 1 { panel.alphaValue = 1 }
                if !cover.isDormant && panel.level == level && panel.isVisible { continue }
                guard cover.isDormant || panel.isOnActiveSpace else { continue }
                cover.isDormant = false
                panel.level = level
                if focused {
                    panel.orderFrontRegardless()
                } else if raised, let keyPanel, keyPanel !== panel, keyPanel.isVisible {
                    // The lock screen you're typing in stays on top.
                    panel.order(.below, relativeTo: keyPanel.windowNumber)
                } else if raised {
                    panel.orderFrontRegardless()
                } else {
                    orderBelowFrontApp(panel)
                }
                cover.lastPlaced = now
                keepOnScreen(cover)
            }
        }
    }

    /// Locked apps that were hidden already (by you, or by FoxyLock before it
    /// restarted) get lock screens where their windows are.
    private func adoptHiddenApps(now: Date) {
        guard now.timeIntervalSince(lastAdoptionCheck) > 1 else { return }
        lastAdoptionCheck = now
        let candidates = engine.lockedRunningIDs.filter { id in
            let apps = engine.runningApplications(for: id)
            return keepsHidden(id) && !parked.contains(id) && !unparkable.contains(id)
                && placeholders[id] == nil && !(lastFrames[id] ?? []).isEmpty
                && !apps.isEmpty && apps.allSatisfy(\.isHidden)
                && !covers.values.contains { $0.bundleID == id && !$0.isRemoving }
        }
        guard !candidates.isEmpty else { return }
        let hidden = tracker.hiddenWindows(of: Set(candidates.flatMap { engine.pids(for: $0) }))
        for id in candidates {
            let pids = Set(engine.pids(for: id))
            let remembered = lastFrames[id] ?? []
            // Only the windows FoxyLock saw on screen: apps keep invisible windows too.
            let windows = hidden.filter { window in
                pids.contains(window.pid)
                    && remembered.contains { ScreenGeometry.nearlyEqual($0, window.bounds, tolerance: 2) }
            }
            guard !windows.isEmpty else { continue }
            for window in windows where covers[window.id] == nil {
                let cover = makeCover(for: id)
                let frame = ScreenGeometry.appKitFrame(fromWindowServer: window.bounds)
                cover.windowID = window.id
                cover.panel.setFrame(frame, display: true)
                cover.layout.update(for: frame.size)
                cover.isDormant = true
                covers[window.id] = cover
            }
            parked.insert(id)
        }
    }

    private func stackPosition(_ cover: Cover) -> Int {
        tracker.stackIndex[CGWindowID(cover.panel.windowNumber)] ?? Int.max
    }

    private func orderBelowFrontApp(_ panel: NSPanel) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if let front, front != ownPID, let windowID = tracker.frontWindow(of: front), tracker.isOnScreenNow(windowID) {
            panel.order(.below, relativeTo: Int(windowID))
        } else if let own = NSApp.windows.first(where: { !($0 is CoverPanel) && $0.isVisible && $0.level == .normal }) {
            panel.order(.below, relativeTo: own.windowNumber)
        } else {
            panel.orderFrontRegardless()
        }
    }

    /// A stand-in left on a display that's gone moves to one that's there.
    private func keepOnScreen(_ cover: Cover) {
        let frame = cover.panel.frame
        guard !NSScreen.screens.contains(where: { $0.frame.intersects(frame) }),
              let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
        let size = NSSize(width: min(frame.width, visible.width), height: min(frame.height, visible.height))
        let moved = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2,
                           width: size.width, height: size.height)
        cover.panel.setFrame(moved, display: true)
        cover.layout.update(for: moved.size)
    }

    /// A hidden app can still close a window; its stand-in goes too.
    private func removeClosedStandIns(of ids: Set<String>, now: Date) {
        guard now.timeIntervalSince(lastExistenceCheck) > 1 else { return }
        lastExistenceCheck = now
        let standIns = covers.filter { ids.contains($0.value.bundleID) && !$0.value.isRemoving }
        let existing = tracker.existingWindows(among: Set(standIns.keys))
        for (windowID, cover) in standIns where !existing.contains(windowID) {
            remove(cover, animated: true)
        }
        // The app at its lock screen has its own check, which keeps the keyboard on a lock screen.
        for id in ids where id != focusedApp {
            unlistedWindows(of: id, among: standIns.filter { $0.value.bundleID == id && existing.contains($0.key) }, now: now)
                .forEach { remove($0, animated: true) }
        }
    }

    /// The covers whose windows a hidden app has closed or minimized while
    /// the window server still lists them: apps can keep a closed window for
    /// later. Accessibility knows, but can leave out windows on other Spaces,
    /// so only covers known to share their window's Space count.
    private func unlistedWindows(of id: String, among list: [CGWindowID: Cover], now: Date) -> [Cover] {
        let candidates = list.filter { !$0.value.isDormant && $0.value.panel.isVisible && $0.value.panel.isOnActiveSpace }
        guard !candidates.isEmpty else { return [] }
        askForWindows(of: id, now: now)
        guard let listing = listings[id] else { return [] }
        var gone: [Cover] = []
        for (windowID, cover) in candidates {
            let bounds = ScreenGeometry.windowServerFrame(fromAppKit: cover.panel.frame)
            let isListed = listing.windows.contains { window in
                if let listedID = window.id { return listedID == windowID }
                return window.frame.map { ScreenGeometry.nearlyEqual($0, bounds, tolerance: 2) } ?? true
            }
            if isListed {
                cover.sharesSpace = true
                cover.unlistedSince = nil
                continue
            }
            // Only an answer to a question asked since the cover last moved counts.
            guard cover.sharesSpace, listing.askedAt > cover.lastPlaced else { continue }
            // Missing from two answers in a row, in case the app was only rebuilding the window.
            guard let since = cover.unlistedSince else {
                cover.unlistedSince = listing.askedAt
                scheduleSync(after: 0.26)
                continue
            }
            if listing.askedAt.timeIntervalSince(since) >= 0.2 {
                gone.append(cover)
            } else {
                scheduleSync(after: 0.26)
            }
        }
        return gone
    }

    /// Asks the app which windows it has open, off the main thread: an app
    /// that's busy, such as one coming forward, can take a while to answer,
    /// and FoxyLock has covers to raise meanwhile. A sync follows the answer.
    private func askForWindows(of id: String, now: Date) {
        if let asked = listingAskedAt[id], now.timeIntervalSince(asked) < 2 { return }
        if let listing = listings[id], now.timeIntervalSince(listing.askedAt) < 0.25 { return }
        if let until = accessibilityQuietUntil[id], until > now { return }
        guard WindowActions.isAvailable else { return }
        let pids = engine.pids(for: id)
        listingAskedAt[id] = now
        Task.detached(priority: .userInitiated) { [self] in
            var windows: [WindowActions.ListedWindow]? = []
            for pid in pids {
                guard let listed = WindowActions.listedWindows(pid: pid) else {
                    windows = nil
                    break
                }
                windows?.append(contentsOf: listed)
            }
            await windowsListed(windows, of: id, askedAt: now)
        }
    }

    private func windowsListed(_ windows: [WindowActions.ListedWindow]?, of id: String, askedAt: Date) {
        listingAskedAt[id] = nil
        guard let windows else {
            // The app didn't answer: ask it again in a moment.
            accessibilityQuietUntil[id] = Date().addingTimeInterval(3)
            return
        }
        listings[id] = Listing(windows: windows, askedAt: askedAt)
        sync()
    }

    private func hidingChanged(_ keepHidden: Bool) {
        if !keepHidden {
            releaseHiddenApps(where: { !keepsHidden($0) })
        }
        unparkable.removeAll()
        rehides.removeAll()
        tracker.burst(1)
        sync()
    }

    // MARK: Placeholders

    /// Shows covers where the app's windows were last seen, so a window that
    /// is about to appear (the app opening, unhiding or coming forward) is
    /// covered from its very first frame.
    private func anticipateWindows(of id: String) {
        guard engine.isLocked(id) else { return }
        let hasVisibleCover = covers.values.contains {
            $0.bundleID == id && !$0.isRemoving && !$0.isDormant && $0.panel.isVisible && $0.panel.isOnActiveSpace
        }
        let expires = Date().addingTimeInterval(2)
        if let existing = placeholders[id], !existing.isEmpty {
            existing.forEach { $0.expires = expires }
            return
        }
        guard !hasVisibleCover else { return }

        let remembered = (lastFrames[id] ?? []).map(ScreenGeometry.appKitFrame(fromWindowServer:))
        let onScreen = remembered.filter { frame in NSScreen.screens.contains { $0.frame.intersects(frame) } }
        let frames = onScreen.isEmpty ? [Self.defaultPlaceholderFrame()] : Array(onScreen.prefix(4))

        var list: [Cover] = []
        for frame in frames {
            let cover = makeCover(for: id)
            cover.expires = expires
            cover.panel.setFrame(frame, display: true)
            cover.layout.update(for: frame.size)
            cover.panel.level = .floating
            cover.panel.orderFrontRegardless()
            list.append(cover)
        }
        placeholders[id] = list
        showNow()
        tracker.burst(2)
        scheduleSync(after: 2.05)
    }

    private func takePlaceholder(for id: String, near bounds: CGRect) -> Cover? {
        guard var list = placeholders[id], !list.isEmpty else { return nil }
        let target = ScreenGeometry.appKitFrame(fromWindowServer: bounds)
        let index = list.indices.min { a, b in
            Self.distance(list[a].panel.frame, target) < Self.distance(list[b].panel.frame, target)
        } ?? list.startIndex
        let cover = list.remove(at: index)
        placeholders[id] = list.isEmpty ? nil : list
        return cover
    }

    private func updatePlaceholders(for id: String, hasWindows: Bool, now: Date) {
        guard let list = placeholders[id] else { return }
        if hasWindows {
            // The app's windows are covered for real now.
            list.forEach { remove($0, animated: true) }
            placeholders[id] = nil
            return
        }
        // While you're unlocking an app with no windows, its lock screen stays.
        guard id != focusedApp else { return }
        // Once you've left an app with no windows on their way, its lock screen
        // goes at once instead of floating over the app you went to.
        let waiting = id == frontmostID || (windowsExpectedUntil[id] ?? .distantPast) > now
        let remaining = list.filter { cover in
            if waiting && (cover.expires.map { $0 > now } ?? true) { return true }
            remove(cover, animated: true)
            return false
        }
        placeholders[id] = remaining.isEmpty ? nil : remaining
        if !remaining.isEmpty { scheduleSync(after: 0.5) }
    }

    private static func defaultPlaceholderFrame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        return screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    }

    private static func distance(_ a: NSRect, _ b: NSRect) -> CGFloat {
        abs(a.midX - b.midX) + abs(a.midY - b.midY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    // MARK: Focus

    private func appActivated(_ app: NSRunningApplication) {
        let cameFrom = lastActivatedID
        lastActivatedID = app.bundleIdentifier
        // macOS can report the app you left as inactive only after the one you
        // switched to: it counts as in the background from now, so it isn't
        // hidden before it has noticed.
        let now = Date()
        for previous in Set([cameFrom, frontmostID].compactMap { $0 })
        where previous != app.bundleIdentifier && engine.runningPIDs[previous] != nil {
            deactivatedAt[previous] = now
        }
        let promptFrame = clickedPromptFrame
        clickedPromptFrame = nil
        if let id = app.bundleIdentifier, Self.promptAgents.contains(id) {
            clickedPromptFrame = Self.frame(ofWindowsOf: app.processIdentifier)
        }
        if app.processIdentifier == ownPID {
            // Its menu or Settings came forward, not a lock screen: the app
            // you were using isn't in front anymore.
            if focusedApp == nil { frontmostID = nil }
            // FoxyLock in front: the app you're unlocking can be hidden now.
            scheduleSync(after: 0)
            return
        }
        guard let id = app.bundleIdentifier,
              !LockEngine.passThroughApps.contains(id) else { return }
        if id != focusedApp, promptHandedOver(from: cameFrom, promptFrame: promptFrame) {
            takeFrontBack()
            return
        }
        frontmostID = id
        comingForwardSince[id] = nil

        if !engine.isLocked(id) && handedOver {
            takeFrontBack()
            return
        }
        if engine.isLocked(id) {
            activatedAt[id] = Date()
            putAway.remove(id)
            if app.isHidden { expectWindows(of: id) }
            // Get above the app's windows before it brings them forward.
            raiseCovers(of: id)
            // It may be coming forward from its Dock icon in Mission Control,
            // which FoxyLock watches only while a locked window is on screen.
            MissionControlWatcher.shared.checkNow()
            anticipateWindows(of: id)
            focus(id, prompt: true)
        } else {
            leaveFocus()
            sync()
        }
    }

    /// Also for unlocked apps: one that locks as you switch away is hidden
    /// only once it has noticed it's in the background.
    private func appDeactivated(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, engine.runningPIDs[id] != nil else { return }
        deactivatedAt[id] = Date()
        comingForwardSince[id] = nil
    }

    private func resignedActive() {
        if handedOver { scheduleSync(after: 0.05) }
    }

    /// Whether FoxyLock just lost the front to an app because it hid a locked
    /// app, not because you clicked or switched.
    private var handedOver: Bool {
        guard let focused = focusedApp, engine.isLocked(focused) else { return false }
        let sinceHide = Date().timeIntervalSince(lastHideAt)
        guard sinceHide < 0.6 else { return false }
        let state = CGEventSourceStateID.combinedSessionState
        let sinceInput = [CGEventType.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]
            .map { CGEventSource.secondsSinceLastEventType(state, eventType: $0) }
            .min() ?? .infinity
        return sinceInput > sinceHide
    }

    /// You closed the Touch ID prompt of the lock screen you're at, with
    /// Cancel or Use Password. Clicking it put the prompt in front, and as it
    /// closes macOS gives the front to the app behind, not to the lock screen.
    private func promptHandedOver(from previous: String?, promptFrame: CGRect?) -> Bool {
        guard let previous, Self.promptAgents.contains(previous),
              let focused = focusedApp, engine.isLocked(focused), let model = models[focused] else { return false }
        // You clicked the prompt, then another app's window: that's a switch.
        if let promptFrame, let mouse = CGEvent(source: nil)?.location,
           !promptFrame.insetBy(dx: -12, dy: -12).contains(mouse) { return false }
        if model.isPrompting { return true }
        guard model.promptEndedByUser, let ended = model.promptEndedAt else { return false }
        return Date().timeIntervalSince(ended) < 1
    }

    /// The area an app's windows take on screen, in screen coordinates.
    private static func frame(ofWindowsOf pid: pid_t) -> CGRect? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let frames = list.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds),
                  rect.width > 40, rect.height > 40 else { return nil }
            return rect
        }
        return frames.dropFirst().reduce(frames.first) { $0?.union($1) }
    }

    /// Takes the front back for the lock screen you were using.
    private func takeFrontBack() {
        guard let focused = focusedApp else { return }
        NSApp.activate(ignoringOtherApps: true)
        keyCover(for: focused)?.panel.makeKeyAndOrderFront(nil)
        models[focused]?.requestPasswordFocus()
    }

    private func appUnhidden(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, engine.isLocked(id) else { return }
        comingForwardSince[id] = nil
        raiseCovers(of: id)
        if !overviewIsOpen { MissionControlWatcher.shared.checkNow() }
        if overviewIsOpen {
            // Brought forward from its Dock icon while Mission Control is open:
            // the overview shows its windows as it closes, and no lock screen
            // can cover them there. It hides again until the overview has
            // closed, and its lock screen comes forward meanwhile.
            app.hide()
            if !parked.contains(id) { hiddenForOverview.insert(id) }
            return
        }
        if parked.contains(id) { unhiddenAt[id] = Date() }
        expectWindows(of: id)
        anticipateWindows(of: id)
        tracker.burst(1)
        sync()
    }

    /// A locked app is bringing its windows up: its covers go above them first.
    /// Accessibility tells FoxyLock before macOS says the app is shown or in
    /// front, so for a moment its stand-ins stay up as if it were in front.
    private func appShown(_ pid: pid_t) {
        guard let id = engine.runningPIDs.first(where: { $0.value.contains(pid) })?.key,
              engine.isLocked(id) else { return }
        comingForwardSince[id] = Date()
        raiseCovers(of: id)
        anticipateWindows(of: id)
    }

    private func expectWindows(of id: String) {
        windowsExpectedUntil[id] = Date().addingTimeInterval(2)
    }

    /// A hidden app shows no windows, so lock screens waiting for its windows
    /// go, such as after you open a locked app from the Dock and leave at once.
    private func appHidden(_ app: NSRunningApplication) {
        if let id = app.bundleIdentifier {
            windowsExpectedUntil[id] = nil
            comingForwardSince[id] = nil
        }
        sync()
    }

    /// Whether you're using the app right now: it's in front, or a system
    /// prompt or the login window is over it. Not when you've just switched
    /// to another app or to a FoxyLock window: one that locks then stays
    /// where it is.
    private func isInUse(_ id: String) -> Bool {
        if NSApp.isActive { return false }
        guard let front = NSWorkspace.shared.frontmostApplication else { return true }
        if engine.pids(for: id).contains(front.processIdentifier) { return true }
        return front.bundleIdentifier.map(LockEngine.passThroughApps.contains) ?? false
    }

    /// Whether the app has a window on screen, or a lock screen standing in for one.
    private func hasSomethingToCover(_ id: String) -> Bool {
        if placeholders[id]?.isEmpty == false { return true }
        if covers.values.contains(where: { $0.bundleID == id && !$0.isRemoving }) { return true }
        return !tracker.windows(for: engine.pids(for: id)).isEmpty
    }

    /// Hides a locked app that's in front with nothing on screen, such as one
    /// whose last window you just closed: the app you used before comes back,
    /// and the locked app's menus can't be used.
    private func stepAside(from id: String) {
        let showing = engine.runningApplications(for: id).filter { !$0.isHidden }
        guard !showing.isEmpty else { return }
        parked.insert(id)
        hideRequestedAt[id] = Date()
        showing.forEach { $0.hide() }
    }

    /// Ends a lock screen that has nothing left to cover.
    private func leaveEmptyLockScreen(of id: String) {
        leaveFocus()
        frontmostID = nil
        stepAside(from: id)
        handFrontOn()
    }

    /// Removes the lock screens of the focused app's hidden windows that have
    /// closed, and keeps the keyboard on one that's left.
    private func removeClosedWindows(ofFocused id: String) {
        let standIns = covers.filter { $0.value.bundleID == id && !$0.value.isRemoving }
        guard !standIns.isEmpty else { return }
        let existing = tracker.existingWindows(among: Set(standIns.keys))
        let closed = standIns.filter { !existing.contains($0.key) }.map(\.value)
            + unlistedWindows(of: id, among: standIns.filter { existing.contains($0.key) }, now: Date())
        guard !closed.isEmpty else { return }
        let keyWasClosed = closed.contains { $0.panel.isKeyWindow }
        closed.forEach { remove($0, animated: true) }
        if keyWasClosed, NSApp.isActive, let next = keyCover(for: id) {
            next.panel.makeKeyAndOrderFront(nil)
            models[id]?.requestPasswordFocus()
        }
    }

    /// Gives up the front when no FoxyLock window needs it. macOS doesn't
    /// pick another app when FoxyLock just deactivates, so FoxyLock hands the
    /// front to the app whose window is on top.
    private func handFrontOn() {
        guard NSApp.isActive,
              !NSApp.windows.contains(where: { !($0 is CoverPanel) && $0.isVisible && $0.level == .normal }) else { return }
        guard let next = appWithFrontWindow()
                ?? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else {
            NSApp.deactivate()
            return
        }
        NSApp.yieldActivation(to: next)
        next.activate(from: .current)
    }

    /// The app that owns the frontmost ordinary window, leaving out FoxyLock and locked apps.
    private func appWithFrontWindow() -> NSRunningApplication? {
        let lockedPIDs = Set(engine.lockedRunningIDs.flatMap { engine.pids(for: $0) })
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                  pid != ownPID, !lockedPIDs.contains(pid),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1,
                  let bounds = (info[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
                  bounds.width >= 100, bounds.height >= 60,
                  let app = NSRunningApplication(processIdentifier: pid),
                  app.activationPolicy == .regular, !app.isHidden, !app.isTerminated else { continue }
            return app
        }
        return nil
    }

    /// Shows the lock screen of `id` and takes keyboard focus, so typing
    /// can't reach the locked app and its menus aren't usable.
    private func focus(_ id: String, prompt: Bool) {
        let previous = focusedApp
        if let previous, previous != id { models[previous]?.cancelPrompt() }
        focusedApp = id
        tracker.burst(1)

        if store.lockStyle(for: id) == .fullScreen {
            showCurtains(for: id)
        } else {
            removeCurtains(animated: false)
        }
        sync()

        NSApp.activate(ignoringOtherApps: true)
        keyCover(for: id)?.panel.makeKeyAndOrderFront(nil)
        models[id]?.refresh()

        if prompt && store.settings.promptTouchIDAutomatically {
            models[id]?.unlockWithBiometrics(automatic: true)
        } else {
            models[id]?.requestPasswordFocus()
        }
        engine.enteredOwnWindow(lockScreenOf: id)
    }

    /// Clears the lock screen focus because another app or FoxyLock window came forward.
    private func leaveFocus() {
        guard let focused = focusedApp else { return }
        models[focused]?.cancelPrompt()
        focusedApp = nil
        removeCurtains(animated: true)
    }

    /// Called when a FoxyLock window such as Settings becomes key: you're
    /// using FoxyLock now, not the app you came from or a lock screen.
    private func yieldFocus(to window: NSWindow) {
        frontmostID = nil
        leaveFocus()
        sync()
        // Not when AppKit gives it the keyboard as a lock screen closes after
        // an unlock: the app you unlocked is coming forward instead.
        guard window.isVisible, Date().timeIntervalSince(lastUnlockAt) > 1 else { return }
        Log.windows.info("\(window.title, privacy: .public) window in front")
        engine.enteredOwnWindow()
    }

    private func coverClicked(_ id: String) {
        guard focusedApp != id, engine.isLocked(id) else { return }
        frontmostID = id
        raiseCovers(of: id)
        focus(id, prompt: true)
    }

    private func raiseCovers(of id: String) {
        for cover in covers.values where cover.bundleID == id && !cover.isRemoving {
            if cover.isDormant {
                wake(cover)
                continue
            }
            if cover.panel.level.rawValue < NSWindow.Level.floating.rawValue {
                cover.panel.level = .floating
            }
            if cover.panel.alphaValue != 1 { cover.panel.alphaValue = 1 }
            if cover.panel.isVisible { cover.panel.orderFrontRegardless() }
        }
        for cover in placeholders[id] ?? [] {
            cover.panel.level = .floating
            cover.panel.alphaValue = 1
            cover.panel.orderFrontRegardless()
        }
        showNow()
    }

    /// The cover that holds the password field: the curtain in Cover Screen
    /// style, otherwise the cover of the app's frontmost large window.
    private func keyCover(for id: String) -> Cover? {
        if let curtain = curtains.first(where: { $0.layout.kind == .full }) { return curtain }
        let windows = tracker.windows(for: engine.pids(for: id))
        var ordered = windows.compactMap { window -> Cover? in
            guard let cover = covers[window.id], !cover.isRemoving else { return nil }
            return cover
        }
        if ordered.isEmpty {
            // A hidden app's stand-ins, front to back.
            ordered = covers.values
                .filter { $0.bundleID == id && !$0.isRemoving && !$0.isDormant }
                .sorted { stackPosition($0) < stackPosition($1) }
        }
        return ordered.first { $0.layout.kind == .full }
            ?? placeholders[id]?.first
            ?? ordered.first
    }

    // MARK: Unlocking

    private func didUnlock(_ id: String, method: UnlockMethod) {
        let apps = engine.runningApplications(for: id)
        // Leave the password field first, so secure keyboard entry ends here
        // and doesn't stay on in the app you just unlocked.
        for cover in allCovers where cover.bundleID == id {
            cover.panel.makeFirstResponder(nil)
        }
        // Its windows come back under the fading lock screens.
        parked.remove(id)
        putAway.remove(id)
        apps.forEach { if $0.isHidden { $0.unhide() } }
        lastUnlockAt = Date()
        engine.unlock(id, method: method)
        focusedApp = nil
        if let app = apps.first {
            NSApp.yieldActivation(to: app)
            app.activate(options: [])
        }
    }

    private func makeModel(_ id: String) -> UnlockModel {
        let model = UnlockModel(bundleID: id, appName: store.app(id)?.name ?? id, icon: Self.icon(for: id, engine: engine))
        model.onUnlocked = { [weak self] method in self?.didUnlock(id, method: method) }
        return model
    }

    private static func icon(for id: String, engine: LockEngine) -> NSImage {
        if let icon = engine.runningApplications(for: id).first?.icon { return icon }
        if let path = SettingsStore.shared.app(id)?.path, !path.isEmpty {
            return NSWorkspace.shared.icon(forFile: path)
        }
        return NSWorkspace.shared.icon(for: .application)
    }

    // MARK: Mission Control

    /// Mission Control and App Exposé draw every window as a live thumbnail
    /// that no cover can reach. Hidden apps aren't in them at all, and their
    /// covers show as lock screens; any other locked app is hidden while one
    /// is open. When it closes, the covers come to the front first and the
    /// apps are shown again under them, so no window comes back uncovered.
    private func overviewChanged(_ showing: Bool) {
        overviewIsOpen = showing
        if showing {
            restoringFromOverview.removeAll()
            undoOverviewMoves()
            hideLockedAppsForOverview()
            for cover in curtains where hiddenForOverview.contains(cover.bundleID) { cover.panel.alphaValue = 0 }
            tracker.burst(1)
            sync()
            return
        }

        let hidden = hiddenForOverview
        hiddenForOverview.removeAll()
        let deadline = Date().addingTimeInterval(2)
        for id in hidden where engine.isLocked(id) {
            restoringFromOverview[id] = deadline
            var waiting = false
            for cover in covers.values where cover.bundleID == id && !cover.isRemoving {
                wake(cover)
                waiting = true
            }
            if !waiting { anticipateWindows(of: id) }
        }
        for cover in curtains { cover.panel.alphaValue = 1 }
        for id in hidden {
            engine.runningApplications(for: id).forEach { $0.unhide() }
        }
        tracker.burst(1.5)
        sync()
        scheduleSync(after: 2.05)
    }

    /// Mission Control starts shrinking windows a moment before FoxyLock
    /// notices; covers that followed them go back to where they were.
    private func undoOverviewMoves() {
        let cutoff = Date().addingTimeInterval(-0.08)
        for cover in covers.values where !cover.isRemoving {
            guard let latest = cover.recentFrames.last, latest.date > cutoff,
                  let before = cover.recentFrames.last(where: { $0.date <= cutoff }) else { continue }
            cover.panel.setFrame(before.frame, display: false)
            cover.layout.update(for: before.frame.size)
        }
    }

    /// Apps you bring forward while an overview is open are left alone.
    private func hideLockedAppsForOverview(skipping skipped: [String?] = []) {
        for id in engine.lockedRunningIDs where !hiddenForOverview.contains(id) && !skipped.contains(id) {
            let visible = engine.runningApplications(for: id).filter { !$0.isHidden }
            guard !visible.isEmpty else { continue }
            visible.forEach { $0.hide() }
            // A parked app was going to be hidden anyway and stays hidden after.
            if !parked.contains(id) { hiddenForOverview.insert(id) }
        }
    }

    // MARK: Cover Screen style

    private func showCurtains(for id: String) {
        if curtains.first?.bundleID == id { return }
        removeCurtains(animated: false)
        let windowFrame = keyWindowFrame(for: id)
        let primary = windowFrame.flatMap(ScreenGeometry.screen(containing:)) ?? NSScreen.main
        for screen in NSScreen.screens {
            let cover = makeCover(for: id)
            cover.isCurtain = true
            cover.layout.kind = screen == primary ? .full : .blank
            cover.panel.setFrame(screen.frame, display: true)
            cover.panel.level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
            if overviewIsOpen && hiddenForOverview.contains(id) { cover.panel.alphaValue = 0 }
            cover.panel.orderFrontRegardless()
            curtains.append(cover)
        }
    }

    private func removeCurtains(animated: Bool) {
        curtains.forEach { remove($0, animated: animated) }
        curtains.removeAll()
    }

    private func updateCurtainFrames() {
        guard !curtains.isEmpty else { return }
        if curtains.count != NSScreen.screens.count, let id = curtains.first?.bundleID {
            removeCurtains(animated: false)
            showCurtains(for: id)
            keyCover(for: id)?.panel.makeKeyAndOrderFront(nil)
        }
    }

    private func keyWindowFrame(for id: String) -> NSRect? {
        if let window = tracker.windows(for: engine.pids(for: id)).first(where: \.isMainCandidate) {
            return ScreenGeometry.appKitFrame(fromWindowServer: window.bounds)
        }
        return covers.values.first { $0.bundleID == id && !$0.isRemoving && !$0.isDormant }?.panel.frame
    }

    // MARK: Events

    private func spaceChanged() {
        tracker.burst(1.5)
        sync()
        if let focusedApp {
            keyCover(for: focusedApp)?.panel.makeKey()
        }
    }

    private func screensChanged() {
        tracker.burst(1)
        if let id = curtains.first?.bundleID {
            removeCurtains(animated: false)
            showCurtains(for: id)
        }
        for cover in covers.values where !cover.isRemoving && !cover.isDormant {
            keepOnScreen(cover)
        }
        sync()
    }

    private func appearanceChanged() {
        let material = store.settings.coverMaterial
        for cover in allCovers { cover.background.apply(material) }
        models.values.forEach { $0.refresh() }
    }

    private var allCovers: [Cover] {
        Array(covers.values) + placeholders.values.flatMap { $0 } + curtains
    }

    var hasVisibleCovers: Bool {
        allCovers.contains { !$0.isRemoving && !$0.isDormant && $0.panel.isVisible }
    }

    // MARK: Building and removing covers

    private func makeCover(for id: String) -> Cover {
        let model = models[id] ?? {
            let model = makeModel(id)
            models[id] = model
            return model
        }()
        let layout = CoverLayout()
        let panel = CoverPanel()
        let host = CoverHostingView(rootView: CoverView(model: model, layout: layout))
        host.sizingOptions = []
        let background = CoverBackgroundView(content: host, cornerRadius: Self.cornerRadius)
        background.apply(store.settings.coverMaterial)
        panel.contentView = background

        let cover = Cover(bundleID: id, panel: panel, layout: layout, background: background)
        // Only the lock screen you're using takes typing; macOS would otherwise
        // hand the keyboard back to whichever one had it last.
        panel.allowsKey = { [weak self] in self?.focusedApp == id }
        panel.onMouseDown = { [weak self] in self?.coverClicked(id) }
        panel.onKeyEquivalent = { [weak self] event in self?.handleKeyEquivalent(event, for: id) ?? false }

        let controls = WindowControlsView()
        controls.autoresizingMask = [.maxXMargin, .minYMargin]
        controls.isHidden = true
        background.addSubview(controls)
        cover.controls = controls
        controls.onClose = { [weak self, weak cover] in
            if let cover { self?.closeWindow(of: cover) }
        }
        controls.onMinimize = { [weak self] in self?.hideLockScreen(of: id) }
        controls.onZoom = { [weak self, weak cover] in
            if let cover { self?.zoomWindow(of: cover) }
        }
        panel.onDrag = { [weak self, weak cover] target in
            guard let self, let cover else { return target }
            return self.drag(cover, to: target)
        }
        panel.onDragEnded = { [weak self, weak cover] in
            if let cover { self?.dragEnded(cover) }
        }
        panel.onTitleBarDoubleClick = { [weak self, weak cover] in
            if let cover { self?.titleBarDoubleClicked(cover) }
        }
        panel.contextMenu = { [weak self, weak cover] in
            guard let self, let cover else { return nil }
            return self.menu(for: cover)
        }
        return cover
    }

    // MARK: Window buttons

    /// Shows the window buttons on lock screens that stand for a window.
    private func updateControls(_ cover: Cover) {
        guard let controls = cover.controls else { return }
        let size = cover.panel.frame.size
        let shows = store.settings.showWindowControls && !cover.isCurtain && cover.windowID != nil
            && cover.layout.kind == .full && size.width >= 200 && size.height >= 120
        cover.panel.titleBarHeight = shows ? Self.titleBarHeight : 0
        if controls.isHidden == shows { controls.isHidden = !shows }
        guard shows else { return }
        let offset = cover.buttonOffset ?? WindowControlsView.standardOffset
        let origin = NSPoint(x: offset.x, y: size.height - offset.y - controls.frame.height)
        if controls.frame.origin != origin { controls.setFrameOrigin(origin) }
    }

    /// How much of the top of a lock screen can be dragged, like a title bar.
    private static let titleBarHeight: CGFloat = 52

    /// Looks up, once, where the window's own buttons are. The app is asked off
    /// the main thread, and the lock screen's buttons move there once it answers.
    private func lookUpButtons(of cover: Cover, over window: TrackedWindow) {
        guard !cover.lookedUpButtons, store.settings.showWindowControls, WindowActions.isAvailable else { return }
        cover.lookedUpButtons = true
        let pid = window.pid
        let bounds = window.bounds
        let windowID = window.id
        let buttonSize = WindowControlsView.buttonSize
        Task.detached(priority: .userInitiated) { [self] in
            guard let layout = WindowActions.buttonLayout(pid: pid, bounds: bounds, buttonSize: buttonSize) else { return }
            await buttonsFound(layout, over: windowID)
        }
    }

    private func buttonsFound(_ layout: WindowActions.ButtonLayout, over windowID: CGWindowID) {
        guard let cover = covers[windowID], !cover.isRemoving else { return }
        cover.buttonOffset = layout.closeOffset
        cover.controls?.setEnabled(close: layout.canClose, zoom: layout.canZoom)
        updateControls(cover)
    }

    /// The window under a lock screen, through Accessibility.
    private func windowElement(of cover: Cover) -> AXUIElement? {
        guard cover.windowID != nil else { return nil }
        let bounds = ScreenGeometry.windowServerFrame(fromAppKit: cover.panel.frame)
        for pid in engine.pids(for: cover.bundleID) {
            if let element = WindowActions.element(pid: pid, bounds: bounds) { return element }
        }
        return nil
    }

    /// Managing windows needs Accessibility: says so on the lock screen and asks for it.
    private func needsAccessibility(_ id: String) {
        models[id]?.show("To manage locked windows, allow FoxyLock in Privacy & Security › Accessibility.")
        AccessibilityAccess.request()
    }

    private func closeWindow(of cover: Cover) {
        guard WindowActions.isAvailable else { return needsAccessibility(cover.bundleID) }
        guard let element = windowElement(of: cover), WindowActions.close(element) else {
            let name = models[cover.bundleID]?.appName ?? "the app"
            models[cover.bundleID]?.show("Unlock \(name) to close this window.")
            return
        }
        // A hidden app's window isn't on screen: check soon whether it's gone.
        lastExistenceCheck = .distantPast
        tracker.burst(1)
        scheduleSync(after: 0.3)
    }

    /// Fills the screen with the window, or puts it back the way it was.
    private func zoomWindow(of cover: Cover) {
        guard WindowActions.isAvailable else { return needsAccessibility(cover.bundleID) }
        guard let element = windowElement(of: cover), let current = WindowActions.frame(of: element),
              let screen = ScreenGeometry.screen(containing: ScreenGeometry.appKitFrame(fromWindowServer: current))
                ?? NSScreen.main else { return }
        let filled = ScreenGeometry.windowServerFrame(fromAppKit: screen.visibleFrame)
        let target: CGRect
        if ScreenGeometry.nearlyEqual(current, filled, tolerance: 6), let previous = cover.unzoomedFrame {
            target = previous
            cover.unzoomedFrame = nil
        } else {
            cover.unzoomedFrame = current
            target = filled
        }
        // The lock screen takes the larger frame first, so no part of the
        // window shows while it changes size.
        setFrame(of: cover, to: current.union(target))
        WindowActions.setFrame(element, to: target)
        let landed = WindowActions.frame(of: element) ?? target
        setFrame(of: cover, to: landed.union(target))
        tracker.burst(1)
        scheduleSync(after: 0.05)
        // A hidden app's window isn't on screen to follow: ask where it went.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak cover] in
            guard let self, let cover, !cover.isRemoving, let frame = WindowActions.frame(of: element) else { return }
            if self.parked.contains(cover.bundleID) && !self.isShowingWindows(cover.bundleID) {
                self.setFrame(of: cover, to: frame)
                self.rememberStandInFrames(of: cover.bundleID)
            }
        }
    }

    private func setFrame(of cover: Cover, to windowServerFrame: CGRect) {
        let frame = ScreenGeometry.appKitFrame(fromWindowServer: windowServerFrame)
        cover.panel.setFrame(frame, display: true)
        cover.layout.update(for: frame.size)
        cover.noteFrame(frame, at: Date())
        cover.lastPlaced = Date()
        updateControls(cover)
    }

    /// Moves the window under a lock screen that's being dragged, and returns
    /// where it went, which is where the lock screen goes.
    private func drag(_ cover: Cover, to target: NSRect) -> NSRect {
        guard WindowActions.isAvailable else {
            needsAccessibility(cover.bundleID)
            return cover.panel.frame
        }
        if cover.dragElement == nil { cover.dragElement = windowElement(of: cover) }
        guard let element = cover.dragElement else { return cover.panel.frame }
        cover.isDragging = true
        WindowActions.move(element, to: ScreenGeometry.windowServerFrame(fromAppKit: target).origin)
        guard let landed = WindowActions.frame(of: element) else { return cover.panel.frame }
        let frame = ScreenGeometry.appKitFrame(fromWindowServer: landed)
        cover.noteFrame(frame, at: Date())
        cover.lastPlaced = Date()
        return frame
    }

    private func dragEnded(_ cover: Cover) {
        cover.isDragging = false
        cover.dragElement = nil
        cover.unzoomedFrame = nil
        if parked.contains(cover.bundleID) { rememberStandInFrames(of: cover.bundleID) }
        tracker.burst(0.5)
        scheduleSync(after: 0.05)
    }

    /// Stand-ins moved: the windows behind them will come back there.
    private func rememberStandInFrames(of id: String) {
        let frames = covers.values.filter { $0.bundleID == id && !$0.isRemoving }
            .map { ScreenGeometry.windowServerFrame(fromAppKit: $0.panel.frame) }
        if !frames.isEmpty { lastFrames[id] = frames }
    }

    /// Does what double-clicking a title bar does in System Settings.
    private func titleBarDoubleClicked(_ cover: Cover) {
        switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
        case "None": break
        case "Minimize": hideLockScreen(of: cover.bundleID)
        default: zoomWindow(of: cover)
        }
    }

    private func menu(for cover: Cover) -> NSMenu? {
        guard !cover.isCurtain else { return nil }
        let id = cover.bundleID
        let name = models[id]?.appName ?? "App"
        let menu = NSMenu()
        if cover.windowID != nil && store.settings.showWindowControls {
            menu.addItem(ActionMenuItem("Close Window", key: "w") { [weak self, weak cover] in
                if let cover { self?.closeWindow(of: cover) }
            })
            menu.addItem(ActionMenuItem("Zoom") { [weak self, weak cover] in
                if let cover { self?.zoomWindow(of: cover) }
            })
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem("Hide \(name)", key: "h") { [weak self] in self?.hideLockScreen(of: id) })
        menu.addItem(ActionMenuItem("Quit \(name)", key: "q") { [weak self] in
            self?.engine.runningApplications(for: id).forEach { $0.terminate() }
        })
        return menu
    }

    private func remove(_ cover: Cover, animated: Bool) {
        guard !cover.isRemoving else { return }
        cover.isRemoving = true
        if let windowID = cover.windowID, covers[windowID] === cover {
            covers[windowID] = nil
        }
        let panel = cover.panel
        panel.onMouseDown = nil
        panel.onKeyEquivalent = nil
        panel.makeFirstResponder(nil)
        guard animated, panel.isVisible else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: {
            panel.orderOut(nil)
        }
    }

    private func scheduleSync(after delay: TimeInterval) {
        let deadline = DispatchTime.now() + max(0.05, delay)
        if let scheduledSync, !scheduledSync.isCancelled, let pending = scheduledSyncDeadline, pending <= deadline {
            return
        }
        scheduledSync?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduledSync = nil
                self?.scheduledSyncDeadline = nil
                self?.sync()
            }
        }
        scheduledSync = work
        scheduledSyncDeadline = deadline
        DispatchQueue.main.asyncAfter(deadline: deadline, execute: work)
    }

    private var scheduledSyncDeadline: DispatchTime?

    // MARK: Keyboard

    /// ⌘Q quits the locked app and ⌘H hides it, as if it were in front;
    /// other app commands are swallowed so nothing reaches it.
    private func handleKeyEquivalent(_ event: NSEvent, for id: String) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard flags == .command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "q":
            engine.runningApplications(for: id).forEach { $0.terminate() }
            return true
        case "h", "m":
            hideLockScreen(of: id)
            return true
        case "w":
            if store.settings.showWindowControls,
               let cover = allCovers.first(where: { $0.panel.isKeyWindow }) ?? keyCover(for: id),
               !cover.isCurtain, cover.windowID != nil {
                closeWindow(of: cover)
            }
            return true
        case "n", "t", "o", "p", "s", "f", "r":
            return true
        default:
            return false
        }
    }

    /// Hides the locked app, and with it its lock screens, until you open it again.
    private func hideLockScreen(of id: String) {
        if focusedApp == id {
            leaveFocus()
            frontmostID = nil
        }
        if parked.contains(id) {
            putAway.insert(id)
        }
        engine.runningApplications(for: id).forEach { if !$0.isHidden { $0.hide() } }
        for cover in covers.values where cover.bundleID == id && !cover.isRemoving { makeDormant(cover) }
        handFrontOn()
        sync()
    }

    // MARK: Remembered window frames

    /// How long a window that has just opened takes to grow into place.
    private static let openingTime: TimeInterval = 0.5

    /// Whether `frame` can be a window growing into `target`: macOS opens a
    /// window at about 98% of its size, inside where it ends up. A lock
    /// screen that waited at the whole screen doesn't count.
    private static func isGrowing(_ frame: CGRect, into target: CGRect) -> Bool {
        target.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.width >= target.width * 0.95 - 2 && frame.height >= target.height * 0.95 - 2
    }

    private func rememberFrames(_ windows: [TrackedWindow], for id: String, now: Date) {
        let earlier = lastFrames[id] ?? []
        let frames = windows.filter(\.isMainCandidate).map { window -> CGRect in
            // Until a new window has grown into place, a remembered frame
            // around it still counts: the app may be hidden before it's done.
            let opening = covers[window.id].map { now.timeIntervalSince($0.coveringSince) < Self.openingTime } ?? true
            if opening, let around = earlier.first(where: { Self.isGrowing(window.bounds, into: $0) }) {
                return around
            }
            return window.bounds
        }
        guard !frames.isEmpty, lastFrames[id] != frames else { return }
        lastFrames[id] = frames
        framesSaveWork?.cancel()
        let snapshot = lastFrames
        let work = DispatchWorkItem {
            let encoded = snapshot.mapValues { $0.map { [$0.minX, $0.minY, $0.width, $0.height] } }
            UserDefaults.standard.set(encoded, forKey: Self.framesKey)
        }
        framesSaveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private static func loadFrames() -> [String: [CGRect]] {
        guard let stored = UserDefaults.standard.dictionary(forKey: framesKey) as? [String: [[Double]]] else {
            return [:]
        }
        return stored.mapValues { list in
            list.compactMap { values in
                values.count == 4 ? CGRect(x: values[0], y: values[1], width: values[2], height: values[3]) : nil
            }
        }
    }
}
