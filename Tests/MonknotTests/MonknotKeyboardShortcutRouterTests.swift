import XCTest
import MonknotCore

final class MonknotKeyboardShortcutRouterTests: XCTestCase {
    /// Each shortcut runs its command where the command applies, and is left to the view with focus
    /// everywhere else.
    func testEachShortcutRunsOnlyWhereItsCommandApplies() {
        let note = shortcutContext(selectedDocumentKind: .markdown)
        let pdf = shortcutContext(selectedDocumentKind: .pdf)
        let nothingOpen = shortcutContext(selectedDocumentKind: nil)
        let busyNote = shortcutContext(selectedDocumentKind: .markdown, isBusy: true)
        let noWorkspace = shortcutContext(hasWorkspace: false)
        let busy = shortcutContext(isBusy: true)
        typealias Row = (
            key: String, modifiers: MonknotKeyboardShortcutModifiers, action: MonknotKeyboardShortcutAction,
            runs: [MonknotKeyboardShortcutContext], isLeftAlone: [MonknotKeyboardShortcutContext]
        )
        let rows: [Row] = [
            ("s", .command, .saveDocument, [note], [nothingOpen]),
            ("x", .command, .cutDocument, [note], [nothingOpen, busyNote]),
            ("c", .command, .copyDocument, [note], [nothingOpen, busyNote]),
            ("v", .command, .importPasteboard, [shortcutContext()], [noWorkspace, busy]),
            ("n", .command, .newMarkdown, [shortcutContext()], [noWorkspace, busy]),
            ("n", [.command, .shift], .newDailyNote, [shortcutContext()], []),
            ("o", .command, .openFolder, [shortcutContext()], []),
            ("p", .command, .showQuickOpen, [shortcutContext()], [noWorkspace]),
            ("w", .command, .closeTab, [shortcutContext(canCloseTab: true)], [shortcutContext()]),
            ("t", [.command, .shift], .reopenClosedTab, [shortcutContext(canReopenClosedTab: true)], [shortcutContext()]),
            ("p", [.command, .shift], .togglePinTab, [shortcutContext(canTogglePinTab: true)], [shortcutContext()]),
            ("\\", .command, .toggleSplitView, [shortcutContext(selectedDocumentKind: .markdown, canToggleSplitView: true)], [pdf]),
            ("l", [.command, .option], .toggleLinkInspection, [shortcutContext(selectedDocumentKind: .markdown, canInspectLinks: true)], [pdf]),
            ("o", [.command, .shift], .showGoToSymbol, [shortcutContext(selectedDocumentKind: .markdown, hasMarkdownOutline: true)], []),
            ("z", .command, .undoPDFAnnotation, [shortcutContext(selectedDocumentKind: .pdf, canUndoPDFAnnotation: true)],
             [pdf, shortcutContext(selectedDocumentKind: .markdown, canUndoPDFAnnotation: true)]),
            ("z", [.command, .shift], .redoPDFAnnotation, [shortcutContext(selectedDocumentKind: .pdf, canRedoPDFAnnotation: true)],
             [pdf, shortcutContext(selectedDocumentKind: .text, canRedoPDFAnnotation: true)]),
            ("f", .command, .showDocumentSearch, [note], [nothingOpen]),
            ("f", [.command, .shift], .showWorkspaceSearch, [shortcutContext()], [noWorkspace]),
            ("g", .command, .findNext, [note], []),
            ("g", [.command, .shift], .findPrevious, [note], []),
            ("=", .command, .zoomIn, [shortcutContext()], []),
            ("+", .command, .zoomIn, [shortcutContext()], []),
            ("-", .command, .zoomOut, [shortcutContext()], []),
            ("0", .command, .resetZoom, [shortcutContext()], []),
            ("j", [.command, .option], .toggleTerminal, [shortcutContext()], []),
            ("s", [.command, .control], .toggleSidebar, [shortcutContext()], []),
            ("\r", [.command, .control], .toggleTerminalFullscreen, [shortcutContext(canToggleTerminalFullscreen: true)], [shortcutContext()]),
            ("\n", [.command, .control], .toggleTerminalFullscreen, [shortcutContext(canToggleTerminalFullscreen: true)], [shortcutContext()]),
        ]
        for row in rows {
            let label = "\(row.modifiers) \(row.key.debugDescription)"
            for context in row.runs {
                XCTAssertEqual(action(for: row.key, modifiers: row.modifiers, context: context), row.action, label)
            }
            for context in row.isLeftAlone {
                XCTAssertNil(action(for: row.key, modifiers: row.modifiers, context: context), "\(label) where \(row.action) does not apply")
            }
        }
        // Return and the keypad's Enter by key code, as a keyboard layout without them sends.
        for keyCode: UInt16 in [36, 76] {
            let full = shortcutContext(canToggleTerminalFullscreen: true)
            XCTAssertEqual(action(for: "", modifiers: [.command, .control], keyCode: keyCode, context: full), .toggleTerminalFullscreen)
            XCTAssertNil(action(for: "", modifiers: [.command, .control], keyCode: keyCode, context: shortcutContext()))
        }
        XCTAssertNil(action(for: "k", modifiers: [.command, .shift], context: shortcutContext()))
    }

