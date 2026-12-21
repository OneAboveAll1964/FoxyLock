import AppKit
import Combine

/// The menu bar icon and its menu.
final class StatusMenuController: NSObject, NSMenuDelegate {
    private var statusItem: NSStatusItem?
    private let menu = NSMenu()
    private var cancellables: Set<AnyCancellable> = []
    private var pendingIconUpdate = false

    private let engine = LockEngine.shared
    private let store = SettingsStore.shared

    func start() {
        menu.delegate = self
        menu.autoenablesItems = false

        store.$settings
            .map(\.showMenuBarIcon)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] visible in self?.setVisible(visible) }
            .store(in: &cancellables)

        Publishers.Merge3(
            engine.$sessions.map { _ in () },
            engine.$runningPIDs.map { _ in () },
            store.$settings.map { _ in () }
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in self?.updateIcon() }
        .store(in: &cancellables)
    }

    private func setVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.menu = menu
            item.button?.toolTip = "FoxyLock"
            item.behavior = []
            statusItem = item
            updateIcon()
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        if !engine.isProtectionActive {
            button.image = MenuBarIcon.image(description: "FoxyLock, protection paused or off")
        } else if engine.hasUnlockedApps {
            button.image = MenuBarIcon.image(showsDot: true, description: "FoxyLock, apps unlocked")
        } else {
            button.image = MenuBarIcon.image(description: "FoxyLock, apps locked")
        }
        // Dimmed like any menu bar item that's turned off.
        button.appearsDisabled = !engine.isProtectionActive
    }

    // MARK: Menu

    /// Opens the menu from a shortcut: under the fox when it's in the menu
    /// bar, otherwise where the pointer is, since the notch or a full menu
    /// bar can hide the fox.
    func showMenu() {
        if let button = statusItem?.button, let window = button.window,
           window.occlusionState.contains(.visible),
           NSScreen.screens.contains(where: { $0.frame.intersects(window.frame) }) {
            button.performClick(nil)
            return
        }
        let previous = NSWorkspace.shared.frontmostApplication
        NSApp.activate(ignoringOtherApps: true)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        // Give focus back unless the chosen item opened a FoxyLock window.
        DispatchQueue.main.async {
            guard NSApp.isActive, NSApp.keyWindow == nil,
                  let previous, previous != NSRunningApplication.current, !previous.isTerminated else { return }
            NSApp.yieldActivation(to: previous)
            previous.activate(options: [])
        }
    }

    private func showShortcut(_ action: ShortcutAction, on item: NSMenuItem) {
        guard let combo = store.settings.shortcut(for: action), let key = combo.menuKeyEquivalent else { return }
        item.keyEquivalent = key
        item.keyEquivalentModifierMask = combo.flags
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let settings = store.settings

        menu.addItem(header(statusTitle(settings)))

        let lockAll = item("Lock All Apps", symbol: "lock.fill", action: #selector(lockAll))
        showShortcut(.lockAll, on: lockAll)
        lockAll.isEnabled = engine.hasUnlockedApps
        menu.addItem(lockAll)

        if let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
           engine.sessions[front] != nil, let app = store.app(front) {
            let lockFront = item("Lock \(app.name)", symbol: "lock", action: #selector(lockFrontmost))
            showShortcut(.lockCurrentApp, on: lockFront)
            menu.addItem(lockFront)
        }

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Protected Apps"))
        if store.apps.isEmpty {
            menu.addItem(item("Add Apps…", symbol: "plus", action: #selector(addApps)))
        } else {
            for app in store.apps {
                menu.addItem(appItem(app))
            }
        }

        menu.addItem(.separator())
        if settings.isPaused() {
            menu.addItem(item("Resume Protection", symbol: "play.fill", action: #selector(resume)))
        } else if settings.isProtectionEnabled {
            let pause = item("Pause Protection", symbol: "pause.fill", action: nil)
            pause.submenu = pauseMenu()
            menu.addItem(pause)
        } else {
            menu.addItem(item("Turn Protection On", symbol: "checkmark.shield", action: #selector(turnOn)))
        }

        menu.addItem(.separator())
        let settingsItem = item("Settings…", symbol: "gearshape", action: #selector(openSettings))
        settingsItem.keyEquivalent = ","
        menu.addItem(settingsItem)
        menu.addItem(item("About FoxyLock", symbol: "info.circle", action: #selector(showAbout)))
        menu.addItem(.separator())
        let quit = item("Quit FoxyLock", symbol: nil, action: #selector(quit))
        quit.keyEquivalent = "q"
        menu.addItem(quit)
    }

    private func statusTitle(_ settings: AppSettings) -> String {
        if !settings.isProtectionEnabled { return "Protection Is Off" }
        if let until = settings.pausedUntil, until > Date() {
            return until == .distantFuture ? "Paused" : "Paused Until \(until.shortRelativeDescription)"
        }
        let locked = engine.lockedRunningIDs.count
        let unlocked = engine.sessions.count
        switch (locked, unlocked) {
        case (0, 0): return "FoxyLock Is On"
        case (_, 0): return locked == 1 ? "1 App Locked" : "\(locked) Apps Locked"
        case (0, _): return unlocked == 1 ? "1 App Unlocked" : "\(unlocked) Apps Unlocked"
        default: return "\(locked) Locked, \(unlocked) Unlocked"
        }
    }

    private func appItem(_ app: ProtectedApp) -> NSMenuItem {
        let item = NSMenuItem(title: app.name, action: #selector(appClicked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = app.bundleIdentifier
        let icon = AppIcons.icon(for: app)
        icon.size = NSSize(width: 16, height: 16)
        item.image = icon
        // macOS 27 hides menu images unless asked; app icons tell the apps apart.
        if #available(macOS 27, *) {
            item.preferredImageVisibility = .visible
        }

        let badge: String
        switch engine.state(for: app.bundleIdentifier) {
        case .locked: badge = "Locked"
        case .unlocked: badge = "Unlocked"
        case .notRunning: badge = "Not Open"
        case .disabled: badge = "Off"
        case .paused: badge = "Paused"
        case .protectionOff: badge = "Off"
        }
        item.badge = NSMenuItemBadge(string: badge)
        item.toolTip = tooltip(for: app)
        return item
    }

    private func tooltip(for app: ProtectedApp) -> String {
        switch engine.state(for: app.bundleIdentifier) {
        case .locked: return "Click to unlock \(app.name)"
        case .unlocked: return "Click to lock \(app.name)"
        case .notRunning: return "Click to open \(app.name)"
        default: return app.name
        }
    }

    private func pauseMenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let choices: [(String, TimeInterval)] = [
            ("For 5 Minutes", 5 * 60),
            ("For 15 Minutes", 15 * 60),
            ("For 1 Hour", 60 * 60),
            ("For 4 Hours", 4 * 60 * 60),
        ]
        for (title, interval) in choices {
            let item = NSMenuItem(title: title, action: #selector(pauseFor(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = interval
            submenu.addItem(item)
        }
        let tomorrow = NSMenuItem(title: "Until Tomorrow", action: #selector(pauseUntilTomorrow), keyEquivalent: "")
        tomorrow.target = self
        submenu.addItem(tomorrow)
        submenu.addItem(.separator())
        let forever = NSMenuItem(title: "Until I Resume", action: #selector(pauseIndefinitely), keyEquivalent: "")
        forever.target = self
        submenu.addItem(forever)
        return submenu
    }

    private func header(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func item(_ title: String, symbol: String?, action: Selector?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        if let symbol {
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return item
    }

    // MARK: Actions

    @objc private func lockAll() {
        engine.lockAll()
    }

    @objc private func lockFrontmost() {
        engine.lockFrontmost()
    }

    @objc private func appClicked(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        switch engine.state(for: id) {
        case .unlocked:
            engine.lock(id, reason: .lockApp)
        case .locked:
            engine.runningApplications(for: id).first?.activate(options: [])
        case .notRunning:
            if let path = store.app(id)?.path, !path.isEmpty {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        default:
            AppDelegate.shared?.showSettings(app: id)
        }
    }

    @objc private func addApps() {
        AppDelegate.shared?.showSettings(addingApps: true)
    }

    @objc private func pauseFor(_ sender: NSMenuItem) {
        guard let interval = sender.representedObject as? TimeInterval else { return }
        AppDelegate.shared?.pause(until: Date().addingTimeInterval(interval))
    }

    @objc private func pauseUntilTomorrow() {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: start) ?? Date().addingTimeInterval(86_400)
        AppDelegate.shared?.pause(until: tomorrow)
    }

    @objc private func pauseIndefinitely() {
        AppDelegate.shared?.pause(until: .distantFuture)
    }

    @objc private func resume() {
        engine.resume()
    }

    @objc private func turnOn() {
        engine.setProtectionEnabled(true)
    }

    @objc private func openSettings() {
        AppDelegate.shared?.showSettings()
    }

    @objc private func showAbout() {
        AppDelegate.shared?.showAbout()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
