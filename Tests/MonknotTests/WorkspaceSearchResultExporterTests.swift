import XCTest
@testable import MonknotCore

final class WorkspaceSearchResultExporterTests: XCTestCase {
    func testEachResultIsOneLineOfTabSeparatedFields() {
        let note = WorkspaceSearchResult(
            id: "0", documentID: "/tmp/note.md", relativePath: "note.md", displayName: "note.md",
            kind: .text, line: 4, column: 2, preview: "matched line"
        )
        let result = WorkspaceSearchResult(
            id: "1",
            documentID: "/tmp/note.md",
            relativePath: "notes\todd\nname.md",
            displayName: "name.md",
            kind: .pdf,
            line: 3,
            column: 0,
            preview: "first\tsecond\r\nthird"
        )

        XCTAssertEqual(
            WorkspaceSearchResultExporter.tabSeparatedText(
                results: [note, result],
                query: "  query\twith\nlines  "
            ),
            "path\tline\tpreview\tquery\nnote.md\t4\tmatched line\tquery with lines\nnotes odd name.md\tp3\tfirst second  third\tquery with lines"
        )
    }
}
