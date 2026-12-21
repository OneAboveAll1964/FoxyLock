import AppKit
import ApplicationServices

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static var shared: AppDelegate?

    private let statusMenu = StatusMenuController()
    private var allowTermination = false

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
        guard !handOffToRunningCopy() else { return }

        buildMainMenu()
        Notifier.shared.start()

        let covers = CoverController.shared
        let engine = LockEngine.shared
        covers.start()
        WindowTracker.shared.onChange = {
            covers.sync()
            engine.windowsChanged()
        }
        engine.onChange = { covers.update() }
        engine.start()
        covers.update()

        statusMenu.start()
        AccessibilityStatus.shared.start()
        WatchProximity.shared.onMovedAway = { LockEngine.shared.watchMovedAway() }
        WatchProximity.shared.start()
        Shortcuts.shared.start(handlers: [
            .lockAll: { LockEngine.shared.lockAll() },
            .lockCurrentApp: { if !LockEngine.shared.lockFrontmost() { NSSound.beep() } },
            .togglePause: { [weak self] in self?.togglePause() },
            .showMenu: { [weak self] in self?.statusMenu.showMenu() },
            .openSettings: { [weak self] in self?.showSettings() },
        ])

        if !SettingsStore.shared.settings.hasCompletedOnboarding {
            WindowCoordinator.shared.showOnboarding()
        }
        Log.app.info("FoxyLock started, Accessibility \(AXIsProcessTrusted() ? "on" : "off", privacy: .public)")
    }

    /// Leaves it to a copy of FoxyLock that is already running.
    private func handOffToRunningCopy() -> Bool {
        let me = NSRunningApplication.current
        guard let id = Bundle.main.bundleIdentifier else { return false }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != me.processIdentifier && !$0.isTerminated }
        guard let other = others.first else { return false }
        Log.app.info("Another FoxyLock is running; showing its settings instead")
        if let url = other.bundleURL {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
        allowTermination = true
        DispatchQueue.main.async { exit(0) }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Quitting

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowTermination || isSystemQuit || !SettingsStore.shared.settings.requireAuthToQuit {
            return .terminateNow
        }
        Task {
            let allowed = await AuthGate.shared.authorize("quit FoxyLock and stop protecting your apps")
            if allowed {
                allowTermination = true
            } else {
                ActivityLog.shared.record(ActivityEvent(kind: .quitBlocked))
            }
            NSApp.reply(toApplicationShouldTerminate: allowed)
        }
        return .terminateLater
    }

    /// Logging out, restarting or shutting down never waits for FoxyLock.
    private var isSystemQuit: Bool {
        if LockEngine.shared.systemEvents.isPoweringOff { return true }
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let reason = event.attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue else {
            return false
        }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAEShowShutdownDialog,
                kAERestart, kAEShutDown].contains(reason)
    }

    func applicationWillTerminate(_ notification: Notification) {
        CoverController.shared.releaseHiddenApps()
        ActivityLog.shared.flush()
        Log.app.info("FoxyLock quit")
    }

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

    // MARK: Main menu

    private func buildMainMenu() {
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About FoxyLock", action: #selector(showAboutAction), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(showSettingsAction), keyEquivalent: ",")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide FoxyLock", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit FoxyLock", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        main.addItem(submenuItem(appMenu))

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        main.addItem(submenuItem(editMenu))

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        main.addItem(submenuItem(windowMenu))
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = main
    }

    private func submenuItem(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    @objc private func showAboutAction() { showAbout() }
    @objc private func showSettingsAction() { showSettings() }
}
