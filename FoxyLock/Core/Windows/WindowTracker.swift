import AppKit
import ApplicationServices

nonisolated struct TrackedWindow: Equatable, Sendable {
    let id: CGWindowID
    let pid: pid_t
    let layer: Int
    let bounds: CGRect
    var shown: CGRect
    let order: Int
    let alpha: Double

    init(id: CGWindowID, pid: pid_t, layer: Int, bounds: CGRect, shown: CGRect? = nil, order: Int, alpha: Double = 1) {
        self.id = id
        self.pid = pid
        self.layer = layer
        self.bounds = bounds
        self.shown = shown ?? bounds
        self.order = order
        self.alpha = alpha
    }

    var isMainCandidate: Bool { layer == 0 && bounds.width >= 200 && bounds.height >= 150 }
}

final class WindowTracker {
    static let shared = WindowTracker()

    var onChange: (() -> Void)?
    var onAppShown: ((pid_t) -> Void)?

    private(set) var windowsByPID: [pid_t: [TrackedWindow]] = [:]
    private(set) var stack: [CGWindowID] = []
    private(set) var stackIndex: [CGWindowID: Int] = [:]
    private(set) var owners: [CGWindowID: pid_t] = [:]
    private(set) var layers: [CGWindowID: Int] = [:]
    private(set) var ownBounds: [CGWindowID: CGRect] = [:]
    private(set) var lastSpaceChange = Date.distantPast
    private var slideOffsets: [CGWindowID: CGVector] = [:]
    private var lastSlide = Date.distantPast

    private var watched: Set<pid_t> = []
    private var intensive = false
    private var attentive = false
    private var burstUntil = Date.distantPast
    private var timer: Timer?
    private var currentInterval: TimeInterval = 0
    private var axObservers: [pid_t: AXObserver] = [:]
    private var pendingAXObservers: Set<pid_t> = []
    private var axObserverAttempts: [pid_t: Int] = [:]
    private let axQueue = DispatchQueue(label: "io.github.OneAboveAll1964.FoxyLock.observers", qos: .userInitiated)
    private var notificationTokens: [NSObjectProtocol] = []
    private let ownPID = ProcessInfo.processInfo.processIdentifier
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

    func setAttentive(_ on: Bool) {
        guard on != attentive else { return }
        attentive = on
        reschedule()
    }

    func burst(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        if until > burstUntil { burstUntil = until }
        refresh()
        reschedule()
    }

    func windows(for pids: [pid_t]) -> [TrackedWindow] {
        pids.flatMap { windowsByPID[$0] ?? [] }.sorted { $0.order < $1.order }
    }

    func isDirectlyAbove(_ upper: CGWindowID, _ lower: CGWindowID) -> Bool {
        guard let u = stackIndex[upper], let l = stackIndex[lower], u < l else { return false }
        guard l - u > 1 else { return true }
        for index in (u + 1)..<l where owners[stack[index]] != ownPID {
            return false
        }
        return true
    }

    var normalWindows: [TrackedWindow] {
        stack.enumerated().compactMap { order, id in
            guard layers[id] == 0, let pid = owners[id] else { return nil }
            return TrackedWindow(id: id, pid: pid, layer: 0, bounds: ownBounds[id] ?? .zero, order: order)
        }
    }

    func normalWindowsNow() -> [TrackedWindow] {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.enumerated().compactMap { order, entry in
            guard (entry[kCGWindowLayer as String] as? Int) == 0,
                  let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            return TrackedWindow(id: id, pid: pid, layer: 0, bounds: bounds, order: order,
                                 alpha: entry[kCGWindowAlpha as String] as? Double ?? 1)
        }
    }

    var isSliding: Bool { Date().timeIntervalSince(lastSlide) < 0.1 }

    private static func steadyBounds(of id: CGWindowID, shownAt shown: CGRect) -> CGRect {
        guard let steady = Desktops.frame(of: id), abs(steady.width - shown.width) <= 1, abs(steady.height - shown.height) <= 1,
              abs(steady.minX - shown.minX) > 1 || abs(steady.minY - shown.minY) > 1 else { return shown }
        return steady
    }

