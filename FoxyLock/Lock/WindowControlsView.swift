import AppKit

/// The close, minimize and zoom buttons of a lock screen. macOS draws them,
/// so they look and behave like the buttons of any window, symbols on
/// hover included.
final class WindowControlsView: NSView {
    static let buttonSize: CGFloat = 14
    /// Where macOS puts the buttons of a window with a toolbar.
    static let standardOffset = CGPoint(x: 19, y: 19)

    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onZoom: (() -> Void)?

    private let buttons: [NSButton]
    private var isHovering = false {
        didSet {
            guard isHovering != oldValue else { return }
            buttons.forEach { $0.needsDisplay = true }
        }
    }

    init() {
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap {
            NSWindow.standardWindowButton($0, for: style)
        }
        super.init(frame: .zero)
        let spacing = Self.buttonSize + 9
        for (index, button) in buttons.enumerated() {
            button.setFrameOrigin(NSPoint(x: CGFloat(index) * spacing, y: 0))
            button.target = self
            button.action = #selector(pressed(_:))
            button.tag = index
            button.isEnabled = true
            addSubview(button)
        }
        buttons[safe: 0]?.toolTip = "Close Window"
        buttons[safe: 1]?.toolTip = "Hide"
        buttons[safe: 2]?.toolTip = "Zoom"
        setFrameSize(NSSize(width: buttons.last?.frame.maxX ?? 0, height: buttons.first?.frame.height ?? Self.buttonSize))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// Greys out the buttons the window itself has turned off.
    func setEnabled(close: Bool, zoom: Bool) {
        buttons[safe: 0]?.isEnabled = close
        buttons[safe: 2]?.isEnabled = zoom
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    /// Window buttons ask their superview whether to show their symbols.
    @objc func _mouseInGroup(_ button: NSButton) -> Bool { isHovering }

    @objc private func pressed(_ sender: NSButton) {
        switch sender.tag {
        case 0: onClose?()
        case 1: onMinimize?()
        default: onZoom?()
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func run() { handler() }
}
