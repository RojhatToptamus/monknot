import MonknotCore
import SwiftUI

/// Shared workspace geometry. Interface Zoom applies one bounded factor to
/// layout, controls, rows, text, and symbols; text and symbols snap to half
/// points while box metrics snap to whole points.
enum MonknotMetrics {
    static let chromeHeightBase: CGFloat = 44
    static let iconButtonSizeBase: CGFloat = 28
    /// The small icon button, inside a row or a field (design.md §5.1).
    static let smallIconButtonSizeBase: CGFloat = 22
    /// The close and clear target of a tab or a field.
    static let closeTargetSizeBase: CGFloat = 16
    /// A bar inside a card or a panel (the terminal header, the PDF toolbar, panel headers): 40 tall,
    /// 6 padding, items 2 apart, groups 8 apart, never a rule (design.md §10.6).
    static let barHeightBase: CGFloat = 40
    static let barPaddingBase: CGFloat = 6
    static let barItemGapBase: CGFloat = 2
    static let barGroupGapBase: CGFloat = 8
    /// Activity indicators: inline beside a status line, and alone in a loading state.
    static let inlineSpinnerSizeBase: CGFloat = 12
    static let loadingSpinnerSizeBase: CGFloat = 16
    /// The glyph column of a row, a tab and a menu: the glyph's own square (`MonknotGlyphSize.row`).
    static let rowIconColumnWidthBase: CGFloat = 18
    /// The chrome row primitive (design.md §0): 28 tall, 8 padding, an 18 glyph, 8 gap,
    /// a 13 / 400 label, no gap between rows and 14 per depth, inside a 10 list inset. A tab is this row
    /// with 10 padding (`MonknotTab`).
    static let rowHeightBase: CGFloat = 28
    static let rowGapBase: CGFloat = 0
    static let rowPaddingBase: CGFloat = 8
    static let rowGlyphGapBase: CGFloat = 8
    static let rowIndentBase: CGFloat = 14
    static let listGutterBase: CGFloat = 10
    static let listTopInsetBase: CGFloat = 4
    /// How far a list's rows fade where the list runs on past its edge (design.md §5.7).
    static let scrollEdgeFadeBase: CGFloat = 20
    /// A menu row, as in the editor's menus (editor.css `.mk-menu-row`): 30 tall, 8 padding, the glyph
    /// in an 18 column, 10 gap, a 13 / 400 label, inside a 6 list inset (design.md §10.10).
    static let menuRowHeightBase: CGFloat = 30
    static let menuRowPaddingBase: CGFloat = 8
    static let menuRowGlyphGapBase: CGFloat = 10
    static let menuListInsetBase: CGFloat = 6
    /// An overlay's result row (Quick Open, Go to Symbol): the menu row at 34.
    static let overlayRowHeightBase: CGFloat = 34
    static let iconCornerRadiusBase: CGFloat = 8
    /// The document and terminal cards (design.md §7, §10.0).
    static let cardCornerRadius: CGFloat = 12
    /// The titlebar's room for the fixed-size native traffic lights, from the close light's edge:
    /// the trio is 52 wide, and 12 more keep it clear of the first control.
    static let trafficLightReserveBase: CGFloat = 64
    /// File tabs hug their label up to this width and have no minimum (design.md §10.3).
    static let tabMaxWidthBase: CGFloat = 220
    /// Native settings content is 532 points tall so the standard 28-point
    /// macOS title bar produces the specification's 600 × 560 window.
    /// The window scales with workspace zoom, up to the screen's visible area.
    static let settingsWindowWidth: CGFloat = 600
    static let settingsWindowContentHeight: CGFloat = 532
    static let settingsSidebarWidth: CGFloat = 168

    enum Spacing {
        static let xs: CGFloat = 4
        static let s: CGFloat = 6
        static let l: CGFloat = 12
    }

    static func scale(
        _ base: CGFloat,
        theme: AppTheme,
        zoomScale: Double
    ) -> CGFloat {
        (base * theme.layoutScale(zoomScale: zoomScale)).rounded()
    }

