import AppKit
import CoreGraphics
import CoreText
import MonknotCore
import PDFKit
import XCTest
@testable import MonknotApp

@MainActor
final class WorkspacePasteboardExportServiceTests: XCTestCase {
    func testCopyPlainTextWritesExactlyOnePlainString() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }

        try WorkspacePasteboardExportService.copyPlainText(
            "Sources/My File.swift",
            to: pasteboard
        )

        XCTAssertEqual(pasteboard.string(forType: .string), "Sources/My File.swift")
        XCTAssertTrue(pasteboard.types?.contains(.string) == true)
        XCTAssertFalse(pasteboard.types?.contains(.fileURL) == true)
        XCTAssertFalse(pasteboard.types?.contains(.URL) == true)
    }

    func testCopyRelativePathWritesUnquotedWorkspacePath() throws {
        let root = try makeTemporaryDirectory()
        let folder = root.appendingPathComponent("Notes Folder", isDirectory: true)
        let file = folder.appendingPathComponent("Reader's Note.md")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "# Note\n".write(to: file, atomically: true, encoding: .utf8)
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }

        let copied = try WorkspacePasteboardExportService.copyRelativePath(
            for: file,
            in: root,
            to: pasteboard
        )

        XCTAssertEqual(copied, "Notes Folder/Reader's Note.md")
        XCTAssertEqual(pasteboard.string(forType: .string), copied)
        XCTAssertFalse(copied.hasPrefix("'"))
        XCTAssertFalse(copied.hasPrefix("/"))
    }

    func testInvalidRelativePathDoesNotChangePasteboard() throws {
        let root = try makeTemporaryDirectory()
        let missing = root.appendingPathComponent("Removed.md")
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("keep me", forType: .string))

        XCTAssertThrowsError(
            try WorkspacePasteboardExportService.copyRelativePath(
                for: missing,
                in: root,
                to: pasteboard
            )
        )
        XCTAssertEqual(pasteboard.string(forType: .string), "keep me")
    }

    func testEmptyPlainTextDoesNotChangePasteboard() {
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.setString("keep me", forType: .string))

        XCTAssertThrowsError(
            try WorkspacePasteboardExportService.copyPlainText("", to: pasteboard)
        )
        XCTAssertEqual(pasteboard.string(forType: .string), "keep me")
    }

    func testFailedPlainTextWriteRestoresExistingClipboardItems() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        XCTAssertTrue(item.setString("keep me", forType: .string))
        XCTAssertTrue(item.setData(Data([0x01, 0x02]), forType: .init("com.monknot.test")))
        XCTAssertTrue(pasteboard.writeObjects([item]))

        XCTAssertThrowsError(
            try WorkspacePasteboardExportService.copyPlainText(
                "replacement",
                to: pasteboard,
                write: { _, _ in false }
            )
        )

        XCTAssertEqual(pasteboard.string(forType: .string), "keep me")
        XCTAssertEqual(
            pasteboard.data(forType: .init("com.monknot.test")),
            Data([0x01, 0x02])
        )
    }

    func testUncopyableExistingItemFailsBeforeChangingClipboard() {
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }
        let item = NSPasteboardItem()
        let unavailableType = NSPasteboard.PasteboardType("com.monknot.unavailable-test-data")
        let provider = EmptyPasteboardDataProvider()
        XCTAssertTrue(item.setString("keep me", forType: .string))
        item.setDataProvider(provider, forTypes: [unavailableType])
        pasteboard.clearContents()
        XCTAssertTrue(pasteboard.writeObjects([item]))

        XCTAssertThrowsError(
            try WorkspacePasteboardExportService.copyPlainText("replacement", to: pasteboard)
        )

        XCTAssertEqual(pasteboard.string(forType: .string), "keep me")
    }

    func testFailedPlainTextWriteKeepsRestoredFileTransferAlive() throws {
        let root = try makeTemporaryDirectory()
        let sourceURL = root.appendingPathComponent("Source.md")
        try "source".write(to: sourceURL, atomically: true, encoding: .utf8)
        let pasteboard = makePasteboard()
        let stamp = try WorkspacePasteboardExportService.copyFile(at: sourceURL, to: pasteboard)
        defer { WorkspacePasteboardExportService.clearTransfer(stamp) }
        let exportedURL = try XCTUnwrap(
            pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL
        )

        XCTAssertThrowsError(
            try WorkspacePasteboardExportService.copyPlainText(
                "replacement",
                to: pasteboard,
                write: { _, _ in false }
            )
        )

        XCTAssertTrue(WorkspacePasteboardExportService.holdsTransfer(stamp, on: pasteboard))
        XCTAssertTrue(FileManager.default.fileExists(atPath: exportedURL.path))
    }

    func testCopiedFileCarriesASnapshotAndItsWorkspaceURL() throws {
        let root = try makeTemporaryDirectory()
        let sourceURL = root.appendingPathComponent("Source.md")
        let folderURL = root.appendingPathComponent("Folder", isDirectory: true)
        try "source".write(to: sourceURL, atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }

        let fileStamp = try WorkspacePasteboardExportService.copyFile(at: sourceURL, to: pasteboard)
        let snapshotURL = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL)
        XCTAssertNotEqual(snapshotURL.standardizedFileURL, sourceURL.standardizedFileURL)
        XCTAssertEqual(try String(contentsOf: snapshotURL, encoding: .utf8), "source")
        XCTAssertEqual(
            WorkspacePasteboardExportService.workspaceFileURLs(on: pasteboard)?.map(\.standardizedFileURL),
            [sourceURL.standardizedFileURL]
        )

        // A folder goes on the pasteboard as itself, and the previous snapshot is removed.
        let folderStamp = try WorkspacePasteboardExportService.copyFile(at: folderURL, to: pasteboard)
        XCTAssertFalse(FileManager.default.fileExists(atPath: snapshotURL.path))
        let folderObject = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL)
        XCTAssertEqual(folderObject.standardizedFileURL.path, folderURL.standardizedFileURL.path)
        XCTAssertTrue(WorkspacePasteboardExportService.holdsTransfer(folderStamp, on: pasteboard))
        XCTAssertFalse(WorkspacePasteboardExportService.holdsTransfer(fileStamp, on: pasteboard))

        // Clearing an earlier Copy leaves the newer one alone.
        WorkspacePasteboardExportService.clearTransfer(fileStamp)
        XCTAssertTrue(WorkspacePasteboardExportService.holdsTransfer(folderStamp, on: pasteboard))
        WorkspacePasteboardExportService.clearTransfer(folderStamp)
        XCTAssertNil(pasteboard.pasteboardItems?.first)
        try WorkspacePasteboardExportService.copyFile(at: folderURL, to: pasteboard)

        try FileManager.default.removeItem(at: folderURL)
        XCTAssertNil(WorkspacePasteboardExportService.workspaceFileURLs(on: pasteboard), "Missing originals are ignored")
    }

    /// A file's snapshot holds its unsaved text in place of the saved one; the file stays as saved.
    func testCopiedFileSnapshotHoldsItsUnsavedText() throws {
        let root = try makeTemporaryDirectory()
        let sourceURL = root.appendingPathComponent("Source.md")
        try "saved".write(to: sourceURL, atomically: true, encoding: .utf8)
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }

        let stamp = try WorkspacePasteboardExportService.copyFile(at: sourceURL, unsavedText: "unsaved", to: pasteboard)
        let snapshotURL = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL)
        XCTAssertEqual(stamp.snapshotURL?.standardizedFileURL, snapshotURL.standardizedFileURL)
        XCTAssertEqual(snapshotURL.lastPathComponent, "Source.md")
        XCTAssertEqual(try String(contentsOf: snapshotURL, encoding: .utf8), "unsaved")
        XCTAssertEqual(try String(contentsOf: sourceURL, encoding: .utf8), "saved")
    }

    /// A file that cannot be hard-linked into the snapshot folder (here, one on the read-only
    /// system volume) goes on the pasteboard as itself instead of being copied.
    func testFileOnAnotherVolumeIsNotCopiedForTheSnapshot() throws {
        let systemFile = URL(fileURLWithPath: "/System/Library/CoreServices/SystemVersion.plist")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: systemFile.path))
        let pasteboard = makePasteboard()
        defer { pasteboard.clearContents() }

        let stamp = try WorkspacePasteboardExportService.copyFile(at: systemFile, to: pasteboard)
        let fileObject = try XCTUnwrap(pasteboard.readObjects(forClasses: [NSURL.self])?.first as? URL)
        XCTAssertEqual(fileObject.standardizedFileURL.path, systemFile.path)
        XCTAssertTrue(WorkspacePasteboardExportService.holdsTransfer(stamp, on: pasteboard))
    }

    private func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("monknot-export-\(UUID().uuidString)"))
    }
}

private final class EmptyPasteboardDataProvider: NSObject, NSPasteboardItemDataProvider {
    func pasteboard(
        _ pasteboard: NSPasteboard?,
        item: NSPasteboardItem,
        provideDataForType type: NSPasteboard.PasteboardType
    ) {}
}
