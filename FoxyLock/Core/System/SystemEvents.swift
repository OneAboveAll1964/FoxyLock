import AppKit
import CoreGraphics

/// Mac-wide moments that can lock apps.
nonisolated enum SystemEvent: Sendable {
    case willSleep
    case didWake
    case screenLocked
    case screenUnlocked
    case screenSaverStarted
    case displaysSlept
    case displaysWoke
    case sessionResigned
    case sessionActivated
    case willPowerOff
}

/// Reports sleep, screen lock, the screen saver, display sleep, fast user
/// switching and shutdown.
final class SystemEventMonitor {
    var onEvent: ((SystemEvent) -> Void)?

    /// The Mac is logging out, restarting or shutting down.
    private(set) var isPoweringOff = false
    private(set) var isScreenLocked = false

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    func start() {
        guard tokens.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        add(workspace, NSWorkspace.willSleepNotification, .willSleep)
        add(workspace, NSWorkspace.didWakeNotification, .didWake)
        add(workspace, NSWorkspace.screensDidSleepNotification, .displaysSlept)
        add(workspace, NSWorkspace.screensDidWakeNotification, .displaysWoke)
        add(workspace, NSWorkspace.sessionDidResignActiveNotification, .sessionResigned)
        add(workspace, NSWorkspace.sessionDidBecomeActiveNotification, .sessionActivated)
        add(workspace, NSWorkspace.willPowerOffNotification, .willPowerOff)

        let distributed = DistributedNotificationCenter.default()
        add(distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked)
        add(distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenUnlocked)
        add(distributed, Notification.Name("com.apple.screensaver.didstart"), .screenSaverStarted)
    }

    func stop() {
        for (center, token) in tokens { center.removeObserver(token) }
        tokens.removeAll()
    }

    private func add(_ center: NotificationCenter, _ name: Notification.Name, _ event: SystemEvent) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        tokens.append((center, token))
    }

    private func handle(_ event: SystemEvent) {
        switch event {
        case .willPowerOff: isPoweringOff = true
        case .screenLocked: isScreenLocked = true
        case .screenUnlocked: isScreenLocked = false
        default: break
        }
        Log.engine.info("System event: \(String(describing: event), privacy: .public)")
        onEvent?(event)
    }
}

/// How long the Mac has gone without keyboard, mouse or trackpad input.
nonisolated enum IdleMonitor {
    private static let anyInput = CGEventType(rawValue: ~0) ?? .mouseMoved

    static var secondsSinceLastInput: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
    }
}
