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
        usedShortcut()
    }

    func usedShortcut() {
        leftAt = 0
    }

    var timeSinceInput: TimeInterval { now - max(typedAt, leftAt) }

    var wentElsewhere: Bool {
        now - leftAt < 1 || isClickingElsewhere
            || !NSEvent.modifierFlags.intersection(Self.shortcutKeys).subtracting(heldKeys).isEmpty
    }

    func clickElsewhere(within seconds: TimeInterval) -> CGPoint? {
        if isClickingElsewhere { return CGEvent(source: nil)?.location }
        return lastClickElsewhere.flatMap { now - $0.time < seconds ? $0.location : nil }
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
        heldKeys = keys
    }

    private func noteClickElsewhere(_ event: NSEvent) {
        lastClickElsewhere = event.cgEvent.map { ($0.location, event.timestamp) }
        if event.timestamp > tookFrontAt { leftAt = event.timestamp }
    }
}
