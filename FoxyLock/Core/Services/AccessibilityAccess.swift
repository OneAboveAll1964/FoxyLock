import AppKit
import ApplicationServices

/// Whether macOS lets FoxyLock use Accessibility. System Settings changes it
/// without telling the app, so FoxyLock checks every few seconds and starts
/// using it the moment you allow it.
final class AccessibilityStatus: ObservableObject {
    static let shared = AccessibilityStatus()

    @Published private(set) var isTrusted = AXIsProcessTrusted()
    private var timer: Timer?

    private init() {}

    func start() {
        schedule()
    }

    /// Checks now, such as when a pane that shows the status appears.
    func check() {
        let trusted = AXIsProcessTrusted()
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        Log.app.info("Accessibility \(trusted ? "on" : "off", privacy: .public)")
        WindowTracker.shared.accessibilityChanged()
        CoverController.shared.sync()
        schedule()
    }

    /// Every 2 seconds while it's off, so allowing it shows at once; every 10 while it's on.
    private func schedule() {
        timer?.invalidate()
        let timer = Timer(timeInterval: isTrusted ? 10 : 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        timer.tolerance = isTrusted ? 2 : 0.5
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
