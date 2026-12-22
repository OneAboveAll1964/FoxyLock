import AppKit

enum CoverBackdrop {
    private static var images: [String: CGImage] = [:]

    static func image(for id: String, icon: NSImage?, dark: Bool) -> CGImage? {
        let key = "\(icon == nil ? "neutral" : id) \(dark ? "dark" : "light")"
        if let known = images[key] { return known }
        let colors = icon.flatMap { ColorGrid(icon: $0) } ?? .neutral
        let image = colors.softened(dark: dark).image()
        images[key] = image
        return image
    }
}

private struct ColorGrid {
    static let width = 24
    static let height = 18
    static let neutral = ColorGrid(pixels: Array(repeating: SIMD3(0.5, 0.52, 0.56), count: width * height))

    var pixels: [SIMD3<Float>]

    private init(pixels: [SIMD3<Float>]) {
        self.pixels = pixels
    }

    init?(icon: NSImage) {
        guard let context = Self.context(width: Self.width, height: Self.height), let data = context.data else { return nil }
        let visiblePart = 0.8
        let size = NSSize(width: Double(Self.width) / visiblePart, height: Double(Self.height) / visiblePart)
        let origin = NSPoint(x: (Double(Self.width) - size.width) / 2, y: (Double(Self.height) - size.height) / 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.current?.imageInterpolation = .high
        icon.draw(in: NSRect(origin: origin, size: size))
        NSGraphicsContext.restoreGraphicsState()

        let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * Self.height)
        var colors: [SIMD3<Float>] = []
        var alphas: [Float] = []
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let i = y * context.bytesPerRow + x * 4
                colors.append(SIMD3(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2])) / 255)
                alphas.append(Float(bytes[i + 3]) / 255)
            }
        }
        let coverage = alphas.reduce(0, +)
        guard coverage > 1 else { return nil }
        let average = colors.reduce(SIMD3<Float>.zero, +) / coverage
        pixels = zip(colors, alphas).map { $0 + average * (1 - $1) }
    }

    func softened(dark: Bool) -> ColorGrid {
        var grid = self
        for _ in 0..<3 {
            grid = grid.blurred(horizontally: true).blurred(horizontally: false)
        }
        let mean = grid.pixels.map { Self.brightness($0) }.reduce(0, +) / Float(grid.pixels.count)
        for y in 0..<Self.height {
            let light = (0.5 - Float(y) / Float(Self.height - 1)) * (dark ? 0.045 : 0.035)
            for x in 0..<Self.width {
                let color = grid.pixels[y * Self.width + x]
                let tint = color - Self.brightness(color)
                let shade = Self.brightness(color) - mean
                let base: Float = dark ? 0.15 : 0.925
                let result = SIMD3(repeating: base + light + shade * (dark ? 0.08 : 0.06)) + tint * (dark ? 0.2 : 0.17)
                grid.pixels[y * Self.width + x] = result.clamped(lowerBound: .zero, upperBound: .one)
            }
        }
        return grid
    }

    private func blurred(horizontally: Bool) -> ColorGrid {
        let reach = 3
        var result = pixels
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                var sum = SIMD3<Float>.zero
                for offset in -reach...reach {
                    let column = horizontally ? min(max(x + offset, 0), Self.width - 1) : x
                    let row = horizontally ? y : min(max(y + offset, 0), Self.height - 1)
                    sum += pixels[row * Self.width + column]
                }
                result[y * Self.width + x] = sum / Float(reach * 2 + 1)
            }
        }
        return ColorGrid(pixels: result)
    }

    func image() -> CGImage? {
        let width = 480, height = 360
        guard let context = Self.context(width: width, height: height), let data = context.data else { return nil }
        let bytes = data.bindMemory(to: UInt8.self, capacity: context.bytesPerRow * height)
        let columns = Self.samples(count: width, over: Self.width)
        let rows = Self.samples(count: height, over: Self.height)
        var noise = SystemRandomNumberGenerator()
        var line = [SIMD3<Float>](repeating: .zero, count: Self.width)
        for y in 0..<height {
            for x in 0..<Self.width {
                line[x] = (0..<4).reduce(into: SIMD3<Float>.zero) { sum, tap in
                    sum += pixels[rows[y].index[tap] * Self.width + x] * rows[y].weight[tap]
                }
            }
            for x in 0..<width {
                let sample = columns[x]
                var color = line[sample.index[0]] * sample.weight[0] + line[sample.index[1]] * sample.weight[1]
                color += line[sample.index[2]] * sample.weight[2] + line[sample.index[3]] * sample.weight[3]
                let random = noise.next()
                let grain = Float(random & 0xFFFF) / 65535 + Float(random >> 16 & 0xFFFF) / 65535 - 0.5
                let value = (color * 255 + grain).clamped(lowerBound: .zero, upperBound: SIMD3(repeating: 255))
                let i = y * context.bytesPerRow + x * 4
                bytes[i] = UInt8(value.x)
                bytes[i + 1] = UInt8(value.y)
                bytes[i + 2] = UInt8(value.z)
                bytes[i + 3] = 255
            }
        }
        return context.makeImage()
    }

    private static func samples(count: Int, over size: Int) -> [(index: SIMD4<Int>, weight: SIMD4<Float>)] {
        (0..<count).map { position in
            let place = (Float(position) + 0.5) / Float(count) * Float(size) - 0.5
            let first = place.rounded(.down)
            let t = place - first, u = 1 - t
            let weight = SIMD4(u * u * u, 3 * t * t * t - 6 * t * t + 4, 3 * u * u * u - 6 * u * u + 4, t * t * t) / 6
            let index = SIMD4(Int(first) - 1, Int(first), Int(first) + 1, Int(first) + 2)
            return (index.clamped(lowerBound: .zero, upperBound: SIMD4(repeating: size - 1)), weight)
        }
    }

    private static func brightness(_ color: SIMD3<Float>) -> Float {
        color.x * 0.299 + color.y * 0.587 + color.z * 0.114
    }

    private static func context(width: Int, height: Int) -> CGContext? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
}
