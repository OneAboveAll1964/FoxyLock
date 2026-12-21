import AppKit
import SwiftUI

/// The panes of the Settings window.
enum SettingsPane: String, CaseIterable, Identifiable, Hashable {
    case general
    case apps
    case locking
    case unlocking
    case appearance
    case shortcuts
    case watch
    case activity
    case about

    var id: String { rawValue }
}

/// Opens and closes FoxyLock's own windows. FoxyLock shows a Dock icon and a
/// menu bar while one of them is open, and goes back to the menu bar after.
final class WindowCoordinator: NSObject, NSWindowDelegate {
    static let shared = WindowCoordinator()

    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    let navigation = SettingsNavigation()

    func showSettings(pane: SettingsPane? = nil, app: String? = nil, addingApps: Bool = false) {
        if let pane { navigation.selection = pane }
        if let app {
            navigation.selection = .apps
            navigation.appPath = [app]
        }
        if addingApps {
            navigation.selection = .apps
            navigation.isAddingApps = true
        }
        let window = settingsWindow ?? makeSettingsWindow()
        settingsWindow = window
        present(window)
    }

    func showOnboarding() {
        let window = onboardingWindow ?? makeOnboardingWindow()
        onboardingWindow = window
        present(window)
    }

    func closeOnboarding() {
        onboardingWindow?.close()
    }

    private func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    private func makeSettingsWindow() -> NSWindow {
        let controller = NSHostingController(rootView: SettingsView(navigation: navigation))
        let window = NSWindow(contentViewController: controller)
        window.title = "FoxyLock Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.setContentSize(NSSize(width: 760, height: 560))
        window.contentMinSize = NSSize(width: 680, height: 460)
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("FoxyLockSettings")
        window.delegate = self
        if !window.setFrameUsingName("FoxyLockSettings") { window.center() }
        return window
    }

    private func makeOnboardingWindow() -> NSWindow {
        let controller = NSHostingController(rootView: OnboardingView())
        let window = NSWindow(contentViewController: controller)
        window.title = "Welcome to FoxyLock"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window === onboardingWindow {
            onboardingWindow = nil
        }
        DispatchQueue.main.async { [weak self] in
            self?.returnToMenuBarIfDone()
        }
    }

    private func returnToMenuBarIfDone() {
        let open = [settingsWindow, onboardingWindow].contains { $0?.isVisible == true }
        if !open { NSApp.setActivationPolicy(.accessory) }
    }
}

/// The selected Settings pane, shared so other parts of FoxyLock can open a pane.
final class SettingsNavigation: ObservableObject {
    @Published var selection: SettingsPane? = .general {
        didSet { if selection != .apps { appPath = [] } }
    }
    /// The app pages open in Apps, by bundle ID.
    @Published var appPath: [String] = []
    @Published var isAddingApps = false
}
