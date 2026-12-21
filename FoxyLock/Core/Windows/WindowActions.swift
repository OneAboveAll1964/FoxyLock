import AppKit
import ApplicationServices

/// Finds, closes, moves and resizes other apps' windows through Accessibility.
enum WindowActions {
    /// Whether FoxyLock may manage other apps' windows.
    static var isAvailable: Bool { AXIsProcessTrusted() }

    /// The Accessibility element of the window of `pid` with these bounds
    /// (window server coordinates). Works while the app is hidden too.
    static func element(pid: pid_t, bounds: CGRect) -> AXUIElement? {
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

    /// The window's frame in window server coordinates.
    static func frame(of element: AXUIElement) -> CGRect? {
        guard let position = axValue(element, kAXPositionAttribute),
              let size = axValue(element, kAXSizeAttribute) else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// Where the window's close button is, from the window's top-left corner.
    static func closeButtonOffset(of element: AXUIElement) -> CGPoint? {
        guard let windowFrame = frame(of: element), let button = child(element, kAXCloseButtonAttribute),
              let buttonFrame = frame(of: button) else { return nil }
        // The button's Accessibility frame has a little padding around the drawn button.
        let inset = max(0, (buttonFrame.width - WindowControlsView.buttonSize) / 2)
        return CGPoint(x: buttonFrame.minX - windowFrame.minX + inset, y: buttonFrame.minY - windowFrame.minY + inset)
    }

    /// Whether the window's close and zoom buttons work, as macOS shows them.
    /// Some apps don't list their buttons while hidden; those count as working.
    static func buttonStates(of element: AXUIElement) -> (close: Bool, zoom: Bool) {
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

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private static func axValue(_ element: AXUIElement, _ attribute: String) -> AXValue? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        return (result as! AXValue)
    }

    private static func child(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(element, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return (result as! AXUIElement)
    }
}
