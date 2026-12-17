import AppKit
import MonknotCore
import PDFKit
import SwiftUI
import XCTest
@testable import MonknotApp

@MainActor
final class PDFNavigatorSearchTests: PDFNavigatorTestCase {
    func testPDFSearchUsesSharedCaseAndWholeWordOptions() throws {
        let document = try makeTextPDFDocument(linesByPage: [[
            "Needle needle needler needle-café"
        ]])
        let pdfView = AnnotatingPDFView()
        pdfView.document = document
        let coordinator = PDFKitPreviewRepresentable.Coordinator()
        var result = DocumentSearchResult()
        coordinator.onSearchResult = { result = $0 }

        var state = DocumentSearchState()
        state.present()
        state.setQuery("needle")

        coordinator.applySearch(state, theme: .defaultLight, in: pdfView)
        XCTAssertEqual(result.totalCount, 4)

        coordinator.applySearch(
            state,
            options: MonknotSearchOptions(isCaseSensitive: true),
            theme: .defaultLight,
            in: pdfView
        )
        XCTAssertEqual(result.totalCount, 3)

        coordinator.applySearch(
            state,
            options: MonknotSearchOptions(isCaseSensitive: true, isWholeWord: true),
            theme: .defaultLight,
            in: pdfView
        )
        XCTAssertEqual(result.totalCount, 2)
    }

    /// A long PDF is searched a few pages at a time: the call returns at once, the page of a workspace
    /// result shows before its match is found, and another query drops the search before it.
    func testALongPDFIsSearchedInStepsWithoutHoldingTheWindow() async throws {
        let document = try makeTextPDFDocument(linesByPage: (1...40).map { ["harbor page \($0) tide"] })
        let pdfView = AnnotatingPDFView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        pdfView.document = document
        let coordinator = PDFKitPreviewRepresentable.Coordinator()
        var results: [DocumentSearchResult] = []
        coordinator.onSearchResult = { results.append($0) }
        var state = DocumentSearchState()
        state.present()

        state.setQuery("tide")
        coordinator.applySearch(state, theme: .defaultLight, in: pdfView)
        XCTAssertTrue(results.isEmpty)
        state.setQuery("harbor")
        coordinator.setPendingSearchTarget(WorkspaceSearchPDFTarget(page: 30, matchIndex: 29))
        coordinator.applySearch(state, theme: .defaultLight, in: pdfView)
        XCTAssertEqual(pdfView.currentPage, document.page(at: 29))

        let deadline = ContinuousClock.now + .seconds(10)
        while results.last?.totalCount != 40, ContinuousClock.now < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTAssertEqual(results.last, DocumentSearchResult(currentIndex: 30, totalCount: 40))
        XCTAssertEqual(pdfView.currentSelection?.string, "harbor")
        XCTAssertEqual(pdfView.currentSelection?.pages.first, document.page(at: 29))
        XCTAssertEqual(pdfView.highlightedSelections?.count, 40)
    }
}
