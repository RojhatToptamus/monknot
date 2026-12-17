import Foundation

/// The colour a file's glyph takes for what the file holds (design.md §1.5). Notes, plain text and files
/// that open elsewhere have none: they take the ink ladder, so colour points out the exceptions in a
/// list of notes instead of filling it.
public enum WorkspaceFileColor: String, CaseIterable, Sendable {
    case red
    case amber
    case green
    case teal
    case blue
    case violet
    case pink

    /// The hue's angle in OKLCH. The seven sit far enough apart to tell in an 18 pt glyph, and each is
    /// the one its kind already has elsewhere: a red PDF, a blue web, a green table.
    var hue: Double {
        switch self {
        case .red: return 26
        case .amber: return 72
        case .green: return 150
        case .teal: return 195
        case .blue: return 252
        case .violet: return 296
        case .pink: return 350
        }
    }
}

extension MonknotIcon {
    /// The colour a file's glyph takes; nil for a file in ink and for every glyph that is not a file's.
    public var fileColor: WorkspaceFileColor? {
        switch self {
        case .pdf: return .red
        case .webPage: return .blue
        case .code: return .violet
        case .data: return .amber
        case .table: return .green
        case .image: return .teal
        case .video, .audio: return .pink
        default: return nil
        }
    }
}

public extension AppTheme {
    /// `color` in this theme, as `#RRGGBB`. All seven share one lightness and one strength, so no kind
    /// of file calls louder than another. The strength follows the theme's own colours: a muted theme
    /// such as Nord gets muted files. The lightness moves away from the window until the glyph reads
    /// 3.2:1 on the chrome and on the canvas.
    func fileColorHex(_ color: WorkspaceFileColor) -> String {
        let grounds = [background, chromeSurfaceHex].compactMap(RGBHex.init)
        let chroma = 0.145 * fileColorStrength
        var lightness = isDark ? 0.74 : 0.60
        var result = OKLCH(lightness: lightness, chroma: chroma, hue: color.hue).hex
        while let rgb = RGBHex(result), grounds.contains(where: { rgb.contrastRatio(with: $0) < 3.2 }) {
            lightness += isDark ? 0.01 : -0.01
            guard lightness > 0.2, lightness < 0.95 else { break }
            result = OKLCH(lightness: lightness, chroma: chroma, hue: color.hue).hex
        }
        return result
    }

    /// How strong the theme's own colours are, beside a middling theme's 1.
    private var fileColorStrength: Double {
        let strengths = [semanticColors.diffAdded, semanticColors.diffRemoved, semanticColors.skill]
            .compactMap(RGBHex.init).map { OKLCH($0).chroma }
        guard !strengths.isEmpty else { return 1 }
        return min(1.1, max(0.72, strengths.reduce(0, +) / Double(strengths.count) / 0.15))
    }
}

/// A colour as lightness, strength and hue in OKLab, where equal numbers look equal.
/// https://www.w3.org/TR/css-color-4/#ok-lab
struct OKLCH {
    var lightness: Double
    var chroma: Double
    /// Degrees.
    var hue: Double

    init(lightness: Double, chroma: Double, hue: Double) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
    }

    init(_ rgb: RGBHex) {
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgb.red), g = linear(rgb.green), b = linear(rgb.blue)
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        let bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        chroma = hypot(a, bb)
        hue = (atan2(bb, a) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// `#RRGGBB`, with the strength lowered to what sRGB can show at this lightness and hue.
    var hex: String {
        var strength = chroma
        while true {
            let rgb = linearRGB(chroma: strength)
            if strength <= 0 || rgb.allSatisfy({ $0 >= -0.0005 && $0 <= 1.0005 }) {
                let bytes = rgb.map { value -> Int in
                    let clamped = min(1, max(0, value))
                    let encoded = clamped <= 0.0031308 ? clamped * 12.92 : 1.055 * pow(clamped, 1 / 2.4) - 0.055
                    return Int((encoded * 255).rounded())
                }
                return String(format: "#%02X%02X%02X", bytes[0], bytes[1], bytes[2])
            }
            strength = max(0, strength - 0.004)
        }
    }

    private func linearRGB(chroma: Double) -> [Double] {
        let a = chroma * cos(hue * .pi / 180), b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        return [
            4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        ]
    }
}
