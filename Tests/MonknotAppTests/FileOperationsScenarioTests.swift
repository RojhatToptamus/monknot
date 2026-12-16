import AppKit
import MonknotCore
import XCTest
@testable import MonknotApp

/// Adversarial sweep of copy, cut, paste, duplicate, rename, create and drop at the
/// `WorkspaceStore` level, through the same entry points the sidebar and ⌘C/⌘X/⌘V use.
/// Every clipboard here is a private named pasteboard.
@MainActor
final class FileOperationsScenarioTests: FileOperationsTestCase {

    // MARK: - Copy → Paste

    /// One Copy pasted into its own folder, another one, the workspace itself and an empty one: each
    /// Paste adds a copy under a free name and opens it, so it is revealed.
    func testEachPasteOfOneCopyTakesAFreeNameAndOpensItsCopy() async throws {
        let root = try makeRoot()
        try write("# A\n", "docs/a.md", in: root)
        try mkdir("Empty", in: root)
        try mkdir("Other", in: root)
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        store.putItemOnPasteboard(at: root.appendingPathComponent("docs/a.md"), cutting: false, pasteboard: pasteboard)
        for (destination, pasted) in [
            ("docs", "docs/a copy.md"), ("docs", "docs/a copy 2.md"), ("docs", "docs/a copy 3.md"),
            ("Other", "Other/a.md"), ("Other", "Other/a copy.md"), ("", "a.md"), ("Empty", "Empty/a.md"),
        ] {
            let url = destination.isEmpty ? nil : root.appendingPathComponent(destination)
            XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: url), pasted)
            await idle(store)
            XCTAssertNil(store.errorMessage, pasted)
            XCTAssertEqual(store.selectedDocument?.relativePath, pasted)
            XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(pasted), encoding: .utf8), "# A\n")
        }
        XCTAssertEqual(names("docs", in: root), ["a.md", "a copy.md", "a copy 2.md", "a copy 3.md"])
    }

    /// One Copy pasted twice gives two identical copies of the file as it was at Copy, its unsaved
    /// edits included; later edits do not reach them.
    func testRepeatedPastesOfOneCopyOfAnEditedFileProduceTheSameContent() async throws {
        let root = try makeRoot()
        try write("saved\n", "a.txt", in: root)
        let store = try await openStore(root, selecting: "a.txt")
        let a = try XCTUnwrap(doc(store, "a.txt"))
        _ = await waitUntil { !store.isDocumentLoading && store.documentText == "saved\n" }
        store.setOpenDocumentIDs([a.id])
        store.setDocumentText("unsaved edit\n")
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        store.putItemOnPasteboard(at: a.url, cutting: false, pasteboard: pasteboard)
        // What another app pastes is the same file.
        let exported = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL)
        XCTAssertEqual(try String(contentsOf: exported, encoding: .utf8), "unsaved edit\n")
        store.setDocumentText("edited after the Copy\n")
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)

        let first = try String(contentsOf: root.appendingPathComponent("a copy.txt"), encoding: .utf8)
        let second = try String(contentsOf: root.appendingPathComponent("a copy 2.txt"), encoding: .utf8)
        XCTAssertEqual(first, "unsaved edit\n")
        XCTAssertEqual(second, first)
    }

    /// A Paste copies the file as it was at Copy, as a Paste in another app does, even once the
    /// file has been saved over.
    func testRepeatedPastesAfterTheSourceWasSavedOverProduceTheSameContent() async throws {
        let root = try makeRoot()
        try write("v1\n", "a.txt", in: root)
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        store.putItemOnPasteboard(at: root.appendingPathComponent("a.txt"), cutting: false, pasteboard: pasteboard)
        // Saved over (atomically, as editors and Monknot's own save do) between Copy and Paste.
        try "v2\n".write(to: root.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)

        let first = try String(contentsOf: root.appendingPathComponent("a copy.txt"), encoding: .utf8)
        let second = try String(contentsOf: root.appendingPathComponent("a copy 2.txt"), encoding: .utf8)
        XCTAssertEqual(first, "v1\n")
        XCTAssertEqual(second, first)
    }

    /// Monknot knows it renamed the item, so a Copy or a Cut made before the rename follows it.
    func testPasteAfterARenameInMonknotTakesTheRenamedFile() async throws {
        for cutting in [false, true] {
            let root = try makeRoot()
            try write("x\n", "a.txt", in: root)
            try mkdir("Sub", in: root)
            let store = try await openStore(root)
            let pasteboard = makePasteboard()
            defer { pasteboard.releaseGlobally() }

            store.putItemOnPasteboard(at: root.appendingPathComponent("a.txt"), cutting: cutting, pasteboard: pasteboard)
            store.renameDocument(id: try XCTUnwrap(doc(store, "a.txt")).id, to: "b.txt")
            await settle(store)

            XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Sub")))
            await settle(store)
            XCTAssertNil(store.errorMessage, "cutting \(cutting)")
            XCTAssertEqual(names("Sub", in: root), ["b.txt"], "cutting \(cutting)")
            XCTAssertEqual(names("", in: root).contains("b.txt"), !cutting, "cutting \(cutting)")
        }
    }

    // MARK: - Cut → Paste

    func testCutPasteIntoItsOwnFolderLosesNothing() async throws {
        let root = try makeRoot()
        try write("x\n", "Sub/a.txt", in: root)
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        store.putItemOnPasteboard(at: root.appendingPathComponent("Sub/a.txt"), cutting: true, pasteboard: pasteboard)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Sub")))
        await settle(store)
        XCTAssertEqual(names("Sub", in: root), ["a.txt"])
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Sub/a.txt"), encoding: .utf8), "x\n")
        XCTAssertNil(store.errorMessage)
        XCTAssertFalse(store.hasPendingCut, "The Cut ends")
    }

    /// A move or a rename rewrites the links to the item and in it. Where one of them is in a note
    /// with unsaved changes, on disk, in its unsaved text, or in both, the move waits until the note
    /// is saved: it changes nothing and loses no text.
    func testAMoveWaitsWhileItWouldChangeALinkInAnUnsavedNote() async throws {
        let rows: [(name: String, note: String, onDisk: String, unsaved: String, item: String)] = [
            ("only on disk, in the moved folder", "Folder/n.md", "# N\n[top](../top.md)\n", "# N edited\n", "Folder"),
            ("only in the unsaved text", "n.md", "# N\n", "# N\n[top](top.md)\n", "top.md"),
            ("in both", "n.md", "[top](top.md)\n", "[top](top.md) typing\n", "top.md"),
        ]
        for row in rows {
            let root = try makeRoot()
            try write("# Top\n", "top.md", in: root)
            try write(row.onDisk, row.note, in: root)
            try mkdir("Archive", in: root)
            let store = try await openStore(root, selecting: row.note)
            _ = await waitUntil { store.documentText == row.onDisk }
            let note = try XCTUnwrap(doc(store, row.note))
            store.setOpenDocumentIDs([note.id])
            store.setDocumentText(row.unsaved)
            let item = root.appendingPathComponent(row.item)

            XCTAssertTrue(store.moveItem(id: item.path, toDirectory: root.appendingPathComponent("Archive")), row.name)
            await settle(store)
            XCTAssertNil(store.pendingMarkdownLinkMoveReview, row.name)
            XCTAssertEqual(store.errorMessage, "Save n.md first: this move updates the links in it.", row.name)
            XCTAssertTrue(FileManager.default.fileExists(atPath: item.path), row.name)
            XCTAssertEqual(names("Archive", in: root), [], row.name)
            XCTAssertEqual(store.documentText, row.unsaved, row.name)
            XCTAssertEqual(try String(contentsOf: note.url, encoding: .utf8), row.onDisk, row.name)
        }
    }

    /// A move that would leave a relative link in a note's unsaved text pointing nowhere waits
    /// for a save; the same note with no such link moves, its unsaved text with it.
    func testMovingANoteIsRefusedOnlyWhileItsUnsavedTextHasALinkTheMoveChanges() async throws {
        let root = try makeRoot()
        try write("# N\n", "Notes/n.md", in: root)
        try write("# Top\n", "top.md", in: root)
        try mkdir("Archive/Deep", in: root)
        let store = try await openStore(root, selecting: "Notes/n.md")
        let n = try XCTUnwrap(doc(store, "Notes/n.md"))
        _ = await waitUntil { !store.isDocumentLoading }
        store.setOpenDocumentIDs([n.id])
        store.setDocumentText("# N\n[top](../top.md)\n")

        XCTAssertTrue(store.moveItem(id: n.id, toDirectory: root.appendingPathComponent("Archive/Deep")))
        await settle(store)
        XCTAssertEqual(store.errorMessage, "Save n.md first: this move updates the links in it.")
        XCTAssertEqual(names("Notes", in: root), ["n.md"])

        // Unsaved text with no link the move changes moves with the note.
        store.setDocumentText("# N\nNo links.\n")
        XCTAssertTrue(store.moveItem(id: n.id, toDirectory: root.appendingPathComponent("Archive/Deep")))
        await settle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("Archive/Deep", in: root), ["n.md"])
        XCTAssertEqual(store.documentText, "# N\nNo links.\n")
    }

    func testCutFolderWithAnOpenUnsavedNoteMovesAndKeepsTheEdit() async throws {
        let root = try makeRoot()
        try write("# N\n", "Folder/n.md", in: root)
        try mkdir("Archive", in: root)
        let store = try await openStore(root, selecting: "Folder/n.md")
        let n = try XCTUnwrap(doc(store, "Folder/n.md"))
        _ = await waitUntil { !store.isDocumentLoading }
        store.setOpenDocumentIDs([n.id])
        store.setDocumentText("# N edited\n")
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        store.putItemOnPasteboard(at: root.appendingPathComponent("Folder"), cutting: true, pasteboard: pasteboard)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Archive")))
        await settle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.selectedDocument?.relativePath, "Archive/Folder/n.md")
        XCTAssertEqual(store.documentText, "# N edited\n")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Archive/Folder/n.md"), encoding: .utf8), "# N\n")
    }

    func testCutInOneWindowWithUnsavedEditsIsNotMovedByAnotherWindow() async throws {
        let rootA = try makeRoot()
        let rootB = try makeRoot()
        try write("disk\n", "a.txt", in: rootA)
        let windowA = try await openStore(rootA, selecting: "a.txt")
        let windowB = try await openStore(rootB)
        let a = try XCTUnwrap(doc(windowA, "a.txt"))
        _ = await waitUntil { !windowA.isDocumentLoading }
        windowA.setOpenDocumentIDs([a.id])
        windowA.setDocumentText("unsaved\n")
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        windowA.putItemOnPasteboard(at: a.url, cutting: true, pasteboard: pasteboard)
        XCTAssertTrue(windowB.pasteFromPasteboard(pasteboard, into: nil))
        await idle(windowB)
        XCTAssertEqual(windowB.errorMessage, "Save or close a.txt in its window first.")
        XCTAssertEqual(names("", in: rootA), ["a.txt"])
        XCTAssertEqual(names("", in: rootB), [])
        XCTAssertEqual(windowA.documentText, "unsaved\n")

        let saved = await windowA.saveDocument(id: a.id)
        XCTAssertTrue(saved)
        XCTAssertTrue(windowB.pasteFromPasteboard(pasteboard, into: nil))
        await idle(windowB)
        XCTAssertNil(windowB.errorMessage)
        XCTAssertEqual(try String(contentsOf: rootB.appendingPathComponent("a.txt"), encoding: .utf8), "unsaved\n")
        XCTAssertEqual(names("", in: rootA), [])
    }

    /// Two windows on one workspace: a Cut in one and Paste in the other is a link-aware move.
    func testCutInOneWindowPastedInAnotherWindowOfTheSameWorkspaceUpdatesLinks() async throws {
        let root = try makeRoot()
        try write("# T\n", "target.md", in: root)
        try write("See [t](target.md)\n", "index.md", in: root)
        try mkdir("Archive", in: root)
        let windowA = try await openStore(root)
        let windowB = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        windowA.putItemOnPasteboard(at: root.appendingPathComponent("target.md"), cutting: true, pasteboard: pasteboard)
        XCTAssertTrue(windowB.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Archive")))
        await settle(windowB)
        XCTAssertNil(windowB.errorMessage)
        XCTAssertEqual(names("Archive", in: root), ["target.md"])
        XCTAssertTrue(try String(contentsOf: root.appendingPathComponent("index.md"), encoding: .utf8).contains("Archive/target.md"))
    }

    // MARK: - Names

    func testCopyDuplicateAndRenameWithAwkwardNames() async throws {
        let root = try makeRoot()
        let long = String(repeating: "l", count: 200)
        try write("# r\n", "Résumé 📄 notes.MD", in: root)
        try write("t\n", "v1.2/read me.TXT", in: root)
        try write("t\n", "\(long).md", in: root)
        try write("make\n", "Makefile", in: root)
        try mkdir("_drafts", in: root)
        let store = try await openStore(root)

        store.duplicateItem(at: root.appendingPathComponent("Résumé 📄 notes.MD"))
        await idle(store)
        store.duplicateItem(at: root.appendingPathComponent("v1.2"))
        await idle(store)
        store.duplicateItem(at: root.appendingPathComponent("v1.2/read me.TXT"))
        await idle(store)
        store.duplicateItem(at: root.appendingPathComponent("_drafts"))
        await idle(store)
        store.duplicateItem(at: root.appendingPathComponent("\(long).md"))
        await idle(store)
        for _ in 0..<2 {
            store.duplicateItem(at: root.appendingPathComponent("Makefile"))
            await idle(store)
        }

        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(names("", in: root).isSuperset(of: ["Résumé 📄 notes copy.MD", "v1.2 copy", "_drafts copy", "\(long) copy.md", "Makefile copy", "Makefile copy 2"]))
        XCTAssertEqual(names("v1.2", in: root), ["read me.TXT", "read me copy.TXT"])
        XCTAssertNotNil(doc(store, "Résumé 📄 notes copy.MD"))
        XCTAssertNotNil(doc(store, "v1.2 copy/read me.TXT"))

        let folder = try XCTUnwrap(store.rootNode?.children?.first { $0.name == "v1.2" })
        store.renameFolder(id: folder.id, to: "v1.3 ☕️")
        await settle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertNotNil(doc(store, "v1.3 ☕️/read me.TXT"))
    }

    /// A name longer than macOS allows is refused while the name sheet is still open.
    func testOverlongNamesAreRefusedByValidationBeforeTheSheetCloses() async throws {
        let root = try makeRoot()
        try write("x\n", "a.md", in: root)
        let store = try await openStore(root)
        let tooLong = String(repeating: "n", count: 260) + ".md"

        XCTAssertNotNil(store.validationMessage(forNewItemNamed: tooLong, in: nil, isDirectory: false))
        XCTAssertNotNil(store.validationMessage(forRenaming: root.appendingPathComponent("a.md"), to: tooLong, isDirectory: false))
        // 85 Hangul syllables fill the limit (3 each once decomposed); a rename's kept extension
        // takes the name past it.
        let longRename = String(repeating: "한", count: 85)
        XCTAssertNotNil(store.validationMessage(forRenaming: root.appendingPathComponent("a.md"), to: longRename, isDirectory: false))
        XCTAssertNil(store.validationMessage(forNewItemNamed: longRename, in: nil, isDirectory: true))
        store.createFile(named: tooLong)
        await idle(store)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertEqual(names("", in: root), ["a.md"])
    }

    /// A name that is empty, a path, taken (in any case, by a file or a folder), or one the sidebar
    /// hides is refused with a reason, in the name sheet and after it; nothing on disk changes and
    /// the open note stays open.
    func testRefusedNewNamesTouchNothing() async throws {
        let root = try makeRoot()
        try write("x\n", "Notes.md", in: root)
        try mkdir("Folder", in: root)
        let store = try await openStore(root, selecting: "Notes.md")
        _ = await waitUntil { store.documentText == "x\n" }
        let open = store.selectedDocumentID
        let before = names("", in: root)

        let invalid = ["", "   ", "\n", ".", "..", "a/b.md", "a:b.md", ".hidden.md", ".env", "notes.md", "NOTES.MD"]
        for (isDirectory, refused) in [
            (false, invalid + ["notes", "Notes"]),
            (true, invalid + ["folder", "dist", "node_modules", ".config", "Notes.rtfd"]),
        ] {
            for name in refused {
                let label = "\(isDirectory ? "Folder" : "File") \(name.debugDescription)"
                XCTAssertNotNil(store.validationMessage(forNewItemNamed: name, in: nil, isDirectory: isDirectory), label)
                store.errorMessage = nil
                if isDirectory { store.createFolder(named: name) } else { store.createFile(named: name) }
                await idle(store)
                XCTAssertNotNil(store.errorMessage, label)
                XCTAssertEqual(names("", in: root), before, label)
            }
        }
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Notes.md"), encoding: .utf8), "x\n")
        XCTAssertEqual(store.selectedDocumentID, open)
        XCTAssertEqual(store.documentText, "x\n")
    }

    // MARK: - Duplicate

    func testDuplicateFolderCarriesTheUnsavedEditsOfItsOpenDocumentsLikeDuplicateFileDoes() async throws {
        let root = try makeRoot()
        try write("disk\n", "Folder/a.txt", in: root)
        let store = try await openStore(root, selecting: "Folder/a.txt")
        let a = try XCTUnwrap(doc(store, "Folder/a.txt"))
        _ = await waitUntil { !store.isDocumentLoading }
        store.setOpenDocumentIDs([a.id])
        store.setDocumentText("unsaved\n")

        store.duplicateItem(at: a.url)
        await idle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent("Folder/a copy.txt"), encoding: .utf8), "unsaved\n")
        XCTAssertEqual(store.selectedDocument?.relativePath, "Folder/a copy.txt")
        XCTAssertFalse(store.saveState(for: a.id).isClean, "The original is still unsaved")

        store.selectDocument(id: a.id)
        _ = await waitUntil { !store.isDocumentLoading }
        store.duplicateItem(at: root.appendingPathComponent("Folder"))
        await idle(store)
        let inFolderCopy = try String(contentsOf: root.appendingPathComponent("Folder copy/a.txt"), encoding: .utf8)
        XCTAssertEqual(inFolderCopy, "unsaved\n")
        XCTAssertEqual(try String(contentsOf: a.url, encoding: .utf8), "disk\n")
    }

    // MARK: - Commands while busy

    /// A command given while another file operation runs is refused with a reason, never dropped
    /// silently, never queued, and changes nothing.
    func testACommandDuringAFileOperationIsRefusedWithAReason() async throws {
        let root = try makeRoot()
        try write("x\n", "a.txt", in: root)
        try mkdir("Sub", in: root)
        let outside = try makeRoot()
        try write("o\n", "o.txt", in: outside)
        let scanner = GatedWorkspaceScanner()
        let store = try await openStore(root, scanner: scanner)
        let a = try XCTUnwrap(doc(store, "a.txt"))
        let external = outside.appendingPathComponent("o.txt")

        scanner.hold()
        store.duplicateItem(at: a.url)
        XCTAssertTrue(store.isBusy)
        let commands: [(String, () -> Void)] = [
            ("New File", { store.createFile(named: "new.txt") }),
            ("New Folder", { store.createFolder(named: "New") }),
            ("Rename", { store.renameDocument(id: a.id, to: "b.txt") }),
            ("Move", { store.moveItem(id: a.id, toDirectory: root.appendingPathComponent("Sub")) }),
            ("Duplicate", { store.duplicateItem(at: a.url) }),
            ("Paste", { store.importPasteboardItems([.fileURL(external)]) }),
            ("Drop", { store.dropFileURLs([external], into: nil, copying: true) }),
        ]
        for (name, command) in commands {
            store.errorMessage = nil
            command()
            XCTAssertEqual(store.errorMessage, "Wait for the current file operation to finish, then try again.", name)
        }
        scanner.release()
        await idle(store)
        XCTAssertEqual(names("", in: root), ["Sub", "a.txt", "a copy.txt"])
        XCTAssertEqual(names("Sub", in: root), [])
    }

    // MARK: - Foreign clipboard contents

    func testPasteFinderFilesSingleMultipleAndFolder() async throws {
        let root = try makeRoot()
        try mkdir("Sub", in: root)
        let outside = try makeRoot()
        try write("1\n", "one.txt", in: outside)
        try write("2\n", "two.md", in: outside)
        try write("3\n", "Dir/three.md", in: outside)
        try mkdir("Dir/Empty", in: outside)
        try write("# Open\n", "Sub/open.md", in: root)
        let store = try await openStore(root, selecting: "Sub/open.md")
        let selected = store.selectedDocumentID
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.writeObjects([outside.appendingPathComponent("one.txt") as NSURL])
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        pasteboard.clearContents()
        pasteboard.writeObjects([outside.appendingPathComponent("one.txt") as NSURL, outside.appendingPathComponent("two.md") as NSURL])
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Sub")))
        await idle(store)
        XCTAssertEqual(store.revealedFolder?.folderID, root.appendingPathComponent("Sub").path, "The sidebar opens the folder")
        pasteboard.clearContents()
        pasteboard.writeObjects([outside.appendingPathComponent("Dir") as NSURL])
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Sub")))
        await idle(store)
        // Pasting the same Finder file again into the same folder.
        pasteboard.clearContents()
        pasteboard.writeObjects([outside.appendingPathComponent("one.txt") as NSURL])
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)

        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("", in: root), ["Sub", "one.txt", "one copy.txt"])
        XCTAssertEqual(names("Sub", in: root), ["open.md", "one.txt", "two.md", "Dir"])
        XCTAssertNotNil(doc(store, "Sub/Dir/three.md"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sub/Dir/Empty").path))
        XCTAssertEqual(store.selectedDocumentID, selected, "Files pasted from another app leave the open note open")
        XCTAssertEqual(names("", in: outside), ["one.txt", "two.md", "Dir"], "Finder originals changed")
    }

    func testPastePlainTextCreatesANoteTitledFromItsFirstLine() async throws {
        let root = try makeRoot()
        try mkdir("Sub", in: root)
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("Shopping list\nmilk\neggs", forType: .string)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        let first = try XCTUnwrap(store.selectedDocument)
        XCTAssertTrue(first.relativePath.hasPrefix("inbox/") && first.relativePath.hasSuffix(" Shopping list.md"), first.relativePath)
        _ = await waitUntil { !store.isDocumentLoading }
        XCTAssertEqual(store.documentText, "# Shopping list\n\nShopping list\nmilk\neggs\n")

        pasteboard.clearContents()
        pasteboard.setString("Meeting: Q3 plan\nagenda", forType: .string)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        let second = try XCTUnwrap(store.selectedDocument)
        XCTAssertTrue(second.relativePath.hasSuffix(" Meeting - Q3 plan.md"), second.relativePath)
        _ = await waitUntil { !store.isDocumentLoading }
        XCTAssertTrue(store.documentText.hasPrefix("# Meeting: Q3 plan\n"), store.documentText)

        pasteboard.clearContents()
        pasteboard.setString("A/B testing\nresults", forType: .string)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        XCTAssertTrue(store.selectedDocument?.relativePath.hasSuffix(" A-B testing.md") == true, store.selectedDocument?.relativePath ?? "")

        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Sub")))
        await idle(store)
        XCTAssertTrue(store.selectedDocument?.relativePath.hasPrefix("Sub/inbox/") == true, "In the folder it is pasted into")
    }

    func testPastedImagesBecomeFilesInTheirFolder() async throws {
        let root = try makeRoot()
        try mkdir("Pics", in: root)
        let store = try await openStore(root)
        let png = try solidPNG(CGSize(width: 4, height: 4))
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Pics")))
        await idle(store)
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: root.appendingPathComponent("Pics")))
        await idle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("Pics", in: root), ["Pasted Image.png", "Pasted Image copy.png"])
        XCTAssertNotNil(doc(store, "Pics/Pasted Image.png"))

        // Two at once, and one whose name would lead out of the workspace.
        store.importPasteboardItems([.pngImageData(png), .pngImageData(png)])
        await idle(store)
        XCTAssertEqual(names("", in: root), ["Pics", "Pasted Image.png", "Pasted Image copy.png"])
        store.importPasteboardItems([.pngImageData(png, suggestedName: "../escape.png")])
        await idle(store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.deletingLastPathComponent().appendingPathComponent("escape.png").path))
    }

    /// Rich text copied from apps that publish only RTF or HTML becomes a note of its text.
    func testPasteRichTextOnlyClipboardCreatesANote() async throws {
        let root = try makeRoot()
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        let rtf = try NSAttributedString(string: "Rich words here").data(
            from: NSRange(location: 0, length: 15),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        pasteboard.clearContents()
        pasteboard.setData(rtf, forType: .rtf)
        let rtfPasted = store.pasteFromPasteboard(pasteboard, into: nil)
        await idle(store)

        pasteboard.clearContents()
        pasteboard.setString("<p>Html words here</p>", forType: .html)
        let htmlPasted = store.pasteFromPasteboard(pasteboard, into: nil)
        await idle(store)

        XCTAssertTrue(rtfPasted, "RTF-only clipboard")
        XCTAssertTrue(htmlPasted, "HTML-only clipboard")
        XCTAssertNil(store.errorMessage)
        _ = await waitUntil { !store.isDocumentLoading }
        XCTAssertTrue(store.selectedDocument?.relativePath.hasSuffix(" Html words here.md") == true, store.selectedDocument?.relativePath ?? "")
        XCTAssertTrue(store.documentText.contains("Html words here"), store.documentText)
        XCTAssertFalse(store.documentText.contains("<p>"), store.documentText)
    }

    // MARK: - Finder drops

    /// Each moved item updates the links to it, after its own review; a folder and a file inside
    /// it dropped together move as the folder.
    func testFinderDropOfSeveralWorkspaceItemsUpdatesLinksAndFollowsEarlierMoves() async throws {
        let root = try makeRoot()
        try write("# A\n", "a.md", in: root)
        try write("# N\n", "Notes/n.md", in: root)
        try write("[a](a.md) [n](Notes/n.md)\n", "index.md", in: root)
        try mkdir("Archive", in: root)
        let store = try await openStore(root)
        let urls = ["a.md", "Notes", "Notes/n.md"].map { root.appendingPathComponent($0) }

        store.dropFileURLs(urls, into: root.appendingPathComponent("Archive"), copying: false)
        for _ in 0..<3 {
            _ = await waitUntil { !store.isBusy }
            if let review = store.pendingMarkdownLinkMoveReview {
                store.confirmMarkdownLinkMoveReview(id: review.id)
            }
        }
        await settle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("Archive", in: root), ["a.md", "Notes"])
        XCTAssertEqual(names("Archive/Notes", in: root), ["n.md"])
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("index.md"), encoding: .utf8),
            "[a](Archive/a.md) [n](Archive/Notes/n.md)\n"
        )
    }

    /// One drop of a workspace item and outside ones moves the first and copies the others, and says
    /// that a copy the sidebar does not list (a hidden file) will not show.
    func testADropOfWorkspaceAndOutsideItemsMovesOneAndCopiesTheOthers() async throws {
        let root = try makeRoot()
        let outside = try makeRoot()
        try write("a\n", "a.txt", in: root)
        try write("o\n", "o.txt", in: outside)
        try write("SECRET=1\n", ".env", in: outside)
        try mkdir("Sub", in: root)
        let store = try await openStore(root)

        store.dropFileURLs(
            [root.appendingPathComponent("a.txt"), outside.appendingPathComponent("o.txt"), outside.appendingPathComponent(".env")],
            into: root.appendingPathComponent("Sub")
        )
        _ = await waitUntil { self.names("Sub", in: root).count == 3 && !store.isBusy }
        await idle(store)
        XCTAssertEqual(names("Sub", in: root), ["a.txt", "o.txt", ".env"])
        XCTAssertEqual(names("", in: root), ["Sub"])
        XCTAssertEqual(names("", in: outside), ["o.txt", ".env"])
        XCTAssertEqual(store.errorMessage, "Pasted .env, but Monknot does not show this kind of item.")
    }

    /// A drop of several items goes on past an item that cannot move, as Finder does, and says
    /// once at the end what did not move and why.
    func testFinderDropSkipsAnItemThatCannotMoveAndReportsIt() async throws {
        let root = try makeRoot()
        for name in ["a.txt", "b.txt", "c.txt", "Sub/b.txt"] {
            try write("\(name)\n", name, in: root)
        }
        let store = try await openStore(root)

        store.dropFileURLs(["a.txt", "b.txt", "c.txt"].map { root.appendingPathComponent($0) }, into: root.appendingPathComponent("Sub"))
        _ = await waitUntil { self.names("Sub", in: root).count == 3 && !store.isBusy }
        await idle(store)
        XCTAssertEqual(names("Sub", in: root), ["a.txt", "b.txt", "c.txt"])
        XCTAssertEqual(names("", in: root), ["Sub", "b.txt"])
        XCTAssertEqual(store.errorMessage, "Moved 2 items. b.txt wasn't moved: An item named b.txt already exists.")
    }

    /// Cancelling the link review of one item of a drop stops the drop and says how many items
    /// stayed where they were.
    func testCancellingALinkReviewDuringADropStopsItAndSaysWhatWasLeft() async throws {
        let root = try makeRoot()
        try write("x\n", "x.txt", in: root)
        try write("# A\n", "a.md", in: root)
        try write("y\n", "y.txt", in: root)
        try write("[a](a.md)\n", "index.md", in: root)
        try mkdir("Archive", in: root)
        let store = try await openStore(root)

        store.dropFileURLs(["x.txt", "a.md", "y.txt"].map { root.appendingPathComponent($0) }, into: root.appendingPathComponent("Archive"))
        _ = await waitUntil { store.pendingMarkdownLinkMoveReview != nil }
        let review = try XCTUnwrap(store.pendingMarkdownLinkMoveReview)
        store.cancelMarkdownLinkMoveReview(id: review.id)
        try await Task.sleep(nanoseconds: 300_000_000)
        await idle(store)

        XCTAssertEqual(names("Archive", in: root), ["x.txt"])
        XCTAssertEqual(names("", in: root), ["Archive", "a.md", "index.md", "y.txt"])
        XCTAssertEqual(store.errorMessage, "Moved 1 item. 2 items weren't moved.")
    }

    /// A drop's remaining moves belong to the drop: another operation that begins while one of its
    /// link reviews is open ends the drop, and finishing that operation moves nothing more.
    func testAnotherOperationEndsAPendingDropAndItsMovesNeverRun() async throws {
        let root = try makeRoot()
        try write("# A\n", "a.md", in: root)
        try write("b\n", "b.txt", in: root)
        try write("o\n", "other.txt", in: root)
        try write("[a](a.md)\n", "index.md", in: root)
        try mkdir("Archive", in: root)
        let store = try await openStore(root)
        let other = try XCTUnwrap(doc(store, "other.txt"))

        store.dropFileURLs(["a.md", "b.txt"].map { root.appendingPathComponent($0) }, into: root.appendingPathComponent("Archive"))
        _ = await waitUntil { store.pendingMarkdownLinkMoveReview != nil }
        XCTAssertNotNil(store.pendingMarkdownLinkMoveReview)

        store.renameDocument(id: other.id, to: "renamed.txt")
        await settle(store)
        try await Task.sleep(nanoseconds: 300_000_000)
        await settle(store)

        XCTAssertNil(store.pendingMarkdownLinkMoveReview)
        XCTAssertEqual(names("Archive", in: root), [])
        XCTAssertEqual(names("", in: root), ["Archive", "a.md", "b.txt", "index.md", "renamed.txt"])
    }

    /// A drop made while an earlier drop waits for its link review replaces that drop.
    func testADropWhileALinkReviewIsOpenReplacesTheEarlierDrop() async throws {
        let root = try makeRoot()
        try write("# A\n", "a.md", in: root)
        try write("b\n", "b.txt", in: root)
        try write("c\n", "c.txt", in: root)
        try write("[a](a.md)\n", "index.md", in: root)
        try mkdir("Archive", in: root)
        let store = try await openStore(root)

        store.dropFileURLs(["a.md", "b.txt"].map { root.appendingPathComponent($0) }, into: root.appendingPathComponent("Archive"))
        _ = await waitUntil { store.pendingMarkdownLinkMoveReview != nil }
        XCTAssertNotNil(store.pendingMarkdownLinkMoveReview)

        store.dropFileURLs([root.appendingPathComponent("c.txt")], into: root.appendingPathComponent("Archive"))
        _ = await waitUntil { self.names("Archive", in: root) == ["c.txt"] && !store.isBusy }
        await settle(store)
        XCTAssertNil(store.pendingMarkdownLinkMoveReview)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("Archive", in: root), ["c.txt"])
        XCTAssertEqual(names("", in: root), ["Archive", "a.md", "b.txt", "index.md"])
    }

    /// Paste (and Finder drop) copies in every item. Files of any type are listed; hidden files and
    /// folders the sidebar hides are copied in too, and the message says they will not show, as
    /// New File does.
    func testPastingFinderItemsTheSidebarDoesNotListIsNotSilent() async throws {
        let root = try makeRoot()
        let outside = try makeRoot()
        try write("zip", "archive.zip", in: outside)
        try write("doc", "report.docx", in: outside)
        try write("SECRET=1\n", ".env", in: outside)
        try write("# x\n", "dist/inner.md", in: outside)
        try write("# shown\n", "shown.md", in: outside)
        let store = try await openStore(root)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.writeObjects(["archive.zip", "report.docx", ".env", "dist", "shown.md"].map { outside.appendingPathComponent($0) as NSURL })
        XCTAssertTrue(store.pasteFromPasteboard(pasteboard, into: nil))
        await idle(store)
        XCTAssertEqual(names("", in: root), ["archive.zip", "report.docx", ".env", "dist", "shown.md"], "Every item is copied in")
        XCTAssertEqual(store.rootNode?.children?.map(\.name) ?? [], ["archive.zip", "report.docx", "shown.md"])
        XCTAssertEqual(doc(store, "report.docx")?.kind, .unsupported)
        let message = try XCTUnwrap(store.errorMessage)
        for name in [".env", "dist", "does not show these kinds of items"] {
            XCTAssertTrue(message.contains(name), message)
        }
        for name in ["archive.zip", "report.docx", "shown.md"] {
            XCTAssertFalse(message.contains(name), message)
        }

        store.dropFileURLs([outside.appendingPathComponent(".env")], into: nil)
        await idle(store)
        XCTAssertEqual(store.errorMessage, "Pasted .env copy, but Monknot does not show this kind of item.")
    }

    /// An unsaved note does not stop renaming or moving items it does not link to.
    func testRenamingAnUnrelatedFileWhileANoteIsUnsavedWorks() async throws {
        let root = try makeRoot()
        try write("# a\n", "a.md", in: root)
        try write("x\n", "Other/b.txt", in: root)
        let store = try await openStore(root, selecting: "a.md")
        let a = try XCTUnwrap(doc(store, "a.md"))
        _ = await waitUntil { !store.isDocumentLoading }
        store.setOpenDocumentIDs([a.id])
        store.setDocumentText("# a typing\n")

        let b = try XCTUnwrap(doc(store, "Other/b.txt"))
        store.renameDocument(id: b.id, to: "c.txt")
        await settle(store)
        let renameError = store.errorMessage
        store.errorMessage = nil
        store.moveItem(id: root.appendingPathComponent("Other/c.txt").path, toDirectory: nil)
        await settle(store)
        let moveError = store.errorMessage
        XCTAssertEqual(store.documentText, "# a typing\n")
        XCTAssertNil(renameError)
        XCTAssertNil(moveError)
        XCTAssertEqual(names("", in: root), ["a.md", "Other", "c.txt"])
        XCTAssertFalse(store.saveState(for: a.id).isClean)
    }

    /// A refused rename works once the note that links to the item is saved, and updates its link.
    func testARenameRefusedForAnUnsavedLinkWorksOnceTheNoteIsSaved() async throws {
        let root = try makeRoot()
        try write("[b](Other/b.txt)\n", "a.md", in: root)
        try write("x\n", "Other/b.txt", in: root)
        let store = try await openStore(root, selecting: "a.md")
        let a = try XCTUnwrap(doc(store, "a.md"))
        _ = await waitUntil { !store.isDocumentLoading }
        store.setOpenDocumentIDs([a.id])
        store.setDocumentText("[b](Other/b.txt) typing\n")

        let b = try XCTUnwrap(doc(store, "Other/b.txt"))
        store.renameDocument(id: b.id, to: "c.txt")
        await idle(store)
        XCTAssertNil(store.pendingMarkdownLinkMoveReview)
        XCTAssertEqual(store.errorMessage, "Save a.md first: this move updates the links in it.")
        XCTAssertEqual(names("Other", in: root), ["b.txt"])
        XCTAssertEqual(store.documentText, "[b](Other/b.txt) typing\n")

        let saved = await store.saveDocument(id: a.id)
        XCTAssertTrue(saved)
        store.renameDocument(id: b.id, to: "c.txt")
        await settle(store)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(names("Other", in: root), ["c.txt"])
        XCTAssertEqual(try String(contentsOf: a.url, encoding: .utf8), "[b](Other/c.txt) typing\n")
    }

    /// As Finder does, a long name is shortened to fit " copy".
    func testDuplicateOfALongNameFitsTheCopySuffix() async throws {
        let root = try makeRoot()
        let base = String(repeating: "d", count: 250)
        try write("x\n", "\(base).md", in: root)
        try mkdir(String(repeating: "f", count: 252), in: root)
        let store = try await openStore(root)

        store.duplicateItem(at: root.appendingPathComponent("\(base).md"))
        await idle(store)
        let fileError = store.errorMessage
        store.errorMessage = nil
        store.duplicateItem(at: root.appendingPathComponent(String(repeating: "f", count: 252)))
        await idle(store)
        let folderError = store.errorMessage
        XCTAssertNil(fileError)
        XCTAssertNil(folderError)
        XCTAssertTrue(names("", in: root).isSuperset(of: [
            String(repeating: "d", count: 247) + " copy.md",
            String(repeating: "f", count: 250) + " copy",
        ]), "\(names("", in: root))")
    }

    // MARK: - Concurrency and external changes

    /// The real watcher is on: another process adds and removes files while Monknot duplicates.
    func testExternalChangesDuringADuplicateAllReachTheSidebar() async throws {
        let root = try makeRoot()
        try write("x\n", "a.txt", in: root)
        try write("gone\n", "doomed.txt", in: root)
        let store = try await openStore(root, keepWatcher: true)
        defer { store.testing_stopFileWatcher() }

        store.duplicateItem(at: root.appendingPathComponent("a.txt"))
        try write("ext\n", "ext.md", in: root)
        try FileManager.default.removeItem(at: root.appendingPathComponent("doomed.txt"))
        await idle(store)
        let converged = await waitUntil(timeout: 6) {
            Set(store.documents.map(\.relativePath)) == ["a.txt", "a copy.txt", "ext.md"]
        }
        XCTAssertTrue(converged, "\(store.documents.map(\.relativePath))")
    }

    /// Changes reported just after a change of Monknot's own wait until its events have passed, and
    /// then reach the sidebar: a file removed and one made meanwhile.
    func testChangesHeldAfterAFileOperationReachTheSidebar() async throws {
        let root = try makeRoot()
        try write("x\n", "a.txt", in: root)
        try write("gone\n", "doomed.txt", in: root)
        let store = try await openStore(root)
        store.duplicateItem(at: root.appendingPathComponent("a.txt"))
        await idle(store)

        let doomed = root.appendingPathComponent("doomed.txt").standardizedFileURL
        let made = root.appendingPathComponent("made.txt").standardizedFileURL
        try FileManager.default.removeItem(at: doomed)
        try write("new\n", "made.txt", in: root)
        store.testing_scheduleExternalWorkspaceRefresh(WorkspaceFileWatcher.Event(
            changedPaths: [doomed.path, made.path],
            modifiedOnlyPaths: [],
            requiresFullRescan: false
        ))
        XCTAssertNotNil(doc(store, "doomed.txt"), "Held")
        let converged = await waitUntil(timeout: 6) {
            Set(store.documents.map(\.relativePath)) == ["a.txt", "a copy.txt", "made.txt"]
        }
        XCTAssertTrue(converged, "\(store.documents.map(\.relativePath))")
    }

    /// A change reported while a file operation runs waits for it, so the operation's scan, which
    /// read the disk before the change, can't put a deleted file back.
    func testADeletionDuringAFileOperationOutlastsTheOperationsScan() async throws {
        let root = try makeRoot()
        try write("x\n", "a.txt", in: root)
        try write("gone\n", "doomed.txt", in: root)
        let scanner = GatedWorkspaceScanner(scansBeforeWaiting: true)
        let store = try await openStore(root, scanner: scanner)

        scanner.hold()
        store.duplicateItem(at: root.appendingPathComponent("a.txt"))
        let scanned = await waitUntil(timeout: 6) { scanner.waitingScanCount == 1 }
        XCTAssertTrue(scanned)
        let doomed = root.appendingPathComponent("doomed.txt").standardizedFileURL.path
        try FileManager.default.removeItem(atPath: doomed)
        store.testing_clearWatcherSuppression()
        store.testing_scheduleExternalWorkspaceRefresh(WorkspaceFileWatcher.Event(
            changedPaths: [doomed],
            modifiedOnlyPaths: [],
            requiresFullRescan: false
        ))
        scanner.release()
        await idle(store)

        let converged = await waitUntil(timeout: 6) {
            Set(store.documents.map(\.relativePath)) == ["a.txt", "a copy.txt"]
        }
        XCTAssertTrue(converged, "\(store.documents.map(\.relativePath))")
    }

    func testNewFileInAFolderDeletedBehindMonknotsBackReportsAnError() async throws {
        let root = try makeRoot()
        try write("x\n", "Gone/a.txt", in: root)
        let store = try await openStore(root)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Gone"))

        store.createFile(named: "new.md", in: root.appendingPathComponent("Gone"))
        await idle(store)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("Gone").path))
    }

    // MARK: - Recents

    func testRenamedDocumentStaysInRecents() async throws {
        let root = try makeRoot()
        try write("# A\n", "a.md", in: root)
        try write("# B\n", "b.md", in: root)
        let store = try await openStore(root, selecting: "b.md")
        let a = try XCTUnwrap(doc(store, "a.md"))
        store.selectDocument(id: a.id)
        _ = await waitUntil(timeout: 3) { store.recentDocuments().contains { $0.documentID == a.id } }
        XCTAssertTrue(store.recentDocuments().contains { $0.documentID == a.id })

        store.renameDocument(id: a.id, to: "renamed")
        await settle(store)
        XCTAssertNotNil(doc(store, "renamed.md"))
        let renamedID = root.appendingPathComponent("renamed.md").path
        XCTAssertEqual(store.recentDocuments().first?.documentID, renamedID)
        XCTAssertEqual(store.recentDocuments().first?.relativePath, "renamed.md")
        XCTAssertFalse(store.recentDocuments().contains { $0.documentID == a.id })
    }
}
