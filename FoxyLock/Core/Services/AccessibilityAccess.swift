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

/// Asks macOS for Accessibility access.
///
/// macOS ties the permission to the signature of the copy it was given to.
/// Releases from 1.0.3 on share one signature, so it carries over to updates,
/// but a copy signed differently (an older release, or one built from source)
/// can stay listed as switched on while macOS doesn't count it for this copy.
/// Asking clears that leftover entry first, so macOS asks afresh and the switch
/// you turn on is the one that counts.
enum AccessibilityAccess {
    private static var asked = false

    /// The first time, clears FoxyLock's entry and lets macOS ask; after that,
    /// opens the Accessibility list in System Settings.
    static func request() {
        guard !AXIsProcessTrusted() else { return }
        if asked {
            SystemSettingsLink.accessibility()
            return
        }
        asked = true
        let bundleID = Bundle.main.bundleIdentifier ?? "io.github.OneAboveAll1964.FoxyLock"
        Task {
            await Task.detached(priority: .userInitiated) { resetEntry(for: bundleID) }.value
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        }
    }

    /// Removes FoxyLock's entry from the Accessibility list with Apple's tccutil.
    private nonisolated static func resetEntry(for bundleID: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", bundleID]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            Log.app.info("Cleared FoxyLock's Accessibility entry (tccutil exit \(process.terminationStatus, privacy: .public))")
        } catch {
            Log.app.error("Couldn't clear FoxyLock's Accessibility entry: \(error.localizedDescription, privacy: .public)")
        }
    }
}
