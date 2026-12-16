import CoreGraphics
import CoreText
import Foundation
import PDFKit
import XCTest
@testable import MonknotCore

final class PDFExcerptSourceValidationTests: PDFLinkedExcerptTestCase {
    func testAcceptsNormalizedSelectionOnExactPage() throws {
        let data = try makeTextPDFData(pages: ["Introduction", "Selected phrase on page two"])
        let exactSelection = try snapshot(
            matching: "Selected phrase",
            pageNumber: 2,
            in: data
        )
        let selection = PDFSelectionSnapshot(
            documentID: exactSelection.documentID,
            text: "Selected\n phrase",
            pageNumber: exactSelection.pageNumber,
            textRanges: exactSelection.textRanges
        )

        XCTAssertNoThrow(try validator.validate(selection, in: data))
        XCTAssertEqual(
            try PDFLinkedExcerptFormatter().validatedMarkdown(for: exactSelection, sourceRelativePath: "papers/example.pdf", pdfData: data),
            "> Selected phrase\n>\n> [[papers/example.pdf#page=2|Source: example.pdf, page 2]]"
        )
    }

    /// An excerpt is refused once its PDF no longer says it where it was selected.
    func testAnExcerptThePDFNoLongerHoldsIsRefused() throws {
        let rows: [(name: String, before: [String], selected: String, occurrence: Int, page: Int, now: [String], error: PDFLinkedExcerptSourceValidationError)] = [
            ("the text changed", ["Earlier page contents"], "Earlier page contents", 1, 1, ["Current page contents"], .selectionChanged),
            ("it moved to another page", ["First page", "Exact quoted text"], "Exact quoted text", 1, 2,
             ["Exact quoted text", "Different second page"], .selectionChanged),
            ("only another copy of it is left", ["Repeated quote between Repeated quote"], "Repeated quote", 2, 1,
             ["Repeated quote between Replacement text"], .selectionChanged),
            ("the page is gone", ["First page", "Selected second page"], "Selected second page", 1, 2, ["Only page"], .pageUnavailable),
        ]
        for row in rows {
            let selection = try snapshot(
                matching: row.selected,
                occurrence: row.occurrence,
                pageNumber: row.page,
                in: makeTextPDFData(pages: row.before)
            )
            XCTAssertThrowsError(try validator.validate(selection, in: makeTextPDFData(pages: row.now)), row.name) { error in
                XCTAssertEqual(error as? PDFLinkedExcerptSourceValidationError, row.error, row.name)
            }
            XCTAssertThrowsError(try PDFLinkedExcerptFormatter().validatedMarkdown(
                for: selection,
                sourceRelativePath: "papers/example.pdf",
                pdfData: makeTextPDFData(pages: row.now)
            ), "\(row.name): and gives no Markdown to copy")
        }
    }

    func testRejectsNonemptySelectionWithoutOccurrenceIdentity() throws {
        let data = try makeTextPDFData(pages: ["Selected text"])
        let selection = PDFSelectionSnapshot(
            documentID: "/workspace/Paper.pdf",
            text: "Selected text",
            pageNumber: 1
        )

        XCTAssertThrowsError(try validator.validate(selection, in: data)) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptSourceValidationError, .selectionChanged)
        }
    }

    func testRejectsEmptyNormalizedSelection() throws {
        let data = try makeTextPDFData(pages: ["Page text"])
        let selection = PDFSelectionSnapshot(
            documentID: "/workspace/Paper.pdf",
            text: " \n\t ",
            pageNumber: 1
        )

        XCTAssertThrowsError(try validator.validate(selection, in: data)) { error in
            XCTAssertEqual(error as? PDFLinkedExcerptSourceValidationError, .emptySelection)
        }
    }
}
