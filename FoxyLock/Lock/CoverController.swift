import AppKit
import QuartzCore
import Combine
import SwiftUI

final class CoverController {
    static let shared = CoverController()

    private struct Listing {
        let windows: [WindowActions.ListedWindow]
        let askedAt: Date
    }

    private final class Cover {
        let bundleID: String
        let panel: CoverPanel
        let layout: CoverLayout
        let background: CoverBackgroundView
        var windowID: CGWindowID?
        var missingSince: Date?
        var lastPlaced = Date.distantPast
        var recentFrames: [(date: Date, frame: NSRect)] = []
        var expires: Date?
        var isCurtain = false
        var isRemoving = false
        var isDormant = false
        var controls: WindowControlsView?
        var buttonOffset: CGPoint?
        var lookedUpButtons = false
        var isDragging = false
        var dragElement: AXUIElement?
        var unzoomedFrame: CGRect?
        var sharesSpace = false
        var unlistedSince: Date?
        var goneSince: Date?
        var coveringSince = Date.distantPast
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

    private final class KeyHolder: NSWindow {
        init() {
            super.init(contentRect: NSRect(x: 0, y: 0, width: 1, height: 1), styleMask: .borderless, backing: .buffered, defer: false)
            alphaValue = 0
            ignoresMouseEvents = true
            isReleasedWhenClosed = false
            isExcludedFromWindowsMenu = true
            animationBehavior = .none
            collectionBehavior = [.transient, .ignoresCycle]
            setAccessibilityElement(false)
        }

        override var canBecomeKey: Bool { true }
    }

    private lazy var keyHolder = KeyHolder()

    private struct StandInPosition {
        let cover: Cover
        let above: [CGWindowID]
        let below: [CGWindowID]
    }

    private struct OrderBeforeActivation {
        let positions: [StandInPosition]
        let start: Date
    }

    private var orderBeforeActivation: OrderBeforeActivation?
    private var clippedWindows: Set<Int> = []

    private(set) var focusedApp: String?
    private var awaitedApp: String?
    private var openingFromLockScreen: (app: pid_t, lockScreen: String)?
    private var arrivalDeadline = Date.distantPast
    private var promptsOnArrival: String?

    private var covers: [CGWindowID: Cover] = [:]
    private var placeholders: [String: [Cover]] = [:]
    private var curtains: [Cover] = []
    private var spares: [String: Cover] = [:]
    private var isRefreshingSpares = false
    private var models: [String: UnlockModel] = [:]
    private var frontmostID: String?
    private var previousID: String?
    private var goesBackUntil: Date?
    private var movedOnAt = Date.distantPast
    private var lastActivatedID: String?
    private static let promptAgents: Set<String> = ["com.apple.LocalAuthentication.UIAgent", "com.apple.SecurityAgent"]
    private var clickedPromptFrame: CGRect?
    private var lastFrames: [String: [CGRect]] = [:]
    private var parked: Set<String> = [] {
        didSet { if parked != oldValue { saveParked() } }
    }
    private var leftHidden: Set<String> = []
    private var windowsElsewhere: [String: [TrackedWindow]] = [:]
    private var checkedDesktopsFor: Set<String> = []
    private var lastDesktopCheck = Date.distantPast
    private var unhiddenAt: [String: Date] = [:]
    private var hideRequestedAt: [String: Date] = [:]
    private var hiddenAt: [String: Date] = [:]
    private var activatedAt: [String: Date] = [:]
    private var rehides: [String: [Date]] = [:]
    private var unparkable: Set<String> = []
    private var putAway: Set<String> = []
    private var hiddenForOverview: [String] = []
    private var restoringFromOverview: [String: Date] = [:]
    private var overviewIsOpen = false
    private var knownLocked: Set<String>?
    private var lastExistenceCheck = Date.distantPast
    private var becameActiveAt = Date.distantPast
    private var lastUnlockAt = Date.distantPast
    private var deactivatedAt: [String: Date] = [:]
    private var windowsExpectedUntil: [String: Date] = [:]
    private var accessibilityQuietUntil: [String: Date] = [:]
    private var listings: [String: Listing] = [:]
    private var listingAskedAt: [String: Date] = [:]
    private var comingForwardSince: [String: Date] = [:]
    private static let settleDelay: TimeInterval = 0.3
    private var tokens: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var scheduledSync: DispatchWorkItem?
    private var framesSaveWork: DispatchWorkItem?

    private let engine = LockEngine.shared
    private let tracker = WindowTracker.shared
    private let input = InputWatcher.shared
    private let store = SettingsStore.shared
    private let ownPID = ProcessInfo.processInfo.processIdentifier

    private static let framesKey = "coverFrames.v1"
    private static let parkedKey = "hiddenApps.v1"
    private static let rehideDelay: TimeInterval = 0.35
    private static var cornerRadius: CGFloat {
        if #available(macOS 26.0, *) { return 16 }
        return 11
    }

    private init() {}

