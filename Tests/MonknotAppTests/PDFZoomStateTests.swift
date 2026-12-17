import AppKit
import PDFKit
import SwiftUI
import XCTest
@testable import MonknotApp

@MainActor
final class PDFZoomStateTests: XCTestCase {
    func testViewportStateIgnoresSubpixelPositionAndScaleNoise() {
        let first = PDFDocumentViewportState(
            position: PDFDocumentViewportPosition(
                pageIndex: 2,
                point: DocumentScrollPosition(x: 24, y: 180)
            ),
            zoomMode: .fixed(scaleFactor: 1.5)
        )
        let nearlyIdentical = PDFDocumentViewportState(
            position: PDFDocumentViewportPosition(
                pageIndex: 2,
                point: DocumentScrollPosition(x: 24.2, y: 180.3)
            ),
            zoomMode: .fixed(scaleFactor: 1.501)
        )

        XCTAssertFalse(nearlyIdentical.isMeaningfullyDifferent(from: first))
        XCTAssertTrue(
            PDFDocumentViewportState(position: first.position, zoomMode: .fitToView)
                .isMeaningfullyDifferent(from: first)
        )
    }

    /// Every zoom command and stored mode leaves the page at a fixed scale that a new window size
    /// does not change. Fit to View, which earlier versions stored, and a scale that is no number are
    /// actual size.
    func testEveryZoomIsAFixedScaleThatKeepsThroughAResize() throws {
        let rows: [(name: String, apply: (PDFView) -> Void, scale: CGFloat, label: String)] = [
            ("Actual Size", { applyPDFZoomCommand(.actualSize, to: $0) }, 1, "100%"),
            ("a preset", { applyPDFZoomCommand(.preset(scaleFactor: 1.4), to: $0) }, 1.4, "140%"),
            ("a stored scale", { applyPDFZoomMode(.fixed(scaleFactor: 1.4), to: $0) }, 1.4, "140%"),
            ("Fit to View", { applyPDFZoomCommand(.fitToView, to: $0) }, 1, "100%"),
            ("a stored Fit to View", { applyPDFZoomMode(.fitToView, to: $0) }, 1, "100%"),
            ("a stored scale that is no number", { applyPDFZoomMode(.fixed(scaleFactor: .nan), to: $0) }, 1, "100%"),
        ]
        for row in rows {
            let pdfView = try makePDFView()
            applyPDFZoomMode(.fixed(scaleFactor: 1.75), to: pdfView)
            row.apply(pdfView)
            for size in [pdfView.frame.size, CGSize(width: 420, height: 320)] {
                pdfView.frame = CGRect(origin: .zero, size: size)
                pdfView.layoutSubtreeIfNeeded()
                pdfView.layoutDocumentView()
                let status = PDFZoomStatus(pdfView: pdfView)
                XCTAssertFalse(pdfView.autoScales, row.name)
                XCTAssertEqual(pdfView.scaleFactor, row.scale, accuracy: 0.001, row.name)
                XCTAssertEqual(status.displayLabel, row.label, row.name)
                XCTAssertEqual(status.isActualSize, row.scale == 1, row.name)
                XCTAssertEqual(status.matchesPreset(140), row.scale == 1.4, row.name)
                guard case .fixed(let stored) = PDFDocumentViewportState(pdfView: pdfView)?.zoomMode else {
                    return XCTFail("\(row.name) is not kept as a fixed scale")
                }
                XCTAssertEqual(stored, row.scale, accuracy: 0.001, row.name)
            }
        }
    }

    func testActualSizePreservesTheCurrentPDFDestination() throws {
        let pdfView = try makePDFView()
        let page = try XCTUnwrap(pdfView.document?.page(at: 0))
        pdfView.frame = CGRect(x: 0, y: 0, width: 400, height: 400)
        pdfView.layoutSubtreeIfNeeded()
        pdfView.layoutDocumentView()
        applyPDFZoomMode(.fixed(scaleFactor: 2), to: pdfView)
        pdfView.go(to: PDFDestination(page: page, at: NSPoint(x: 150, y: 650)))
        let before = try XCTUnwrap(pdfView.currentDestination)

        applyPDFZoomCommand(.actualSize, to: pdfView)

        let after = try XCTUnwrap(pdfView.currentDestination)
        XCTAssertTrue(after.page === before.page)
        XCTAssertEqual(after.point.x, before.point.x, accuracy: 0.5)
        XCTAssertEqual(after.point.y, before.point.y, accuracy: 0.5)
    }

    func testPercentageMenuHugsItsContentAtTheReferenceControlHeight() {
        let menu = PDFZoomToolbarGroup(
            status: PDFZoomStatus(
                mode: .fixed(scaleFactor: 1.2),
                scaleFactor: 1.2,
                isAvailable: true
            ),
            theme: .defaultLight,
            zoomScale: 1,
            runZoom: { _ in }
        )
        let fittingSize = NSHostingView(rootView: menu).fittingSize

        XCTAssertEqual(fittingSize.height, 28, accuracy: 0.5)
        XCTAssertGreaterThan(fittingSize.width, 56)
        XCTAssertLessThan(fittingSize.width, 86)
    }

    func testPageStatusUsesCompactCurrentAndTotalPageFormat() throws {
        let pdfView = try makePDFView()

        let status = PDFPageStatus(pdfView: pdfView)

        XCTAssertEqual(status.currentPage, 1)
        XCTAssertEqual(status.pageCount, 1)
        XCTAssertEqual(status.displayLabel, "1/1")
    }

    private func makePDFView() throws -> PDFView {
        let image = NSImage(size: NSSize(width: 612, height: 792))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: image.size)).fill()
        image.unlockFocus()

        let page = try XCTUnwrap(PDFPage(image: image))
        let document = PDFDocument()
        document.insert(page, at: 0)

        let pdfView = PDFView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.document = document
        pdfView.layoutDocumentView()
        return pdfView
    }
}
