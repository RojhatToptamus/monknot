import Foundation
import OSLog

public struct WorkspaceSearchBatch: Sendable {
    public let results: [WorkspaceSearchResult]
    public let skippedLargeFileCount: Int
    /// There are more matches than `results`: a total or per-file limit cut them off.
    public let reachedMatchLimit: Bool
    /// Documents that have more matches than `results` lists for them.
    public let truncatedDocumentIDs: Set<String>

    public init(
        results: [WorkspaceSearchResult],
        skippedLargeFileCount: Int = 0,
        reachedMatchLimit: Bool = false,
        truncatedDocumentIDs: Set<String> = []
    ) {
        self.results = results
        self.skippedLargeFileCount = skippedLargeFileCount
        self.reachedMatchLimit = reachedMatchLimit
        self.truncatedDocumentIDs = truncatedDocumentIDs
    }
}

/// Gathers matches file by file up to a total and a per-file limit, and notes what the limits cut off.
struct WorkspaceSearchCollector {
    let maxMatches: Int
    let maxMatchesPerFile: Int
    private(set) var results: [WorkspaceSearchResult] = []
    private var truncatedDocumentIDs: Set<String> = []
    private var reachedMatchLimit = false

    init(maxMatches: Int, maxMatchesPerFile: Int) {
        self.maxMatches = maxMatches
        self.maxMatchesPerFile = maxMatchesPerFile
    }

    /// Ask each file for one match more than its limit, so a file with exactly the limit is not
    /// reported as cut short.
    var perFileQueryLimit: Int { maxMatchesPerFile + 1 }

    /// Adds one file's matches. Returns false once the total limit is reached and the search can stop.
    mutating func add(_ fileMatches: [WorkspaceSearchResult], documentID: String) -> Bool {
        var matches = fileMatches
        if matches.count > maxMatchesPerFile {
            matches = Array(matches.prefix(maxMatchesPerFile))
            truncatedDocumentIDs.insert(documentID)
            reachedMatchLimit = true
        }
        let room = maxMatches - results.count
        guard matches.count > room else {
            results.append(contentsOf: matches)
            return true
        }
        if room > 0 {
            truncatedDocumentIDs.insert(documentID)
        }
        results.append(contentsOf: matches.prefix(room))
        reachedMatchLimit = true
        return false
    }

    func batch(skippedLargeFileCount: Int) -> WorkspaceSearchBatch {
        WorkspaceSearchBatch(
            results: results,
            skippedLargeFileCount: skippedLargeFileCount,
            reachedMatchLimit: reachedMatchLimit,
            truncatedDocumentIDs: truncatedDocumentIDs
        )
    }
}

public struct WorkspaceSearchService: Sendable {
    public let maxMatches: Int
    public let maxMatchesPerFile: Int
    public let maxTextFileBytes: Int64
    public let maxAutoIndexedTextBytes: Int64
    public let textCache: WorkspaceTextContentCache
    public let textIndex: WorkspaceSearchIndex
    public let pdfCache: WorkspacePDFTextCache

    public init(
        maxMatches: Int = 500,
        maxMatchesPerFile: Int = 50,
        maxTextFileBytes: Int64 = WorkspaceTextFileGuard.defaultMaxBytes,
        maxAutoIndexedTextBytes: Int64 = 32 * 1_024 * 1_024,
        textCache: WorkspaceTextContentCache = .shared,
        textIndex: WorkspaceSearchIndex? = nil,
        pdfCache: WorkspacePDFTextCache = .shared
    ) {
        self.maxMatches = maxMatches
        self.maxMatchesPerFile = maxMatchesPerFile
        self.maxTextFileBytes = maxTextFileBytes
        self.maxAutoIndexedTextBytes = max(0, maxAutoIndexedTextBytes)
        self.textCache = textCache
        self.textIndex = textIndex ?? (textCache === WorkspaceTextContentCache.shared
            ? .shared
            : WorkspaceSearchIndex(textCache: textCache))
        self.pdfCache = pdfCache
    }

