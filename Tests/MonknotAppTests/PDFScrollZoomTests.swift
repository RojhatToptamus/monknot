import AppKit
import PDFKit
import SwiftUI
import MonknotCore
import XCTest
@testable import MonknotApp

@MainActor
final class PDFScrollZoomTests: PDFNavigatorTestCase {
    func testOnlyCommandScrollZoomsAndTheWheelDirectionPicksInOrOut() throws {
        let away = try XCTUnwrap(scrollEvent(lines: 1, flags: .maskCommand))
        let toward = try XCTUnwrap(scrollEvent(lines: -1, flags: .maskCommand))

        XCTAssertGreaterThan(try XCTUnwrap(AnnotatingPDFView.commandScrollZoomFactor(for: away)), 1)
        XCTAssertLessThan(try XCTUnwrap(AnnotatingPDFView.commandScrollZoomFactor(for: toward)), 1)
        XCTAssertNil(AnnotatingPDFView.commandScrollZoomFactor(for: try XCTUnwrap(scrollEvent(lines: 1, flags: []))))
        XCTAssertNil(AnnotatingPDFView.commandScrollZoomFactor(
            for: try XCTUnwrap(scrollEvent(lines: 1, flags: [.maskCommand, .maskShift]))
        ))
        // ⌃-scroll stays with the system's accessibility zoom.
        XCTAssertNil(AnnotatingPDFView.commandScrollZoomFactor(for: try XCTUnwrap(scrollEvent(lines: 1, flags: .maskControl))))
        // Caps Lock is not a held modifier.
        XCTAssertNotNil(AnnotatingPDFView.commandScrollZoomFactor(
            for: try XCTUnwrap(scrollEvent(lines: 1, flags: [.maskCommand, .maskAlphaShift]))
        ))
    }

    func testZoomKeepsTheSpotUnderThePointerInPlace() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 500),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let pdfView = AnnotatingPDFView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(pdfView)
        pdfView.document = try makeImagePDFDocument(pageCount: 3, pageSize: NSSize(width: 400, height: 500))
        pdfView.autoScales = false
        pdfView.scaleFactor = 1
        pdfView.layoutDocumentView()

        let pointer = NSPoint(x: 230, y: 260)
        let page = try XCTUnwrap(pdfView.page(for: pointer, nearest: true))
        let pagePoint = pdfView.convert(pointer, to: page)

        pdfView.zoom(by: 1.5, keepingInPlace: pointer)

        XCTAssertEqual(pdfView.scaleFactor, 1.5, accuracy: 0.001)
        let pointNow = pdfView.convert(pagePoint, from: page)
        XCTAssertEqual(pointNow.x, pointer.x, accuracy: 1)
        XCTAssertEqual(pointNow.y, pointer.y, accuracy: 1)
        withExtendedLifetime(window) {}
    }

    func testZoomInTheMountedPreviewStaysPutWhileItsViewportStateRoundTrips() async throws {
        let root = try makeTemporaryDirectory()
        let url = root.appendingPathComponent("zoom.pdf")
        XCTAssertTrue(try makeImagePDFDocument(pageCount: 3, pageSize: NSSize(width: 400, height: 500)).write(to: url))

        let echo = PDFViewportEcho()
        let host = NSHostingView(rootView: PDFZoomRoundTripHost(
            document: WorkspaceDocument(url: url, rootURL: root),
            echo: echo
        ).frame(width: 900, height: 700))
        host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        var pdfView: AnnotatingPDFView?
        let shown = await waitUntil {
            pdfView = host.allDescendantsForTesting().lazy.compactMap { $0 as? AnnotatingPDFView }.first
            return pdfView?.document != nil && echo.scale == pdfView?.scaleFactor
        }
        XCTAssertTrue(shown)
        let view = try XCTUnwrap(pdfView)
        let center = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        /// The zoom is the one asked for once the preview has had it back, and stays it.
        func staysAt(_ scale: CGFloat) async throws -> Bool {
            let echoed = await waitUntil(timeout: 2) { abs((echo.scale ?? 0) - scale) < 0.01 }
            try await Task.sleep(nanoseconds: 100_000_000)
            return echoed && abs(view.scaleFactor - scale) < 0.01
        }
        let start = view.scaleFactor

        // ⌘-scroll.
        view.zoom(by: 2, keepingInPlace: center)
        let keptScroll = try await staysAt(start * 2)
        XCTAssertTrue(keptScroll, "A ⌘-scroll zoom snapped back to \(view.scaleFactor)")

        // Back down and up again: every intermediate state echoes back late.
        view.zoom(by: 0.5, keepingInPlace: center)
        view.zoom(by: 3, keepingInPlace: center)
        let keptLast = try await staysAt(start * 3)
        XCTAssertTrue(keptLast, "A late echo of an earlier zoom won: \(view.scaleFactor)")

        // ⌘= on a focused PDF.
        applyPDFZoomCommand(.zoomIn, to: view)
        let zoomed = view.scaleFactor
        XCTAssertGreaterThan(zoomed, start * 3 + 0.01)
        let keptKey = try await staysAt(zoomed)
        XCTAssertTrue(keptKey, "⌘= zoom snapped back to \(view.scaleFactor)")
        withExtendedLifetime(window) {}
    }

    private func scrollEvent(lines: Int32, flags: CGEventFlags) -> NSEvent? {
        guard let event = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: lines,
            wheel2: 0,
            wheel3: 0
        ) else { return nil }
        event.flags = flags
        return NSEvent(cgEvent: event)
    }
}

/// The scale the preview last had back.
@MainActor
private final class PDFViewportEcho {
    var scale: CGFloat?
}

/// The PDF preview with its viewport state fed back the way the editor pane does.
private struct PDFZoomRoundTripHost: View {
    let document: WorkspaceDocument
    let echo: PDFViewportEcho
    @State private var viewport: PDFDocumentViewportState?
    @State private var search = DocumentSearchState()
    @State private var target: WorkspaceSearchPDFTarget?
    @StateObject private var bridge = PDFViewportCaptureBridge()

    var body: some View {
        PDFPreviewView(
            document: document,
            theme: .defaultDark,
            zoomScale: 1,
            saveState: .clean,
            dirtyData: nil,
            savedEditCheckpoint: nil,
            contentVersion: 0,
            viewportState: viewport,
            viewportCaptureBridge: bridge,
            externalUndoCommandSerial: 0,
            externalRedoCommandSerial: 0,
            searchState: $search,
            searchTarget: $target,
            markEdited: { _, _, _ in },
            restoreSavedEditCheckpoint: { _ in true },
            reportError: { _ in },
            saveDocument: {},
            // Deferred: the final state arrives while the host itself is being torn down.
            onViewportStateChange: { state in
                DispatchQueue.main.async {
                    viewport = state
                    if case .fixed(let scale) = state.zoomMode { echo.scale = scale }
                }
            },
            updateAnnotationUndoState: { _, _ in }
        )
    }
}
