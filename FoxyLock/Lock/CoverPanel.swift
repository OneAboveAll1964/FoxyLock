import AppKit
import SwiftUI

final class CoverPanel: NSPanel {
    var onMouseDown: (() -> Void)?
    var onKeyEquivalent: ((NSEvent) -> Bool)?
    var allowsKey: (() -> Bool)?
    var titleBarHeight: CGFloat = 0
    var onDrag: ((NSRect) -> NSRect)?
    var onDragEnded: (() -> Void)?
    var onTitleBarDoubleClick: (() -> Void)?
    var contextMenu: (() -> NSMenu?)?

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 360),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isMovable = false
        isMovableByWindowBackground = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        isFloatingPanel = false
        worksWhenModal = true
        animationBehavior = .none
        isExcludedFromWindowsMenu = true
        collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        level = .normal
    }

    override var canBecomeKey: Bool { allowsKey?() ?? true }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .leftMouseDown:
            if isOnWindowButtons(event) { break }
            onMouseDown?()
            if isInTitleBar(event) {
                if event.clickCount == 2 {
                    onTitleBarDoubleClick?()
                } else {
                    trackDrag()
                }
                return
            }
        case .rightMouseDown:
            onMouseDown?()
            if let menu = contextMenu?(), let view = contentView {
                NSMenu.popUpContextMenu(menu, with: event, for: view)
                return
            }
        case .otherMouseDown:
            onMouseDown?()
        default:
            break
        }
        super.sendEvent(event)
    }

    private func viewsClicked(by event: NSEvent) -> [NSView] {
        guard let content = contentView else { return [] }
        return Array(sequence(first: content.hitTest(content.convert(event.locationInWindow, from: nil)) ?? content, next: \.superview))
    }

    private func isOnWindowButtons(_ event: NSEvent) -> Bool {
        viewsClicked(by: event).contains { $0 is WindowControlsView }
    }

    private func isInTitleBar(_ event: NSEvent) -> Bool {
        guard titleBarHeight > 0, onDrag != nil, event.locationInWindow.y >= frame.height - titleBarHeight else { return false }
        return !viewsClicked(by: event).contains { $0 is NSControl || $0 is WindowControlsView }
    }

    private func trackDrag() {
        let start = NSEvent.mouseLocation
        let origin = frame.origin
        var moved = false
        while let event = nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: .distantFuture,
                                    inMode: .eventTracking, dequeue: true) {
            if event.type == .leftMouseUp { break }
            let location = NSEvent.mouseLocation
            let delta = NSPoint(x: location.x - start.x, y: location.y - start.y)
            if !moved && hypot(delta.x, delta.y) < 3 { continue }
            moved = true
            var target = frame
            target.origin = NSPoint(x: origin.x + delta.x, y: origin.y + delta.y)
            if let screen = NSScreen.screens.first(where: { NSMouseInRect(location, $0.frame, false) }) {
                target.origin.y = min(target.origin.y, screen.visibleFrame.maxY - target.height)
            }
            if let shown = onDrag?(target), shown != frame {
                setFrame(shown, display: true)
            }
        }
        if moved { onDragEnded?() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if onKeyEquivalent?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {}
}

final class CoverBackgroundView: NSView {
    private let effectView = NSVisualEffectView()
    private let tintView = NSView()
    private let cornerRadius: CGFloat

    init(content: NSView, cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 360))
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true

        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.maskImage = Self.roundedMask(radius: cornerRadius)
        tintView.wantsLayer = true

        for view in [effectView, tintView, content] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private(set) var material: CoverMaterial = .frosted

    func apply(_ material: CoverMaterial) {
        self.material = material
        switch material {
        case .frosted:
            effectView.isHidden = false
            effectView.material = .fullScreenUI
            effectView.appearance = nil
            appearance = nil
        case .dark:
            effectView.isHidden = false
            effectView.material = .hudWindow
            effectView.appearance = NSAppearance(named: .vibrantDark)
            appearance = NSAppearance(named: .darkAqua)
        case .solid:
            effectView.isHidden = true
            appearance = nil
        }
        refreshColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let color: NSColor
            switch material {
            case .frosted: color = NSColor.windowBackgroundColor.withAlphaComponent(0.25)
            case .dark: color = NSColor.black.withAlphaComponent(0.35)
            case .solid: color = NSColor.windowBackgroundColor
            }
            tintView.layer?.backgroundColor = color.cgColor
        }
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

final class CoverHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