    /// Searches the documents one after the other, reading the PDFs whose text is not in the cache.
    public func search(
        query: String,
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String] = [:],
        dirtyPDFDataByDocumentID: [String: Data] = [:]
    ) throws -> WorkspaceSearchBatch {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return WorkspaceSearchBatch(results: []) }
        let signpostID = MonknotSignposting.workspaceSearch.beginInterval("WorkspaceSearch")
        defer { MonknotSignposting.workspaceSearch.endInterval("WorkspaceSearch", signpostID) }

        let needle = WorkspaceSearchNeedle(query: query, options: options)
        var planner = WorkspaceSearchPlanner(
            service: self,
            dirtyTextByDocumentID: dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
        )
        var collector = WorkspaceSearchCollector(maxMatches: maxMatches, maxMatchesPerFile: maxMatchesPerFile)
        var skippedLargeFileCount = 0
        for document in documents {
            try Task.checkCancellation()
            let found: WorkspaceSearchIndex.DocumentMatchBatch
            switch planner.source(of: document) {
            case nil:
                continue
            case .pdf(let pdf):
                let knownPages = pdfCache.pages(of: pdf)
                let pages = try knownPages ?? pdf.readAllPages()
                if knownPages == nil {
                    pdfCache.store(pages, of: pdf)
                }
                found = matches(needle, in: pages, of: document)
            case .text(let text):
                found = try matches(needle, in: text, of: document)
            }
            skippedLargeFileCount += found.skippedLargeFileCount
            guard collector.add(found.results, documentID: document.id) else { break }
        }
        return collector.batch(skippedLargeFileCount: skippedLargeFileCount)
    }

    // MARK: - One document

    /// One more match than the limit for a file, which shows that there are more.
    private var matchLimit: Int { maxMatchesPerFile + 1 }

    func matches(
        _ needle: WorkspaceSearchNeedle,
        in source: WorkspaceSearchTextSource,
        of document: WorkspaceDocument
    ) throws -> WorkspaceSearchIndex.DocumentMatchBatch {
        switch source {
        case .unsaved(let text):
            return textIndex.matches(needle, unsavedText: text, document: document, limit: matchLimit)
        case .indexedFile:
            return try textIndex.matches(needle, document: document, limit: matchLimit, maxBytes: maxTextFileBytes)
        case .file:
            do {
                let text = try WorkspaceTextFileGuard.readUTF8Text(
                    from: document.url,
                    maxBytes: maxTextFileBytes,
                    cache: textCache
                )
                return WorkspaceSearchIndex.matches(
                    needle,
                    text: WorkspaceSearchableText(text),
                    document: document,
                    limit: matchLimit
                )
            } catch WorkspaceTextFileGuard.Error.fileTooLarge {
                return WorkspaceSearchIndex.DocumentMatchBatch(results: [], skippedLargeFileCount: 1)
            } catch is WorkspaceTextFileGuard.Error {
                return WorkspaceSearchIndex.DocumentMatchBatch(results: [], skippedLargeFileCount: 0)
            }
        }
    }

    func matches(
        _ needle: WorkspaceSearchNeedle,
        in pages: [WorkspacePDFTextCache.PageText],
        of document: WorkspaceDocument
    ) -> WorkspaceSearchIndex.DocumentMatchBatch {
        var results: [WorkspaceSearchResult] = []
        for page in pages where results.count < matchLimit {
            page.text.forEachMatchingLine(of: needle) { _, line, ranges in
                let preview = line.trimmingCharacters(in: .whitespacesAndNewlines)
                for range in ranges.prefix(matchLimit - results.count) {
                    let matchIndex = results.count
                    results.append(WorkspaceSearchResult(
                        id: "\(document.id):pdf:\(page.pageNumber):\(range.location):\(matchIndex)",
                        documentID: document.id,
                        relativePath: document.relativePath,
                        displayName: document.displayName,
                        kind: .pdf,
                        line: page.pageNumber,
                        column: range.location,
                        preview: preview.isEmpty ? line : preview,
                        pdfTarget: WorkspaceSearchPDFTarget(page: page.pageNumber, matchIndex: matchIndex)
                    ))
                }
                return results.count < matchLimit
            }
        }
        return WorkspaceSearchIndex.DocumentMatchBatch(results: results, skippedLargeFileCount: 0)
    }
}

/// Where a search reads a document's text.
enum WorkspaceSearchSource: Sendable {
    case text(WorkspaceSearchTextSource)
    case pdf(WorkspacePDFSource)
}

enum WorkspaceSearchTextSource: Sendable {
    case unsaved(String)
    case indexedFile
    /// A file past what one search adds to the index.
    case file
}

/// Decides where each document's text is read, in the workspace's order, so the same files are
/// indexed on every search.
struct WorkspaceSearchPlanner {
    private let textCache: WorkspaceTextContentCache
    private let textIndex: WorkspaceSearchIndex
    private let dirtyTextByDocumentID: [String: String]
    private let dirtyPDFDataByDocumentID: [String: Data]
    private var remainingIndexedBytes: Int64
    private var remainingIndexedDocuments: Int

    init(
        service: WorkspaceSearchService,
        dirtyTextByDocumentID: [String: String],
        dirtyPDFDataByDocumentID: [String: Data]
    ) {
        textCache = service.textCache
        textIndex = service.textIndex
        self.dirtyTextByDocumentID = dirtyTextByDocumentID
        self.dirtyPDFDataByDocumentID = dirtyPDFDataByDocumentID
        remainingIndexedBytes = service.maxAutoIndexedTextBytes
        remainingIndexedDocuments = service.textIndex.maxEntryCount
    }

    /// Nil for a document that has no text to search.
    mutating func source(of document: WorkspaceDocument) -> WorkspaceSearchSource? {
        switch document.kind {
        case .markdown, .text:
            if let text = dirtyTextByDocumentID[document.id] {
                return .text(.unsaved(text))
            }
            // A file already found not to be text costs nothing, not even the index's budget.
            if textCache.unreadableError(forPath: document.id) != nil {
                return nil
            }
            let size = WorkspaceFileVersion(path: document.id).size
            let isIndexed = textIndex.hasIndexedDocument(document.id)
            guard isIndexed || remainingIndexedDocuments > 0 && size.map({ $0 <= remainingIndexedBytes }) == true else {
                return .text(.file)
            }
            remainingIndexedDocuments -= 1
            remainingIndexedBytes = max(0, remainingIndexedBytes - (size ?? 0))
            return .text(.indexedFile)
        case .pdf:
            return .pdf(WorkspacePDFSource(document: document, unsavedData: dirtyPDFDataByDocumentID[document.id]))
        case .image, .media, .unsupported:
            return nil
        }
    }
}
