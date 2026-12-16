import CoreText
import XCTest
@testable import MonknotCore

final class FileNameElisionTests: XCTestCase {
    private let font = CTFontCreateUIFontForLanguage(.system, 13, nil)!

    private func width(_ text: String) -> CGFloat {
        let key = NSAttributedString.Key(kCTFontAttributeName as String)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [key: font]))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    /// At every width the name fits, keeps its start and its extension, and only grows as the room does.
    func testANameKeepsItsStartAndItsExtensionAtEveryWidth() {
        for (name, tail) in [
            ("04 - Meeting notes 12.05.2031.pdf", "\u{2026}pdf"), ("Résumé (final) – copy.md", "\u{2026}md"),
            ("A folder with a long name v1.2 beta", "\u{2026}"), ("日本語のとても長いファイル名.txt", "\u{2026}txt"),
        ] {
            var shown = 0
            for room in stride(from: width(tail) + 12, through: width(name) + 4, by: 1) {
                let elided = FileNameElision.elided(name, toFit: room, font: font)
                XCTAssertLessThanOrEqual(width(elided), room + 0.5, elided)
                guard elided != name else { continue }
                XCTAssertTrue(elided.hasSuffix(tail), elided)
                let start = elided.dropLast(tail.count)
                XCTAssertTrue(name.hasPrefix(start), elided)
                XCTAssertFalse(start.last.map { $0.isPunctuation || $0.isWhitespace } ?? false, elided)
                XCTAssertGreaterThanOrEqual(start.count, shown, elided)
                shown = start.count
            }
            XCTAssertEqual(FileNameElision.elided(name, toFit: width(name), font: font), name)
        }
    }
}
