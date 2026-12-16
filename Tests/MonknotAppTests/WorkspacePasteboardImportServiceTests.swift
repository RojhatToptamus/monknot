import AppKit
import XCTest
@testable import MonknotApp

final class WorkspacePasteboardImportServiceTests: XCTestCase {
    func testCapturedMarkdownImportsIntoInboxWithoutOverwriting() throws {
        let root = try makeTemporaryDirectory()

        let item = WorkspacePasteboardImportItem.capturedMarkdown(
            "# Captured\n\nBody\n",
            suggestedName: "Captured.md"
        )

        let firstImport = try WorkspacePasteboardImportService.importItems([item], into: root)
        let secondImport = try WorkspacePasteboardImportService.importItems([item], into: root)

        XCTAssertEqual(firstImport.first?.deletingLastPathComponent().lastPathComponent, "inbox")
        XCTAssertEqual(firstImport.first?.lastPathComponent, "Captured.md")
        XCTAssertEqual(secondImport.first?.lastPathComponent, "Captured copy.md")
        XCTAssertEqual(
            try String(contentsOf: root.appendingPathComponent("inbox/Captured.md"), encoding: .utf8),
            "# Captured\n\nBody\n"
        )
    }

    /// HTML-only clipboard text keeps its paragraphs, breaks and list items, decodes character
    /// references, and leaves out the head, styles and scripts.
    func testPlainTextFromHTMLKeepsParagraphsAndDropsMarkup() {
        let html = """
        <html><head><meta charset="utf-8"><title>Page</title><style>p { color: red; }</style></head>
        <body><!-- note --><h1>Plan &amp; notes</h1>
        <p>First   line<br>second line</p>
        <p title="a > b">Caf&eacute; &#8212; &#x2603; 3 &lt; 4 and 5 < 6</p>
        <ul><li>One</li>
        <li>Two <img src="https://example.com/tracker.png"></li></ul>
        <script>document.write("<p>no</p>")</script><div>End&nbsp;</div></body></html>
        """

        XCTAssertEqual(
            WorkspacePasteboardImportService.plainText(fromHTML: html),
            "Plan & notes\n\nFirst line\nsecond line\n\nCaf&eacute; \u{2014} \u{2603} 3 < 4 and 5 < 6\n\n- One\n- Two\n\nEnd"
        )
    }

    func testACopiedAddressBecomesANoteTitledFromItsPath() throws {
        for (address, type, title, source) in [
            ("https://example.com/research/important-finding?utm_source=test#section", NSPasteboard.PasteboardType.string,
             "Important Finding", "https://example.com/research/important-finding?utm_source=test"),
            ("https://docs.example.dev/guides/custom_provider_setup", .URL,
             "Custom Provider Setup", "https://docs.example.dev/guides/custom_provider_setup"),
        ] {
            let pasteboard = NSPasteboard(name: NSPasteboard.Name("monknot-url-capture-\(UUID().uuidString)"))
            defer { pasteboard.releaseGlobally() }
            pasteboard.clearContents()
            pasteboard.setString(address, forType: type)

            let items = try WorkspacePasteboardImportService.importItems(from: pasteboard)
            XCTAssertEqual(items.count, 1, address)
            guard case .capturedMarkdown(let markdown, let suggestedName) = items.first?.payload else {
                return XCTFail("\(address) is no note")
            }
            let url = try XCTUnwrap(URL(string: address))
            XCTAssertTrue(suggestedName.contains("\(title).md"), suggestedName)
            for line in ["# \(title)", "Source: \(source)", "Host: \(url.host() ?? "")", "Path: \(url.path())"] {
                XCTAssertTrue(markdown.contains(line), "\(line) is not in \(markdown)")
            }
            XCTAssertFalse(markdown.contains("#section"))
        }
    }

    func testCapturedTextItemUsesTitleOverride() throws {
        let item = try XCTUnwrap(WorkspacePasteboardImportService.capturedTextItem(
            from: "https://example.com/posts/unclear-slug",
            isURL: true,
            titleOverride: "Readable Page Title"
        ))

        guard case .capturedMarkdown(let markdown, let suggestedName) = item.payload else {
            return XCTFail("Expected captured markdown")
        }
        XCTAssertTrue(suggestedName.contains("Readable Page Title.md"), suggestedName)
        XCTAssertTrue(markdown.contains("# Readable Page Title"))
        XCTAssertTrue(markdown.contains("Source: https://example.com/posts/unclear-slug"))
    }
}
