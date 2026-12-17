import XCTest
@testable import MonknotCore

final class WorkspaceFileGlyphTests: XCTestCase {
    private func glyph(_ name: String) -> WorkspaceFileGlyph {
        WorkspaceFileGlyph(path: "/workspace/\(name)")
    }

    func testEachKindOfFileHasAGlyphThatSaysWhatItIs() {
        let expected: [(String, WorkspaceFileGlyph)] = [
            ("Product brief.md", .markdown), ("notes.markdown", .markdown),
            ("Pitch deck.pdf", .pdf),
            ("todo.txt", .plainText), ("server.log", .plainText), ("README", .plainText),
            ("LICENSE", .plainText), ("guide.rst", .plainText), ("Release 1.2", .plainText),
            ("App.swift", .code), ("index.js", .code), ("main.py", .code), ("build.sh", .code),
            ("index.html", .webPage), ("analysis.ipynb", .code), ("styles.css", .code), ("logo.svg", .code),
            ("Makefile", .code), ("Dockerfile", .code), ("page.mdx", .code), ("notes.lua", .code),
            ("config.json", .data), ("compose.yaml", .data), ("Cargo.toml", .data), ("Info.plist", .data),
            ("feed.xml", .data), (".env", .data),
            ("sales.csv", .table), ("export.tsv", .table),
            ("Photo.png", .image), ("scan.HEIC", .image),
            ("Clip.mov", .video), ("talk.mp4", .video),
            ("Voice memo.m4a", .audio), ("song.mp3", .audio), ("take.wav", .audio),
            ("notes.sqlite", .other),
        ]
        for (name, glyph) in expected {
            XCTAssertEqual(self.glyph(name), glyph, name)
        }
    }

    /// The bug this replaces: every text file wore the Markdown note's glyph.
    func testNoFileButMarkdownShowsTheMarkdownGlyph() {
        let markdown = WorkspaceFileGlyph.markdown.icon
        // Built a step at a time: one long sum of mapped arrays is more than Swift 6.2 type-checks.
        let extensionGroups: [Set<String>] = [
            WorkspaceDocumentSupport.textExtensions,
            WorkspaceDocumentSupport.htmlExtensions,
            WorkspaceDocumentSupport.notebookExtensions,
            WorkspaceDocumentSupport.imageExtensions,
            WorkspaceDocumentSupport.mediaExtensions,
        ]
        var names: [String] = []
        for extensions in extensionGroups {
            names.append(contentsOf: extensions.map { "file.\($0)" })
        }
        names.append(contentsOf: WorkspaceDocumentSupport.textFilenames)
        names.append(contentsOf: ["file.pdf", "file.sqlite", "unknown-kind-of-file"])
        for name in names {
            XCTAssertNotEqual(glyph(name).icon, markdown, name)
        }
        for kind in [WorkspaceDocumentKind.pdf, .text, .image, .media, .unsupported] {
            XCTAssertNotEqual(kind.icon, markdown, "\(kind)")
        }
    }

    func testEveryKindHasItsOwnGlyph() {
        let icons = WorkspaceFileGlyph.allCases.map(\.icon)
        XCTAssertEqual(Set(icons).count, icons.count, "Two kinds share a glyph")
    }

    /// Every file colour reads on the window and on the document in every theme, and no two are close
    /// enough to mistake for each other.
    func testFileColorsReadInEveryThemeAndStayApart() throws {
        for preset in MonknotThemeCatalog.lightPresets + MonknotThemeCatalog.darkPresets {
            let theme = preset.theme
            let colors = try WorkspaceFileColor.allCases.map { color in
                (color, try XCTUnwrap(RGBHex(theme.fileColorHex(color)), "\(theme.name) \(color)"))
            }
            for (color, rgb) in colors {
                for ground in [theme.background, theme.chromeSurfaceHex] {
                    XCTAssertGreaterThanOrEqual(
                        rgb.contrastRatio(with: try XCTUnwrap(RGBHex(ground))), 3, "\(theme.name) \(color) on \(ground)"
                    )
                }
                for (other, otherRGB) in colors where other != color {
                    XCTAssertGreaterThan(Self.difference(rgb, otherRGB), 0.06, "\(theme.name): \(color) and \(other)")
                }
            }
        }
    }

    /// How different two colours look: their distance in OKLab, where 0.02 is about the least seen.
    private static func difference(_ a: RGBHex, _ b: RGBHex) -> Double {
        let (a, b) = (OKLCH(a), OKLCH(b))
        func point(_ color: OKLCH) -> (Double, Double) {
            (color.chroma * cos(color.hue * .pi / 180), color.chroma * sin(color.hue * .pi / 180))
        }
        let (ax, ay) = point(a), (bx, by) = point(b)
        return sqrt(pow(a.lightness - b.lightness, 2) + pow(ax - bx, 2) + pow(ay - by, 2))
    }

    func testATabAndADocumentShowTheSameGlyph() {
        let root = URL(fileURLWithPath: "/workspace")
        for name in ["config.json", "todo.txt", "Product brief.md", "Voice memo.m4a"] {
            let document = WorkspaceDocument(url: root.appendingPathComponent(name), rootURL: root)
            XCTAssertEqual(WorkspaceTabItem(document: document).fileGlyph, document.fileGlyph, name)
        }
    }
}
