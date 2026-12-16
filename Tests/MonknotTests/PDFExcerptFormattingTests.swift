import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import MonknotCore

final class PDFExcerptFormattingTests: PDFLinkedExcerptTestCase {
    func testAnExcerptIsAQuoteWithALinkToItsPage() throws {
        for (name, text, page, path, markdown) in [
            ("several lines", "First line\n\nSecond line", 12, "reference/Paper.pdf",
             "> First line\n>\n> Second line\n>\n> [[reference/Paper.pdf#page=12|Source: Paper.pdf, page 12]]"),
            ("text and a name in other scripts", "Grüße 🌍\n第二行", 1, "papers/Übersicht.pdf",
             "> Grüße 🌍\n> 第二行\n>\n> [[papers/%C3%9Cbersicht.pdf#page=1|Source: Übersicht.pdf, page 1]]"),
            ("a name with a link's own characters", "Quoted result", 2, "papers/Guide [draft] | 100% #1 ü.pdf",
             "> Quoted result\n>\n> [[papers/Guide%20%5Bdraft%5D%20%7C%20100%25%20%231%20%C3%BC.pdf#page=2|Source: page 2]]"),
            ("a line break in the name cannot add a Markdown line", "Quoted result", 2, "papers/Break\nInjected.pdf",
             "> Quoted result\n>\n> [[papers/Break%0AInjected.pdf#page=2|Source: page 2]]"),
        ] {
            XCTAssertEqual(
                try PDFLinkedExcerptFormatter().markdown(
                    for: PDFSelectionSnapshot(documentID: "/workspace/\(path)", text: text, pageNumber: page),
                    sourceRelativePath: path
                ),
                markdown,
                name
            )
        }
    }

    /// The link an excerpt gets opens its page from a note in any folder, and means the PDF it was
    /// taken from even where another one of the same name lies beside the note.
    func testAnExcerptsLinkOpensItsPageFromANestedNote() throws {
        let root = URL(fileURLWithPath: "/tmp/monknot-linked-excerpt", isDirectory: true)
        func document(_ path: String) -> WorkspaceDocument {
            WorkspaceDocument(url: root.appendingPathComponent(path), rootURL: root)
        }
        let note = document("notes/research/Findings.md")
        for (pdf, others) in [
            (document("papers/example.pdf"), []),
            (document("example.pdf"), [document("notes/research/example.pdf")]),
        ] {
            let markdown = try PDFLinkedExcerptFormatter().markdown(
                for: PDFSelectionSnapshot(documentID: pdf.id, text: "Quote", pageNumber: 4),
                sourceRelativePath: pdf.relativePath
            )
            let link = try XCTUnwrap(MarkdownWorkspaceLinkParser().links(in: markdown).first)
            XCTAssertEqual(link.destinationComponents.fragment, "page=4")
            XCTAssertEqual(
                MarkdownWorkspaceLinkResolver().resolve(
                    link,
                    sourceDocument: note,
                    workspaceRootURL: root,
                    documents: [note, pdf] + others
                ),
                .document(documentID: pdf.id, fragment: "page4")
            )
        }
    }

    func testRejectsEmptySelectionInvalidPageAndEscapingWorkspacePath() {
        let formatter = PDFLinkedExcerptFormatter()

        XCTAssertThrowsError(
            try formatter.markdown(
                for: PDFSelectionSnapshot(documentID: "source", text: " \n ", pageNumber: 1),
                sourceRelativePath: "Paper.pdf"
            )
        ) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptFormatterError, .emptySelection)
        }

        XCTAssertThrowsError(
            try formatter.markdown(
                for: PDFSelectionSnapshot(documentID: "source", text: "Quote", pageNumber: 0),
                sourceRelativePath: "Paper.pdf"
            )
        ) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptFormatterError, .invalidPageNumber)
        }

        XCTAssertThrowsError(
            try formatter.markdown(
                for: PDFSelectionSnapshot(documentID: "source", text: "Quote", pageNumber: 1),
                sourceRelativePath: "../Paper.pdf"
            )
        ) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptFormatterError, .invalidRelativePath)
        }

        XCTAssertThrowsError(
            try formatter.markdown(
                for: PDFSelectionSnapshot(documentID: "source", text: "Quote", pageNumber: 1),
                sourceRelativePath: "papers/../Paper.pdf"
            )
        ) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptFormatterError, .invalidRelativePath)
        }
    }
}
