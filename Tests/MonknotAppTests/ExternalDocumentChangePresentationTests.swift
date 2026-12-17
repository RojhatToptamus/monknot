import MonknotCore
import XCTest
@testable import MonknotApp

final class ExternalDocumentChangePresentationTests: XCTestCase {
    func testLongLinesUseHorizontalWidthAtNarrowAndWideViewports() throws {
        let longLine = String(repeating: "0123456789", count: 160)
        let diff = ExternalDocumentReconciliationService.unifiedDiff(
            from: "short\n",
            to: "\(longLine)\n",
            contextLines: 0
        )
        let metrics = ExternalDocumentDiffLayoutMetrics(theme: try harborLight(), zoomScale: 1)
        let narrowWidth = metrics.contentWidth(for: diff, viewportWidth: 420)
        let wideWidth = metrics.contentWidth(for: diff, viewportWidth: 900)

        XCTAssertGreaterThan(narrowWidth, 900)
        XCTAssertEqual(narrowWidth, wideWidth, accuracy: 0.001)

        let shortDiff = ExternalDocumentReconciliationService.unifiedDiff(from: "disk\n", to: "mine\n", contextLines: 0)
        XCTAssertEqual(metrics.contentWidth(for: shortDiff, viewportWidth: 900), 900, "A short line fills the viewport")
    }

    func testAddedOnlyAndRemovedOnlySummariesCountLogicalLines() throws {
        let added = ExternalDocumentReconciliationService.unifiedDiff(
            from: "",
            to: "one\n\nthree\n",
            contextLines: 0
        )
        let removed = ExternalDocumentReconciliationService.unifiedDiff(
            from: "one\n\nthree\n",
            to: "",
            contextLines: 0
        )

        let addedSummary = ExternalDocumentDiffSummary(diff: added)
        let removedSummary = ExternalDocumentDiffSummary(diff: removed)
        XCTAssertEqual(addedSummary.addedLineCount, 3)
        XCTAssertEqual(addedSummary.removedLineCount, 0)
        XCTAssertEqual(removedSummary.addedLineCount, 0)
        XCTAssertEqual(removedSummary.removedLineCount, 3)
    }

    private func harborLight() throws -> AppTheme {
        try XCTUnwrap(MonknotThemeCatalog.lightPresets.first { $0.theme.id == "harbor-light" }?.theme)
    }
}
