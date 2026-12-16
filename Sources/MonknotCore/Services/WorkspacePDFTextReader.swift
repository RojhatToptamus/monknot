import Foundation

enum WorkspaceSearchWorkers {
    /// Documents or page ranges read at once. Two cores stay free for the window and the rest of the app.
    static let count = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount - 2))
}

/// Reads the text of a workspace's PDFs into a `WorkspacePDFTextCache` in the background, several
/// page ranges at once, so searches find it there.
///
/// Reading belongs to the workspace, not to a search: it goes on while searches come and go, until
/// `stop()`. The pages of a PDF read in part are kept for the next `read(_:)`.
public final class WorkspacePDFTextReader: @unchecked Sendable {
    typealias ReadPages = @Sendable (WorkspacePDFSource, Range<Int>) -> WorkspacePDFSource.Pages

    /// Short enough that stopping takes effect at once, and long enough to be worth opening the PDF for.
    static let pagesPerRange = 16

    /// A PDF whose pages are not all read yet.
    private final class Reading {
        let source: WorkspacePDFSource
        /// Known once the first range is read.
        var pageCount: Int?
        /// The first page not given to a worker yet.
        var nextPage = 0
        var readPageCount = 0
        var textsByRangeStart: [Int: [WorkspacePDFTextCache.PageText]] = [:]

        init(source: WorkspacePDFSource) {
            self.source = source
        }

        var isStarted: Bool { nextPage > 0 }
        var hasPagesLeft: Bool { pageCount.map { nextPage < $0 } ?? true }
        var isFinished: Bool { pageCount.map { readPageCount >= $0 } ?? false }

        func takeRange() -> Range<Int>? {
            // The first range tells how many pages there are.
            guard hasPagesLeft, pageCount != nil || !isStarted else { return nil }
            let end = min(nextPage + WorkspacePDFTextReader.pagesPerRange, pageCount ?? .max)
            defer { nextPage = end }
            return nextPage..<end
        }

        /// The pages with text, in order.
        var texts: [WorkspacePDFTextCache.PageText] {
            textsByRangeStart.sorted { $0.key < $1.key }.flatMap(\.value)
        }

        func add(_ pages: WorkspacePDFSource.Pages, in range: Range<Int>) {
            pageCount = pages.documentPageCount
            readPageCount += range.clamped(to: 0..<pages.documentPageCount).count
            textsByRangeStart[range.lowerBound] = pages.texts
        }
    }

    private struct Listener {
        var waiting: Set<String>
        let continuation: AsyncStream<String>.Continuation
    }

    private let cache: WorkspacePDFTextCache
    private let workerCount: Int
    private let readPages: ReadPages

    private let lock = NSLock()
    /// The PDFs of the workspace last given to `read(_:)`.
    private var paths: Set<String> = []
    private var readings: [String: Reading] = [:]
    /// The readings with pages left, smallest file first, so most PDFs are done before a long one.
    private var queue: [Reading] = []
    private var runningCount = 0
    private var isStopped = true
    /// PDFs the cache has no room for, which a search reads for itself.
    private var unkept: [String: WorkspacePDFSource.Version] = [:]
    private var listeners: [Listener] = []

    public convenience init(cache: WorkspacePDFTextCache = .shared) {
        self.init(cache: cache, workerCount: WorkspaceSearchWorkers.count) { source, range in
            // Throws only in a cancelled task, which the workers never are.
            (try? source.readPages(range)) ?? WorkspacePDFSource.Pages(documentPageCount: 0, texts: [])
        }
    }

    init(cache: WorkspacePDFTextCache, workerCount: Int, readPages: @escaping ReadPages) {
        self.cache = cache
        self.workerCount = max(1, workerCount)
        self.readPages = readPages
    }

