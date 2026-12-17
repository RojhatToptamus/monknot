import XCTest
@testable import MonknotCore

final class AppThemeSurfaceHierarchyTests: XCTestCase {
    func testBlendHexMixesWithinItsEndsAndLeavesWhatIsNoColour() {
        for (base, target, amount, blended) in [
            ("#000000", "#FFFFFF", 0.5, "#808080"), ("#000000", "#FFFFFF", 0, "#000000"), ("#000000", "#FFFFFF", 1, "#FFFFFF"),
            ("#112233", "#AABBCC", 5, "#AABBCC"), ("#112233", "#AABBCC", -2, "#112233"), ("not-a-color", "#FFFFFF", 0.5, "not-a-color"),
        ] {
            XCTAssertEqual(AppTheme.blendHex(base, toward: target, amount: amount), blended, "\(base) to \(target) by \(amount)")
        }
    }

    func testDarkChromeSitsBelowTheCanvas() {
        for theme in [AppTheme.defaultDark, AppTheme.darkTheme(id: "catppuccin-mocha")] {
            // Darker than the canvas, so the card reads as lifted, but a step rather than a well.
            XCTAssertLessThan(luminance(theme.chromeSurfaceHex), luminance(theme.background), theme.name)
            XCTAssertLessThan(channelDelta(theme.chromeSurfaceHex, theme.background), 0.1, theme.name)
        }
    }

    func testLightChromeRecessesTowardInkVisiblyOnTintedCanvases() {
        for theme in [AppTheme.defaultLight, AppTheme.lightTheme(id: "catppuccin-latte")] {
            XCTAssertLessThan(luminance(theme.chromeSurfaceHex), luminance(theme.background), theme.name)
            // Enough to see on a tinted canvas, never a grey panel.
            XCTAssertGreaterThan(channelDelta(theme.chromeSurfaceHex, theme.background), 0.025, theme.name)
            XCTAssertLessThan(channelDelta(theme.chromeSurfaceHex, theme.background), 0.06, theme.name)
        }
    }

    private func luminance(_ hex: String) -> Double {
        RGBHex(hex)?.relativeLuminance ?? -1
    }

    /// Largest absolute per-channel difference (0...1) between two hex colors.
    private func channelDelta(_ lhs: String, _ rhs: String) -> Double {
        guard let a = RGBHex(lhs), let b = RGBHex(rhs) else { return .infinity }
        return max(abs(a.red - b.red), abs(a.green - b.green), abs(a.blue - b.blue))
    }
}
