import Foundation

/// The panel's two colours, taken from what is on the desktop: a dark ground and a light accent.
struct PanelTint: Equatable {
    let ground: SIMD3<Float>
    let accent: SIMD3<Float>

    static let neutral = PanelTint(hue: 212 / 360, groundSaturation: 0.06, accentSaturation: 0.85)

    /// A black and white picture has no hue to give, and a grey accent reads as disabled.
    init(_ palette: ScenePalette) {
        let (hue, saturation, _) = ScenePalette.hsv(palette.first)
        self = saturation < 0.2 ? .neutral : PanelTint(hue: hue, groundSaturation: 0.28, accentSaturation: 0.62)
    }

    private init(hue: Float, groundSaturation: Float, accentSaturation: Float) {
        ground = Self.rgb(hue: hue, saturation: groundSaturation, lightness: 0.11)
        accent = Self.rgb(hue: hue, saturation: accentSaturation, lightness: 0.74)
    }

    private static func rgb(hue: Float, saturation: Float, lightness: Float) -> SIMD3<Float> {
        let amplitude = saturation * min(lightness, 1 - lightness)
        func channel(_ offset: Float) -> Float {
            let sector = (offset + hue * 12).truncatingRemainder(dividingBy: 12)
            return lightness - amplitude * max(-1, min(sector - 3, 9 - sector, 1))
        }
        return SIMD3(channel(0), channel(8), channel(4))
    }
}
