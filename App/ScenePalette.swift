import CoreGraphics
import Foundation

struct ScenePalette: Equatable {
    /// The darkness behind everything.
    let deep: SIMD3<Float>
    let first: SIMD3<Float>
    let second: SIMD3<Float>
    let third: SIMD3<Float>

    private init(hues: [Float], saturations: [Float]) {
        deep = Self.rgb(hue: hues[0], saturation: saturations[0] * 0.8, value: 0.07)
        first = Self.rgb(hue: hues[0], saturation: saturations[0], value: 1)
        second = Self.rgb(hue: hues[1], saturation: saturations[1], value: 1)
        third = Self.rgb(hue: hues[2], saturation: saturations[2], value: 1)
    }

    /// Stands in until the cover is known, the same every time for the same track.
    init(seed: String) {
        let hash = seed.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        let hue = Float(hash % 360) / 360
        self.init(hues: [hue, hue + 0.09, hue + 0.55], saturations: [0.7, 0.6, 0.65])
    }

    /// The colours a cover is remembered by: its strongest hues, not its average, which for
    /// most covers is a shade of brown.
    init(pixels: [SIMD3<Float>]) {
        let binCount = 36
        var weights = [Float](repeating: 0, count: binCount)
        var saturations = weights
        for pixel in pixels {
            let (hue, saturation, value) = Self.hsv(pixel)
            guard saturation > 0.18, value > 0.12 else { continue }
            let bin = min(binCount - 1, Int(hue * Float(binCount)))
            let weight = saturation * value
            weights[bin] += weight
            saturations[bin] += weight * saturation
        }
        let total = weights.reduce(0, +)
        guard total > Float(max(pixels.count, 1)) * 0.015 else {
            self.init(hues: [0.6, 0.58, 0.62], saturations: [0.10, 0.04, 0.16])
            return
        }
        let spread = (0..<binCount).map { bin in
            weights[bin] + 0.6 * (weights[(bin + 1) % binCount] + weights[(bin + binCount - 1) % binCount])
        }
        var hues: [Float] = []
        var chosen: [Float] = []
        for bin in spread.indices.sorted(by: { spread[$0] > spread[$1] }) where hues.count < 3 {
            let hue = (Float(bin) + 0.5) / Float(binCount)
            guard weights[bin] > 0, spread[bin] > spread.max()! * 0.08,
                  hues.allSatisfy({ Self.distance($0, hue) > 0.09 }) else { continue }
            hues.append(hue)
            chosen.append(min(0.92, max(0.62, saturations[bin] / weights[bin])))
        }
        for step: Float in [0.07, -0.08] where hues.count < 3 {
            hues.append(hues[0] + step)
            chosen.append(chosen[0] * 0.8)
        }
        self.init(hues: hues, saturations: chosen)
    }

    init?(image: CGImage) {
        let side = 48
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        self.init(pixels: stride(from: 0, to: bytes.count, by: 4).map { offset -> SIMD3<Float> in
            let color = SIMD3<Float>(Float(bytes[offset]), Float(bytes[offset + 1]), Float(bytes[offset + 2]))
            return color / 255
        })
    }

    /// Names the still drawn in these colours.
    var key: String {
        [first, second, third].map { color in
            (0..<3).map { String(format: "%02x", Int((min(max(color[$0], 0), 1) * 255).rounded())) }.joined()
        }.joined(separator: "-")
    }

    private static func distance(_ a: Float, _ b: Float) -> Float {
        let gap = abs(a - b).truncatingRemainder(dividingBy: 1)
        return min(gap, 1 - gap)
    }

    static func hsv(_ color: SIMD3<Float>) -> (hue: Float, saturation: Float, value: Float) {
        let high = color.max(), low = color.min(), range = high - low
        guard high > 0, range > 0 else { return (0, 0, high) }
        let sector: Float
        if high == color.x {
            sector = (color.y - color.z) / range
        } else if high == color.y {
            sector = 2 + (color.z - color.x) / range
        } else {
            sector = 4 + (color.x - color.y) / range
        }
        return ((sector / 6 + 1).truncatingRemainder(dividingBy: 1), range / high, high)
    }

    private static func rgb(hue: Float, saturation: Float, value: Float) -> SIMD3<Float> {
        func channel(_ offset: Float) -> Float {
            let sector = (offset + hue * 6 + 12).truncatingRemainder(dividingBy: 6)
            return value - value * saturation * max(0, min(sector, 4 - sector, 1))
        }
        return SIMD3(channel(5), channel(3), channel(1))
    }
}
