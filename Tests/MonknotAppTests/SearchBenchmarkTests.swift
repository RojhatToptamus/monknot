import AppKit
import MonknotCore
import PDFKit
import SwiftUI
import XCTest
@testable import MonknotApp

/// Times every search on real files. Skipped unless `MONKNOT_SEARCH_BENCHMARK_WORKSPACE` names a
/// folder to search and `MONKNOT_SEARCH_BENCHMARK_WORDS` two words in it, one rare and one common;
/// run it on a release build:
///
///     MONKNOT_SEARCH_BENCHMARK_WORKSPACE=~/Notes MONKNOT_SEARCH_BENCHMARK_WORDS=rare,common \
///         swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --filter SearchBenchmarkTests
@MainActor
final class SearchBenchmarkTests: FlowEditorTestCase {
    private static let workspacePath = ProcessInfo.processInfo.environment["MONKNOT_SEARCH_BENCHMARK_WORKSPACE"]

    private static let words = (ProcessInfo.processInfo.environment["MONKNOT_SEARCH_BENCHMARK_WORDS"] ?? "zebra,the")
        .split(separator: ",").map(String.init)
    private static var rare: String { words[0] }
    private static var common: String { words[words.count - 1] }

    private func workspaceRoot() throws -> URL {
        guard let path = Self.workspacePath else {
            throw XCTSkip("Set MONKNOT_SEARCH_BENCHMARK_WORKSPACE to a folder to time searches in it")
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// Find in Workspace, from the last key to its first and last results.
    func testWorkspaceSearch() async throws {
        let documents = try WorkspaceDocumentScanner().scan(rootURL: workspaceRoot()).documents
        print("bench workspace: \(documents.count) files, \(documents.filter { $0.kind == .pdf }.count) PDFs")

        for (name, query) in [("rare", Self.rare), ("common", Self.common)] {
            clearSearchCaches()
            let state = WorkspaceSearchState()
            report("cold, \(name)", await time(query, state: state, documents: documents))
            state.dismiss()
        }

        // The panel opens, then the first key comes 600 ms later.
        clearSearchCaches()
        var state = WorkspaceSearchState()
        state.present(documents: documents)
        try await Task.sleep(nanoseconds: 600_000_000)
        report("cold, panel open 600 ms", await time(Self.rare, state: state, documents: documents))
        state.dismiss()

        // A word typed at 150 ms a key from a cold start.
        clearSearchCaches()
        state = WorkspaceSearchState()
        state.present(documents: documents)
        for end in 1..<Self.rare.count {
            state.setQuery(String(Self.rare.prefix(end)), documents: documents)
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        report("cold, after typing \(Self.rare.count) keys", await time(Self.rare, state: state, documents: documents))

        for (name, query, options) in [
            ("rare", Self.rare, MonknotSearchOptions()),
            ("rare", Self.rare, MonknotSearchOptions()),
            ("common", Self.common, MonknotSearchOptions()),
            ("one letter", "e", MonknotSearchOptions()),
            ("no match", "zqxjkv", MonknotSearchOptions()),
            ("accented", "é" + Self.rare, MonknotSearchOptions()),
            ("match case, none", "zQXJKV", MonknotSearchOptions(isCaseSensitive: true)),
            ("whole word", Self.common, MonknotSearchOptions(isWholeWord: true)),
            ("whole word, few", "ing", MonknotSearchOptions(isWholeWord: true)),
        ] {
            report("warm \(name)", await time(query, options: options, state: state, documents: documents))
        }
    }

    /// Find in Workspace over many small notes, with no PDF.
    func testManyNotes() async throws {
        _ = try workspaceRoot()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("monknot-bench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = try makeNotes(5_000, in: root)
        clearSearchCaches()
        let state = WorkspaceSearchState()
        state.present(documents: documents)
        report("5,000 notes cold", await time("lantern", state: state, documents: documents))
        report("5,000 notes warm", await time("harbor", state: state, documents: documents))
        report("5,000 notes warm, one match", await time("needle4321", state: state, documents: documents))
        report("5,000 notes warm, none", await time("qqqqq", state: state, documents: documents))
    }

    /// How long the window is held while the panel shows 500 results, and by grouping them alone.
    func testShowingResults() async throws {
        _ = try workspaceRoot()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("monknot-bench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let documents = try makeNotes(600, in: root)
        let state = WorkspaceSearchState()
        state.present(documents: documents)
        let view = WorkspaceSearchView(
            state: state,
            documents: documents,
            dirtyTextByDocumentID: [:],
            dirtyPDFDataByDocumentID: [:],
            searchOptions: .constant(MonknotSearchOptions()),
            theme: .defaultDark,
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
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 260, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFrontRegardless()
        defer { window.close() }
        for query in ["lantern", "harbor", "harb", "harbor"] {
            let timing = await time(query, state: state, documents: documents)
            var longestHold = timing.longestHold
            var previous = now()
            for _ in 0..<100 {
                try await Task.sleep(nanoseconds: 1_000_000)
                longestHold = max(longestHold, now() - previous)
                previous = now()
            }
            print(String(format: "bench showing %d results: window held at most %.1f ms", timing.count, longestHold))
        }

        let results = state.results
        let start = now()
        let groups = WorkspaceSearchResultGrouping.groups(from: results)
        let items = WorkspaceSearchResultGrouping.listItems(from: groups)
        print(String(format: "bench grouping %d results into %d rows: %.2f ms", results.count, items.count, now() - start))
    }

    func testQuickOpen() throws {
        _ = try workspaceRoot()
        for count in [5_000, 20_000] {
            let root = URL(fileURLWithPath: "/bench", isDirectory: true)
            let documents = (0..<count).map { index in
                WorkspaceDocument(
                    url: root.appendingPathComponent("Area \(index % 40)/Project \(index % 400)/Meeting notes \(index) harbor review.md"),
                    rootURL: root
                )
            }
            let state = WorkspaceQuickOpenState()
            state.present(documents: documents)
            for query in ["m", "harbor", "note 4321", "qqq"] {
                let start = now()
                state.setQuery(query, documents: documents)
                print(String(format: "bench Quick Open %d files “%@”: %.1f ms, %d matches", count, query, now() - start, state.matches.count))
            }
        }
    }

    /// Find in a long note, as the editor runs it on each key.
    func testFindInLongNote() throws {
        _ = try workspaceRoot()
        let paragraph = "The harbor keeps its lantern lit — every boat returns before the tide turns, and the crew writes it down.\n\n"
        for megabytes in [1, 4] {
            let source = String(repeating: paragraph, count: megabytes * 1_048_576 / paragraph.utf8.count)
            let box = EditorTextBox(source)
            let coordinator = makeCoordinator(box)
            let (window, scrollView, textView) = makeHostedTextView(coordinator: coordinator, text: source)
            defer { dismantleHostedTextView(window, scrollView: scrollView, coordinator: coordinator) }
            var search = DocumentSearchState()
            search.present()
            for query in ["lantern", "e", "zqxjkv"] {
                search.setQuery(query)
                var start = now()
                let result = coordinator.applySearch(search, theme: .defaultDark, in: textView)
                let find = now() - start
                search.updateResult(result)
                search.findNext()
                start = now()
                _ = coordinator.applySearch(search, theme: .defaultDark, in: textView)
                print(String(format: "bench Find in %d MB note “%@”: %.1f ms, %d matches, next %.1f ms", megabytes, query, find, result.totalCount, now() - start))
            }
        }
    }

    /// Find in the workspace's longest PDF: how long the main thread is held, and when the count is in.
    func testFindInLongPDF() async throws {
        let root = try workspaceRoot()
        let documents = try WorkspaceDocumentScanner().scan(rootURL: root).documents
        let pdfs = documents.filter { $0.kind == .pdf }.compactMap { PDFDocument(url: $0.url) }
        guard let longest = pdfs.max(by: { $0.pageCount < $1.pageCount }) else { throw XCTSkip("No PDF") }
        let pdfView = AnnotatingPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 900))
        pdfView.document = longest
        let coordinator = PDFKitPreviewRepresentable.Coordinator()
        var result = DocumentSearchResult()
        coordinator.onSearchResult = { result = $0 }
        var search = DocumentSearchState()
        search.present()
        for (name, query) in [("rare", Self.rare), ("common", Self.common), ("one letter", "e"), ("no match", "zqxjkv")] {
            search.setQuery(query)
            result = DocumentSearchResult()
            let start = now()
            coordinator.applySearch(search, theme: .defaultDark, in: pdfView)
            var previous = now()
            var longestHold = previous - start
            var first = result.totalCount > 0 ? longestHold : 0
            var last = result
            var settled = previous
            while now() - settled < 4_000 {
                try await Task.sleep(nanoseconds: 1_000_000)
                longestHold = max(longestHold, now() - previous)
                previous = now()
                guard result != last else { continue }
                if first == 0 { first = previous - start }
                last = result
                settled = previous
            }
            print(String(
                format: "bench Find in PDF of %d pages, %@: first %.1f ms, all %.1f ms, window held at most %.1f ms, %d matches",
                longest.pageCount, name, first, settled - start, longestHold, result.totalCount
            ))
        }
    }

    // MARK: - Timing

    private struct Timing {
        var first: Double?
        var done = 0.0
        var count = 0
        var longestHold = 0.0
    }

    /// Sets `query` as one key would and waits for its results, reading the state every millisecond.
    private func time(
        _ query: String,
        options: MonknotSearchOptions = MonknotSearchOptions(),
        state: WorkspaceSearchState,
        documents: [WorkspaceDocument]
    ) async -> Timing {
        if !state.isPresented {
            state.present(documents: documents)
        }
        state.setQuery("", documents: documents)
        var timing = Timing()
        let start = now()
        var previous = start
        state.setQuery(query, options: options, documents: documents)
        while true {
            let time = now()
            timing.longestHold = max(timing.longestHold, time - previous)
            if timing.first == nil, state.resultsQuery == query, !state.results.isEmpty {
                timing.first = time - start
            }
            if !state.isSearching { break }
            previous = now()
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        timing.done = now() - start
        timing.count = state.results.count
        return timing
    }

    private func report(_ name: String, _ timing: Timing) {
        let first = timing.first.map { String(format: "%.1f", $0) } ?? "none"
        print("bench \(name): first \(first) ms, all " + String(format: "%.1f ms, %d results", timing.done, timing.count))
    }

    private func now() -> Double {
        Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000
    }

    private func clearSearchCaches() {
        WorkspaceTextContentCache.shared.invalidateAll()
        WorkspaceSearchIndex.shared.invalidateAll()
        WorkspacePDFTextCache.shared.invalidateAll()
    }

    private func makeNotes(_ count: Int, in root: URL) throws -> [WorkspaceDocument] {
        let words = ["tide", "boat", "crew", "harbor", "signal", "café", "morning", "chart", "window", "letter", "lantern", "river"]
        return try (0..<count).map { index in
            let folder = root.appendingPathComponent("Folder \(index % 50)", isDirectory: true)
            if index < 50 {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            var lines = ["# Note \(index)", "needle\(index)"]
            for line in 0..<40 {
                let choices = line == 20 ? 12 : 10
                let start: Int = index * 7 + line * 3
                let text: [String] = (0..<10).map { (position: Int) -> String in
                    words[(start + position * position) % choices]
                }
                lines.append(text.joined(separator: " "))
            }
            let url = folder.appendingPathComponent("Note \(index).md")
            try lines.joined(separator: "\n").write(to: url, atomically: false, encoding: .utf8)
            return WorkspaceDocument(url: url, rootURL: root)
        }
    }
}