    func start() {
        lastFrames = Self.loadFrames()
        leftHidden = Set(UserDefaults.standard.stringArray(forKey: Self.parkedKey) ?? [])
        frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        input.start()

        let workspace = NSWorkspace.shared.notificationCenter
        observeApp(workspace, NSWorkspace.didActivateApplicationNotification) { $0.appActivated($1) }
        observeApp(workspace, NSWorkspace.didDeactivateApplicationNotification) { $0.appDeactivated($1) }
        observeApp(workspace, NSWorkspace.willLaunchApplicationNotification) { $0.appLaunching($1) }
        observeApp(workspace, NSWorkspace.didLaunchApplicationNotification) { $0.appLaunched($1) }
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
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.willBecomeActiveNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.noteOrderBeforeActivation() }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.becameActiveAt = Date()
                self.restoreOrderAfterActivation()
                if let focused = self.focusedApp { self.engine.enteredOwnWindow(lockScreenOf: focused) }
                if let until = self.goesBackUntil, Date() < until {
                    self.goBack()
                    return
                }
                self.sync()
                if let focused = self.focusedApp, let cover = self.keyCover(for: focused), !cover.panel.isKeyWindow {
                    cover.panel.makeKey()
                }
            }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.resignedActive() }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                             object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                if window is CoverPanel {
                    self.allCovers.forEach(self.updateControls)
                } else if !(window is KeyHolder) {
                    self.yieldFocus(to: window)
                }
            }
        })

        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.willHideNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                if !NSApp.isActive { self?.putStandInsAway() }
            }
        })
        tokens.append(NotificationCenter.default.addObserver(forName: NSApplication.didHideNotification,
                                                             object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handFrontOn() }
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.prepareBackdrops(for: self.store.apps.map(\.bundleIdentifier))
            }
        }

        store.$settings
            .map { [$0.coverMaterial.rawValue, "\($0.coverShowsAppIcon)\($0.allowTouchID)\($0.allowAppleWatch)\($0.allowMacPassword)"] }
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

    private func prepareBackdrops(for ids: [String]) {
        guard let id = ids.first, store.settings.coverMaterial != .solid else { return }
        let icon = store.settings.coverShowsAppIcon ? Self.icon(for: id, engine: engine) : nil
        let isDark = store.settings.coverMaterial == .dark
            || NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        _ = CoverBackdrop.image(for: id, icon: icon, dark: isDark)
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.prepareBackdrops(for: Array(ids.dropFirst())) }
        }
    }

    private func putStandInsAway() {
        putAway.formUnion(parked.filter { $0 != focusedApp && !isShowingWindows($0) })
        scheduleSync(after: 0)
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

    private func showNow() {
        CATransaction.flush()
    }

    func update() {
        defer { refreshSpares() }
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
            if engine.runningApplications(for: focusedApp).isEmpty { handFrontOn() }
        }
        for id in parked where !locked.contains(id) {
            engine.runningApplications(for: id).forEach { if $0.isHidden { $0.unhide() } }
        }
        parked.formIntersection(locked)
        putAway.formIntersection(locked)
        unparkable.formIntersection(locked)
        unhiddenAt = unhiddenAt.filter { locked.contains($0.key) }
        hideRequestedAt = hideRequestedAt.filter { locked.contains($0.key) }
        hiddenAt = hiddenAt.filter { locked.contains($0.key) }
        activatedAt = activatedAt.filter { locked.contains($0.key) }
        deactivatedAt = deactivatedAt.filter { engine.runningPIDs[$0.key] != nil }
        windowsExpectedUntil = windowsExpectedUntil.filter { locked.contains($0.key) }
        accessibilityQuietUntil = accessibilityQuietUntil.filter { $0.value > Date() }
        listings = listings.filter { locked.contains($0.key) }
        listingAskedAt = listingAskedAt.filter { locked.contains($0.key) }
        comingForwardSince = comingForwardSince.filter { locked.contains($0.key) }
        rehides = rehides.filter { locked.contains($0.key) }
        hiddenForOverview.removeAll { !locked.contains($0) }
        restoringFromOverview = restoringFromOverview.filter { locked.contains($0.key) }

        for id in locked {
            if let model = models[id] {
                model.refresh()
            } else {
                models[id] = makeModel(id)
            }
        }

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

        if let front = frontmostID, locked.contains(front), focusedApp == nil, isInUse(front) {
            coverOtherDesktops(now: Date())
            if hasSomethingToCover(front) && !isElsewhere(front) {
                raiseCovers(of: front)
                focus(front, prompt: false)
                return
            }
            if isOnItsWay(front) || isExpectingWindows(front) {
                awaitedApp = front
            } else if !(windowsElsewhere[front] ?? []).contains(where: isFullScreen) {
                stepAside(from: front)
            }
        }
        sync()
    }

    private func noteOrderBeforeActivation() {
        guard NSApp.activationPolicy() == .regular else { return }
        let stack = tracker.normalWindowsNow()
        let positions = positionsBelowOthers(in: stack)
        guard !positions.isEmpty else { return }
        orderBeforeActivation = OrderBeforeActivation(positions: positions, start: Date())
        clip(positions.map(\.cover), in: stack)
    }

    private func restoreOrderAfterActivation() {
        guard let before = orderBeforeActivation else { return }
        orderBeforeActivation = nil
        restore(before.positions, since: before.start, until: settled(since: before.start, within: 0.08)) { [weak self] in
            self?.unclip()
        }
    }

    private func clip(_ covers: [Cover], in stack: [TrackedWindow]) {
        let clips = covers.compactMap { cover -> (Int, [CGRect]?)? in
            let window = cover.panel.windowNumber
            guard let index = stack.firstIndex(where: { Int($0.id) == window }) else { return nil }
            let bounds = stack[index].bounds
            let covering = stack[..<index].filter { $0.alpha > 0.9 }.map(\.bounds)
            let isOutOfSight = !cover.panel.occlusionState.contains(.visible)
                && ScreenGeometry.visibleParts(of: bounds, under: covering).isEmpty
            guard isOutOfSight || !isShowingWindows(cover.bundleID) else { return nil }
            return (window, ScreenGeometry.visibleParts(of: bounds.insetBy(dx: -100, dy: -100), under: covering))
        }
        guard !clips.isEmpty else { return }
        clippedWindows.formUnion(clips.map(\.0))
        WindowClip.set(Dictionary(clips, uniquingKeysWith: { $1 }))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated { self?.unclip() }
        }
    }

    private func unclip(_ covers: [Cover]? = nil) {
        let windows = covers.map { clippedWindows.intersection($0.map(\.panel.windowNumber)) } ?? clippedWindows
        guard !windows.isEmpty else { return }
        clippedWindows.subtract(windows)
        WindowClip.set(Dictionary(windows.map { ($0, nil) }, uniquingKeysWith: { $1 }))
    }

    private func settled(since start: Date, within limit: TimeInterval) -> (Bool) -> Bool {
        var hasMoved = false
        return { moved in
            if moved { hasMoved = true }
            return !moved && (hasMoved || Date().timeIntervalSince(start) > limit)
        }
    }

    private func positionsBelowOthers(in stack: [TrackedWindow]? = nil) -> [StandInPosition] {
        standInPositions(in: stack).map { StandInPosition(cover: $0.cover, above: $0.above, below: []) }
    }

    func keepOrder(during change: () -> Void) {
        let positions = positionsBelowOthers()
        let isPaused = !positions.isEmpty && NSApp.isActive && ScreenUpdates.pause()
        let start = Date()
        change()
        showNow()
        restore(positions, since: start, until: isPaused ? settled(since: start, within: 0.12) : nil) { ScreenUpdates.resume() }
    }

    private func standInPositions(in knownStack: [TrackedWindow]? = nil) -> [StandInPosition] {
        let panels = Dictionary(covers.values
            .filter { !$0.isRemoving && !$0.isDormant && $0.panel.isVisible && $0.panel.level == .normal }
            .map { (CGWindowID($0.panel.windowNumber), $0) }, uniquingKeysWith: { first, _ in first })
        guard !panels.isEmpty else { return [] }
        let stack = knownStack ?? tracker.normalWindowsNow()
        return stack.enumerated().compactMap { index, window in
            guard let cover = panels[window.id] else { return nil }
            return StandInPosition(cover: cover, above: stack[..<index].map(\.id),
                                   below: stack[(index + 1)...].filter { $0.pid != ownPID }.map(\.id))
        }
    }

    private func restore(_ positions: [StandInPosition], since start: Date, while isValid: @escaping () -> Bool = { true },
                         until isSettled: ((Bool) -> Bool)? = nil, then release: @escaping @MainActor () -> Void = {}) {
        let hasMoved = isValid() && putBack(positions)
        if hasMoved { showNow() }

        let isWaiting = isSettled.map { isValid() && !$0(hasMoved) } ?? false
        if isSettled != nil && !isWaiting { release() }
        guard isWaiting || (isValid() && !positions.isEmpty && Date().timeIntervalSince(start) < 0.6) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + (isWaiting ? 0.003 : 0.016)) { [weak self] in
            MainActor.assumeIsolated {
                self?.restore(positions, since: start, while: isValid, until: isWaiting ? isSettled : nil, then: release)
            }
        }
    }

    private func putBack(_ positions: [StandInPosition]) -> Bool {
        var stack = tracker.normalWindowsNow().map(\.id)
        var hasMoved = false
        for position in positions where !position.cover.isRemoving && position.cover.panel.level == .normal {
            let panel = position.cover.panel
            let panelID = CGWindowID(panel.windowNumber)
            guard let current = stack.firstIndex(of: panelID) else { continue }
            if let lowest = position.above.compactMap({ stack.firstIndex(of: $0) }).max() {
                guard current < lowest else { continue }
                WindowOrder.place(panel.windowNumber, .below, Int(stack[lowest]))
                panel.order(.below, relativeTo: Int(stack[lowest]))
                stack.insert(panelID, at: lowest + 1)
                stack.remove(at: current)
            } else if let highest = position.below.compactMap({ stack.firstIndex(of: $0) }).min(), highest < current {
                WindowOrder.place(panel.windowNumber, .above, Int(stack[highest]))
                panel.order(.above, relativeTo: Int(stack[highest]))
                stack.remove(at: current)
                stack.insert(panelID, at: highest)
            } else {
                continue
            }
            position.cover.lastPlaced = Date()
            hasMoved = true
        }
        return hasMoved
    }

    func releaseHiddenApps() {
        let isHidingApps = parked.contains { !isShowingWindows($0) }
        let windows = covers.filter { parked.contains($0.value.bundleID) && !$0.value.isRemoving && $0.value.panel.isOnActiveSpace }.keys
        releaseHiddenApps(where: { _ in true })
        guard isHidingApps else { return }
        ScreenUpdates.resume()
        let start = Date()
        repeat {
            usleep(10_000)
        } while Date().timeIntervalSince(start) < 0.05
            || (Date().timeIntervalSince(start) < 0.5 && windows.contains { tracker.exists($0) && !tracker.isOnScreenNow($0) })
    }

    private func releaseHiddenApps(where shouldRelease: (String) -> Bool) {
        for id in parked where shouldRelease(id) {
            engine.runningApplications(for: id).forEach { if $0.isHidden { $0.unhide() } }
            parked.remove(id)
        }
    }

    func sync() {
        defer {
            showNow()
            refreshSpares()
        }
        scheduledSync?.cancel()
        scheduledSync = nil
        scheduledSyncDeadline = nil
        let now = Date()
        var seen = Set<CGWindowID>()
        var showingWindows = false

        for id in engine.lockedRunningIDs {
            let windows = isVanishing(id) ? [] : tracker.windows(for: engine.pids(for: id))
            let raised = isRaised(id)
            if !windows.isEmpty && !overviewIsOpen { rememberFrames(windows, for: id, now: now) }
            if !windows.isEmpty { showingWindows = true }

            for window in windows {
                seen.insert(window.id)
                let cover = assignCover(for: id, over: window, now: now)
                cover.missingSince = nil
                if cover.isDormant { wake(cover) }
                place(cover, over: window, raised: raised)
            }
            updatePlaceholders(for: id, hasWindows: !windows.isEmpty, now: now)
            if !windows.isEmpty { restoringFromOverview[id] = nil }
        }

        coverOtherDesktops(now: now)
        for (windowID, cover) in covers where !seen.contains(windowID) {
            handleMissing(cover, windowID: windowID, now: now)
        }
        adoptHiddenApps()
        arrangeStandIns(now: now)
        updateCurtainFrames()
        parkApps(now: now)
        if let focused = focusedApp, engine.isLocked(focused), !overviewIsOpen {
            if !isShowingWindows(focused) {
                removeClosedWindows(ofFocused: focused)
                scheduleSync(after: 0.5)
            }
            if !hasSomethingToCover(focused) {
                leaveEmptyLockScreen(of: focused)
            }
        }

        checkAwaitedApp()

        MissionControlWatcher.shared.setActive(showingWindows || overviewIsOpen || !hiddenForOverview.isEmpty)
    }

    private func checkAwaitedApp() {
        guard let id = awaitedApp, !overviewIsOpen else { return }
        guard id == frontmostID, focusedApp == nil, engine.isLocked(id) else {
            awaitedApp = nil
            return
        }
        let isOnItsWay = isOnItsWay(id)
        if hasSomethingToCover(id) && !isOnItsWay {
            awaitedApp = nil
            raiseCovers(of: id)
            focus(id, prompt: true)
        } else if isOnItsWay || isExpectingWindows(id) {
            tracker.burst(0.5)
            scheduleSync(after: 0.25)
        } else {
            awaitedApp = nil
            frontmostID = nil
            stepAside(from: id)
        }
    }

    private func isExpectingWindows(_ id: String) -> Bool {
        (windowsExpectedUntil[id] ?? .distantPast) > Date()
    }

    private func isOnItsWay(_ id: String) -> Bool {
        Date() < arrivalDeadline && isElsewhere(id)
    }

    private func isElsewhere(_ id: String) -> Bool {
        guard Desktops.isAvailable, placeholders[id]?.isEmpty != false,
              tracker.windows(for: engine.pids(for: id)).isEmpty else { return false }
        let own = covers.values.filter { $0.bundleID == id && !$0.isRemoving && !$0.isDormant && $0.panel.isVisible }
        return !own.isEmpty && own.allSatisfy {
            !$0.panel.isOnActiveSpace && !tracker.isOnScreen(CGWindowID($0.panel.windowNumber))
        }
    }

    private func assignCover(for id: String, over window: TrackedWindow, now: Date) -> Cover {
        if let existing = covers[window.id] { return existing }
        let placeholder = Desktops.hidden(holding: window.id) == nil ? takePlaceholder(for: id, near: window.bounds) : nil
        let cover = placeholder ?? newCover(for: id)
        cover.windowID = window.id
        cover.expires = nil
        cover.coveringSince = now
        cover.expectedFrame = placeholder?.panel.frame
        covers[window.id] = cover
        return cover
    }

    private func coverOtherDesktops(now: Date) {
        guard Desktops.isAvailable, !overviewIsOpen else { return }
        let ids = Set(engine.lockedRunningIDs.filter(isShowingWindows))
        windowsElsewhere = windowsElsewhere.filter { ids.contains($0.key) }
        guard !ids.isEmpty else {
            checkedDesktopsFor.removeAll()
            return
        }
        scheduleSync(after: 1.05)
        guard ids != checkedDesktopsFor || now.timeIntervalSince(lastDesktopCheck) > 1 else { return }
        checkedDesktopsFor = ids
        lastDesktopCheck = now

        let windows = tracker.windowsOnOtherDesktops(of: Set(ids.flatMap { engine.pids(for: $0) }))
        for id in ids {
            let pids = engine.pids(for: id)
            let own = windows.filter { pids.contains($0.pid) }
            windowsElsewhere[id] = own
            for window in own {
                let cover = assignCover(for: id, over: window, now: now)
                cover.isDormant = false
                place(cover, over: window, raised: isRaised(id), elsewhere: true)
            }
        }
        for (windowID, cover) in covers where ids.contains(cover.bundleID) {
            guard cover.panel.isVisible, !cover.panel.isOnActiveSpace, !Desktops.isOrderedIn(windowID) else {
                cover.goneSince = nil
                continue
            }
            let since = cover.goneSince ?? now
            cover.goneSince = since
            if now.timeIntervalSince(since) > 0.5 { remove(cover, animated: false) }
        }
    }

    private func joinDesktop(of windowID: CGWindowID, _ cover: Cover, at level: NSWindow.Level) -> Bool {
        guard let desktop = Desktops.one(holding: windowID) else { return false }
        let panel = cover.panel
        let panelID = CGWindowID(panel.windowNumber)
        let isShowing = Desktops.showing.contains(desktop)
        let isThere = panel.isVisible ? Desktops.all(holding: panelID).contains(desktop) : isShowing && panel.isOnActiveSpace
        if isThere && isShowing { return false }
        if !isThere {
            if !panel.isVisible { panel.level = .normal }
            Desktops.move(panelID, to: desktop)
            panel.order(.above, relativeTo: Int(windowID))
            cover.lastPlaced = Date()
        }
        if panel.level != level {
            panel.level = level
            cover.lastPlaced = Date()
        }
        return true
    }

    private func place(_ cover: Cover, over window: TrackedWindow, raised: Bool, elsewhere: Bool = false) {
        let panel = cover.panel
        let now = Date()
        if !elsewhere { cover.sharesSpace = true }
        if cover.isDragging { return }
        defer {
            if !elsewhere { lookUpButtons(of: cover, over: window) }
            updateControls(cover)
        }

        if overviewIsOpen && panel.isVisible { return }

        if panel.isVisible, now.timeIntervalSince(cover.lastPlaced) > 0.25,
           let shown = tracker.ownBounds[CGWindowID(panel.windowNumber)],
           abs(shown.width - panel.frame.width) > 1 || abs(shown.height - panel.frame.height) > 1 {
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
        updateShadow(of: cover)

        let level = NSWindow.Level(rawValue: raised ? max(NSWindow.Level.floating.rawValue, window.layer + 1) : window.layer)
        let mayBeApart = elsewhere || tracker.isSliding || !panel.isVisible || !panel.isOnActiveSpace
        if mayBeApart, joinDesktop(of: window.id, cover, at: level) { return }
        if panel.level != level {
            panel.level = level
            cover.lastPlaced = now
        }

        let isLeftBehind = !Desktops.isAvailable && !panel.isOnActiveSpace && now.timeIntervalSince(tracker.lastSpaceChange) >= 0.8
        if raised {
            if !panel.isVisible || isLeftBehind {
                if panel.isVisible { panel.orderOut(nil) }
                panel.orderFrontRegardless()
                cover.lastPlaced = now
            }
        } else if !panel.isVisible || isLeftBehind || !tracker.isDirectlyAbove(CGWindowID(panel.windowNumber), window.id) {
            guard tracker.isOnScreenNow(window.id) else {
                scheduleSync(after: 0.05)
                return
            }
            if panel.isVisible && isLeftBehind { panel.orderOut(nil) }
            panel.order(.above, relativeTo: Int(window.id))
            cover.lastPlaced = now
        }
    }

    private func updateShadow(of cover: Cover) {
        let standsAlone = keepsHidden(cover.bundleID) && !unparkable.contains(cover.bundleID)
        if cover.panel.hasShadow != standsAlone { cover.panel.hasShadow = standsAlone }
    }

    private func handleMissing(_ cover: Cover, windowID: CGWindowID, now: Date) {
        guard !cover.isRemoving else {
            covers[windowID] = nil
            return
        }
        let id = cover.bundleID
        if parked.contains(id) && !isShowingWindows(id) { return }
        if hiddenForOverview.contains(id) { return }
        if let until = restoringFromOverview[id] {
            if until > now {
                scheduleSync(after: until.timeIntervalSince(now) + 0.05)
                return
            }
            restoringFromOverview[id] = nil
        }
        if engine.runningApplications(for: id).contains(where: \.isHidden) {
            makeDormant(cover)
            return
        }
        let missingSince = cover.missingSince ?? now
        cover.missingSince = missingSince

        if cover.panel.isVisible && !cover.panel.isOnActiveSpace { return }

        let sinceSpaceChange = now.timeIntervalSince(tracker.lastSpaceChange)
        if sinceSpaceChange < 1.5 {
            scheduleSync(after: 1.55 - sinceSpaceChange)
            return
        }
        if now.timeIntervalSince(missingSince) < 0.3 {
            scheduleSync(after: 0.32)
            return
        }
        remove(cover, animated: true)
    }

    private func isRaised(_ id: String) -> Bool {
        id == focusedApp || id == frontmostID || hasReturned(id) || isComingForward(id)
    }

    private func hasReturned(_ id: String) -> Bool {
        guard parked.contains(id), isShowingWindows(id), let returned = unhiddenAt[id] else { return false }
        return returned > max(hideRequestedAt[id] ?? .distantPast, movedOnAt)
    }

    private func isComingForward(_ id: String) -> Bool {
        comingForwardSince[id].map { $0 > movedOnAt && Date().timeIntervalSince($0) < 1 } ?? false
    }

    private func isVanishing(_ id: String) -> Bool {
        guard parked.contains(id), !isShowingWindows(id), let hidden = hiddenAt[id] else { return false }
        return Date().timeIntervalSince(hidden) < 0.25
    }

    private func isShowingWindows(_ id: String) -> Bool {
        engine.runningApplications(for: id).contains { !$0.isHidden }
    }

    private func wake(_ cover: Cover) {
        unclip([cover])
        cover.isDormant = false
        cover.controls?.endHoverIfMouseLeft()
        cover.panel.alphaValue = 1
        if let windowID = cover.windowID, joinDesktop(of: windowID, cover, at: .floating) { return }
        cover.panel.level = .floating
        cover.panel.orderFrontRegardless()
        cover.lastPlaced = Date()
    }

    private func makeDormant(_ cover: Cover) {
        guard !cover.isDormant else { return }
        cover.isDormant = true
        cover.sharesSpace = false
        cover.unlistedSince = nil
        cover.panel.orderOut(nil)
        cover.controls?.endHoverIfMouseLeft()
    }

    private func parkApps(now: Date) {
        guard !overviewIsOpen else { return }
        if NSApp.isActive && focusedApp == nil { return }
        if tracker.isSliding {
            scheduleSync(after: 0.12)
            return
        }
        if let focused = focusedApp, isInput(goingTo: focused) {
            scheduleSync(after: 0.3)
            return
        }
        var othersAreLeaving = false
        let ids = engine.lockedRunningIDs.filter { !unparkable.contains($0) && keepsHidden($0) }
        for id in ids.filter({ $0 != focusedApp }) + ids.filter({ $0 == focusedApp }) {
            let showing = engine.runningApplications(for: id).filter { !$0.isHidden }
            guard !showing.isEmpty else { continue }
            if id == focusedApp && othersAreLeaving {
                scheduleSync(after: 0.1)
                continue
            }
            if let requested = hideRequestedAt[id], (unhiddenAt[id] ?? .distantPast) <= requested,
               now.timeIntervalSince(requested) < 1 {
                othersAreLeaving = true
                scheduleSync(after: 1.02 - now.timeIntervalSince(requested))
                continue
            }
            if showing.contains(where: \.isActive) { continue }
            if let front = NSWorkspace.shared.frontmostApplication,
               showing.contains(where: { $0.processIdentifier == front.processIdentifier }) {
                scheduleSync(after: 0.05)
                continue
            }
            let windows = tracker.windows(for: engine.pids(for: id))
            let elsewhere = windowsElsewhere[id] ?? []
            if !parked.contains(id) && windows.isEmpty && elsewhere.isEmpty { continue }
            guard windows.allSatisfy(isCovered), elsewhere.allSatisfy(isCoveredElsewhere),
                  !(windows + elsewhere).contains(where: isFullScreen) else { continue }
            let settledAt = [activatedAt[id], deactivatedAt[id], NSApp.isActive ? becameActiveAt : nil, tracker.lastSpaceChange]
                .compactMap { $0 }.max() ?? .distantPast
            if now.timeIntervalSince(settledAt) < Self.settleDelay {
                othersAreLeaving = true
                scheduleSync(after: Self.settleDelay - now.timeIntervalSince(settledAt) + 0.02)
                continue
            }
            if parked.contains(id) {
                if let shown = unhiddenAt[id], now.timeIntervalSince(shown) < Self.rehideDelay {
                    othersAreLeaving = true
                    scheduleSync(after: Self.rehideDelay - now.timeIntervalSince(shown) + 0.02)
                    continue
                }
                let shownAt = unhiddenAt[id] ?? now
                let cameForward = activatedAt[id].map { abs($0.timeIntervalSince(shownAt)) < 1 } ?? false
                if !cameForward { guard noteRehide(id, at: now) else { continue } }
            }
            othersAreLeaving = true
            parked.insert(id)
            hideRequestedAt[id] = now
            hiddenAt[id] = nil
            if focusedApp == nil {
                showing.forEach { $0.hide() }
            } else {
                hideKeepingFront(showing)
            }
        }
    }

    private func isInput(goingTo id: String) -> Bool {
        let hasTyped = models[id]?.password.isEmpty == false
        return input.timeSinceInput < (hasTyped ? 10 : 0.6)
    }

    private func hideKeepingFront(_ apps: [NSRunningApplication]) {
        let focused = focusedApp
        let positions = standInPositions()
        let isPaused = NSApp.isActive && NSApp.activationPolicy() == .accessory && ScreenUpdates.pause()
        let start = Date()
        var hiddenSince: Date?
        apps.forEach { $0.hide() }
        let isSettled = { (_: Bool) -> Bool in
            if Date().timeIntervalSince(start) > 0.1 { return true }
            guard apps.allSatisfy(\.isHidden) else { return false }
            let since = hiddenSince ?? Date()
            hiddenSince = since
            return NSApp.isActive && Date().timeIntervalSince(since) > 0.03
        }
        restore(positions, since: start, while: { [weak self] in self?.focusedApp == focused },
                until: isPaused ? isSettled : nil) { ScreenUpdates.resume() }
    }

    private func keepsHidden(_ id: String) -> Bool {
        store.settings.keepLockedAppsHidden || store.lockStyle(for: id) == .hideApp
    }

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
        let panelID = CGWindowID(cover.panel.windowNumber)
        guard let position = tracker.stackIndex[panelID], position < window.order,
              let shown = tracker.ownBounds[panelID] else { return false }
        return ScreenGeometry.nearlyEqual(shown, window.shown, tolerance: 2)
    }

    private func isCoveredElsewhere(_ window: TrackedWindow) -> Bool {
        guard let cover = covers[window.id], !cover.isRemoving, !cover.isDormant,
              let desktop = Desktops.one(holding: window.id) else { return false }
        let panelID = CGWindowID(cover.panel.windowNumber)
        return Desktops.isOrderedIn(panelID) && Desktops.all(holding: panelID).contains(desktop)
    }

    private func isFullScreen(_ window: TrackedWindow) -> Bool {
        if Desktops.isAvailable { return Desktops.one(holding: window.id).map { Desktops.isFullScreen($0) } ?? false }
        return NSScreen.screens.contains { screen in
            ScreenGeometry.nearlyEqual(ScreenGeometry.windowServerFrame(fromAppKit: screen.frame), window.bounds, tolerance: 2)
        }
    }

    private func showsStandIns(_ id: String) -> Bool {
        if putAway.contains(id) { return false }
        return store.lockStyle(for: id) != .hideApp || id == focusedApp
    }

    private func arrangeStandIns(now: Date) {
        let hiddenApps = parked.filter { !isShowingWindows($0) }
        guard !hiddenApps.isEmpty else { return }
        removeClosedStandIns(of: hiddenApps, now: now)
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
            let raised = focused || isComingForward(id) || id == awaitedApp
            let level: NSWindow.Level = raised ? .floating : .normal
            for cover in list {
                let panel = cover.panel
                updateControls(cover)
                if cover.isDragging { continue }
                if panel.alphaValue != 1 { panel.alphaValue = 1 }
                if !cover.isDormant && panel.level == level && panel.isVisible { continue }
                let wasInFront = !cover.isDormant && panel.isVisible && panel.level == .floating
                let isWaking = cover.isDormant
                if isWaking || !panel.isOnActiveSpace {
                    cover.isDormant = false
                    if let windowID = cover.windowID, joinDesktop(of: windowID, cover, at: level) { continue }
                    guard isWaking else { continue }
                }
                panel.level = level
                if focused {
                    panel.orderFrontRegardless()
                } else if raised, let keyPanel, keyPanel !== panel, keyPanel.isVisible {
                    panel.order(.below, relativeTo: keyPanel.windowNumber)
                } else if raised || (wasInFront && focusedApp != nil) {
                    panel.orderFrontRegardless()
                } else {
                    isWaking ? panel.orderBack(nil) : lower(cover)
                }
                cover.lastPlaced = now
                keepOnScreen(cover)
            }
        }
    }

    private func adoptHiddenApps() {
        guard !leftHidden.isEmpty else { return }
        let candidates = engine.lockedRunningIDs.filter { id in
            let apps = engine.runningApplications(for: id)
            return leftHidden.contains(id) && keepsHidden(id) && !apps.isEmpty && apps.allSatisfy(\.isHidden)
        }
        leftHidden.removeAll()
        defer { saveParked() }
        guard !candidates.isEmpty else { return }
        let hidden = tracker.hiddenWindows(of: Set(candidates.flatMap { engine.pids(for: $0) }))
        for id in candidates {
            let pids = Set(engine.pids(for: id))
            let remembered = lastFrames[id] ?? []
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

    private func saveParked() {
        UserDefaults.standard.set(parked.sorted(), forKey: Self.parkedKey)
    }

    private func stackPosition(_ cover: Cover) -> Int {
        tracker.stackIndex[CGWindowID(cover.panel.windowNumber)] ?? Int.max
    }

    private func lower(_ cover: Cover) {
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let stack = tracker.normalWindowsNow()
        if front == ownPID, let own = stack.first(where: isOwnWindow) {
            cover.panel.order(.below, relativeTo: Int(own.id))
        } else if let target = raisedWindow(of: front, in: stack) {
            cover.panel.order(.below, relativeTo: Int(target.id))
        } else {
            cover.panel.orderFrontRegardless()
            if front != ownPID { confirmLowered(cover, below: front, after: [0.05, 0.1]) }
        }
    }

    private func confirmLowered(_ cover: Cover, below front: pid_t?, after delays: [TimeInterval]) {
        guard let delay = delays.first else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.focusedApp == nil, !cover.isRemoving, !cover.isDormant,
                      cover.panel.isVisible, cover.panel.level == .normal,
                      NSWorkspace.shared.frontmostApplication?.processIdentifier == front else { return }
                let stack = self.tracker.normalWindowsNow()
                let anyWindow = delays.count == 1 ? stack.first { $0.pid == front } : nil
                if let target = self.raisedWindow(of: front, in: stack) ?? anyWindow,
                   let position = stack.firstIndex(where: { $0.id == CGWindowID(cover.panel.windowNumber) }),
                   position < stack.firstIndex(of: target) ?? 0 {
                    cover.panel.order(.below, relativeTo: Int(target.id))
                    cover.lastPlaced = Date()
                }
                self.confirmLowered(cover, below: front, after: Array(delays.dropFirst()))
            }
        }
    }

    private func raisedWindow(of pid: pid_t?, in stack: [TrackedWindow]) -> TrackedWindow? {
        let raised = stack.prefix { $0.pid == pid }
        return wasClicked(raised.first) ? raised.first : raised.last
    }

    private func isOwnWindow(_ window: TrackedWindow) -> Bool {
        window.pid == ownPID && !allCovers.contains { $0.panel.windowNumber == Int(window.id) }
    }

    private func wasClicked(_ window: TrackedWindow?) -> Bool {
        guard let window, let click = input.clickElsewhere(within: 0.6) else { return false }
        return window.bounds.contains(click)
    }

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

    private func removeClosedStandIns(of ids: Set<String>, now: Date) {
        guard now.timeIntervalSince(lastExistenceCheck) > 1 else { return }
        lastExistenceCheck = now
        let standIns = covers.filter { ids.contains($0.value.bundleID) && !$0.value.isRemoving }
        let existing = tracker.existingWindows(among: Set(standIns.keys))
        for (windowID, cover) in standIns where !existing.contains(windowID) {
            remove(cover, animated: true)
        }
        for id in ids where id != focusedApp {
            unlistedWindows(of: id, among: standIns.filter { $0.value.bundleID == id && existing.contains($0.key) }, now: now)
                .forEach { remove($0, animated: true) }
        }
    }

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
            guard cover.sharesSpace, listing.askedAt > cover.lastPlaced else { continue }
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

        let remembered = isOnOtherDesktop(id) ? [] : (lastFrames[id] ?? []).map(ScreenGeometry.appKitFrame(fromWindowServer:))
        let frames = remembered.filter { frame in NSScreen.screens.contains { $0.frame.intersects(frame) } }

        var list: [Cover] = []
        for frame in frames.prefix(4) {
            let cover = newCover(for: id)
            cover.expires = expires
            cover.panel.setFrame(frame, display: true)
            cover.layout.update(for: frame.size)
            cover.panel.level = .floating
            cover.panel.orderFrontRegardless()
            list.append(cover)
        }
        placeholders[id] = list.isEmpty ? nil : list
        showNow()
        tracker.burst(2)
        scheduleSync(after: 2.05)
    }

    private func isOnOtherDesktop(_ id: String) -> Bool {
        let hasCoverThere = covers.values.contains {
            $0.bundleID == id && !$0.isRemoving && !$0.isDormant && $0.panel.isVisible && !$0.panel.isOnActiveSpace
        }
        if hasCoverThere { return true }
        let remembered = lastFrames[id] ?? []
        return tracker.hiddenWindows(of: Set(engine.pids(for: id))).contains { window in
            (Desktops.isOrderedIn(window.id) || remembered.contains { ScreenGeometry.nearlyEqual($0, window.bounds, tolerance: 2) })
                && Desktops.hidden(holding: window.id) != nil
        }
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
            list.forEach { remove($0, animated: true) }
            placeholders[id] = nil
            return
        }
        guard id != focusedApp else { return }
        let waiting = id == frontmostID || isExpectingWindows(id)
        let remaining = list.filter { cover in
            if waiting && (cover.expires.map { $0 > now } ?? true) { return true }
            remove(cover, animated: true)
            return false
        }
        placeholders[id] = remaining.isEmpty ? nil : remaining
        if !remaining.isEmpty { scheduleSync(after: 0.5) }
    }

    private static func distance(_ a: NSRect, _ b: NSRect) -> CGFloat {
        abs(a.midX - b.midX) + abs(a.midY - b.midY) + abs(a.width - b.width) + abs(a.height - b.height)
    }

    private func appActivated(_ app: NSRunningApplication) {
        let cameFrom = lastActivatedID
        lastActivatedID = app.bundleIdentifier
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
            if focusedApp == nil {
                previousID = frontmostID ?? previousID
                frontmostID = nil
            }
            if let cameFrom, Self.promptAgents.contains(cameFrom) { input.tookFront() }
            scheduleSync(after: 0)
            return
        }
        guard let id = app.bundleIdentifier,
              !LockEngine.passThroughApps.contains(id) else { return }
        if id != focusedApp, promptHandedOver(from: cameFrom, promptFrame: promptFrame) {
            input.tookFront()
            takeFrontBack()
            return
        }
        comingForwardSince[id] = nil
        if engine.runningPIDs[id] != nil { activatedAt[id] = now }

        if handedOver, id == focusedApp || !wasAlreadyHidden(app, id) {
            if id != focusedApp, engine.isLocked(id), isShowingWindows(id) { raiseCovers(of: id) }
            takeFrontBack()
            return
        }
        if id == focusedApp, cameFrom == Bundle.main.bundleIdentifier, input.justTappedCommand {
            goesBackUntil = now.addingTimeInterval(1)
            raiseCovers(of: id)
            focus(id, prompt: false)
            return
        }
        cameToFront(id)
        if engine.isLocked(id) {
            putAway.remove(id)
            if app.isHidden { expectWindows(of: id) }
            raiseCovers(of: id)
            MissionControlWatcher.shared.checkNow()
            anticipateWindows(of: id)
            let isElsewhere = isElsewhere(id)
            if hasSomethingToCover(id) && !isElsewhere {
                focus(id, prompt: true)
            } else {
                if isElsewhere {
                    arrivalDeadline = Date().addingTimeInterval(0.5)
                } else {
                    expectWindows(of: id)
                }
                leaveFocus()
                awaitedApp = id
                tracker.burst(1)
                sync()
            }
        } else {
            leaveFocus()
            sync()
        }
    }

    private func appDeactivated(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, engine.runningPIDs[id] != nil else { return }
        deactivatedAt[id] = Date()
        comingForwardSince[id] = nil
    }

    private func resignedActive() {
        if handedOver { scheduleSync(after: 0.05) }
    }

    private func appLaunching(_ app: NSRunningApplication) {
        guard focusedApp != nil, NSApp.isActive, app.activationPolicy == .regular else { return }
        guard !input.wasElsewhere(within: 1.5) else {
            letForward(app)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.input.wasElsewhere(within: 2) else { return }
                self.letForward(app)
            }
        }
    }

    private func letForward(_ app: NSRunningApplication) {
        guard let focused = focusedApp, NSApp.isActive, !app.isTerminated else { return }
        openingFromLockScreen = (app.processIdentifier, focused)
        keyCover(for: focused)?.panel.makeFirstResponder(nil)
        if app.isFinishedLaunching { appLaunched(app) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated { self?.stopOpening(app.processIdentifier) }
        }
    }

    private func appLaunched(_ app: NSRunningApplication) {
        guard let opening = openingFromLockScreen, opening.app == app.processIdentifier,
              opening.lockScreen == focusedApp, NSApp.isActive else { return }
        NSApp.yieldActivation(to: app)
        if !app.activate(from: .current) { stopOpening(app.processIdentifier) }
    }

    private func stopOpening(_ pid: pid_t) {
        guard let opening = openingFromLockScreen, opening.app == pid else { return }
        openingFromLockScreen = nil
        if opening.lockScreen == focusedApp, NSApp.isActive { models[opening.lockScreen]?.requestPasswordFocus() }
    }

    private var handedOver: Bool {
        guard let focused = focusedApp, engine.isLocked(focused), hidAppJustNow else { return false }
        return overviewIsOpen ? input.clickElsewhere(within: 0.6) == nil : !input.wentElsewhere
    }

    private func wasAlreadyHidden(_ app: NSRunningApplication, _ id: String) -> Bool {
        guard let hidden = hiddenAt[id] else { return app.isHidden && hideRequestedAt[id] == nil }
        return hidden > (unhiddenAt[id] ?? .distantPast) && hidden < (hideRequestedAt.values.max() ?? .distantPast)
    }

    private var hidAppJustNow: Bool {
        hideRequestedAt.contains { id, requested in
            if let hidden = hiddenAt[id], hidden >= requested { return Date().timeIntervalSince(hidden) < 0.15 }
            let sinceRequest = Date().timeIntervalSince(requested)
            if sinceRequest < 0.6 { return true }
            return sinceRequest < 5 && engine.isLocked(id) && !isShowingWindows(id) && hiddenAt[id] == nil
        }
    }

    private func promptHandedOver(from previous: String?, promptFrame: CGRect?) -> Bool {
        guard let previous, Self.promptAgents.contains(previous),
              let focused = focusedApp, engine.isLocked(focused), let model = models[focused] else { return false }
        if let promptFrame, let mouse = CGEvent(source: nil)?.location,
           !promptFrame.insetBy(dx: -12, dy: -12).contains(mouse) { return false }
        if model.isPrompting { return true }
        guard model.promptEndedByUser, let ended = model.promptEndedAt else { return false }
        return Date().timeIntervalSince(ended) < 1
    }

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

    private func takeFrontBack() {
        guard let focused = focusedApp else { return }
        raiseCovers(of: focused)
        takeFront(with: focused)
        models[focused]?.requestPasswordFocus()
    }

    private func appUnhidden(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier, engine.isLocked(id) else { return }
        comingForwardSince[id] = nil
        raiseCovers(of: id)
        if !overviewIsOpen { MissionControlWatcher.shared.checkNow() }
        if overviewIsOpen {
            app.hide()
            if !parked.contains(id), !hiddenForOverview.contains(id) { hiddenForOverview.append(id) }
            return
        }
        unhiddenAt[id] = Date()
        expectWindows(of: id)
        anticipateWindows(of: id)
        tracker.burst(1)
        sync()
    }

    private func appShown(_ pid: pid_t) {
        guard let id = engine.runningPIDs.first(where: { $0.value.contains(pid) })?.key,
              engine.isLocked(id) else { return }
        if let shown = unhiddenAt[id], shown > (hiddenAt[id] ?? .distantPast) { return }
        comingForwardSince[id] = Date()
        raiseCovers(of: id)
        anticipateWindows(of: id)
    }

    private func expectWindows(of id: String) {
        let isLaunching = engine.runningApplications(for: id).contains { app in
            app.launchDate.map { Date().timeIntervalSince($0) < 10 } ?? false
        }
        windowsExpectedUntil[id] = Date().addingTimeInterval(isLaunching ? 15 : 2)
    }

    private func appHidden(_ app: NSRunningApplication) {
        if let id = app.bundleIdentifier {
            windowsExpectedUntil[id] = nil
            comingForwardSince[id] = nil
            hiddenAt[id] = Date()
        }
        sync()
    }

    private func isInUse(_ id: String) -> Bool {
        if NSApp.isActive { return false }
        guard let front = NSWorkspace.shared.frontmostApplication else { return true }
        if engine.pids(for: id).contains(front.processIdentifier) { return true }
        return front.bundleIdentifier.map(LockEngine.passThroughApps.contains) ?? false
    }

    private func hasSomethingToCover(_ id: String) -> Bool {
        if placeholders[id]?.isEmpty == false { return true }
        if covers.values.contains(where: { $0.bundleID == id && !$0.isRemoving }) { return true }
        return !tracker.windows(for: engine.pids(for: id)).isEmpty
    }

    private func stepAside(from id: String) {
        let showing = engine.runningApplications(for: id).filter { !$0.isHidden }
        guard !showing.isEmpty else { return }
        parked.insert(id)
        hideRequestedAt[id] = Date()
        showing.forEach { $0.hide() }
    }

    private func leaveEmptyLockScreen(of id: String) {
        leaveFocus()
        frontmostID = nil
        stepAside(from: id)
        handFrontOn()
    }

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

    private func cameToFront(_ id: String) {
        movedOnAt = Date()
        goesBackUntil = nil
        if let frontmostID, frontmostID != id { previousID = frontmostID }
        frontmostID = id
    }

    private func goBack() {
        goesBackUntil = nil
        let left = focusedApp
        leaveFocus()
        guard let previousID, previousID != left,
              let previous = NSRunningApplication.running(previousID),
              !previous.isTerminated, previous != .current else {
            handFrontOn()
            return
        }
        NSApp.yieldActivation(to: previous)
        if !previous.activate(from: .current) { handFrontOn() }
    }

    private func handFrontOn() {
        guard NSApp.isActive,
              !NSApp.windows.contains(where: { !($0 is CoverPanel) && $0.isVisible && $0.level == .normal }) else { return }
        guard let next = appWithFrontWindow() ?? NSRunningApplication.running("com.apple.finder") else {
            NSApp.deactivate()
            return
        }
        NSApp.yieldActivation(to: next)
        next.activate(from: .current)
    }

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
                  let app = NSRunningApplication.running(pid),
                  app.activationPolicy == .regular, !app.isHidden, !app.isTerminated else { continue }
            return app
        }
        return nil
    }

    private func focus(_ id: String, prompt: Bool) {
        let previous = focusedApp
        if let previous, previous != id { models[previous]?.cancelPrompt() }
        focusedApp = id
        input.tookFront()
        tracker.burst(1)

        let isArriving = isArriving(id)
        if store.lockStyle(for: id) == .fullScreen && !isArriving {
            showCurtains(for: id)
        } else {
            removeCurtains(animated: false)
        }
        sync()

        takeFront(with: id)
        models[id]?.refresh()

        let promptsNow = prompt && store.settings.promptTouchIDAutomatically
        promptsOnArrival = promptsNow && isArriving ? id : nil
        if promptsNow && !isArriving {
            models[id]?.unlockWithBiometrics(automatic: true)
        } else {
            models[id]?.requestPasswordFocus()
        }
        engine.enteredOwnWindow(lockScreenOf: id)
    }

    private func isArriving(_ id: String) -> Bool {
        keyCover(for: id).map { $0.panel.isVisible && !$0.panel.isOnActiveSpace } ?? false
    }

    private func arrived(at id: String) {
        guard !isArriving(id) else { return }
        if store.lockStyle(for: id) == .fullScreen {
            if let curtain = curtains.first, !curtain.panel.isOnActiveSpace { removeCurtains(animated: false) }
            showCurtains(for: id)
        }
        keyCover(for: id)?.panel.makeKey()
        if promptsOnArrival == id {
            promptsOnArrival = nil
            models[id]?.unlockWithBiometrics(automatic: true)
        }
    }

    private func takeFront(with id: String) {
        WindowCoordinator.shared.stayHidden()
        unclip(covers.values.filter { $0.bundleID == id })
        keyCover(for: id)?.panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func leaveFocus() {
        movedOnAt = Date()
        guard let focused = focusedApp else { return }
        models[focused]?.cancelPrompt()
        focusedApp = nil
        removeCurtains(animated: true)
        forgetKeyPanel()
    }

    private func forgetKeyPanel() {
        guard NSApp.keyWindow == nil || NSApp.keyWindow is CoverPanel else { return }
        keyHolder.makeKeyAndOrderFront(nil)
        keyHolder.orderOut(nil)
    }

    private func yieldFocus(to window: NSWindow) {
        let positions = focusedApp == nil ? [] : positionsBelowOthers(in: tracker.normalWindows)
        if focusedApp != nil, window.isVisible, window.canBecomeMain, window.sheetParent == nil {
            window.orderFront(nil)
        }
        frontmostID = nil
        leaveFocus()
        sync()
        if !positions.isEmpty { restore(positions, since: Date()) }
        guard window.isVisible, Date().timeIntervalSince(lastUnlockAt) > 1 else { return }
        Log.windows.info("\(window.title, privacy: .public) window in front")
        engine.enteredOwnWindow()
    }

    private func coverClicked(_ id: String) {
        guard focusedApp != id, engine.isLocked(id) else { return }
        cameToFront(id)
        raiseCovers(of: id)
        focus(id, prompt: true)
    }

    private func raiseCovers(of id: String) {
        let own = covers.values
            .filter { $0.bundleID == id && !$0.isRemoving }
            .sorted { stackPosition($0) > stackPosition($1) }
        unclip(own)
        for cover in own where !cover.isDormant && cover.panel.isVisible && cover.panel.isOnActiveSpace {
            let level = max(cover.panel.level.rawValue, NSWindow.Level.floating.rawValue)
            WindowOrder.bringForward(cover.panel.windowNumber, to: level)
        }
        for cover in own {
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

    private func keyCover(for id: String) -> Cover? {
        if let curtain = curtains.first(where: { $0.layout.kind == .full }) { return curtain }
        let windows = tracker.windows(for: engine.pids(for: id))
        var ordered = windows.compactMap { window -> Cover? in
            guard let cover = covers[window.id], !cover.isRemoving else { return nil }
            return cover
        }
        if ordered.isEmpty {
            ordered = covers.values
                .filter { $0.bundleID == id && !$0.isRemoving && !$0.isDormant }
                .sorted { stackPosition($0) < stackPosition($1) }
        }
        return ordered.first { $0.layout.kind == .full }
            ?? placeholders[id]?.first
            ?? ordered.first
    }

    private func isKeyCover(_ cover: Cover) -> Bool {
        guard cover.bundleID == focusedApp else { return false }
        if NSApp.keyWindow is CoverPanel { return cover.panel.isKeyWindow }
        return keyCover(for: cover.bundleID) === cover
    }

    private func didUnlock(_ id: String, method: UnlockMethod) {
        let apps = engine.runningApplications(for: id)
        for cover in allCovers where cover.bundleID == id {
            cover.panel.makeFirstResponder(nil)
        }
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
        unhideFromBack(hidden)
        tracker.burst(1.5)
        sync()
        scheduleSync(after: 2.05)
    }

    private func unhideFromBack(_ ids: [String]) {
        guard let id = ids.last else { return }
        engine.runningApplications(for: id).forEach { $0.unhide() }
        guard ids.count > 1 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated { self?.unhideFromBack(ids.dropLast()) }
        }
    }

    private func undoOverviewMoves() {
        let cutoff = Date().addingTimeInterval(-0.08)
        for cover in covers.values where !cover.isRemoving {
            guard let latest = cover.recentFrames.last, latest.date > cutoff,
                  let before = cover.recentFrames.last(where: { $0.date <= cutoff }) else { continue }
            cover.panel.setFrame(before.frame, display: false)
            cover.layout.update(for: before.frame.size)
        }
    }

    private func hideLockedAppsForOverview(skipping skipped: [String?] = []) {
        let order = tracker.normalWindows.map(\.pid)
        let position = { (id: String) in order.firstIndex { self.engine.pids(for: id).contains($0) } ?? .max }
        for id in engine.lockedRunningIDs.sorted(by: { position($0) < position($1) })
        where !hiddenForOverview.contains(id) && !skipped.contains(id) {
            let visible = engine.runningApplications(for: id).filter { !$0.isHidden }
            guard !visible.isEmpty else { continue }
            if id == focusedApp { hideRequestedAt[id] = Date() }
            visible.forEach { $0.hide() }
            if !parked.contains(id), !hiddenForOverview.contains(id) { hiddenForOverview.append(id) }
        }
    }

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

    private func spaceChanged() {
        tracker.burst(1.5)
        sync()
        if let focusedApp { arrived(at: focusedApp) }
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
        allCovers.forEach(updateBackground)
        models.values.forEach { $0.refresh() }
    }

    private func updateBackground(of cover: Cover) {
        let icon = store.settings.coverShowsAppIcon ? models[cover.bundleID]?.icon : nil
        cover.background.apply(store.settings.coverMaterial, for: cover.bundleID, icon: icon)
    }

    private var allCovers: [Cover] {
        Array(covers.values) + placeholders.values.flatMap { $0 } + curtains + Array(spares.values)
    }

    var hasVisibleCovers: Bool {
        allCovers.contains { !$0.isRemoving && !$0.isDormant && $0.panel.isVisible }
    }

    private var idsWithoutCover: Set<String> {
        let covered = covers.values.filter { !$0.isRemoving }.map(\.bundleID)
        return Set(engine.lockedRunningIDs).subtracting(covered).subtracting(placeholders.keys)
    }

    private func refreshSpares() {
        guard !isRefreshingSpares, idsWithoutCover != Set(spares.keys) else { return }
        isRefreshingSpares = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated { self?.prepareSpares() }
        }
    }

    private func prepareSpares() {
        isRefreshingSpares = false
        let ids = idsWithoutCover
        spares = spares.filter { ids.contains($0.key) }
        for id in ids where spares[id] == nil {
            let spare = makeCover(for: id)
            let frame = lastFrames[id]?.first.map(ScreenGeometry.appKitFrame(fromWindowServer:)) ?? spare.panel.frame
            spare.layout.update(for: frame.size)
            spare.panel.setFrame(frame, display: true)
            drawAhead(spare)
            spares[id] = spare
        }
    }

    private func drawAhead(_ cover: Cover) {
        cover.panel.alphaValue = 0
        cover.panel.orderBack(nil)
        showNow()
        cover.panel.orderOut(nil)
        cover.panel.alphaValue = 1
    }

    private func newCover(for id: String) -> Cover {
        spares.removeValue(forKey: id) ?? makeCover(for: id)
    }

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
        panel.contentView = background

        let cover = Cover(bundleID: id, panel: panel, layout: layout, background: background)
        updateBackground(of: cover)
        updateShadow(of: cover)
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

    private func updateControls(_ cover: Cover) {
        guard let controls = cover.controls else { return }
        let size = cover.panel.frame.size
        let shows = store.settings.showWindowControls && !cover.isCurtain && cover.windowID != nil
            && cover.layout.kind == .full && size.width >= 200 && size.height >= 120
        cover.panel.titleBarHeight = shows ? Self.titleBarHeight : 0
        if controls.isHidden == shows { controls.isHidden = !shows }
        guard shows else { return }
        controls.isActive = isKeyCover(cover)
        let offset = cover.buttonOffset ?? WindowControlsView.standardOffset
        let origin = NSPoint(x: offset.x, y: size.height - offset.y - controls.frame.height)
        if controls.frame.origin != origin { controls.setFrameOrigin(origin) }
    }

    private static let titleBarHeight: CGFloat = 52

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

    private func windowElement(of cover: Cover) -> AXUIElement? {
        guard cover.windowID != nil else { return nil }
        let bounds = ScreenGeometry.windowServerFrame(fromAppKit: cover.panel.frame)
        for pid in engine.pids(for: cover.bundleID) {
            if let element = WindowActions.element(pid: pid, bounds: bounds) { return element }
        }
        return nil
    }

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
        lastExistenceCheck = .distantPast
        tracker.burst(1)
        scheduleSync(after: 0.3)
    }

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
        setFrame(of: cover, to: current.union(target))
        WindowActions.setFrame(element, to: target)
        let landed = WindowActions.frame(of: element) ?? target
        setFrame(of: cover, to: landed.union(target))
        tracker.burst(1)
        scheduleSync(after: 0.05)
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

    private func rememberStandInFrames(of id: String) {
        let frames = covers.values.filter { $0.bundleID == id && !$0.isRemoving }
            .map { ScreenGeometry.windowServerFrame(fromAppKit: $0.panel.frame) }
        if !frames.isEmpty { lastFrames[id] = frames }
    }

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
        panel.ignoresMouseEvents = true
        panel.makeFirstResponder(nil)
        guard animated, panel.isVisible else {
            panel.orderOut(nil)
            return
        }
        fadeOut(cover, by: Date().addingTimeInterval(0.7))
    }

    private func fadeOut(_ cover: Cover, by deadline: Date) {
        if Date() < deadline && isWaitingForWindow(cover) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.008) { [weak self] in
                MainActor.assumeIsolated { self?.fadeOut(cover, by: deadline) }
            }
            return
        }
        let panel = cover.panel
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            panel.animator().alphaValue = 0
        } completionHandler: {
            panel.orderOut(nil)
        }
    }

    private func isWaitingForWindow(_ cover: Cover) -> Bool {
        guard let windowID = cover.windowID, cover.panel.isOnActiveSpace,
              engine.runningPIDs[cover.bundleID] != nil, !engine.isLocked(cover.bundleID) else { return false }
        return tracker.exists(windowID) && !tracker.isOnScreenNow(windowID)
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

    private static let openingTime: TimeInterval = 0.5

    private static func isGrowing(_ frame: CGRect, into target: CGRect) -> Bool {
        target.insetBy(dx: -1, dy: -1).contains(frame)
            && frame.width >= target.width * 0.95 - 2 && frame.height >= target.height * 0.95 - 2
    }

    private func rememberFrames(_ windows: [TrackedWindow], for id: String, now: Date) {
        let earlier = lastFrames[id] ?? []
        let frames = windows.filter(\.isMainCandidate).map { window -> CGRect in
            let opening = covers[window.id].map { now.timeIntervalSince($0.coveringSince) < Self.openingTime } ?? true
            if opening, let around = earlier.first(where: { Self.isGrowing(window.bounds, into: $0) }) {
                return around
            }
            return window.bounds
        }
        guard !frames.isEmpty, lastFrames[id] != frames, !windows.contains(where: isFullScreen) else { return }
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
