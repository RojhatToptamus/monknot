import MonknotCore
import SwiftUI

/// A workspace's initial on a tile (design.md §10.4): the mark that tells workspaces apart in the
/// sidebar's header, the switcher and Settings. The open workspace's tile is `accent`, the others are
/// neutral.
struct MonknotMonogram: View {
    enum Size {
        /// The rows' glyph column.
        case row
        /// Beside two lines of text, in Settings.
        case large

        var side: CGFloat { self == .row ? 18 : 28 }
        var radius: CGFloat { self == .row ? 6 : 8 }
        var initial: CGFloat { self == .row ? 10.5 : 13 }
    }

    let name: String
    var size = Size.row
    var isCurrent = true
    var isDisabled = false
    let theme: AppTheme
    let zoomScale: Double

    static func initial(of name: String) -> String {
        guard let first = name.first(where: { $0.isLetter || $0.isNumber }) else { return "•" }
        return String(first).uppercased()
    }

    var body: some View {
        let side = MonknotMetrics.interfaceGlyph(size.side, theme: theme, zoomScale: zoomScale)
        Text(Self.initial(of: name))
            .font(.system(size: MonknotMetrics.interfaceText(size.initial, theme: theme, zoomScale: zoomScale), weight: .semibold))
            .foregroundStyle(
                isDisabled ? theme.disabledForegroundColor
                    : isCurrent ? theme.onAccentForegroundColor : theme.mutedForegroundColor
            )
            .frame(width: side, height: side)
            .background(
                isDisabled ? theme.controlTrackFillColor : isCurrent ? theme.accentColor : theme.onFillColor,
                in: RoundedRectangle(cornerRadius: theme.chromeRadius(size.radius, zoomScale: zoomScale), style: .continuous)
            )
            .accessibilityHidden(true)
    }
}
