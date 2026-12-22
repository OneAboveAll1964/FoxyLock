import AppKit

final class WindowControlsView: NSView {
    static let buttonSize: CGFloat = TrafficLight.isGlass ? 14 : 12
    static let standardOffset = TrafficLight.isGlass ? CGPoint(x: 19, y: 19) : CGPoint(x: 20, y: 20)
    private static let spacing: CGFloat = TrafficLight.isGlass ? 23 : 20

    var onClose: (() -> Void)?
    var onMinimize: (() -> Void)?
    var onZoom: (() -> Void)?

    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            buttons.forEach { $0.isActive = isActive }
        }
    }

    private let buttons = TrafficLight.allCases.map { TrafficLightButton($0) }
    private(set) var isHovering = false {
        didSet {
            guard isHovering != oldValue else { return }
            buttons.forEach { $0.showsGlyph = isHovering }
        }
    }

    init() {
        super.init(frame: .zero)
        for (index, button) in buttons.enumerated() {
            button.frame = NSRect(x: CGFloat(index) * Self.spacing, y: 0, width: Self.buttonSize, height: Self.buttonSize)
            button.target = self
            button.action = #selector(pressed(_:))
            addSubview(button)
        }
        setFrameSize(NSSize(width: buttons.last?.frame.maxX ?? 0, height: Self.buttonSize))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setEnabled(close: Bool, zoom: Bool) {
        button(.close)?.isEnabled = close
        button(.zoom)?.isEnabled = zoom
    }

    func endHoverIfMouseLeft() {
        if isHovering && !isMouseInside { isHovering = false }
    }

    private var isMouseInside: Bool {
        guard let window, window.isVisible, !isHiddenOrHasHiddenAncestor else { return false }
        return bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    private func button(_ kind: TrafficLight) -> TrafficLightButton? {
        buttons.first { $0.kind == kind }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
                                       owner: self))
        endHoverIfMouseLeft()
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseMoved(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }

    override func viewDidHide() {
        super.viewDidHide()
        isHovering = false
    }

    @objc private func pressed(_ sender: TrafficLightButton) {
        switch sender.kind {
        case .close: onClose?()
        case .minimize: onMinimize?()
        case .zoom: onZoom?()
        }
        endHoverIfMouseLeft()
    }
}

final class TrafficLightButton: NSButton {
    let kind: TrafficLight

    var isActive = false {
        didSet { if isActive != oldValue { needsDisplay = true } }
    }
    var showsGlyph = false {
        didSet { if showsGlyph != oldValue { needsDisplay = true } }
    }

