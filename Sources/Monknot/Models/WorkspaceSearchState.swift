import Foundation
import MonknotCore

@MainActor
final class WorkspaceSearchState: ObservableObject {
    /// Absorbs fast typing. A search of files in memory takes a few milliseconds, so this is most of
    /// the time between the last key and the results.
    static let typingDelay = Duration.milliseconds(30)
    /// The least time between two updates of the results while PDFs are read.
    static let updateInterval = Duration.milliseconds(100)

    @Published var isPresented = false
    @Published private(set) var isSearching = false
    /// `results` still are those of the search before this one.
    @Published private(set) var showsPreviousResults = false
    /// The PDFs this search waits for, whose text is being read.
    @Published private(set) var unreadPDFNames: [String] = []
    @Published private(set) var results: [WorkspaceSearchResult] = [] {
        didSet {
            resultGroups = WorkspaceSearchResultGrouping.groups(from: results)
            resultListItems = WorkspaceSearchResultGrouping.listItems(from: resultGroups)
            resultLocationWidthTemplates = WorkspaceSearchLocationColumn.widthTemplates(for: results)
        }
    }
    /// Derived from `results` once per search, not on every redraw of the result list.
    private(set) var resultGroups: [WorkspaceSearchResultGroup] = []
    private(set) var resultListItems: [WorkspaceSearchListItem] = []
    private(set) var resultLocationWidthTemplates: [String] = []
    /// The query that produced `results`, which can trail `query` while a new search runs.
    @Published private(set) var resultsQuery = ""
    /// Grows when the results become those of another query, and not when more of the same arrive.
    private(set) var resultsSerial = 0
    @Published private(set) var selectedResultIndex = 0
    /// Grows when the user moves the selection, and not when results arrive around it.
    @Published private(set) var selectionMoveSerial = 0
    @Published private(set) var errorMessage: String?
    @Published private(set) var skippedLargeFileCount = 0
    /// The results stop at a match limit; counts are shown as "500+".
    @Published private(set) var reachedMatchLimit = false
    /// Files with more matches than listed; their counts are shown as "50+".
    @Published private(set) var truncatedDocumentIDs: Set<String> = []
    @Published private(set) var query = ""
    @Published var replaceText = ""
    @Published var replaceScope: WorkspaceReplaceScope = .entireWorkspace
    @Published private(set) var replaceStatusMessage: String?
    @Published var focusSerial = 0

    var replaceableSearchResultDocumentIDs: Set<String> {
        Set(
            results
                .filter { $0.kind == .text }
                .map(\.documentID)
        )
    }

    var replaceScopeDocumentIDs: Set<String> {
        switch replaceScope {
        case .entireWorkspace:
            return []
        case .searchResultsOnly:
            return replaceableSearchResultDocumentIDs
        case .selectedSearchResult:
            guard let selectedResult, selectedResult.kind == .text else { return [] }
            return [selectedResult.documentID]
        }
    }

    var canReplaceInCurrentScope: Bool {
        switch replaceScope {
        case .entireWorkspace:
            return true
        case .searchResultsOnly:
            return !replaceableSearchResultDocumentIDs.isEmpty
        case .selectedSearchResult:
            return selectedResult?.kind == .text
        }
    }

    private let service: WorkspaceSearchService
    private let pdfReader: WorkspacePDFTextReader
    private var resultsOptions = MonknotSearchOptions()
    private var searchTask: Task<Void, Never>?
    private var searchGeneration = 0

    init(
        service: WorkspaceSearchService = WorkspaceSearchService(),
        pdfReader: WorkspacePDFTextReader = WorkspacePDFTextReader()
    ) {
        self.service = service
        self.pdfReader = pdfReader
    }

