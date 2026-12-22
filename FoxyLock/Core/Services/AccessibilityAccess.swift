import AppKit
import ApplicationServices

final class AccessibilityStatus: ObservableObject {
    static let shared = AccessibilityStatus()

    @Published private(set) var isTrusted = AXIsProcessTrusted()
    private var timer: Timer?

    private init() {}

    func start() {
        schedule()
    }

    func check() {
        let trusted = AXIsProcessTrusted()
        guard trusted != isTrusted else { return }
        isTrusted = trusted
        Log.app.info("Accessibility \(trusted ? "on" : "off", privacy: .public)")
        WindowTracker.shared.accessibilityChanged()
        CoverController.shared.sync()
        schedule()
    }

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

enum AccessibilityAccess {
    private static var asked = false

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
