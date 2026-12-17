import XCTest
import Combine
import MonknotCore
@testable import MonknotApp

@MainActor
final class WorkspaceStoreWatcherPatchTests: WorkspaceStoreConflictTestCase {
    func testACleanNoteFollowsItsFileFromAnEventOrARescan() async throws {
        let root = try makeTemporaryDirectory()

        let fileURL = root.appendingPathComponent("Incremental.md")
        try "# Incremental\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let store = makeWorkspaceStore()
        store.openWorkspace(root)
        _ = await waitUntil { !store.isBusy && store.selectedDocument != nil }

        guard let document = store.documents.first(where: { $0.url == fileURL.standardizedFileURL }) else {
            return XCTFail("Expected incremental document")
        }

        store.selectDocument(id: document.id)
        _ = await waitUntil { !store.isDocumentLoading && store.selectedDocumentID == document.id }
        let searchSerialBeforeChange = store.workspaceSearchContentChangeSerial

        try "# Incremental\nexternal version\n".write(to: fileURL, atomically: false, encoding: .utf8)
        let path = fileURL.standardizedFileURL.path
        store.testing_clearWatcherSuppression()
        store.testing_scheduleExternalWorkspaceRefresh(.init(
            changedPaths: [path],
            modifiedOnlyPaths: [path],
            requiresFullRescan: false
        ))

        let didReload = await waitUntil { store.documentText == "# Incremental\nexternal version\n" }
        XCTAssertTrue(didReload)
        XCTAssertFalse(store.hasUnsavedChanges)
        XCTAssertFalse(store.isBusy)
        XCTAssertGreaterThan(store.workspaceSearchContentChangeSerial, searchSerialBeforeChange)

        // As after a missed event: the whole workspace is read again.
        try "# Incremental\nread again\n".write(to: fileURL, atomically: false, encoding: .utf8)
        store.testing_clearWatcherSuppression()
        store.refresh()
        let didReloadAgain = await waitUntil { store.documentText == "# Incremental\nread again\n" && !store.isBusy }
        XCTAssertTrue(didReloadAgain)
        XCTAssertFalse(store.hasUnsavedChanges)
    }

    func testExternalFileCreateEventPatchesWorkspaceWithoutFullRefresh() async throws {
        let root = try makeTemporaryDirectory()

        let fileURL = root.appendingPathComponent("Existing.md")
        try "# Existing\n".write(to: fileURL, atomically: true, encoding: .utf8)

        let store = makeWorkspaceStore()
        store.openWorkspace(root)
        _ = await waitUntil { !store.isBusy && store.selectedDocument != nil }

        let searchSerialBeforeChange = store.workspaceSearchContentChangeSerial
        let newURL = root.appendingPathComponent("Inbox", isDirectory: true).appendingPathComponent("New.md")
        try FileManager.default.createDirectory(at: newURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "# New\n".write(to: newURL, atomically: true, encoding: .utf8)

        let path = newURL.standardizedFileURL.path
        store.testing_clearWatcherSuppression()
        store.testing_scheduleExternalWorkspaceRefresh(.init(
            changedPaths: [path],
            modifiedOnlyPaths: [],
            requiresFullRescan: false
        ))

        XCTAssertTrue(store.documents.contains { $0.relativePath == "Inbox/New.md" })
        XCTAssertFalse(store.isBusy)
        XCTAssertGreaterThan(store.workspaceSearchContentChangeSerial, searchSerialBeforeChange)
    }
}
