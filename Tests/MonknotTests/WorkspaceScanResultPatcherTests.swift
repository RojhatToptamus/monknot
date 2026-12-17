import Foundation
@testable import MonknotCore
import XCTest

final class WorkspaceScanResultPatcherTests: XCTestCase {
    private struct Row {
        let name: String
        var before: [String] = []
        let change: (URL) throws -> Void
        /// The paths the file watcher reports for it.
        let reported: [String]
        let after: [String]
    }

    /// A change another app makes reaches the sidebar without reading the workspace again: the patched
    /// tree is the one a full scan gives, hidden files, packages and links left out included.
    func testAPatchedTreeIsTheOneAFullScanGives() throws {
        let files = FileManager.default
        func write(_ path: String, in root: URL) throws {
            let url = root.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "# \(path)".write(to: url, atomically: true, encoding: .utf8)
        }
        let outside = try makeTemporaryDirectory()
        try write("Outside.md", in: outside)

        let rows = [
            Row(name: "a file in a new folder", before: ["Existing.md"], change: { try write("Notes/New.md", in: $0) },
                reported: ["Notes/New.md"], after: ["Existing.md", "Notes/New.md"]),
            Row(name: "a file Monknot does not show, and a hidden one", before: ["Existing.md"], change: {
                try write("archive.zip", in: $0)
                try write(".env", in: $0)
            }, reported: ["archive.zip", ".env"], after: ["Existing.md", "archive.zip"]),
            Row(name: "a file removed", before: ["Keep.md", "Delete.md"], change: {
                try files.removeItem(at: $0.appendingPathComponent("Delete.md"))
            }, reported: ["Delete.md"], after: ["Keep.md"]),
            Row(name: "files added and removed in a folder", before: ["Folder/Nested.md", "Folder/Remove.md"], change: {
                try files.removeItem(at: $0.appendingPathComponent("Folder/Remove.md"))
                for file in ["Added.md", "analysis.ipynb", ".DS_Store"] { try write("Folder/\(file)", in: $0) }
            }, reported: ["Folder"], after: ["Folder/Added.md", "Folder/Nested.md", "Folder/analysis.ipynb"]),
            Row(name: "a folder removed", before: ["Folder/Nested.md", "Keep.md"], change: {
                try files.removeItem(at: $0.appendingPathComponent("Folder"))
            }, reported: ["Folder"], after: ["Keep.md"]),
            Row(name: "a folder renamed", before: ["Old/Nested.md"], change: {
                try files.moveItem(at: $0.appendingPathComponent("Old"), to: $0.appendingPathComponent("New"))
            }, reported: ["Old", "New"], after: ["New/Nested.md"]),
            Row(name: "a folder renamed to a hidden name", before: ["Visible/Nested.md"], change: {
                try files.moveItem(at: $0.appendingPathComponent("Visible"), to: $0.appendingPathComponent(".git"))
            }, reported: ["Visible", ".git"], after: []),
            Row(name: "a package made", change: { try write("Release.app/Inside.md", in: $0) }, reported: ["Release.app"], after: []),
            Row(name: "a change inside a package", before: ["Release.app/Contents/Info.plist"], change: {
                try write("Release.app/Contents/Inside.md", in: $0)
            }, reported: ["Release.app/Contents/Inside.md", "Release.app/Contents"], after: []),
            Row(name: "a file replaced by a link out of the workspace", before: ["Linked.md"], change: {
                let link = $0.appendingPathComponent("Linked.md")
                try files.removeItem(at: link)
                try files.createSymbolicLink(at: link, withDestinationURL: outside.appendingPathComponent("Outside.md"))
            }, reported: ["Linked.md"], after: []),
        ]
        for row in rows {
            let root = try makeTemporaryDirectory()
            for path in row.before { try write(path, in: root) }
            let initial = try WorkspaceDocumentScanner().scan(rootURL: root)
            try row.change(root)

            let patched = try XCTUnwrap(WorkspaceScanResultPatcher.applyingFileChanges(
                to: initial,
                rootURL: root,
                changedPaths: Set(row.reported.map { root.appendingPathComponent($0).standardizedFileURL.path })
            ), row.name)
            let full = try WorkspaceDocumentScanner().scan(rootURL: root)
            XCTAssertEqual(patched.documents.map(\.relativePath).sorted(), row.after.sorted(), row.name)
            XCTAssertEqual(patched.root, full.root, row.name)
            XCTAssertEqual(Set(patched.documents), Set(full.documents), row.name)
        }
    }
}
