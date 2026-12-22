import AppKit
import ApplicationServices

/// An on-screen window that belongs to an app FoxyLock watches.
nonisolated struct TrackedWindow: Equatable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    /// The window server level (0 = normal windows).
    let layer: Int
    /// Global coordinates with the origin at the top-left of the main display.
    let bounds: CGRect
    /// Position in the on-screen stack, 0 being the frontmost window.
    let order: Int

    /// Normal windows large enough to be worth a full lock screen.
    var isMainCandidate: Bool { layer == 0 && bounds.width >= 200 && bounds.height >= 150 }
}

/// Follows the windows of watched apps: where they are and how they're stacked.
///
/// The window list is cheap to read (well under a millisecond), so the tracker
/// polls it, faster while something is happening, and uses Accessibility
/// notifications to react at once when FoxyLock has that permission.
final class WindowTracker {
    static let shared = WindowTracker()

    /// Called whenever watched windows or the stacking order change.
    var onChange: (() -> Void)?
    /// Called the moment a watched app shows its windows or comes forward,
    /// sooner than the workspace says so (needs Accessibility).
    var onAppShown: ((pid_t) -> Void)?

    private(set) var windowsByPID: [pid_t: [TrackedWindow]] = [:]
    /// Front-to-back IDs of all on-screen windows, for z-order checks.
    private(set) var stack: [CGWindowID] = []
    private(set) var stackIndex: [CGWindowID: Int] = [:]
    private(set) var owners: [CGWindowID: pid_t] = [:]
    private(set) var layers: [CGWindowID: Int] = [:]
    /// Where the window server shows FoxyLock's own windows right now. It
    /// differs from their frames while macOS animates a Space switch.
    private(set) var ownBounds: [CGWindowID: CGRect] = [:]
    /// The last time the active Space changed (windows then vanish without closing).
    private(set) var lastSpaceChange = Date.distantPast

    private var watched: Set<pid_t> = []
    private var intensive = false
    private var attentive = false
    private var burstUntil = Date.distantPast
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    private var axObservers: [pid_t: AXObserver] = [:]
    /// Apps whose observers are being registered, off the main thread.
    private var pendingAXObservers: Set<pid_t> = []
    /// How often registering an app's observers found it not answering yet.
    private var axObserverAttempts: [pid_t: Int] = [:]
    private let axQueue = DispatchQueue(label: "io.github.OneAboveAll1964.FoxyLock.observers", qos: .userInitiated)
    private var notificationTokens: [NSObjectProtocol] = []
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    /// The app each helper process works for, 0 when it works for none.
    private var hosts: [pid_t: pid_t] = [:]