    func testWorkspaceReplaceUndoShortcutTakesPriorityOverPDFUndo() {
        XCTAssertEqual(
            action(
                for: "z",
                modifiers: [.command],
                context: shortcutContext(
                    selectedDocumentKind: .pdf,
                    canUndoPDFAnnotation: true,
                    canUndoWorkspaceReplace: true
                )
            ),
            .undoWorkspaceReplace
        )
    }

    func testQuestionMarkTypingIsNeverConsumed() {
        XCTAssertNil(action(for: "?", modifiers: [], context: shortcutContext()))
        XCTAssertNil(action(for: "?", modifiers: [.shift], context: shortcutContext()))
        XCTAssertNil(action(for: "/", modifiers: [.shift], context: shortcutContext()))
        XCTAssertNil(
            action(
                for: "?",
                modifiers: [],
                context: shortcutContext(isKeyboardShortcutsHelpPresented: true)
            )
        )
    }

    func testQuickOpenEscapeRespectsOverlayState() {
        XCTAssertEqual(
            action(
                for: "",
                modifiers: [],
                keyCode: MonknotKeyboardShortcutRouter.escapeKeyCode,
                context: shortcutContext(isQuickOpenPresented: true)
            ),
            .dismissQuickOpen
        )
        XCTAssertEqual(
            action(
                for: "",
                modifiers: [],
                keyCode: MonknotKeyboardShortcutRouter.escapeKeyCode,
                context: shortcutContext(isKeyboardShortcutsHelpPresented: true)
            ),
            .dismissKeyboardShortcutsHelp
        )
    }

    func testPickerArrowKeysMoveTheSelectionOnlyWhileAPickerIsOpen() {
        let up = MonknotKeyboardShortcutRouter.upArrowKeyCode
        let down = MonknotKeyboardShortcutRouter.downArrowKeyCode
        for context in [
            shortcutContext(isQuickOpenPresented: true),
            shortcutContext(selectedDocumentKind: .markdown, isSymbolQuickOpenPresented: true, hasMarkdownOutline: true),
        ] {
            XCTAssertEqual(action(for: "\u{F700}", modifiers: [], keyCode: up, context: context), .selectPreviousPickerResult)
            XCTAssertEqual(action(for: "\u{F701}", modifiers: [], keyCode: down, context: context), .selectNextPickerResult)
            // Modified arrows keep their text-field meaning (⇧ extends, ⌘ jumps).
            XCTAssertNil(action(for: "\u{F701}", modifiers: [.shift], keyCode: down, context: context))
            XCTAssertNil(action(for: "\u{F700}", modifiers: [.command], keyCode: up, context: context))
        }
        // Without a picker the editor and lists own the arrow keys.
        XCTAssertNil(action(for: "\u{F701}", modifiers: [], keyCode: down, context: shortcutContext(hasWorkspace: true)))
        XCTAssertNil(action(for: "\u{F700}", modifiers: [], keyCode: up, context: shortcutContext(isWorkspaceSearchPresented: true)))
    }

    func testOpenWorkspaceSearchDoesNotClaimOrdinaryResponderKeys() {
        let context = shortcutContext(
            selectedDocumentKind: .markdown,
            isWorkspaceSearchPresented: true
        )
        let ordinaryEvents: [(key: String, keyCode: UInt16?)] = [
            ("\r", 36),
            ("\t", 48),
            ("\u{7f}", 51),
            ("\u{F702}", 123),
            ("x", 7),
            ("", MonknotKeyboardShortcutRouter.escapeKeyCode),
        ]
        for panel in [shortcutContext(isLinkInspectionPresented: true), shortcutContext(isDocumentSearchPresented: true)] {
            XCTAssertNil(
                action(for: "", modifiers: [], keyCode: MonknotKeyboardShortcutRouter.escapeKeyCode, context: panel),
                "Esc goes to the open panel's own field"
            )
        }

        for event in ordinaryEvents {
            XCTAssertNil(
                action(
                    for: event.key,
                    modifiers: [],
                    keyCode: event.keyCode,
                    context: context
                ),
                "An open workspace search must not intercept ordinary key \(event.keyCode.map(String.init) ?? event.key.debugDescription)"
            )
        }
    }

