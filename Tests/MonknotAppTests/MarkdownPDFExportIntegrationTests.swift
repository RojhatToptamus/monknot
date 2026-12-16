import MonknotCore
import PDFKit
import XCTest
@testable import MonknotApp

@MainActor
final class MarkdownPDFExportIntegrationTests: XCTestCase {
    /// One note with all an export has to carry: text over several searchable pages of the size asked
    /// for, the workspace's image, links that work outside Monknot, and the body of a closed toggle,
    /// which a PDF cannot open.
    func testAnExportHoldsTheNotesTextImagesLinksAndToggles() async throws {
        let root = try makeTemporaryDirectory()
        let notes = root.appendingPathComponent("Notes", isDirectory: true)
        let assets = root.appendingPathComponent("assets", isDirectory: true)
        for folder in [notes, assets] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try solidPNG(CGSize(width: 120, height: 80)).write(to: assets.appendingPathComponent("chart.png"))
        let body = (1...80).map { "Paragraph \($0) is one of many." }.joined(separator: "\n\n")
        let destination = root.appendingPathComponent("Export.pdf")

        try await MarkdownPDFExportService.makeDefault().exportPDF(
            for: MarkdownPDFExportRequest(
                markdown: """
                # Export title

                ![Chart](../assets/chart.png)

                See [the plan](Plan%20B.md#goals), [the site](https://example.com/) and [below](#later).

                <details>
                <summary>Closed title</summary>

                Closed body sentinel.

                </details>

                \(body)

                ## Later

                Last sentinel.
                """,
                baseURL: notes,
                resourceRoot: root,
                theme: .defaultLight,
                usePointerCursors: false,
                fontSmoothing: true,
                options: MarkdownPDFExportOptions(
                    pageSize: .letter,
                    marginPreset: .normal,
                    themeMode: .light,
                    scalePercent: 100,
                    textSizePoints: 12,
                    contentWidthPercent: 92
                )
            ),
            to: destination
        )

        let pdf = try XCTUnwrap(PDFDocument(url: destination))
        XCTAssertGreaterThanOrEqual(pdf.pageCount, 2)
        let pages = (0..<pdf.pageCount).compactMap(pdf.page(at:))
        for page in pages {
            XCTAssertEqual(page.bounds(for: .mediaBox).width, 612, accuracy: 1)
            XCTAssertEqual(page.bounds(for: .mediaBox).height, 792, accuracy: 1)
        }
        for text in ["Export title", "Closed title", "Closed body sentinel.", "Paragraph 80", "Last sentinel."] {
            XCTAssertEqual(pdf.string?.contains(text), true, "The PDF's text does not hold “\(text)”")
        }
        XCTAssertGreaterThan(imageXObjectCount(in: try XCTUnwrap(pages[0].pageRef)), 0, "The note's image is drawn into the PDF")
        // The page loads under Monknot's private scheme; a PDF opened anywhere else needs file: links.
        // The in-page link (#later) must not become a link to the note's folder.
        XCTAssertEqual(
            pages.flatMap(\.annotations).compactMap(\.url?.absoluteString).sorted(),
            ["https://example.com/", notes.appendingPathComponent("Plan B.md").absoluteString + "#goals"].sorted()
        )
        XCTAssertEqual(pages[0].annotations.count, 3)
    }

    private func imageXObjectCount(in page: CGPDFPage) -> Int {
        var count = 0
        func visit(_ resources: CGPDFDictionaryRef) {
            var xObjects: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(resources, "XObject", &xObjects), let xObjects else { return }
            CGPDFDictionaryApplyBlock(xObjects, { _, object, _ in
                var stream: CGPDFStreamRef?
                guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                      let dictionary = CGPDFStreamGetDictionary(stream)
                else { return true }
                var subtype: UnsafePointer<CChar>?
                if CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype {
                    if String(cString: subtype) == "Image" {
                        count += 1
                    } else {
                        var nested: CGPDFDictionaryRef?
                        if CGPDFDictionaryGetDictionary(dictionary, "Resources", &nested), let nested {
                            visit(nested)
                        }
                    }
                }
                return true
            }, nil)
        }
        if let pageDictionary = page.dictionary {
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(pageDictionary, "Resources", &resources), let resources {
                visit(resources)
            }
        }
        return count
    }
}
