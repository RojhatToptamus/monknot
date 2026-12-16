import Foundation

/// The text of workspace files, split and folded for search, until a file changes or the limits are
/// reached.
public final class WorkspaceSearchIndex: @unchecked Sendable {
    public static let shared = WorkspaceSearchIndex()

    enum DocumentStatus {
        case indexed(WorkspaceSearchableText)
        case skippedLarge
        /// Not UTF-8 text, such as binary data in a `.txt` file: nothing in it can match.
        case unreadable
    }

    struct DocumentMatchBatch {
        let results: [WorkspaceSearchResult]
        let skippedLargeFileCount: Int
    }

    private struct Entry {
        let version: WorkspaceFileVersion
        let cacheRevision: WorkspaceTextContentCache.Revision
        let maxBytes: Int64
        let status: DocumentStatus
    }

    /// What the index holds at most, in bytes: each character of text takes two or three.
    public static let defaultMaxIndexBytes = 96 * 1_024 * 1_024

    /// By document ID, which is the file's path.
    private var entries: WorkspaceSearchStore<String, Entry>
    /// Text with unsaved changes, kept so the next search does not split and fold it again.
    private var unsavedTexts: WorkspaceSearchStore<String, (text: String, searchable: WorkspaceSearchableText)>
    private let textCache: WorkspaceTextContentCache
    private let lock = NSLock()

    public init(
        textCache: WorkspaceTextContentCache = .shared,
        maxEntryCount: Int = 16_384,
        maxIndexBytes: Int = defaultMaxIndexBytes
    ) {
        self.textCache = textCache
        entries = WorkspaceSearchStore(maxCount: maxEntryCount, maxCost: maxIndexBytes)
        unsavedTexts = WorkspaceSearchStore(maxCount: 8, maxCost: maxIndexBytes / 4)
    }

    public var maxEntryCount: Int { entries.maxCount }

    @discardableResult
    public func update(document: WorkspaceDocument, maxBytes: Int64 = WorkspaceTextFileGuard.defaultMaxBytes) throws -> Bool {
        guard document.kind == .markdown || document.kind == .text else {
            remove(documentID: document.id)
            return false
        }

        _ = try entry(for: document, maxBytes: maxBytes)
        return true
    }

    public func rebuild(documents: [WorkspaceDocument], maxBytes: Int64 = WorkspaceTextFileGuard.defaultMaxBytes) throws {
        invalidateAll()
        for document in documents where document.kind == .markdown || document.kind == .text {
            try Task.checkCancellation()
            try update(document: document, maxBytes: maxBytes)
        }
    }

    public func remove(documentID: String) {
        lock.withLock { entries.remove(documentID) }
    }

    public func invalidate(paths: some Sequence<String>) {
        let paths = paths.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        lock.withLock {
            for path in paths {
                entries.remove(path)
                unsavedTexts.remove(path)
            }
        }
    }

    public func invalidateAll() {
        lock.withLock {
            entries.removeAll()
            unsavedTexts.removeAll()
        }
    }

    public func hasIndexedDocument(_ documentID: String) -> Bool {
        lock.withLock { entries.contains(documentID) }
    }

    public func search(
        query: String,
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        maxMatches: Int = 500,
        maxMatchesPerFile: Int = 50,
        maxTextFileBytes: Int64 = WorkspaceTextFileGuard.defaultMaxBytes
    ) throws -> WorkspaceSearchBatch {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return WorkspaceSearchBatch(results: []) }
        let needle = WorkspaceSearchNeedle(query: query, options: options)
        var collector = WorkspaceSearchCollector(maxMatches: maxMatches, maxMatchesPerFile: maxMatchesPerFile)
        var skippedLargeFileCount = 0

