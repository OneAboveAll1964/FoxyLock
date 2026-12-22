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
        canHide = false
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
    private let backdropView = NSView()
    private var appID = ""
    private var icon: NSImage?

    init(content: NSView, cornerRadius: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: 480, height: 360))
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 0.5
        backdropView.wantsLayer = true
        backdropView.layer?.contentsGravity = .resize

        for view in [backdropView, content] {
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private(set) var material: CoverMaterial = .frosted

    func apply(_ material: CoverMaterial, for appID: String, icon: NSImage?) {
        self.material = material
        self.appID = appID
        self.icon = icon
        appearance = material == .dark ? NSAppearance(named: .darkAqua) : nil
        refreshColors()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshColors()
    }

    private func refreshColors() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            backdropView.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
            layer?.borderColor = (isDark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.14)).cgColor
        }
        backdropView.layer?.contents = material == .solid ? nil : CoverBackdrop.image(for: appID, icon: icon, dark: isDark)
    }
}

final class CoverHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
