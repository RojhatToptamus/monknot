import Foundation

/// What a search has found so far.
public struct WorkspaceSearchUpdate: Sendable {
    /// The matches in the files searched so far, in the order and within the limits of the whole search.
    public let batch: WorkspaceSearchBatch
    /// The PDFs the search still needs, whose text is being read.
    public let unreadPDFNames: [String]
    /// The batch is final, the same one `search` returns.
    public let isComplete: Bool
}

extension WorkspaceSearchService {
    /// How often the results so far are sent while the files at hand are searched. Most searches of
    /// them end sooner, and send their results once.
    private static let updateInterval = Duration.milliseconds(40)
    private static let documentsPerTask = 48

    /// Searches the files whose text is at hand first, then each PDF once `pdfReader` has read it, or
    /// reads it for this search when the reader does not. A caller that is slower than the search
    /// gets the newest update and not those before it.
    public func updates(
        query: String,
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String] = [:],
        dirtyPDFDataByDocumentID: [String: Data] = [:],
        pdfReader: WorkspacePDFTextReader
    ) -> AsyncThrowingStream<WorkspaceSearchUpdate, Error> {
        let needle = WorkspaceSearchNeedle(
            query: query.trimmingCharacters(in: .whitespacesAndNewlines),
            options: options
        )
        let planner = WorkspaceSearchPlanner(
            service: self,
            dirtyTextByDocumentID: dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
        )
        return AsyncThrowingStream(bufferingPolicy: .bufferingNewest(1)) { continuation in
            let task = Task(priority: .userInitiated) {
                let signpostID = MonknotSignposting.workspaceSearch.beginInterval("WorkspaceSearch")
                defer { MonknotSignposting.workspaceSearch.endInterval("WorkspaceSearch", signpostID) }
                do {
                    var progress = WorkspaceSearchProgress(service: self, documents: needle.query.isEmpty ? [] : documents)
                    try await searchFilesAtHand(needle, planner: planner, progress: &progress) { continuation.yield($0) }
                    continuation.yield(try progress.update())
                    try await searchUnreadPDFs(needle, pdfReader: pdfReader, progress: &progress) { continuation.yield($0) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Searches every file but the PDFs whose text is not in the cache.
    private func searchFilesAtHand(
        _ needle: WorkspaceSearchNeedle,
        planner: WorkspaceSearchPlanner,
        progress: inout WorkspaceSearchProgress,
        send: (WorkspaceSearchUpdate) -> Void
    ) async throws {
        let documents = progress.documents
        var planner = planner
        var nextIndex = 0
        var updateTime = ContinuousClock.now + Self.updateInterval

        try await withThrowingTaskGroup(of: [(Int, WorkspaceSearchProgress.Outcome)].self) { group in
            func addTask() {
                let indices = nextIndex..<min(nextIndex + Self.documentsPerTask, max(nextIndex, progress.neededCount))
                guard !indices.isEmpty else { return }
                nextIndex = indices.upperBound
                let sources = indices.map { planner.source(of: documents[$0]) }
                group.addTask {
                    try zip(indices, sources).map { index, source in
                        try Task.checkCancellation()
                        return (index, outcome(of: needle, in: source, of: documents[index]))
                    }
                }
            }

            for _ in 0..<WorkspaceSearchWorkers.count { addTask() }
            while let outcomes = try await group.next() {
                outcomes.forEach { progress[$0] = $1 }
                if progress.hasMatchesPastLimit || ContinuousClock.now >= updateTime {
                    let update = try progress.update()
                    if ContinuousClock.now >= updateTime {
                        send(update)
                        updateTime += Self.updateInterval
                    }
                }
                addTask()
            }
        }
    }

    private func searchUnreadPDFs(
        _ needle: WorkspaceSearchNeedle,
        pdfReader: WorkspacePDFTextReader,
        progress: inout WorkspaceSearchProgress,
        send: (WorkspaceSearchUpdate) -> Void
    ) async throws {
        let unread = progress.unreadPDFs
        guard !unread.isEmpty else { return }
        let documents = progress.documents
        let unreadByID = Dictionary(unread.map { (documents[$0.index].id, $0) }, uniquingKeysWith: { first, _ in first })

        for await documentID in pdfReader.endings(of: unread.map { documents[$0.index].id }) {
            guard let (index, source) = unreadByID[documentID], let pages = pdfCache.pages(of: source) else { continue }
            progress[index] = .searched(matches(needle, in: pages, of: documents[index]))
            let update = try progress.update()
            send(update)
            if update.isComplete { return }
        }

        // The PDFs the reader did not keep: read for this search alone, since storing their text would
        // push out that of the others.
        try Task.checkCancellation()
        var remaining = progress.unreadPDFs[...]
        try await withThrowingTaskGroup(of: (Int, WorkspaceSearchProgress.Outcome).self) { group in
            func addTask() {
                guard let (index, source) = remaining.popFirst(), index < progress.neededCount else { return }
                group.addTask {
                    (index, .searched(matches(needle, in: try source.readAllPages(), of: documents[index])))
                }
            }

            for _ in 0..<WorkspaceSearchWorkers.count { addTask() }
            while let (index, outcome) = try await group.next() {
                progress[index] = outcome
                send(try progress.update())
                addTask()
            }
        }
    }

    private func outcome(
        of needle: WorkspaceSearchNeedle,
        in source: WorkspaceSearchSource?,
        of document: WorkspaceDocument
    ) -> WorkspaceSearchProgress.Outcome {
        switch source {
        case nil:
            return .searched(nil)
        case .pdf(let pdf):
            return pdfCache.pages(of: pdf).map { .searched(matches(needle, in: $0, of: document)) } ?? .unread(pdf)
        case .text(let text):
            do {
                return .searched(try matches(needle, in: text, of: document))
            } catch {
                return .failed(error)
            }
        }
    }
}

/// The documents of one search, searched in any order, and the results put back in theirs.
private struct WorkspaceSearchProgress {
    enum Outcome {
        case waiting
        case unread(WorkspacePDFSource)
        case searched(WorkspaceSearchIndex.DocumentMatchBatch?)
        case failed(Error)
    }

    let documents: [WorkspaceDocument]
    private let service: WorkspaceSearchService
    private var outcomes: [Outcome]
    private var matchCount = 0
    /// The results come from this many documents from the first, because the match limit cuts off the
    /// rest. It only gets smaller, as documents before it turn out to have matches.
    private(set) var neededCount: Int

    init(service: WorkspaceSearchService, documents: [WorkspaceDocument]) {
        self.service = service
        self.documents = documents
        outcomes = Array(repeating: .waiting, count: documents.count)
        neededCount = documents.count
    }

    subscript(index: Int) -> Outcome {
        get { outcomes[index] }
        set {
            outcomes[index] = newValue
            if case .searched(let found?) = newValue { matchCount += found.results.count }
        }
    }

    var hasMatchesPastLimit: Bool { matchCount > service.maxMatches }

    var unreadPDFs: [(index: Int, source: WorkspacePDFSource)] {
        outcomes.prefix(neededCount).enumerated().compactMap { index, outcome in
            if case .unread(let source) = outcome { (index, source) } else { nil }
        }
    }

    /// The results so far. Throws what reading a file threw once every file before it is searched, as
    /// a search that takes the files in order does.
    mutating func update() throws -> WorkspaceSearchUpdate {
        var collector = WorkspaceSearchCollector(
            maxMatches: service.maxMatches,
            maxMatchesPerFile: service.maxMatchesPerFile
        )
        var skippedLargeFileCount = 0
        var unreadPDFNames: [String] = []
        var isComplete = true

        documentLoop: for index in 0..<neededCount {
            switch outcomes[index] {
            case .waiting:
                isComplete = false
            case .unread:
                isComplete = false
                unreadPDFNames.append(documents[index].displayName)
            case .searched(nil):
                break
            case .searched(let found?):
                skippedLargeFileCount += found.skippedLargeFileCount
                if !collector.add(found.results, documentID: documents[index].id) {
                    neededCount = index + 1
                    break documentLoop
                }
            case .failed(let error):
                guard !isComplete else { throw error }
                break documentLoop
            }
        }
        return WorkspaceSearchUpdate(
            batch: collector.batch(skippedLargeFileCount: skippedLargeFileCount),
            unreadPDFNames: unreadPDFNames,
            isComplete: isComplete
        )
    }
}