    static func interfaceText(_ base: CGFloat, theme: AppTheme, zoomScale: Double) -> CGFloat {
        (base * theme.interfaceTextScale(zoomScale: zoomScale) * 2).rounded() / 2
    }

    static func interfaceGlyph(_ base: CGFloat, theme: AppTheme, zoomScale: Double) -> CGFloat {
        (base * theme.interfaceGlyphScale(zoomScale: zoomScale) * 2).rounded() / 2
    }

    static func interfaceControl(_ base: CGFloat, theme: AppTheme, zoomScale: Double) -> CGFloat {
        (base * theme.interfaceControlScale(zoomScale: zoomScale)).rounded()
    }

    static func interfaceDensity(_ base: CGFloat, theme: AppTheme, zoomScale: Double) -> CGFloat {
        (base * theme.interfaceDensityScale(zoomScale: zoomScale)).rounded()
    }

    static func chromeHeight(theme: AppTheme, zoomScale: Double) -> CGFloat {
        (chromeHeightBase * theme.interfaceRowScale(zoomScale: zoomScale)).rounded()
    }

    /// The titlebar's leading edge (design.md §10.1): the close light starts on the sidebar's glyph
    /// column, the list gutter plus a row's padding, level with the rows and the workspace badge.
    static func titlebarLeadingInset(theme: AppTheme, zoomScale: Double) -> CGFloat {
        interfaceDensity(listGutterBase, theme: theme, zoomScale: zoomScale)
            + interfaceDensity(rowPaddingBase, theme: theme, zoomScale: zoomScale)
    }

    /// The titlebar's trailing edge (design.md §10.1): its last control ends over the terminal bar's
    /// buttons, the card's margin plus a bar's padding.
    static func titlebarTrailingInset(theme: AppTheme, zoomScale: Double) -> CGFloat {
        WorkspaceSplitMetrics.dividerThickness
            + interfaceDensity(barPaddingBase, theme: theme, zoomScale: zoomScale)
    }

    static func barHeight(theme: AppTheme, zoomScale: Double) -> CGFloat {
        interfaceControl(barHeightBase, theme: theme, zoomScale: zoomScale)
    }
}

enum WorkspaceZoomPolicy {
    static let minimum = 0.8
    static let maximum = 2.0
    static let step = 0.1
    static let defaultValue = 1.0
    static let supportedLevels = [0.8, 0.9, 1.0, 1.1, 1.25, 1.5, 1.75, 2.0]
    static let shortcutDocumentScales = supportedLevels

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else {
            if value == .infinity { return maximum }
            if value == -.infinity { return minimum }
            return defaultValue
        }
        return min(maximum, max(minimum, value))
    }

    static func stepped(_ value: Double, by delta: Double) -> Double {
        let current = clamp(value)
        guard delta.isFinite, delta != 0 else { return current }

        let epsilon = 0.000_001
        if delta > 0 {
            return supportedLevels.first(where: { $0 > current + epsilon }) ?? maximum
        }
        return supportedLevels.last(where: { $0 < current - epsilon }) ?? minimum
    }

    /// The zoom's place among the supported levels, for a stepper that counts in levels (Settings'
    /// workspace zoom); a zoom between two levels counts as the one above it.
    static func levelIndex(_ value: Double) -> Int {
        let current = clamp(value)
        return supportedLevels.firstIndex { $0 >= current - 0.000_001 } ?? supportedLevels.count - 1
    }

    /// The zoom a level stepper moves to from `value` when it asks for level `index`: the next
    /// supported level up or down, as ⌘+ and ⌘− do.
    static func zoom(steppingToLevel index: Int, from value: Double) -> Double {
        let current = levelIndex(value)
        guard index != current else { return clamp(value) }
        return stepped(value, by: index > current ? step : -step)
    }

    /// Non-PDF document content and workspace chrome share the same factor.
    /// PDFKit retains its own focused zoom behavior.
    static func documentScale(_ value: Double) -> Double {
        clamp(value)
    }

    static func rawZoom(forDocumentScale scale: Double) -> Double {
        clamp(scale)
    }
}