        for document in documents where document.kind == .markdown || document.kind == .text {
            try Task.checkCancellation()
            let batch = try matches(
                needle,
                document: document,
                limit: collector.perFileQueryLimit,
                maxBytes: maxTextFileBytes
            )
            skippedLargeFileCount += batch.skippedLargeFileCount
            guard collector.add(batch.results, documentID: document.id) else { break }
        }

        return collector.batch(skippedLargeFileCount: skippedLargeFileCount)
    }

    func matches(
        _ needle: WorkspaceSearchNeedle,
        document: WorkspaceDocument,
        limit: Int,
        maxBytes: Int64
    ) throws -> DocumentMatchBatch {
        switch try entry(for: document, maxBytes: maxBytes).status {
        case .skippedLarge:
            return DocumentMatchBatch(results: [], skippedLargeFileCount: 1)
        case .unreadable:
            return DocumentMatchBatch(results: [], skippedLargeFileCount: 0)
        case .indexed(let text):
            return Self.matches(needle, text: text, document: document, limit: limit)
        }
    }

    /// Searches a document's unsaved text instead of its file.
    func matches(
        _ needle: WorkspaceSearchNeedle,
        unsavedText: String,
        document: WorkspaceDocument,
        limit: Int
    ) -> DocumentMatchBatch {
        let known = lock.withLock { unsavedTexts.value(for: document.id) }
        let searchable: WorkspaceSearchableText
        if let known, known.text == unsavedText {
            searchable = known.searchable
        } else {
            searchable = WorkspaceSearchableText(unsavedText)
            lock.withLock {
                let cost = searchable.byteCount + unsavedText.utf8.count
                _ = unsavedTexts.insert((unsavedText, searchable), cost: cost, for: document.id)
            }
        }
        return Self.matches(needle, text: searchable, document: document, limit: limit)
    }

    static func matches(
        _ needle: WorkspaceSearchNeedle,
        text: WorkspaceSearchableText,
        document: WorkspaceDocument,
        limit: Int
    ) -> DocumentMatchBatch {
        var results: [WorkspaceSearchResult] = []
        if limit > 0 {
            text.forEachMatchingLine(of: needle) { index, line, ranges in
                let preview = line.trimmingCharacters(in: .whitespacesAndNewlines)
                for range in ranges.prefix(limit - results.count) {
                    results.append(WorkspaceSearchResult(
                        id: "\(document.id):\(index + 1):\(range.location)",
                        documentID: document.id,
                        relativePath: document.relativePath,
                        displayName: document.displayName,
                        kind: .text,
                        line: index + 1,
                        column: range.location,
                        preview: preview.isEmpty ? line : preview
                    ))
                }
                return results.count < limit
            }
        }
        return DocumentMatchBatch(results: results, skippedLargeFileCount: 0)
    }

    var indexedDocumentIDs: Set<String> {
        lock.withLock { entries.keys }
    }

    private func entry(for document: WorkspaceDocument, maxBytes: Int64) throws -> Entry {
        let version = WorkspaceFileVersion(path: document.id)
        let cacheRevision = textCache.revision(forPath: document.id)
        if let known = lock.withLock({ entries.value(for: document.id) }),
           known.version == version,
           known.cacheRevision == cacheRevision,
           known.maxBytes == maxBytes {
            return known
        }

        let status: DocumentStatus
        do {
            status = .indexed(WorkspaceSearchableText(try WorkspaceTextFileGuard.readUTF8Text(
                from: document.url,
                maxBytes: maxBytes,
                cache: textCache
            )))
        } catch WorkspaceTextFileGuard.Error.fileTooLarge {
            status = .skippedLarge
        } catch is WorkspaceTextFileGuard.Error {
            status = .unreadable
        }

        let entry = Entry(
            version: version,
            cacheRevision: textCache.revision(forPath: document.id),
            maxBytes: maxBytes,
            status: status
        )
        var cost = 0
        if case .indexed(let text) = status { cost = text.byteCount }
        lock.withLock { _ = entries.insert(entry, cost: cost, for: document.id) }
        return entry
    }
}
