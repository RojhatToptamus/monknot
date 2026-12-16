import XCTest
@testable import MonknotCore

/// Searches that show results while PDFs are still being read.
final class WorkspaceSearchUpdatesTests: WorkspaceSearchServiceTestCase {
    /// Text, long and short PDFs, unsaved text and PDFs, a file past the size limit and one that is
    /// not text: the last update holds what a search that takes the files in order returns.
    func testTheLastUpdateEqualsAnOrderedSearch() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ text: String, to name: String) throws -> WorkspaceDocument {
            let url = root.appendingPathComponent(name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return WorkspaceDocument(url: url, rootURL: root)
        }
        func writePDF(_ pages: [String], to name: String) throws -> WorkspaceDocument {
            let url = root.appendingPathComponent(name)
            try writeSearchablePDF(pages: pages, to: url)
            return WorkspaceDocument(url: url, rootURL: root)
        }
        let long = try writePDF((1...40).map { "Harbor page \($0)\nthe café by the harbour" }, to: "long.pdf")
        let unsavedPDF = try writePDF(["saved harbor"], to: "unsaved.pdf")
        let unsavedNote = try write("saved harbor", to: "unsaved.md")
        let unsavedData = try Data(contentsOf: writePDF(["unsaved harbor harbor"], to: "other.pdf").url)
        let binary = root.appendingPathComponent("binary.txt")
        try Data("harbor".utf8 + [0]).write(to: binary)
        var documents = try [
            write("Harbor\r\nharbor harbors, CAFÉ\n\nlast harbor", to: "a.md"),
            long,
            write(String(repeating: "harbor ", count: 400), to: "large.md"),
            unsavedPDF,
            unsavedNote,
            WorkspaceDocument(url: binary, rootURL: root),
            writePDF(["Harbor wall", "", "harbor"], to: "short.pdf"),
        ]
        documents += try (0..<120).map { try write("note \($0) harbor\ncafe", to: "note-\($0).md") }

        for (maxMatches, maxMatchesPerFile) in [(500, 50), (60, 10), (3, 2)] {
            for (query, options) in [
                ("harbor", MonknotSearchOptions()),
                ("harbor", MonknotSearchOptions(isCaseSensitive: true, isWholeWord: true)),
                ("café", MonknotSearchOptions()),
                ("note 11", MonknotSearchOptions()),
                ("nowhere", MonknotSearchOptions()),
            ] {
                func makeService() -> WorkspaceSearchService {
                    WorkspaceSearchService(
                        maxMatches: maxMatches,
                        maxMatchesPerFile: maxMatchesPerFile,
                        maxTextFileBytes: 2_000,
                        textCache: WorkspaceTextContentCache(),
                        pdfCache: WorkspacePDFTextCache()
                    )
                }
                let expected = try makeService().search(
                    query: query,
                    options: options,
                    documents: documents,
                    dirtyTextByDocumentID: [unsavedNote.id: "unsaved harbor"],
                    dirtyPDFDataByDocumentID: [unsavedPDF.id: unsavedData]
                )

                let service = makeService()
                let reader = WorkspacePDFTextReader(cache: service.pdfCache)
                reader.read(documents, unsavedDataByDocumentID: [unsavedPDF.id: unsavedData])
                var last: WorkspaceSearchUpdate?
                for try await update in service.updates(
                    query: query,
                    options: options,
                    documents: documents,
                    dirtyTextByDocumentID: [unsavedNote.id: "unsaved harbor"],
                    dirtyPDFDataByDocumentID: [unsavedPDF.id: unsavedData],
                    pdfReader: reader
                ) {
                    last = update
                }
                let batch = try XCTUnwrap(last).batch
                XCTAssertEqual(last?.isComplete, true)
                XCTAssertEqual(batch.results, expected.results, query)
                XCTAssertEqual(batch.reachedMatchLimit, expected.reachedMatchLimit, query)
                XCTAssertEqual(batch.truncatedDocumentIDs, expected.truncatedDocumentIDs, query)
                XCTAssertEqual(batch.skippedLargeFileCount, expected.skippedLargeFileCount, query)
            }
        }
    }

    /// Each key cancels the search before it. The pages read meanwhile stay, and so do those of a PDF
    /// that closing the panel left half read.
    func testPagesAreReadOnceAcrossCancelledSearchesAndAStop() async throws {
        let pages = HeldPages(pageCount: 100)
        let cache = WorkspacePDFTextCache()
        let reader = WorkspacePDFTextReader(cache: cache, workerCount: 1, readPages: pages.readPages)
        let service = WorkspaceSearchService(textCache: WorkspaceTextContentCache(), pdfCache: cache)
        let documents = [WorkspaceDocument(url: URL(fileURLWithPath: "/notes/long.pdf"), rootURL: URL(fileURLWithPath: "/notes"))]

        for (index, query) in ["h", "ha", "har"].enumerated() {
            let search = Task {
                reader.read(documents)
                for try await _ in service.updates(query: query, documents: documents, pdfReader: reader) {}
            }
            pages.release(1)
            while pages.ranges.count <= index { try await Task.sleep(nanoseconds: 1_000_000) }
            search.cancel()
            _ = try? await search.value
        }
        reader.stop()
        XCTAssertTrue(cache.cachedPaths.isEmpty)

        pages.release(100)
        reader.read(documents)
        var last: WorkspaceSearchUpdate?
        for try await update in service.updates(query: "harbor", documents: documents, pdfReader: reader) {
            last = update
        }
        XCTAssertEqual(last?.batch.results.count, 50)
        XCTAssertEqual(last?.batch.results.map(\.line), Array(1...50))
        XCTAssertEqual(pages.ranges.map(\.lowerBound), Array(stride(from: 0, to: 100, by: 16)))
    }

    /// PDFs past the cache's limit are searched too, and are not read into a cache that has no room.
    func testPDFsPastTheMemoryLimitAreSearchedWithoutBeingKept() async throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = try (0..<6).map { index in
            let url = root.appendingPathComponent("\(index).pdf")
            try writeSearchablePDF("harbor \(index)", to: url)
            return WorkspaceDocument(url: url, rootURL: root)
        }
        let cache = WorkspacePDFTextCache(maxEntryCount: 2)
        let reader = WorkspacePDFTextReader(cache: cache)
        let service = WorkspaceSearchService(textCache: WorkspaceTextContentCache(), pdfCache: cache)

        var kept: Set<String>?
        for _ in 0..<2 {
            reader.read(documents)
            var last: WorkspaceSearchUpdate?
            for try await update in service.updates(query: "harbor", documents: documents, pdfReader: reader) {
                last = update
            }
            XCTAssertEqual(last?.batch.results.map(\.documentID), documents.map(\.id))
            XCTAssertEqual(cache.cachedPaths.count, 2)
            XCTAssertEqual(kept ?? cache.cachedPaths, cache.cachedPaths, "The same PDFs stay, so they are not read again")
            kept = cache.cachedPaths
        }
    }

    /// The byte search may only rule out lines that Foundation finds no match in.
    func testSearchableTextFindsWhatFoundationFinds() {
        let pieces = [
            "a", "i", "S", "k", "K", " ", "-", "_", "2", "ss", "fi", "\n", "\r\n", "\u{85}", "\u{2028}",
            "ß", "ﬁ", "ſ", "İ", "ı", "\u{212A}", "Å", "A\u{30A}", "é", "e\u{301}", "\u{301}", "ü", "²", "½",
            "한", "\u{1112}\u{1161}\u{11AB}", "\u{1112}", "が", "か\u{3099}", "か", "ｶﾞ", "σ", "ς", "ᾳ", "ι", "\u{345}",
            "إ", "ا", "\u{655}", "क्ष", "क", "ก่", "ก", "👨‍👩‍👧", "👨", "\u{200D}", "\u{FE0F}", "🇹🇷", "\u{AD}", "–", "’", "Я", "й", "漢",
        ]
        var random = SeededGenerator(seed: 7)
        for _ in 0..<4_000 {
            let text = (0..<Int.random(in: 1...10, using: &random)).map { _ in pieces.randomElement(using: &random)! }.joined()
            let scalars = Array(text.unicodeScalars)
            let start = Int.random(in: 0..<scalars.count, using: &random)
            let end = min(scalars.count, start + Int.random(in: 1...3, using: &random))
            var query = String(String.UnicodeScalarView(scalars[start..<end]))
            if Bool.random(using: &random) { query = query.uppercased() }
            let options = MonknotSearchOptions(isCaseSensitive: .random(using: &random), isWholeWord: .random(using: &random))

            var expected: [String] = []
            var lineIndex = 0
            text.enumerateLines { line, _ in
                let ranges = MonknotTextSearch.matchingRanges(of: query, in: line, options: options)
                if !ranges.isEmpty { expected.append("\(lineIndex) \(line) \(ranges)") }
                lineIndex += 1
            }
            var found: [String] = []
            WorkspaceSearchableText(text).forEachMatchingLine(of: WorkspaceSearchNeedle(query: query, options: options)) {
                found.append("\($0) \($1) \($2)")
                return true
            }
            XCTAssertEqual(found, expected, "\(query.unicodeScalars.map(\.value)) in \(scalars.map(\.value))")
        }
    }
}

/// A PDF whose every page reads "harbor". Each range waits for the test, and is noted once read.
private final class HeldPages: @unchecked Sendable {
    private let lock = NSLock()
    private let permits = DispatchSemaphore(value: 0)
    private let pageCount: Int
    private var readRanges: [Range<Int>] = []

    init(pageCount: Int) {
        self.pageCount = pageCount
    }

    var ranges: [Range<Int>] { lock.withLock { readRanges } }

    func release(_ count: Int) {
        for _ in 0..<count { permits.signal() }
    }

    @Sendable
    func readPages(_ source: WorkspacePDFSource, _ range: Range<Int>) -> WorkspacePDFSource.Pages {
        permits.wait()
        lock.withLock { readRanges.append(range) }
        return WorkspacePDFSource.Pages(
            documentPageCount: pageCount,
            texts: range.clamped(to: 0..<pageCount).map { .init(pageNumber: $0 + 1, text: WorkspaceSearchableText("harbor")) }
        )
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