    init(_ kind: TrafficLight) {
        self.kind = kind
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        refusesFirstResponder = true
        focusRingType = .none
        toolTip = kind.title
        setAccessibilityLabel(kind.title)
        setAccessibilitySubrole(kind.accessibilitySubrole)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var isEnabled: Bool {
        didSet { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let isColored = isEnabled && (isActive || showsGlyph || isHighlighted)
        let look = isColored ? kind.look(dark: isDark, pressed: isHighlighted) : TrafficLight.inactiveLook(dark: isDark)
        look.draw(in: bounds, glyph: isColored && (showsGlyph || isHighlighted) ? kind.glyph(in: bounds) : nil)
    }
}

enum TrafficLight: CaseIterable {
    case close
    case minimize
    case zoom

    static let isGlass: Bool = {
        if #available(macOS 26.0, *) { return true }
        return false
    }()

    var title: String {
        switch self {
        case .close: return "Close Window"
        case .minimize: return "Hide"
        case .zoom: return "Zoom"
        }
    }

    var accessibilitySubrole: NSAccessibility.Subrole {
        switch self {
        case .close: return .closeButton
        case .minimize: return .minimizeButton
        case .zoom: return .zoomButton
        }
    }

    func glyph(in bounds: NSRect) -> NSBezierPath {
        let path = NSBezierPath()
        let unit = bounds.width / 14
        func line(_ dx: CGFloat, _ dy: CGFloat) {
            path.move(to: NSPoint(x: bounds.midX - dx * unit, y: bounds.midY - dy * unit))
            path.line(to: NSPoint(x: bounds.midX + dx * unit, y: bounds.midY + dy * unit))
        }
        switch self {
        case .close:
            line(2.7, 2.7)
            line(2.7, -2.7)
        case .minimize:
            line(3, 0)
        case .zoom:
            line(3, 0)
            line(0, 3)
        }
        path.lineCapStyle = .round
        path.lineWidth = (Self.isGlass ? 2 : 1.6) * unit
        return path
    }

    struct Look {
        let fill: [Int]
        let sideRim: Int
        let endRim: Int
        var shine: CGFloat = 0
        var glyph = 0

        func draw(in bounds: NSRect, glyph path: NSBezierPath?) {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSBezierPath(ovalIn: bounds).addClip()
            NSGradient(colors: fill.map { Self.color($0) })?.draw(in: bounds, angle: topDown)
            if shine > 0 {
                let center = NSPoint(x: bounds.midX, y: bounds.midY + (isFlipped ? 0.3 : -0.3) * bounds.height)
                NSGradient(starting: NSColor.white.withAlphaComponent(shine), ending: NSColor.white.withAlphaComponent(0))?
                    .draw(fromCenter: center, radius: 0, toCenter: center, radius: bounds.width * 0.42, options: [])
            }
            if let path {
                Self.color(glyph).setStroke()
                path.stroke()
            }
            let ring = NSBezierPath(ovalIn: bounds)
            ring.append(NSBezierPath(ovalIn: bounds.insetBy(dx: 0.6, dy: 0.6)))
            ring.windingRule = .evenOdd
            ring.addClip()
            NSGradient(colorsAndLocations: (Self.color(endRim), 0), (Self.color(sideRim), 0.35),
                       (Self.color(sideRim), 0.65), (Self.color(endRim), 1))?.draw(in: bounds, angle: topDown)
        }

        private var isFlipped: Bool { NSGraphicsContext.current?.isFlipped ?? false }
        private var topDown: CGFloat { isFlipped ? 90 : -90 }

        private static func color(_ hex: Int) -> NSColor {
            NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }

    static func inactiveLook(dark: Bool) -> Look {
        switch (isGlass, dark) {
        case (true, true): return Look(fill: [0x4F4F4F, 0x4D4D4D, 0x464646], sideRim: 0x4A4A4A, endRim: 0xB0B0B0)
        case (true, false): return Look(fill: [0xF5F6F7, 0xEFEFF3, 0xF6F7F8], sideRim: 0xB4B5B9, endRim: 0xE9E9ED)
        case (false, true): return Look(fill: [0x5A5B5E, 0x5A5B5E], sideRim: 0x66676A, endRim: 0x66676A)
        case (false, false): return Look(fill: [0xDDDDDD, 0xDDDDDD], sideRim: 0xCFCFCF, endRim: 0xCFCFCF)
        }
    }

    func look(dark: Bool, pressed: Bool) -> Look {
        guard Self.isGlass else { return flatLook(pressed: pressed) }
        switch (self, dark, pressed) {
        case (.close, false, false):
            return Look(fill: [0xED7B6D, 0xEB8073, 0xEA8F85], sideRim: 0xC2281F, endRim: 0xE67A70, shine: 0.06, glyph: 0xA30000)
        case (.close, false, true):
            return Look(fill: [0xFFA290, 0xFFA696, 0xFFBCAF], sideRim: 0xF2352D, endRim: 0xFEA598, shine: 0.06, glyph: 0xD70000)
        case (.close, true, false):
            return Look(fill: [0xEB7266, 0xE15E50, 0xE06054], sideRim: 0xDC6354, endRim: 0xF6C7BE, shine: 0.2, glyph: 0x8A0000)
        case (.close, true, true):
            return Look(fill: [0xFF9685, 0xFF7C69, 0xFF8370], sideRim: 0xFD806D, endRim: 0xFFFDF7, shine: 0.16, glyph: 0xB60000)
        case (.minimize, false, false):
            return Look(fill: [0xF3C052, 0xF5C952, 0xF8D55D], sideRim: 0xA83C18, endRim: 0xE9BD59, shine: 0.06, glyph: 0xC14F00)
        case (.minimize, false, true):
            return Look(fill: [0xFFFE6C, 0xFFFF6C, 0xFFFF7B], sideRim: 0xCC4420, endRim: 0xFEF474, shine: 0.06, glyph: 0xFF6800)
        case (.minimize, true, false):
            return Look(fill: [0xF5BF38, 0xF3BC00, 0xF4C106], sideRim: 0xEDBE08, endRim: 0xF6F689, shine: 0.34, glyph: 0xAF3E00)
        case (.minimize, true, true):
            return Look(fill: [0xFFFB49, 0xFFF700, 0xFFFC0C], sideRim: 0xFEF50C, endRim: 0xFFFFB2, shine: 0.34, glyph: 0xE65100)
        case (.zoom, false, false):
            return Look(fill: [0x85CF54, 0x91D35F, 0xA7DB83], sideRim: 0x226A1C, endRim: 0x8CCB63, shine: 0.06, glyph: 0x1C8200)
        case (.zoom, false, true):
            return Look(fill: [0xAFFF6F, 0xBFFF84, 0xDCFFAC], sideRim: 0x2A8420, endRim: 0xB6FD81, shine: 0.06, glyph: 0x25AB00)
        case (.zoom, true, false):
            return Look(fill: [0x6FC743, 0x4DBC00, 0x50BD0A], sideRim: 0x55B90A, endRim: 0xBEF69B, shine: 0.26, glyph: 0x005C00)
        case (.zoom, true, true):
            return Look(fill: [0x92FF58, 0x65F700, 0x6CF90C], sideRim: 0x70F20C, endRim: 0xF7FFCA, shine: 0.3, glyph: 0x007A00)
        }
    }

    private func flatLook(pressed: Bool) -> Look {
        func flat(_ fill: Int, rim: Int, glyph: Int) -> Look {
            Look(fill: [fill, fill], sideRim: rim, endRim: rim, glyph: glyph)
        }
        switch (self, pressed) {
        case (.close, false): return flat(0xFF5F57, rim: 0xE0443E, glyph: 0x7E0508)
        case (.close, true): return flat(0xBF4943, rim: 0xA8332E, glyph: 0x4D0000)
        case (.minimize, false): return flat(0xFEBC2E, rim: 0xDEA123, glyph: 0x985712)
        case (.minimize, true): return flat(0xBF8E22, rim: 0xA6781A, glyph: 0x592800)
        case (.zoom, false): return flat(0x28C840, rim: 0x1AAB29, glyph: 0x0B650D)
        case (.zoom, true): return flat(0x1D9730, rim: 0x14801F, glyph: 0x003300)
        }
    }
}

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
