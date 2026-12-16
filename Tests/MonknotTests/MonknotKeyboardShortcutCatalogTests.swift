import MonknotCore
import XCTest

final class MonknotKeyboardShortcutCatalogTests: XCTestCase {
    private let allEntries = MonknotKeyboardShortcutCatalog.sections.flatMap(\.entries)

    /// The help lists a shortcut under the name of what it does: pressed where everything is possible,
    /// each one the window handles itself reaches that command. (The rest belong to a menu or to the
    /// view with focus.)
    func testEachListedShortcutReachesItsCommand() throws {
        let everything = MonknotKeyboardShortcutContext(
            hasWorkspace: true, hasSelectedDocument: true, selectedDocumentKind: .markdown, canCloseTab: true,
            canReopenClosedTab: true, canTogglePinTab: true, canExportPDF: true, canUndoPDFAnnotation: false,
            canRedoPDFAnnotation: false, isDocumentSearchPresented: false, isQuickOpenPresented: false,
            isKeyboardShortcutsHelpPresented: false, isWorkspaceSearchPresented: false, isWorkspaceSearchFocused: false,
            isSymbolQuickOpenPresented: false, isLinkInspectionPresented: false, hasMarkdownOutline: true,
            canToggleSplitView: true, canInspectLinks: true, canUndoWorkspaceReplace: true,
            canToggleTerminalFullscreen: true, isBusy: false
        )
        let commands: [String: MonknotKeyboardShortcutAction] = [
            "Quick Open": .showQuickOpen, "New Markdown": .newMarkdown, "Daily Note": .newDailyNote, "Save": .saveDocument,
            "Close Tab": .closeTab, "Reopen Closed Tab": .reopenClosedTab, "Pin or Unpin Tab": .togglePinTab,
            "Add Workspace": .openFolder, "Find in Workspace": .showWorkspaceSearch, "Undo Workspace Replace": .undoWorkspaceReplace,
            "Find in Document or Terminal": .showDocumentSearch, "Find Next": .findNext, "Find Previous": .findPrevious,
            "Go to Heading": .showGoToSymbol, "Inspect Links": .toggleLinkInspection, "Show or Hide Sidebar": .toggleSidebar,
            "Show or Hide Split Editor": .toggleSplitView, "Show or Hide Terminal Panel": .toggleTerminal,
            "Expand or Restore Terminal Panel": .toggleTerminalFullscreen, "Zoom In": .zoomIn, "Zoom Out": .zoomOut, "Actual Size": .resetZoom,
        ]
        let modifiers: [Character: MonknotKeyboardShortcutModifiers] = ["⌘": .command, "⇧": .shift, "⌥": .option, "⌃": .control]
        for (title, command) in commands {
            let entry = try XCTUnwrap(allEntries.first { $0.title == title }, "The help does not list \(title)")
            let held = entry.shortcut.compactMap { modifiers[$0] }.reduce(into: MonknotKeyboardShortcutModifiers()) { $0.formUnion($1) }
            let key = entry.shortcut.filter { modifiers[$0] == nil }
                .replacingOccurrences(of: "↩", with: "\r").replacingOccurrences(of: "−", with: "-").lowercased()
            XCTAssertEqual(
                MonknotKeyboardShortcutRouter.action(for: .init(key: key, modifiers: held, keyCode: nil), context: everything),
                command,
                "\(title) \(entry.shortcut)"
            )
        }
    }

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
}
