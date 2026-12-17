import MonknotCore
import SwiftUI

/// The places a glyph sits, each with one size (design.md §8.2): the side of the square every
/// `MonknotIcon` is drawn in. There is no other size.
enum MonknotGlyphSize: CGFloat, CaseIterable {
    /// Alone in a 28 button, and in a segment.
    case bar = 19
    /// Beside a label: a sidebar or menu row, a tab, a banner. The row's whole glyph column.
    case row = 18
    /// Beside a push button's label, a field's text or a 12 status line.
    case label = 17
    /// Alone in a 22 button, and an arrow between two words.
    case small = 16
    /// Secondary marks: a disclosure or pop-up chevron, a menu row's check, a tab's badge.
    case mark = 13
    /// The × of a tab, a field or a banner.
    case close = 12
    /// An empty state's illustration.
    case illustration = 44

    func side(theme: AppTheme, zoomScale: Double) -> CGFloat {
        MonknotMetrics.interfaceGlyph(rawValue, theme: theme, zoomScale: zoomScale)
    }

    /// The line is as thick in every place, so a chevron, a tab's glyph and a bar button read as one
    /// weight; only an illustration is drawn with more.
    func lineWidth(theme: AppTheme, zoomScale: Double) -> CGFloat {
        (self == .illustration ? 2 : Self.lineWidthBase) * theme.interfaceGlyphScale(zoomScale: zoomScale)
    }

    static let lineWidthBase: CGFloat = 1.25
}

/// The one view that draws a glyph in the chrome. It takes the foreground style it is given.
struct MonknotGlyph: View {
    let icon: MonknotIcon
    let size: MonknotGlyphSize
    let theme: AppTheme
    let zoomScale: Double

    var body: some View {
        Image(nsImage: MonknotIconRenderer.image(
            icon,
            side: size.side(theme: theme, zoomScale: zoomScale),
            lineWidth: size.lineWidth(theme: theme, zoomScale: zoomScale)
        ))
        .renderingMode(.template)
        // In a row set on its text's baseline, a glyph is centred on the capitals.
        .alignmentGuide(.firstTextBaseline) {
            $0[VerticalAlignment.center] + 4.5 * theme.interfaceTextScale(zoomScale: zoomScale)
        }
        .accessibilityHidden(true)
    }
}

/// A glyph beside a label, in the 18 column: a file takes its kind's colour (design.md §1.5), and every
/// other glyph, or a file in a disabled row, the foreground style it is given.
struct MonknotRowGlyph: View {
    let icon: MonknotIcon
    let theme: AppTheme
    let zoomScale: Double
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let glyph = MonknotGlyph(icon: icon, size: .row, theme: theme, zoomScale: zoomScale)
        if isEnabled, let fileColor = theme.fileColor(for: icon) {
            glyph.foregroundStyle(fileColor)
        } else {
            glyph
        }
    }
}

extension AppTheme {
    /// The colour of a file's glyph; nil for a file in ink and for every glyph that is not a file's.
    func fileColor(for icon: MonknotIcon) -> Color? {
        icon.fileColor.map { Color(hex: fileColorHex($0)) }
    }
}