    func testWorkspaceSearchNavigationFollowsTheFocusedOwner() {
        let workspaceSearchContext = shortcutContext(
            selectedDocumentKind: .markdown,
            isWorkspaceSearchPresented: true,
            isWorkspaceSearchFocused: true
        )
        XCTAssertEqual(
            action(for: "g", modifiers: [.command], context: workspaceSearchContext),
            .workspaceSearchNext
        )
        XCTAssertEqual(
            action(for: "g", modifiers: [.command, .shift], context: workspaceSearchContext),
            .workspaceSearchPrevious
        )

        let editorContext = shortcutContext(
            selectedDocumentKind: .markdown,
            isDocumentSearchPresented: true,
            isWorkspaceSearchPresented: true,
            isWorkspaceSearchFocused: false
        )
        XCTAssertEqual(action(for: "g", modifiers: [.command], context: editorContext), .findNext)
        XCTAssertEqual(action(for: "g", modifiers: [.command, .shift], context: editorContext), .findPrevious)
    }

    func testStandardTextEditingShortcutsAreNotConsumedByRouter() {
        XCTAssertNil(action(for: "a", modifiers: [.command], context: shortcutContext(selectedDocumentKind: .markdown)))
        XCTAssertNil(action(for: "a", modifiers: [.control], context: shortcutContext(selectedDocumentKind: .markdown)))
        XCTAssertNil(action(for: "f", modifiers: [.control], context: shortcutContext(selectedDocumentKind: .markdown)))
    }

    private func action(
        for key: String,
        modifiers: MonknotKeyboardShortcutModifiers,
        keyCode: UInt16? = nil,
        context: MonknotKeyboardShortcutContext? = nil
    ) -> MonknotKeyboardShortcutAction? {
        MonknotKeyboardShortcutRouter.action(
            for: MonknotKeyboardShortcutEvent(key: key, modifiers: modifiers, keyCode: keyCode),
            context: context ?? shortcutContext()
        )
    }

    private func shortcutContext(
        hasWorkspace: Bool = true,
        selectedDocumentKind: WorkspaceDocumentKind? = nil,
        canCloseTab: Bool = false,
        canReopenClosedTab: Bool = false,
        canTogglePinTab: Bool = false,
        canExportPDF: Bool = false,
        canUndoPDFAnnotation: Bool = false,
        canRedoPDFAnnotation: Bool = false,
        isDocumentSearchPresented: Bool = false,
        isQuickOpenPresented: Bool = false,
        isKeyboardShortcutsHelpPresented: Bool = false,
        isWorkspaceSearchPresented: Bool = false,
        isWorkspaceSearchFocused: Bool = false,
        isSymbolQuickOpenPresented: Bool = false,
        isLinkInspectionPresented: Bool = false,
        hasMarkdownOutline: Bool = false,
        canToggleSplitView: Bool = false,
        canInspectLinks: Bool = false,
        canUndoWorkspaceReplace: Bool = false,
        canToggleTerminalFullscreen: Bool = false,
        isBusy: Bool = false
    ) -> MonknotKeyboardShortcutContext {
        MonknotKeyboardShortcutContext(
            hasWorkspace: hasWorkspace,
            hasSelectedDocument: selectedDocumentKind != nil,
            selectedDocumentKind: selectedDocumentKind,
            canCloseTab: canCloseTab,
            canReopenClosedTab: canReopenClosedTab,
            canTogglePinTab: canTogglePinTab,
            canExportPDF: canExportPDF,
            canUndoPDFAnnotation: canUndoPDFAnnotation,
            canRedoPDFAnnotation: canRedoPDFAnnotation,
            isDocumentSearchPresented: isDocumentSearchPresented,
            isQuickOpenPresented: isQuickOpenPresented,
            isKeyboardShortcutsHelpPresented: isKeyboardShortcutsHelpPresented,
            isWorkspaceSearchPresented: isWorkspaceSearchPresented,
            isWorkspaceSearchFocused: isWorkspaceSearchFocused,
            isSymbolQuickOpenPresented: isSymbolQuickOpenPresented,
            isLinkInspectionPresented: isLinkInspectionPresented,
            hasMarkdownOutline: hasMarkdownOutline,
            canToggleSplitView: canToggleSplitView,
            canInspectLinks: canInspectLinks,
            canUndoWorkspaceReplace: canUndoWorkspaceReplace,
            canToggleTerminalFullscreen: canToggleTerminalFullscreen,
            isBusy: isBusy
        )
    }
}