    private init() {
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        notificationTokens.append(workspaceCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.lastSpaceChange = Date()
                self?.burst(1.0)
            }
        })
        notificationTokens.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.burst(0.5) }
        })
    }

    // MARK: Configuration

    /// Sets which processes to follow. `intensive` polls faster, used while
    /// covers are on screen.
    func configure(watching pids: Set<pid_t>, intensive: Bool) {
        let pidsChanged = pids != watched
        watched = pids
        self.intensive = intensive
        if pidsChanged {
            updateAXObservers()
            refresh()
        }
        reschedule()
    }

    /// Polls a little faster while closing an unlocked app's windows would lock
    /// it, so the lock doesn't wait for the next look at the window list.
    func setAttentive(_ on: Bool) {
        guard on != attentive else { return }
        attentive = on
        reschedule()
    }

    /// Polls at full speed for a moment, e.g. while an app launches or comes forward.
    func burst(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        if until > burstUntil { burstUntil = until }
        refresh()
        reschedule()
    }

    /// The windows of the given apps, front to back, including those that
    /// helper processes show for them.
    func windows(for pids: [pid_t]) -> [TrackedWindow] {
        pids.flatMap { windowsByPID[$0] ?? [] }.sorted { $0.order < $1.order }
    }

    /// Whether `upper` sits directly above `lower`, with only FoxyLock's own
    /// windows in between.
    func isDirectlyAbove(_ upper: CGWindowID, _ lower: CGWindowID) -> Bool {
        guard let u = stackIndex[upper], let l = stackIndex[lower], u < l else { return false }
        guard l - u > 1 else { return true }
        for index in (u + 1)..<l where owners[stack[index]] != ownPID {
            return false
        }
        return true
    }

    func isOnScreen(_ id: CGWindowID) -> Bool {
        stackIndex[id] != nil
    }

    /// Whether the window server shows the window right now. The list read
    /// at the last poll can be a moment behind, such as just after an app hides.
    func isOnScreenNow(_ id: CGWindowID) -> Bool {
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first else {
            return false
        }
        return info[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    /// The frontmost normal window of a process, if it shows one.
    func frontWindow(of pid: pid_t) -> CGWindowID? {
        stack.first { owners[$0] == pid && layers[$0] == 0 }
    }

    /// Normal windows of these processes that exist but aren't on screen:
    /// hidden, minimized, on another Space, or never shown.
    func hiddenWindows(of pids: Set<pid_t>) -> [TrackedWindow] {
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (entry[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  (entry[kCGWindowIsOnscreen as String] as? Bool ?? false) == false,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            return TrackedWindow(id: id, pid: pid, layer: 0, bounds: bounds, order: 0)
        }
    }

    /// Which of these windows still exist, on screen or not (hidden,
    /// minimized or on another Space).
    func existingWindows(among ids: Set<CGWindowID>) -> Set<CGWindowID> {
        guard !ids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var found = Set<CGWindowID>()
        for entry in list {
            if let id = entry[kCGWindowNumber as String] as? CGWindowID, ids.contains(id) { found.insert(id) }
        }
        return found
    }

    /// Whether a window still exists anywhere (another Space, minimized, hidden).
    func exists(_ id: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] else {
            return false
        }
        return !list.isEmpty
    }

    // MARK: Polling

    private var desiredInterval: TimeInterval {
        if watched.isEmpty { return 0 }
        if Date() < burstUntil { return 1.0 / 120.0 }
        if intensive { return 0.1 }
        if attentive { return 0.25 }
        return 0.5
    }

    private func reschedule() {
        let interval = desiredInterval
        guard interval != currentInterval else { return }
        timer?.invalidate()
        timer = nil
        currentInterval = interval
        guard interval > 0 else { return }
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh()
                if self.currentInterval != self.desiredInterval { self.reschedule() }
            }
        }
        timer.tolerance = interval * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Reads the window list now and reports any change.
    func refresh() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []

        var newWindows: [pid_t: [TrackedWindow]] = [:]
        var newStack: [CGWindowID] = []
        var newIndex: [CGWindowID: Int] = [:]
        var newOwners: [CGWindowID: pid_t] = [:]
        var newLayers: [CGWindowID: Int] = [:]
        var newOwnBounds: [CGWindowID: CGRect] = [:]
        var seenPIDs = Set<pid_t>()
        newStack.reserveCapacity(list.count)

        for entry in list {
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t else { continue }
            let order = newStack.count
            newStack.append(id)
            newIndex[id] = order
            newOwners[id] = pid
            let layer = entry[kCGWindowLayer as String] as? Int ?? 0
            newLayers[id] = layer
            seenPIDs.insert(pid)

            if pid == ownPID {
                if let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                   let bounds = CGRect(dictionaryRepresentation: boundsDict) {
                    newOwnBounds[id] = bounds
                }
                continue
            }
            guard let host = host(of: pid) else { continue }
            guard layer >= 0, layer < Int(CGWindowLevelForKey(.mainMenuWindow)) else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha > 0.01,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict),
                  bounds.width >= 40, bounds.height >= 30 else { continue }
            newWindows[host, default: []].append(
                TrackedWindow(id: id, pid: pid, layer: layer, bounds: bounds, order: order)
            )
        }
        if hosts.count > seenPIDs.count + 32 {
            hosts = hosts.filter { seenPIDs.contains($0.key) }
        }

        let changed = newWindows != windowsByPID || newStack != stack
        windowsByPID = newWindows
        stack = newStack
        stackIndex = newIndex
        owners = newOwners
        layers = newLayers
        ownBounds = newOwnBounds
        if changed { onChange?() }
    }

    /// The watched app a window owner belongs to: the app itself, or the app
    /// that a helper such as an Open and Save dialog or Quick Look works for.
    private func host(of pid: pid_t) -> pid_t? {
        if watched.contains(pid) { return pid }
        let host: pid_t
        if let known = hosts[pid] {
            host = known
        } else {
            host = ProcessResponsibility.responsiblePID(for: pid) ?? 0
            hosts[pid] = host
        }
        return host != pid && watched.contains(host) ? host : nil
    }

    // MARK: Accessibility notifications

    /// Whether macOS lets FoxyLock read other apps' windows instantly.
    static var hasAccessibilityAccess: Bool { AXIsProcessTrusted() }

    private static let axNotifications: [String] = [
        kAXWindowCreatedNotification,
        kAXWindowMovedNotification,
        kAXWindowResizedNotification,
        kAXWindowMiniaturizedNotification,
        kAXWindowDeminiaturizedNotification,
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXApplicationShownNotification,
        kAXApplicationHiddenNotification,
        kAXApplicationActivatedNotification,
    ]

    /// Starts the Accessibility observers once you allow FoxyLock, or drops
    /// them when you take it away.
    func accessibilityChanged() {
        if !Self.hasAccessibilityAccess {
            for observer in axObservers.values {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            axObservers.removeAll()
        }
        updateAXObservers()
        burst(1)
    }

    private func updateAXObservers() {
        for (pid, observer) in axObservers where !watched.contains(pid) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            axObservers[pid] = nil
        }
        axObserverAttempts = axObserverAttempts.filter { watched.contains($0.key) }
        guard Self.hasAccessibilityAccess else { return }
        for pid in watched where axObservers[pid] == nil && !pendingAXObservers.contains(pid) {
            var created: AXObserver?
            guard AXObserverCreate(pid, windowTrackerAXCallback, &created) == .success, let created else { continue }
            pendingAXObservers.insert(pid)
            let observer = SendableObserver(value: created)
            let names = Self.axNotifications
            // Each registration waits for the app to answer, and an app that's
            // still launching takes a while: meanwhile the main thread has its
            // lock screen to put up.
            axQueue.async {
                let element = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(element, 2)
                let answered = names
                    .map { AXObserverAddNotification(observer.value, element, $0 as CFString, nil) }
                    .contains { $0 == .success || $0 == .notificationAlreadyRegistered }
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { WindowTracker.shared.observerRegistered(observer, pid: pid, answered: answered) }
                }
            }
        }
    }

    private func observerRegistered(_ observer: SendableObserver, pid: pid_t, answered: Bool) {
        pendingAXObservers.remove(pid)
        guard watched.contains(pid), Self.hasAccessibilityAccess, axObservers[pid] == nil else { return }
        guard answered else {
            // Not answering yet: try again in a second, a few times.
            let attempts = (axObserverAttempts[pid] ?? 0) + 1
            axObserverAttempts[pid] = attempts
            if attempts < 5 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    MainActor.assumeIsolated { WindowTracker.shared.updateAXObservers() }
                }
            }
            return
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer.value), .commonModes)
        axObservers[pid] = observer.value
    }

    fileprivate func accessibilityEvent(_ name: String, pid: pid_t) {
        if name == kAXApplicationShownNotification || name == kAXApplicationActivatedNotification {
            onAppShown?(pid)
        }
        burst(0.35)
    }
}