    func present(
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String] = [:],
        dirtyPDFDataByDocumentID: [String: Data] = [:]
    ) {
        isPresented = true
        focusSerial += 1
        search(
            options: options,
            documents: documents,
            dirtyTextByDocumentID: dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
        )
    }

    func dismiss() {
        isPresented = false
        cancelSearch()
        selectedResultIndex = 0
        replaceStatusMessage = nil
    }

    func setReplaceText(_ text: String) {
        replaceText = text
        replaceStatusMessage = nil
    }

    func clearReplaceStatus() {
        replaceStatusMessage = nil
    }

    func setReplaceStatusMessage(_ message: String?) {
        replaceStatusMessage = message
    }

    func selectNextResult() {
        guard !results.isEmpty else { return }
        selectResult(at: (selectedResultIndex + 1) % results.count)
    }

    func selectPreviousResult() {
        guard !results.isEmpty else { return }
        selectResult(at: (selectedResultIndex - 1 + results.count) % results.count)
    }

    func selectResult(at index: Int) {
        guard results.indices.contains(index) else { return }
        selectedResultIndex = index
        selectionMoveSerial += 1
    }

    var selectedResult: WorkspaceSearchResult? {
        guard !results.isEmpty else { return nil }
        let index = min(max(selectedResultIndex, 0), results.count - 1)
        return results[index]
    }

    func setQuery(
        _ query: String,
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String] = [:],
        dirtyPDFDataByDocumentID: [String: Data] = [:]
    ) {
        guard query != self.query else { return }
        self.query = query
        search(
            options: options,
            documents: documents,
            dirtyTextByDocumentID: dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
        )
    }

    func refresh(
        options: MonknotSearchOptions = MonknotSearchOptions(),
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String] = [:],
        dirtyPDFDataByDocumentID: [String: Data] = [:]
    ) {
        guard isPresented else { return }
        search(
            options: options,
            documents: documents,
            dirtyTextByDocumentID: dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
        )
    }

    private func search(
        options: MonknotSearchOptions,
        documents: [WorkspaceDocument],
        dirtyTextByDocumentID: [String: String],
        dirtyPDFDataByDocumentID: [String: Data]
    ) {
        searchGeneration += 1
        let generation = searchGeneration
        let query = query
        searchTask?.cancel()
        errorMessage = nil

        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            clearResults()
            // Reading starts as the panel opens, so the first query finds most PDFs read.
            searchTask = Task.detached(priority: .userInitiated) { [pdfReader] in
                pdfReader.read(documents, unsavedDataByDocumentID: dirtyPDFDataByDocumentID)
            }
            return
        }

        // A new search keeps the previous results, and the counts that describe them, until it
        // has some of its own.
        isSearching = true
        showsPreviousResults = true
        unreadPDFNames = []
        searchTask = Task.detached(priority: .userInitiated) { [weak self, service, pdfReader] in
            do {
                try await Task.sleep(for: Self.typingDelay)
                pdfReader.read(documents, unsavedDataByDocumentID: dirtyPDFDataByDocumentID)
                let updates = service.updates(
                    query: query,
                    options: options,
                    documents: documents,
                    dirtyTextByDocumentID: dirtyTextByDocumentID,
                    dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID,
                    pdfReader: pdfReader
                )
                for try await update in updates {
                    await self?.show(update, query: query, options: options, generation: generation)
                    if !update.isComplete {
                        try await Task.sleep(for: Self.updateInterval)
                    }
                }
            } catch is CancellationError {
            } catch {
                await self?.fail(error, generation: generation)
            }
        }
    }

    private func show(
        _ update: WorkspaceSearchUpdate,
        query: String,
        options: MonknotSearchOptions,
        generation: Int
    ) {
        guard generation == searchGeneration else { return }
        unreadPDFNames = update.unreadPDFNames
        if update.isComplete {
            isSearching = false
        }
        guard update.isComplete || !update.batch.results.isEmpty else { return }

        // The selection stays on its result while other results arrive around it.
        let continuesResults = query == resultsQuery && options == resultsOptions
        let selectedID = continuesResults ? selectedResult?.id : nil
        if !continuesResults {
            resultsSerial += 1
        }
        if results != update.batch.results {
            results = update.batch.results
        }
        resultsQuery = query
        resultsOptions = options
        skippedLargeFileCount = update.batch.skippedLargeFileCount
        reachedMatchLimit = update.batch.reachedMatchLimit
        truncatedDocumentIDs = update.batch.truncatedDocumentIDs
        selectedResultIndex = selectedID.flatMap { id in results.firstIndex { $0.id == id } } ?? 0
        showsPreviousResults = false
    }

    private func fail(_ error: Error, generation: Int) {
        guard generation == searchGeneration else { return }
        clearResults()
        errorMessage = error.localizedDescription
    }

    private func clearResults() {
        isSearching = false
        showsPreviousResults = false
        unreadPDFNames = []
        if !results.isEmpty {
            results = []
        }
        skippedLargeFileCount = 0
        reachedMatchLimit = false
        truncatedDocumentIDs = []
        selectedResultIndex = 0
    }

    private func cancelSearch() {
        searchTask?.cancel()
        searchTask = nil
        isSearching = false
        showsPreviousResults = false
        unreadPDFNames = []
        // After the cancellation, so the search cannot start the reader again.
        pdfReader.stop()
    }

    deinit {
        searchTask?.cancel()
        pdfReader.stop()
    }
}
