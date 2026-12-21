import AppKit

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static var shared: AppDelegate?

    private let statusMenu = StatusMenuController()

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        shared = delegate
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    // MARK: Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusMenu.start()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Commands

    func showSettings(pane: SettingsPane? = nil, app: String? = nil, addingApps: Bool = false) {
        Task {
            let required = SettingsStore.shared.settings.requireAuthForSettings
                && SettingsStore.shared.settings.hasCompletedOnboarding
            guard await AuthGate.shared.authorize("open FoxyLock settings", required: required) else { return }
            WindowCoordinator.shared.showSettings(pane: pane, app: app, addingApps: addingApps)
            ActivityLog.shared.record(ActivityEvent(kind: .settingsOpened))
        }
    }

    func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let small = NSFont.systemFont(ofSize: NSFont.smallSystemFontSize)
        let credits = NSMutableAttributedString(
            string: "A full-featured app locker for your Mac.\nWorks entirely offline: nothing leaves this Mac.\n\nMade by ",
            attributes: [.font: small, .foregroundColor: NSColor.secondaryLabelColor]
        )
        credits.append(NSAttributedString(string: "OneAboveAll1964", attributes: [.font: small, .link: AboutPane.authorURL]))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        credits.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: credits.length))
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    func pause(until date: Date) {
        Task {
            let required = SettingsStore.shared.settings.requireAuthToPause
            guard await AuthGate.shared.authorize("pause FoxyLock", required: required) else { return }
            LockEngine.shared.pause(until: date)
        }
    }

    func togglePause() {
        if SettingsStore.shared.settings.isPaused() {
            LockEngine.shared.resume()
        } else {
            pause(until: Date().addingTimeInterval(15 * 60))
        }
    }
}
