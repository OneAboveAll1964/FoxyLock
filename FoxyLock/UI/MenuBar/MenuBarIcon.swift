import AppKit

/// The fox in the menu bar.
enum MenuBarIcon {
    private static let height: CGFloat = 17
    private static let dotSize: CGFloat = 5.5

    /// The fox, with a small dot in its corner when `showsDot` is set.
    static func image(showsDot: Bool = false, description: String) -> NSImage? {
        guard let fox = NSImage(named: "MenuBarIcon") else { return nil }
        let foxSize = NSSize(width: (fox.size.width / fox.size.height * height).rounded(), height: height)
        let width = foxSize.width + (showsDot ? 1.5 : 0)
        let image = NSImage(size: NSSize(width: width, height: height), flipped: false) { _ in
            fox.draw(in: NSRect(origin: .zero, size: foxSize))
            if showsDot {
                let dot = NSRect(x: width - dotSize, y: 0, width: dotSize, height: dotSize)
                // A clear ring around the dot keeps it apart from the fox.
                NSGraphicsContext.current?.compositingOperation = .destinationOut
                NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
                NSGraphicsContext.current?.compositingOperation = .sourceOver
                NSBezierPath(ovalIn: dot).fill()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = description
        return image
    }
}
