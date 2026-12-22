import AppKit
import SwiftUI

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

    func bringBack() -> Bool {
        guard let window = onboardingWindow ?? settingsWindow, window.isVisible || window === onboardingWindow else { return false }
        present(window)
        return true
    }

    func stayHidden() {
        guard NSApp.isHidden else { return }
        [settingsWindow, onboardingWindow].forEach { $0?.orderOut(nil) }
        NSApp.unhideWithoutActivation()
        returnToMenuBarIfDone()
    }

    private func present(_ window: NSWindow) {
        guard NSApp.activationPolicy() != .regular else {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        CoverController.shared.keepOrder {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        }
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
        if window === settingsWindow {
            navigation.clearHistory()
        }
        DispatchQueue.main.async { [weak self] in
            self?.returnToMenuBarIfDone()
        }
    }

    private func returnToMenuBarIfDone() {
        let open = [settingsWindow, onboardingWindow].contains { $0?.isVisible == true || $0?.isMiniaturized == true }
        if !open { NSApp.setActivationPolicy(.accessory) }
    }
}

final class SettingsNavigation: ObservableObject {
    @Published var selection: SettingsPane? = .general {
        didSet {
            if selection != .apps { appPath = [] }
            placeChanged()
        }
    }
    @Published var appPath: [String] = [] {
        didSet { placeChanged() }
    }
    @Published var isAddingApps = false

    struct Place: Equatable {
        var pane: SettingsPane
        var appPath: [String]
    }

    @Published private(set) var backStack: [Place] = []
    @Published private(set) var forwardStack: [Place] = []
    private var lastPlace = Place(pane: .general, appPath: [])
    private var isRestoring = false

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func goBack() {
        guard let place = backStack.popLast() else { return }
        forwardStack.append(lastPlace)
        restore(place)
    }

    func goForward() {
        guard let place = forwardStack.popLast() else { return }
        backStack.append(lastPlace)
        restore(place)
    }

    func clearHistory() {
        backStack.removeAll()
        forwardStack.removeAll()
    }

    private var currentPlace: Place {
        let pane = selection ?? .general
        return Place(pane: pane, appPath: pane == .apps ? appPath : [])
    }

    private func placeChanged() {
        let place = currentPlace
        guard place != lastPlace else { return }
        if !isRestoring {
            backStack.append(lastPlace)
            if backStack.count > 100 { backStack.removeFirst() }
            forwardStack.removeAll()
        }
        lastPlace = place
    }

    private func restore(_ place: Place) {
        isRestoring = true
        selection = place.pane
        appPath = place.appPath
        isRestoring = false
        lastPlace = currentPlace
    }
}
