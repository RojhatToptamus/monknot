import MonknotCore
import XCTest

final class MonknotKeyboardShortcutCatalogTests: XCTestCase {
    private let allEntries = MonknotKeyboardShortcutCatalog.sections.flatMap(\.entries)

    func testShortcutsUseAppleKeySymbolsRatherThanWordsOrAscii() {
        for entry in allEntries {
            XCTAssertFalse(entry.shortcut.contains("Tab"), entry.title)
            XCTAssertFalse(entry.shortcut.hasSuffix("-"), "\(entry.title) uses an ASCII hyphen for minus")
        }
    }

    func testCatalogTitlesAreUnique() {
        let titles = allEntries.map(\.title)
        XCTAssertEqual(Set(titles).count, titles.count)
    }

    func testCatalogDoesNotAdvertiseUnroutedQuestionMarkOrTerminalPasteActions() {
        XCTAssertFalse(allEntries.contains {
            $0.shortcut == "?" || $0.title == "Keyboard Shortcuts Help"
        })
        XCTAssertFalse(allEntries.contains {
            $0.title == "Paste Selection into Terminal"
        })
    }
}
