import AppKit
// Renders the app icon set from Resources/icon.svg:
//   swift scripts/make-app-icon.swift Resources/icon.svg FoxyLock/Resources/Assets.xcassets/AppIcon.appiconset
// The artwork fills an 824-point continuous-corner tile on the 1024 macOS icon grid, with a soft shadow.
let svgPath = CommandLine.arguments[1], outDir = CommandLine.arguments[2]
guard let art = NSImage(contentsOfFile: svgPath) else { fatalError("cannot load svg") }

/// A superellipse close to Apple's continuous-corner icon shape.
func squircle(_ rect: NSRect, exponent: CGFloat = 5) -> NSBezierPath {
    let path = NSBezierPath()
    let a = rect.width / 2, b = rect.height / 2, cx = rect.midX, cy = rect.midY
    let steps = 720
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = cx + a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / exponent)
        let y = cy + b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / exponent)
        i == 0 ? path.move(to: NSPoint(x: x, y: y)) : path.line(to: NSPoint(x: x, y: y))
    }
    path.close()
    return path
}

func render(_ side: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: side, height: side)
    NSGraphicsContext.saveGraphicsState()
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let scale = CGFloat(side) / 1024
    let tile = NSRect(x: 100 * scale, y: 100 * scale, width: 824 * scale, height: 824 * scale)
    let shape = squircle(tile)
    // Soft shadow under the tile, as on every macOS icon.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.3)
    shadow.shadowBlurRadius = 18 * scale
    shadow.shadowOffset = NSSize(width: 0, height: -8 * scale)
    shadow.set()
    NSColor(srgbRed: 0x23 / 255, green: 0x1f / 255, blue: 0x20 / 255, alpha: 1).setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    // The artwork, its own dark square filling the tile.
    NSGraphicsContext.saveGraphicsState()
    shape.addClip()
    art.draw(in: tile, from: .zero, operation: .sourceOver, fraction: 1)
    NSGraphicsContext.restoreGraphicsState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for side in [16, 32, 64, 128, 256, 512, 1024] {
    try! render(side).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(side).png"))
}
print("done")
