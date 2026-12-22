import AppKit

@MainActor
final class InputWatcher {
    static let shared = InputWatcher()

    private var monitors: [Any] = []
    private var tookFrontAt: TimeInterval = 0
    private var typedAt: TimeInterval = 0
    private var leftAt: TimeInterval = 0
    private var heldKeys: NSEvent.ModifierFlags = []
    private var heldButtons = 0
    private var lastClickElsewhere: (location: CGPoint, time: TimeInterval)?
    private var dockWindowsAtCommand: Int?
    private var switcherShownAt: TimeInterval?
    private var tappedCommandAt: TimeInterval = 0

    private static let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    private static let shortcutKeys: NSEvent.ModifierFlags = [.command, .control, .option, .function]

    private init() {}

    func start() {
        guard monitors.isEmpty else { return }
        let own = NSEvent.addLocalMonitorForEvents(matching: Self.clicks.union([.keyDown, .flagsChanged])) { [weak self] event in
            MainActor.assumeIsolated { self?.note(event) }
            return event
        }
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: Self.clicks) { [weak self] event in
            MainActor.assumeIsolated { self?.noteClickElsewhere(event) }
        }
        monitors = [own, elsewhere].compactMap { $0 }
    }

    func tookFront() {
        tookFrontAt = now
        heldKeys = NSEvent.modifierFlags.intersection(Self.shortcutKeys)
        heldButtons = NSEvent.pressedMouseButtons
        tappedCommandAt = 0
        usedShortcut()
    }

    func usedShortcut() {
        leftAt = 0
        dockWindowsAtCommand = nil
    }

    var timeSinceInput: TimeInterval { now - max(typedAt, leftAt) }

    var wentElsewhere: Bool {
        now - leftAt < 1 || isClickingElsewhere
            || !NSEvent.modifierFlags.intersection(Self.shortcutKeys).subtracting(heldKeys).isEmpty
    }

    var justTappedCommand: Bool {
        if now - tappedCommandAt < 0.3 { return true }
        return NSEvent.modifierFlags.isDisjoint(with: Self.shortcutKeys) && isQuickTap
    }

    func clickElsewhere(within seconds: TimeInterval) -> CGPoint? {
        if isClickingElsewhere { return CGEvent(source: nil)?.location }
        return lastClickElsewhere.flatMap { now - $0.time < seconds ? $0.location : nil }
    }

    func wasElsewhere(within seconds: TimeInterval) -> Bool {
        let lastKey = now - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        let typedElsewhereAt = lastKey > typedAt + 0.2 ? lastKey : 0
        let lastElsewhere = max(typedElsewhereAt, lastClickElsewhere?.time ?? 0)
        return lastElsewhere > typedAt && now - lastElsewhere < seconds
    }

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private var isClickingElsewhere: Bool {
        guard NSEvent.pressedMouseButtons & ~heldButtons != 0 else { return false }
        let window = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0)
        return NSApp.window(withWindowNumber: window) == nil
    }

    private func note(_ event: NSEvent) {
        switch event.type {
        case .keyDown:
            typedAt = now
            usedShortcut()
        case .flagsChanged:
            noteKeys(event.modifierFlags.intersection(Self.shortcutKeys))
        default:
            leftAt = 0
        }
    }

    private func noteKeys(_ keys: NSEvent.ModifierFlags) {
        if leftAt > 0 || !keys.subtracting(heldKeys).isEmpty { leftAt = now }
        if keys == .command, heldKeys.isEmpty {
            dockWindowsAtCommand = Self.dockWindowCount()
            switcherShownAt = nil
            watchForSwitcher()
        } else {
            if keys.isEmpty, isQuickTap { tappedCommandAt = now }
            dockWindowsAtCommand = nil
        }
        heldKeys = keys
    }

    private var isQuickTap: Bool {
        guard dockWindowsAtCommand != nil else { return false }
        return switcherShownAt.map { now - $0 < 0.5 } ?? true
    }

    private func watchForSwitcher() {
        guard let before = dockWindowsAtCommand, switcherShownAt == nil,
              NSEvent.modifierFlags.contains(.command) else { return }
        if Self.dockWindowCount() > before {
            switcherShownAt = now
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            MainActor.assumeIsolated { self?.watchForSwitcher() }
        }
    }

    private func noteClickElsewhere(_ event: NSEvent) {
        lastClickElsewhere = event.cgEvent.map { ($0.location, event.timestamp) }
        if event.timestamp > tookFrontAt { leftAt = event.timestamp }
    }

    private static func dockWindowCount() -> Int {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return list.filter { $0[kCGWindowOwnerName as String] as? String == "Dock" }.count
    }
}
