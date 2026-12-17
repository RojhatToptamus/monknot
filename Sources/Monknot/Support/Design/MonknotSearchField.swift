import MonknotCore
import SwiftUI

/// The search field's glyph, beside the query.
struct MonknotSearchGlyph: View {
    let theme: AppTheme
    let zoomScale: Double

    var body: some View {
        MonknotGlyph(icon: .search, size: .label, theme: theme, zoomScale: zoomScale)
    }
}
