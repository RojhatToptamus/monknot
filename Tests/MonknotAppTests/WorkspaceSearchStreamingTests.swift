import AppKit
import SwiftUI
import XCTest
@testable import MonknotApp
@testable import MonknotCore

/// Find in Workspace while PDFs are still being read, with PDFs whose reading the test holds.
@MainActor
final class WorkspaceSearchStreamingTests: XCTestCase {
    private let pdfs = HeldPDFs()
    private var root: URL!
    private var state: WorkspaceSearchState!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let cache = WorkspacePDFTextCache()
        state = WorkspaceSearchState(
            service: WorkspaceSearchService(textCache: WorkspaceTextContentCache(), pdfCache: cache),
            pdfReader: WorkspacePDFTextReader(cache: cache, workerCount: 2, readPages: pdfs.readPages)
        )
    }

    override func tearDown() async throws {
        state = nil
        pdfs.releaseAll()
        try? FileManager.default.removeItem(at: root)
    }

    func testResultsArriveInTheFilesOrderAroundTheSelectedOne() async throws {
        let documents = try [pdf("a.pdf"), note("b.md", "harbor one\nharbor two"), pdf("c.pdf")]
        state.present(documents: documents)
        state.setQuery("tide", documents: documents)
        try await wait { !self.state.isSearching || self.state.unreadPDFNames.count == 2 }

        state.setQuery("harbor", documents: documents)
        XCTAssertTrue(state.showsPreviousResults)
        XCTAssertEqual(WorkspaceSearchStatus.text(for: state), "Searching…")
        try await wait { self.state.results.count == 2 }
        XCTAssertFalse(state.showsPreviousResults)
        XCTAssertEqual(WorkspaceSearchStatus.text(for: state), "Reading 2 PDFs · 2 matches")

        state.selectNextResult()
        let selected = try XCTUnwrap(state.selectedResult)
        pdfs.release("c.pdf")
        try await wait { self.state.results.count == 3 }
        XCTAssertEqual(state.results.map(\.relativePath), ["b.md", "b.md", "c.pdf"])
        XCTAssertEqual(WorkspaceSearchStatus.text(for: state), "Reading a.pdf · 3 matches")

        pdfs.release("a.pdf")
        try await wait { !self.state.isSearching }
        XCTAssertEqual(state.results.map(\.relativePath), ["a.pdf", "b.md", "b.md", "c.pdf"])
        XCTAssertEqual(state.selectedResult, selected)
        XCTAssertEqual(WorkspaceSearchStatus.text(for: state), "4 matches in 3 files")
    }

    /// Opening the panel starts reading, and closing it stops after the pages being read.
    func testClosingThePanelStopsReadingPDFs() async throws {
        let documents = (0..<6).map { pdf("\($0).pdf") }
        state.present(documents: documents)
        try await wait { self.pdfs.readings.count == 2 }

        state.dismiss()
        pdfs.releaseAll()
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(pdfs.readings.count, 2)
    }

    /// In a scrolled list, and at the top of one while the pointer is over a row.
    func testRowsInViewStayWhereTheyAreWhenResultsArriveAboveThem() async throws {
        let lines = (1...1_200).map { $0 >= 1_160 ? "harbor line \($0)" : "" }
        let documents = try [pdf("a.pdf"), pdf("b.pdf"), note("c.md", lines.joined(separator: "\n"))]
        state.present(documents: documents)
        let host = NSHostingView(rootView: searchView(documents: documents).frame(width: 260, height: 420))
        let window = PointerWindow(contentRect: NSRect(x: -4_000, y: 0, width: 260, height: 420), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.close() }
        state.setQuery("harbor", documents: documents)
        try await wait { self.state.results.count == 41 }
        try await Task.sleep(nanoseconds: 100_000_000)
        let scrollView = try XCTUnwrap(scrollView(in: host))

        for (name, offset, pointer) in [("b.pdf", 305, NSPoint(x: -10, y: -10)), ("a.pdf", 0, NSPoint(x: 100, y: 60))] {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            window.pointer = pointer
            try await Task.sleep(nanoseconds: 200_000_000)
            let before = try picture(of: scrollView)
            let resultCount = state.results.count

            // Every frame from here on, as each is about to be shown.
            var changedFrames = 0
            var frames = 0
            let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, .max) { _, _ in
                MainActor.assumeIsolated {
                    frames += 1
                    if (try? self.picture(of: scrollView)) != before { changedFrames += 1 }
                }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            pdfs.release(name)
            try await wait { self.state.results.count == resultCount + 1 }
            try await Task.sleep(nanoseconds: 200_000_000)
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes)

            XCTAssertGreaterThan(frames, 0)
            XCTAssertEqual(changedFrames, 0, "\(name), of \(frames) frames")
            XCTAssertGreaterThan(scrollView.contentView.bounds.minY, CGFloat(offset), "The new rows are above")
        }

        state.setQuery("line", documents: documents)
        try await wait { !self.state.isSearching }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(scrollView.contentView.bounds.minY, 0, "Another query's results start at the top")
        XCTAssertEqual(scrollView.scrollerStyle, .overlay)
    }

    // MARK: - Fixture

    private func note(_ name: String, _ text: String) throws -> WorkspaceDocument {
        let url = root.appendingPathComponent(name)
        try text.write(to: url, atomically: true, encoding: .utf8)
        return WorkspaceDocument(url: url, rootURL: root)
    }

    private func pdf(_ name: String) -> WorkspaceDocument {
        WorkspaceDocument(url: root.appendingPathComponent(name), rootURL: root)
    }

    private func searchView(documents: [WorkspaceDocument]) -> WorkspaceSearchView {
        WorkspaceSearchView(
            state: state,
            documents: documents,
            dirtyTextByDocumentID: [:],
            dirtyPDFDataByDocumentID: [:],
            searchOptions: .constant(MonknotSearchOptions()),
            theme: .defaultLight,
            zoomScale: 1,
            close: {},
            workspaceSearchFocusChanged: { _ in },
            openResult: { _ in },
            replaceAll: {},
            makeReplacePreview: { nil },
            copyResults: {},
            canConfigureReplace: false,
            canReviewReplace: false
        )
    }

    private func scrollView(in view: NSView) -> NSScrollView? {
        (view as? NSScrollView) ?? view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
    }

    /// The rows in view, without the scroll bar beside them.
    private func picture(of view: NSScrollView) throws -> Data {
        var rows = view.bounds
        rows.size.width -= MonknotScrollbarStyle.trackWidth
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: rows))
        view.cacheDisplay(in: rows, to: image)
        return try XCTUnwrap(image.tiffRepresentation)
    }

    private func wait(file: StaticString = #filePath, line: UInt = #line, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out", file: file, line: line)
                throw CancellationError()
            }
            try await Task.sleep(nanoseconds: 2_000_000)
        }
    }
}

/// A window whose pointer is where the test says.
private final class PointerWindow: NSWindow {
    var pointer = NSPoint(x: -10, y: -10)
    override var mouseLocationOutsideOfEventStream: NSPoint { pointer }
}

/// PDFs of one page, each read only once the test releases it.
private final class HeldPDFs: @unchecked Sendable {
    private let condition = NSCondition()
    private var released: Set<String> = []
    private var releasesAll = false
    private(set) var readings: [String] = []

    func release(_ name: String) {
        condition.withLock { _ = released.insert(name) }
        condition.broadcast()
    }

    func releaseAll() {
        condition.withLock { releasesAll = true }
        condition.broadcast()
    }

    @Sendable
    func readPages(_ source: WorkspacePDFSource, _ range: Range<Int>) -> WorkspacePDFSource.Pages {
        let name = source.url.lastPathComponent
        condition.withLock {
            readings.append(name)
            while !releasesAll, !released.contains(name) { condition.wait() }
        }
        let text = WorkspaceSearchableText("harbor in \(name)")
        return WorkspacePDFSource.Pages(documentPageCount: 1, texts: [.init(pageNumber: 1, text: text)])
    }
}