    func isOnScreen(_ id: CGWindowID) -> Bool {
        stackIndex[id] != nil
    }

    func isOnScreenNow(_ id: CGWindowID) -> Bool {
        guard let info = (CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]])?.first else {
            return false
        }
        return info[kCGWindowIsOnscreen as String] as? Bool ?? false
    }

    func hiddenWindows(of pids: Set<pid_t>) -> [TrackedWindow] {
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { entry in
            guard let id = entry[kCGWindowNumber as String] as? CGWindowID,
                  let pid = entry[kCGWindowOwnerPID as String] as? pid_t, pids.contains(pid),
                  (entry[kCGWindowLayer as String] as? Int ?? 0) == 0,
                  (entry[kCGWindowIsOnscreen as String] as? Bool ?? false) == false,
                  (entry[kCGWindowAlpha as String] as? Double ?? 1) > 0.01,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else { return nil }
            return TrackedWindow(id: id, pid: pid, layer: 0, bounds: bounds, order: 0)
        }
    }

    func windowsOnOtherDesktops(of pids: Set<pid_t>) -> [TrackedWindow] {
        hiddenWindows(of: pids).filter { window in
            window.bounds.width >= 40 && window.bounds.height >= 30
                && Desktops.isOrderedIn(window.id) && Desktops.hidden(holding: window.id) != nil
        }
    }

    func existingWindows(among ids: Set<CGWindowID>) -> Set<CGWindowID> {
        guard !ids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] else { return [] }
        var found = Set<CGWindowID>()
        for entry in list {
            if let id = entry[kCGWindowNumber as String] as? CGWindowID, ids.contains(id) { found.insert(id) }
        }
        return found
    }

    func exists(_ id: CGWindowID) -> Bool {
        guard let list = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] else {
            return false
        }
        return !list.isEmpty
    }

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

    func refresh() {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = (CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]]) ?? []

        var newWindows: [pid_t: [TrackedWindow]] = [:]
        var newStack: [CGWindowID] = []
        var newIndex: [CGWindowID: Int] = [:]
        var newOwners: [CGWindowID: pid_t] = [:]
        var newLayers: [CGWindowID: Int] = [:]
        var newOwnBounds: [CGWindowID: CGRect] = [:]
        var newOffsets: [CGWindowID: CGVector] = [:]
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
                  let shown = CGRect(dictionaryRepresentation: boundsDict),
                  shown.width >= 40, shown.height >= 30 else { continue }
            let bounds = Self.steadyBounds(of: id, shownAt: shown)
            if bounds != shown { newOffsets[id] = CGVector(dx: shown.minX - bounds.minX, dy: shown.minY - bounds.minY) }
            newWindows[host, default: []].append(
                TrackedWindow(id: id, pid: pid, layer: layer, bounds: bounds, shown: shown, order: order)
            )
        }
        if hosts.count > seenPIDs.count + 32 {
            hosts = hosts.filter { seenPIDs.contains($0.key) }
        }

        if newOffsets != slideOffsets { lastSlide = Date() }
        slideOffsets = newOffsets
        let changed = newWindows != windowsByPID || newStack != stack || newOwnBounds != ownBounds
        windowsByPID = newWindows
        stack = newStack
        stackIndex = newIndex
        owners = newOwners
        layers = newLayers
        ownBounds = newOwnBounds
        if changed { onChange?() }
    }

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

    static func visibleParts(of rect: CGRect, under covering: [CGRect]) -> [CGRect] {
        covering.reduce([rect]) { parts, cover in
            parts.flatMap { part -> [CGRect] in
                let hidden = part.intersection(cover)
                guard !hidden.isEmpty else { return [part] }
                return [
                    CGRect(x: part.minX, y: part.minY, width: part.width, height: hidden.minY - part.minY),
                    CGRect(x: part.minX, y: hidden.maxY, width: part.width, height: part.maxY - hidden.maxY),
                    CGRect(x: part.minX, y: hidden.minY, width: hidden.minX - part.minX, height: hidden.height),
                    CGRect(x: hidden.maxX, y: hidden.minY, width: part.maxX - hidden.maxX, height: hidden.height),
                ].filter { !$0.isEmpty }
            }
        }
    }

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
