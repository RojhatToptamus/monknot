import Foundation
import OSLog
import PDFKit

/// A PDF to read text from: the file, or the unsaved document that stands in for it.
struct WorkspacePDFSource: Sendable {
    enum Version: Equatable, Sendable {
        case file(WorkspaceFileVersion)
        case unsaved(Data)
    }

    struct Pages: Sendable {
        /// Every page of the document, read or not. 0 for a file PDFKit cannot open.
        let documentPageCount: Int
        /// The pages read that have text.
        let texts: [WorkspacePDFTextCache.PageText]
    }

    let path: String
    let url: URL
    let version: Version

    init(document: WorkspaceDocument, unsavedData: Data?) {
        path = document.id
        url = document.url
        version = unsavedData.map(Version.unsaved) ?? .file(WorkspaceFileVersion(path: document.id))
    }

    /// 0 for a file that is not on disk.
    var byteCount: Int64 {
        switch version {
        case .file(let version): version.size ?? 0
        case .unsaved(let data): Int64(data.count)
        }
    }

    /// Whether the file still is the one this source was made from.
    var isCurrent: Bool {
        guard case .file(let version) = version else { return true }
        return version == WorkspaceFileVersion(path: path)
    }

    /// Reads a range of pages from a document of its own: PDFKit's pages must not be read from two
    /// threads at once, and a document keeps what it parsed in memory until it goes away.
    func readPages(_ range: Range<Int>) throws -> Pages {
        let signpostID = MonknotSignposting.pdfSearch.beginInterval("PDFTextRead")
        defer { MonknotSignposting.pdfSearch.endInterval("PDFTextRead", signpostID) }
        guard let pdf = open() else { return Pages(documentPageCount: 0, texts: []) }
        var texts: [WorkspacePDFTextCache.PageText] = []
        for index in range.clamped(to: 0..<pdf.pageCount) {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = pdf.page(at: index) else { return }
                let text = Self.searchableText(for: page)
                guard !text.isEmpty else { return }
                texts.append(WorkspacePDFTextCache.PageText(pageNumber: index + 1, text: WorkspaceSearchableText(text)))
            }
        }
        return Pages(documentPageCount: pdf.pageCount, texts: texts)
    }

    func readAllPages() throws -> [WorkspacePDFTextCache.PageText] {
        try readPages(0..<Int.max).texts
    }

    private func open() -> PDFDocument? {
        switch version {
        case .file: PDFDocument(url: url)
        case .unsaved(let data): PDFDocument(data: data)
        }
    }

    private static func searchableText(for page: PDFPage) -> String {
        var parts: [String] = []

        if let pageText = trimmed(page.string) {
            parts.append(pageText)
        }
        let annotations = page.annotations
        guard !annotations.isEmpty else { return parts.joined() }
        var foldedParts = Set(parts.map(folded))

        let annotationTexts = annotations
            .sorted { lhs, rhs in
                if lhs.bounds.maxY == rhs.bounds.maxY {
                    return lhs.bounds.minX < rhs.bounds.minX
                }
                return lhs.bounds.maxY > rhs.bounds.maxY
            }
            .compactMap { trimmed($0.contents) }

        for annotationText in annotationTexts {
            let foldedAnnotationText = folded(annotationText)
            guard !foldedParts.contains(foldedAnnotationText) else { continue }
            parts.append(annotationText)
            foldedParts.insert(foldedAnnotationText)
        }
        return parts.joined(separator: "\n")
    }

    private static func trimmed(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmedValue.isEmpty ? nil : trimmedValue
    }

    private static func folded(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

/// The text of PDFs already read, until a file changes or the limits are reached.
public final class WorkspacePDFTextCache: @unchecked Sendable {
    public static let shared = WorkspacePDFTextCache()

    /// About 100 million characters of PDF text.
    public static let defaultMaxBytes = 256 * 1_024 * 1_024

    struct PageText: Sendable {
        let pageNumber: Int
        let text: WorkspaceSearchableText
    }

    private struct Key: Hashable {
        let path: String
        let isUnsaved: Bool

        init(_ source: WorkspacePDFSource) {
            path = source.path
            if case .unsaved = source.version { isUnsaved = true } else { isUnsaved = false }
        }

        init(path: String, isUnsaved: Bool) {
            self.path = path
            self.isUnsaved = isUnsaved
        }
    }

    private struct Entry {
        let version: WorkspacePDFSource.Version
        let pages: [PageText]
    }

    private var entries: WorkspaceSearchStore<Key, Entry>
    private let lock = NSLock()

    public init(maxEntryCount: Int = 4_096, maxBytes: Int = defaultMaxBytes) {
        entries = WorkspaceSearchStore(maxCount: maxEntryCount, maxCost: maxBytes)
    }

    public var maxEntryCount: Int { entries.maxCount }

    /// The document's pages that have text, or nil when they are not here for this version.
    func pages(of source: WorkspacePDFSource) -> [PageText]? {
        lock.withLock {
            guard let entry = entries.value(for: Key(source)), entry.version == source.version else { return nil }
            return entry.pages
        }
    }

    /// Returns false, adding nothing, when the pages do not fit beside those of the files in `keptPaths`.
    @discardableResult
    func store(_ pages: [PageText], of source: WorkspacePDFSource, keeping keptPaths: Set<String> = []) -> Bool {
        var cost = pages.reduce(0) { $0 + $1.text.byteCount }
        if case .unsaved(let data) = source.version { cost += data.count }
        return lock.withLock {
            entries.insert(Entry(version: source.version, pages: pages), cost: cost, for: Key(source)) {
                keptPaths.contains($0.path)
            }
        }
    }

    /// Frees the text of documents that no longer have unsaved changes.
    func removeUnsaved(paths: some Sequence<String>) {
        lock.withLock {
            for path in paths {
                entries.remove(Key(path: path, isUnsaved: true))
            }
        }
    }

    public func invalidate(paths: some Sequence<String>) {
        let paths = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        lock.withLock {
            for path in paths {
                entries.remove(Key(path: path, isUnsaved: false))
            }
        }
    }

    public func invalidateAll() {
        lock.withLock { entries.removeAll() }
    }

    /// The files whose text is here, as saved.
    var cachedPaths: Set<String> {
        lock.withLock { Set(entries.keys.filter { !$0.isUnsaved }.map(\.path)) }
    }
}
