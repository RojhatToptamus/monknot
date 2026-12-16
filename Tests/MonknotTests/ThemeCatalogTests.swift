import Foundation
import XCTest
@testable import MonknotCore

final class ThemeCatalogTests: XCTestCase {
    /// Settings keep a theme by its id, so one that changed would take people's choice with it. Every
    /// colour is a six-digit RGB value, the fonts are the system's, and none is called Gruvbox, whose
    /// licence the app cannot meet.
    func testEveryThemeKeepsItsIDAndIsWellFormed() {
        let light = [
            "parchment-light", "brasspants-light", "catppuccin-latte", "harbor-light", "codechimp-light", "everforest-light",
            "forge-light", "greaseball-light", "axis-light", "paper-light", "one-light", "proof-light", "signal-light",
            "rose-pine-dawn", "solarized-light", "sockpuppet-light", "monolith-light", "workbench-light", "blueprint-light",
        ]
        let dark = [
            "parchment-dark", "ayu-dark", "brasspants-dark", "catppuccin-mocha", "harbor-dark", "codechimp-dark", "dracula-dark",
            "everforest-dark", "forge-dark", "greaseball-dark", "axis-dark", "lobster-dark", "lagoon-dark", "phosphor-dark",
            "citrus-dark", "night-owl-dark", "nord-dark", "paper-dark", "one-dark", "oscura-dark", "signal-dark",
            "rose-pine-moon", "watchtower-dark", "solarized-dark", "sockpuppet-dark", "temple-dark", "tokyo-night-dark",
            "monolith-dark", "workbench-dark", "blueprint-dark",
        ]
        XCTAssertEqual(MonknotThemeCatalog.lightPresets.map(\.id).sorted(), light.sorted())
        XCTAssertEqual(MonknotThemeCatalog.darkPresets.map(\.id).sorted(), dark.sorted())
        XCTAssertEqual(AppTheme.defaultLight.id, "harbor-light")
        XCTAssertEqual(AppTheme.defaultDark.id, "harbor-dark")
        for preset in MonknotThemeCatalog.lightPresets + MonknotThemeCatalog.darkPresets {
            let theme = preset.theme
            XCTAssertEqual(theme.id, preset.id)
            XCTAssertEqual(theme.isDark, dark.contains(preset.id), preset.id)
            let colors = [
                theme.background, theme.foreground, theme.accent, theme.cursor, theme.selectionBackground, theme.selectionForeground,
                theme.semanticColors.diffAdded, theme.semanticColors.diffRemoved, theme.semanticColors.skill,
            ] + theme.palette
            XCTAssertTrue(colors.allSatisfy { RGBHex($0) != nil }, "\(preset.id): \(colors.filter { RGBHex($0) == nil })")
            XCTAssertNil(theme.uiFontName, preset.id)
            XCTAssertNil(theme.codeFontName, preset.id)
            XCTAssertFalse(preset.id.contains("gruvbox") || theme.name.contains("Gruvbox"), preset.id)
        }
    }

    func testOwnerProvidedReplacementAccentsChooseAccessibleForegrounds() throws {
        let ids: Set<String> = [
            "parchment-light", "parchment-dark", "harbor-light", "harbor-dark",
            "forge-light", "forge-dark", "axis-light", "axis-dark", "lagoon-dark",
            "phosphor-dark", "citrus-dark", "paper-light", "paper-dark", "signal-light",
            "signal-dark", "watchtower-dark", "monolith-light", "monolith-dark",
            "workbench-light", "workbench-dark", "blueprint-light", "blueprint-dark",
        ]
        let themes = (AppTheme.lightThemes + AppTheme.darkThemes).filter { ids.contains($0.id) }
        XCTAssertEqual(themes.count, ids.count)

        for theme in themes {
            let accent = try XCTUnwrap(RGBHex(theme.accent), theme.id)
            let foreground = try XCTUnwrap(RGBHex(theme.onAccentForegroundHex), theme.id)
            XCTAssertGreaterThanOrEqual(
                foreground.contrastRatio(with: accent),
                4.5,
                "\(theme.id) must keep accent-button labels readable"
            )
        }
    }

}
