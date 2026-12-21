import AppKit
import ApplicationServices

/// Finds, closes, moves and resizes other apps' windows through Accessibility.
enum WindowActions {
    /// Whether FoxyLock may manage other apps' windows.
    nonisolated static var isAvailable: Bool { AXIsProcessTrusted() }

    /// The Accessibility element of the window of `pid` with these bounds
    /// (window server coordinates). Works while the app is hidden too.
    nonisolated static func element(pid: pid_t, bounds: CGRect) -> AXUIElement? {
        guard isAvailable else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        var best: (element: AXUIElement, distance: CGFloat)?
        for window in windows {
            guard let frame = frame(of: window) else { continue }
            let distance = abs(frame.minX - bounds.minX) + abs(frame.minY - bounds.minY)
                + abs(frame.width - bounds.width) + abs(frame.height - bounds.height)
            if distance < (best?.distance ?? 8) { best = (window, distance) }
        }
        return best?.element
    }

    /// A window that shows when its app comes forward: open, and not minimized.
    nonisolated struct ListedWindow: Sendable {
        let id: CGWindowID?
        let frame: CGRect?
    }

    /// The windows of `pid` that show when the app comes forward, also while
    /// it's hidden. An app can keep a window it closed, which the window
    /// server still lists; Accessibility doesn't. `nil` when it can't tell.
    /// Ask off the main thread: an app that's busy can take a while to answer.
    nonisolated static func listedWindows(pid: pid_t) -> [ListedWindow]? {
        guard isAvailable else { return nil }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return windows.compactMap { window in
            AXUIElementSetMessagingTimeout(window, 0.15)
            if (value(window, kAXMinimizedAttribute) as? Bool) == true { return nil }
            return ListedWindow(id: windowID(of: window), frame: frame(of: window))
        }
    }

    /// The window server's number for the window.
    nonisolated static func windowID(of element: AXUIElement) -> CGWindowID? {
        guard let getWindow else { return nil }
        var id: CGWindowID = 0
        return getWindow(element, &id) == .success && id != 0 ? id : nil
    }

    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

    /// macOS's own lookup from a window's Accessibility element to its number,
    /// which it has had for years but doesn't publish.
    private nonisolated static let getWindow: GetWindow? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "_AXUIElementGetWindow") else { return nil }
        return unsafeBitCast(symbol, to: GetWindow.self)
    }()

    /// The window's frame in window server coordinates.
    nonisolated static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = axValue(element, kAXPositionAttribute),
              let size = axValue(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// What a lock screen needs to draw its window's buttons where the window has them.
    nonisolated struct ButtonLayout: Sendable {
        /// Where the close button is, from the window's top-left corner.
        let closeOffset: CGPoint?
        let canClose: Bool
        let canZoom: Bool
    }

    /// The buttons of the window of `pid` with these bounds, drawn `buttonSize`
    /// points wide. Ask off the main thread: an app that's busy, such as one
    /// opening a window, can take a while to answer.
    nonisolated static func buttonLayout(pid: pid_t, bounds: CGRect, buttonSize: CGFloat) -> ButtonLayout? {
        guard let element = element(pid: pid, bounds: bounds) else { return nil }
        let states = buttonStates(of: element)
        return ButtonLayout(closeOffset: closeButtonOffset(of: element, buttonSize: buttonSize),
                            canClose: states.close, canZoom: states.zoom)
    }

    /// Where the window's close button is, from the window's top-left corner.
    private nonisolated static func closeButtonOffset(of element: AXUIElement, buttonSize: CGFloat) -> CGPoint? {
        guard let windowFrame = frame(of: element), let button = child(element, kAXCloseButtonAttribute),
              let buttonFrame = frame(of: button) else { return nil }
        // The button's Accessibility frame has a little padding around the drawn button.
        let inset = max(0, (buttonFrame.width - buttonSize) / 2)
        return CGPoint(x: buttonFrame.minX - windowFrame.minX + inset, y: buttonFrame.minY - windowFrame.minY + inset)
    }

    /// Whether the window's close and zoom buttons work, as macOS shows them.
    /// Some apps don't list their buttons while hidden; those count as working.
    private nonisolated static func buttonStates(of element: AXUIElement) -> (close: Bool, zoom: Bool) {
        func enabled(_ attribute: String) -> Bool {
            guard let button = child(element, attribute) else { return true }
            return (value(button, kAXEnabledAttribute) as? Bool) ?? true
        }
        return (enabled(kAXCloseButtonAttribute), enabled(kAXZoomButtonAttribute))
    }

    /// Presses the window's close button; `false` if it has none.
    @discardableResult
    static func close(_ element: AXUIElement) -> Bool {
        guard let button = child(element, kAXCloseButtonAttribute) else { return false }
        return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
    }

    static func move(_ element: AXUIElement, to origin: CGPoint) {
        var point = origin
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    /// Moves and resizes the window; the position is set again in case the
    /// app moved the window while resizing it.
    static func setFrame(_ element: AXUIElement, to frame: CGRect) {
        move(element, to: frame.origin)
        var size = frame.size
        if let value = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        }
        move(element, to: frame.origin)
    }

    private nonisolated static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private nonisolated static func axValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        return (result as! AXValue)
    }

    private nonisolated static func child(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
}