    /// Reads the PDFs among `documents` that are not in the cache, instead of those of an earlier
    /// call. Does nothing in a cancelled task, so a search that was replaced cannot start it again.
    public func read(_ documents: [WorkspaceDocument], unsavedDataByDocumentID: [String: Data] = [:]) {
        let sources = documents.filter { $0.kind == .pdf }
            .map { WorkspacePDFSource(document: $0, unsavedData: unsavedDataByDocumentID[$0.id]) }
            .sorted { $0.byteCount < $1.byteCount }

        lock.withLock {
            guard !Task.isCancelled else { return }
            isStopped = false
            let paths = Set(sources.map(\.path))
            if paths != self.paths {
                self.paths = paths
                unkept = [:]
            }
            cache.removeUnsaved(paths: paths.subtracting(unsavedDataByDocumentID.keys))

            let previous = readings
            readings = [:]
            queue = []
            for source in sources where unkept[source.path] != source.version && cache.pages(of: source) == nil {
                let reading = previous[source.path].flatMap { $0.source.version == source.version ? $0 : nil }
                    ?? Reading(source: source)
                readings[source.path] = reading
                if reading.hasPagesLeft {
                    queue.append(reading)
                }
            }
            for path in previous.keys where readings[path] == nil {
                reportEnd(of: path)
            }
            startWorkers()
        }
    }

    /// Stops after the page ranges being read now.
    public func stop() {
        lock.withLock {
            isStopped = true
            queue = []
            readings = readings.filter { $0.value.isStarted }
            for listener in listeners {
                listener.waiting.forEach { listener.continuation.yield($0) }
                listener.continuation.finish()
            }
            listeners = []
        }
    }

    /// Each of the documents once this reader is done with it, at once for one it is not reading. The
    /// text is then in the cache, unless there was no room for it, the file changed, or reading stopped.
    func endings(of documentIDs: [String]) -> AsyncStream<String> {
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        lock.withLock {
            let waiting = isStopped ? [] : Set(documentIDs).intersection(readings.keys)
            documentIDs.filter { !waiting.contains($0) }.forEach { continuation.yield($0) }
            if waiting.isEmpty {
                continuation.finish()
            } else {
                listeners.append(Listener(waiting: waiting, continuation: continuation))
            }
        }
        return stream
    }

    // MARK: - With the lock held

    private func startWorkers() {
        while runningCount < workerCount, let (reading, range) = takeRange() {
            runningCount += 1
            Task.detached(priority: .userInitiated) { [self] in
                let pages = readPages(reading.source, range)
                lock.withLock {
                    runningCount -= 1
                    finish(range, of: reading, with: pages)
                    startWorkers()
                }
            }
        }
    }

    private func takeRange() -> (Reading, Range<Int>)? {
        for (index, reading) in queue.enumerated() {
            guard let range = reading.takeRange() else { continue }
            if !reading.hasPagesLeft {
                queue.remove(at: index)
            }
            return (reading, range)
        }
        return nil
    }

    private func finish(_ range: Range<Int>, of reading: Reading, with pages: WorkspacePDFSource.Pages) {
        reading.add(pages, in: range)
        if !reading.hasPagesLeft {
            queue.removeAll { $0 === reading }
        }
        let source = reading.source
        guard reading.isFinished, readings[source.path] === reading else { return }
        readings[source.path] = nil

        // A file that changed meanwhile may have pages of both versions; the next `read(_:)` reads it again.
        if source.isCurrent, !cache.store(reading.texts, of: source, keeping: paths) {
            // The PDFs left are longer still.
            let left = readings.values.map(\.source)
            readings = [:]
            queue = []
            unkept[source.path] = source.version
            for source in left {
                unkept[source.path] = source.version
                reportEnd(of: source.path)
            }
        }
        reportEnd(of: source.path)
    }

    private func reportEnd(of path: String) {
        listeners = listeners.compactMap { listener in
            var listener = listener
            guard listener.waiting.remove(path) != nil else { return listener }
            if case .terminated = listener.continuation.yield(path) { return nil }
            guard listener.waiting.isEmpty else { return listener }
            listener.continuation.finish()
            return nil
        }
    }
}
