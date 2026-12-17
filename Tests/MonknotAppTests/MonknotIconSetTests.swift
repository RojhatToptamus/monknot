import AppKit
import MonknotCore
import SwiftUI
import XCTest
@testable import MonknotApp

/// Glyphs as the chrome draws them (design.md §8).
@MainActor
final class MonknotIconSetTests: XCTestCase {
    private let theme = AppTheme.defaultDark

    /// Every size at every end of the zoom draws its glyph whole, and in the colour it is given.
    func testAGlyphFillsItsSquareInTheColorItIsGiven() throws {
        for size in MonknotGlyphSize.allCases {
            for zoom in [0.8, 1, 2] {
                let glyph = MonknotGlyph(icon: .code, size: size, theme: theme, zoomScale: zoom)
                    .foregroundStyle(Color(nsColor: .systemPink))
                let drawn = try draw(glyph)
                let side = size.side(theme: theme, zoomScale: zoom)
                // A hosting view is a whole number of points wide.
                XCTAssertEqual(drawn.size.width, side, accuracy: 0.5, "\(size) at \(zoom)")
                // The tile spans 13.6 of the grid's 20, and half its line each side.
                let tile = side * 0.68 + size.lineWidth(theme: theme, zoomScale: zoom)
                XCTAssertEqual(drawn.ink.width, tile, accuracy: 1, "\(size) at \(zoom)")
                XCTAssertEqual(drawn.ink.midX, side / 2, accuracy: 0.5, "\(size) at \(zoom)")
                XCTAssertGreaterThan(drawn.color.redComponent, drawn.color.greenComponent + 0.3)
            }
        }
    }

    /// A file shows its kind's colour beside a label, but not where it cannot be chosen; what is no
    /// file takes the row's ink.
    func testAFileGlyphTakesItsKindsColorUnlessDisabled() throws {
        func color(_ icon: MonknotIcon, disabled: Bool = false) throws -> NSColor {
            try draw(
                MonknotRowGlyph(icon: icon, theme: theme, zoomScale: 1).foregroundStyle(Color.white).disabled(disabled)
            ).color
        }
        func isGray(_ color: NSColor) -> Bool { color.saturationComponent < 0.05 }
        XCTAssertGreaterThan(try color(.pdf).redComponent, try color(.pdf).blueComponent + 0.15)
        XCTAssertGreaterThan(try color(.webPage).blueComponent, try color(.webPage).redComponent + 0.15)
        XCTAssertTrue(isGray(try color(.note)), "A note is in ink")
        XCTAssertTrue(isGray(try color(.trash)))
        XCTAssertTrue(isGray(try color(.pdf, disabled: true)))
    }

    /// The view's size, the box of what it drew, and the colour of its most opaque pixel.
    private func draw(_ view: some View) throws -> (size: CGSize, ink: CGRect, color: NSColor) {
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
        var ink = CGRect.null
        var strongest: NSColor?
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else { continue }
                ink = ink.union(CGRect(x: CGFloat(x) / scale, y: CGFloat(y) / scale, width: 1 / scale, height: 1 / scale))
                if color.alphaComponent > strongest?.alphaComponent ?? 0 { strongest = color }
            }
        }
        return (host.bounds.size, ink, try XCTUnwrap(strongest, "Nothing was drawn"))
    }
}