/// An observer on its way between the main thread and the queue that registers it.
nonisolated private struct SendableObserver: @unchecked Sendable {
    let value: AXObserver
}

private let windowTrackerAXCallback: AXObserverCallback = { _, element, name, _ in
    var pid: pid_t = 0
    AXUIElementGetPid(element, &pid)
    let notification = name as String
    MainActor.assumeIsolated {
        WindowTracker.shared.accessibilityEvent(notification, pid: pid)
    }
}

/// Converts between the window server's top-left coordinates and AppKit's
/// bottom-left screen coordinates.
nonisolated enum ScreenGeometry {
    static func appKitFrame(fromWindowServer rect: CGRect) -> NSRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        return NSRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func windowServerFrame(fromAppKit rect: NSRect) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? rect.maxY
        return CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func nearlyEqual(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = 1) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.width - b.width) <= tolerance && abs(a.height - b.height) <= tolerance
    }

    /// The screen showing most of `rect` (AppKit coordinates).
    static func screen(containing rect: NSRect) -> NSScreen? {
        var best: (NSScreen, CGFloat)?
        for screen in NSScreen.screens {
            let overlap = screen.frame.intersection(rect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > (best?.1 ?? 0) { best = (screen, area) }
        }
        return best?.0 ?? NSScreen.main
    }
}
