import MonknotCore
import AppKit
import SwiftUI

/// Workspace search uses the same zoom factor as the rest of the workspace.
enum WorkspaceSearchLayoutPolicy {
    static func densityZoomScale(_ zoomScale: Double) -> Double {
        WorkspaceZoomPolicy.clamp(zoomScale)
    }

    /// A file's row and a match's. One height, so a lazy list knows its length.
    static let rowHeightBase: CGFloat = 26
}

struct WorkspaceSearchView: View {
    @ObservedObject var state: WorkspaceSearchState
    let documents: [WorkspaceDocument]
    let dirtyTextByDocumentID: [String: String]
    let dirtyPDFDataByDocumentID: [String: Data]
    @Binding var searchOptions: MonknotSearchOptions
    let theme: AppTheme
    let zoomScale: Double
    let close: () -> Void
    let workspaceSearchFocusChanged: (Bool) -> Void
    let openResult: (WorkspaceSearchResult) -> Void
    let replaceAll: () -> Void
    let makeReplacePreview: () -> WorkspaceReplacePreview?
    let copyResults: () -> Void
    let canConfigureReplace: Bool
    let canReviewReplace: Bool

    /// Results from the previous query while the next search runs.
    static let staleResultsOpacity = 0.5

    @State private var replaceConfirmation: WorkspaceReplacePreview?
    @State private var isReplaceExpanded = false
    @State private var didCopyResults = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @FocusState private var focusedField: FocusedField?

    private enum FocusedField: Hashable {
        case query
        case replacement
    }

    private var densityZoomScale: Double {
        WorkspaceSearchLayoutPolicy.densityZoomScale(zoomScale)
    }

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: densityZoomScale)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchControls
            searchBody
        }
        .onAppear {
            focusSearchField()
        }
        .onChange(of: state.focusSerial) { _, _ in
            focusSearchField()
        }
        .onChange(of: focusedField) { previousField, currentField in
            let wasFocused = previousField != nil
            let isFocused = currentField != nil
            if wasFocused != isFocused {
                workspaceSearchFocusChanged(isFocused)
            }
        }
        .onChange(of: searchOptions) { _, options in
            state.refresh(
                options: options,
                documents: documents,
                dirtyTextByDocumentID: dirtyTextByDocumentID,
                dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
            )
        }
        .onExitCommand(perform: close)
        .onDisappear {
            workspaceSearchFocusChanged(false)
            copyFeedbackTask?.cancel()
            copyFeedbackTask = nil
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(
            isPresented: Binding(
                get: { replaceConfirmation != nil },
                set: { isPresented in
                    if !isPresented {
                        replaceConfirmation = nil
                    }
                }
            )
        ) {
            if let preview = replaceConfirmation {
                WorkspaceReplaceConfirmationSheet(
                    preview: preview,
                    theme: theme,
                    zoomScale: zoomScale,
                    cancel: { replaceConfirmation = nil },
                    confirm: {
                        replaceConfirmation = nil
                        replaceAll()
                    }
                )
            }
        }
    }

    /// The field in the list gutter, and once there is a query, what was found beside the options of
    /// the search.
    private var searchControls: some View {
        VStack(alignment: .leading, spacing: scaled(MonknotMetrics.Spacing.s)) {
            queryField
            if hasQuery {
                if isReplaceExpanded {
                    replaceField
                    replaceActions
                    if let message = state.replaceStatusMessage {
                        Text(message)
                            .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                            .foregroundStyle(theme.tertiaryForegroundColor)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
                    }
                }
                searchStatusRow
            }
        }
        .padding(.horizontal, scaled(MonknotMetrics.listGutterBase))
        .padding(.top, scaled(MonknotMetrics.listTopInsetBase))
    }

    /// The search glyph, the query and Clear. While files are read, a spinner takes the glyph's place, so
    /// nothing moves when a search starts or ends.
    private var queryField: some View {
        HStack(spacing: scaled(6)) {
            ZStack {
                MonknotSearchGlyph(theme: theme, zoomScale: zoomScale)
                    .foregroundStyle(theme.tertiaryForegroundColor)
                    .monknotStateOpacity(state.isSearching ? 0 : 1)
                MonknotProgressIndicator(
                    size: MonknotMetrics.interfaceControl(MonknotMetrics.inlineSpinnerSizeBase, theme: theme, zoomScale: zoomScale),
                    theme: theme,
                    isAnimating: state.isSearching
                )
                .monknotStateOpacity(state.isSearching ? 1 : 0)
            }

            TextField(
                "Search",
                text: Binding(
                    get: { state.query },
                    set: {
                        state.setQuery(
                            $0,
                            options: searchOptions,
                            documents: documents,
                            dirtyTextByDocumentID: dirtyTextByDocumentID,
                            dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
                        )
                    }
                )
            )
            .textFieldStyle(.plain)
            .focused($focusedField, equals: .query)
            .font(MonknotTypography.rowTitle(theme: theme, zoomScale: zoomScale))
            .foregroundStyle(theme.foregroundColor)
            .onSubmit {
                // Results from the previous query don't open.
                guard !state.showsPreviousResults else { return }
                if let selected = state.selectedResult ?? state.results.first {
                    openResult(selected)
                }
            }

            if !state.query.isEmpty {
                MonknotTabCloseButton(label: "Clear Search", theme: theme, zoomScale: zoomScale) {
                    state.setQuery(
                        "",
                        options: searchOptions,
                        documents: documents,
                        dirtyTextByDocumentID: dirtyTextByDocumentID,
                        dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
                    )
                    focusSearchField()
                }
            }
        }
        .monknotField(
            isFocused: focusedField == .query,
            trailingPadding: state.query.isEmpty ? 8 : 6,
            theme: theme,
            zoomScale: zoomScale
        )
    }

    private func searchOptionButton(
        icon: MonknotIcon,
        label: String,
        isActive: Bool,
        action: @escaping () -> Void
    ) -> some View {
        MonknotIconButton(
            icon: icon,
            label: label,
            theme: theme,
            zoomScale: zoomScale,
            isActive: isActive,
            size: .small,
            drawsActiveBackground: false,
            focusRingPlacement: .contained,
            action: action
        )
        .accessibilityValue(isActive ? "On" : "Off")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var replaceField: some View {
        HStack(spacing: scaled(6)) {
            TextField(
                "Replace",
                text: Binding(
                    get: { state.replaceText },
                    set: { state.setReplaceText($0) }
                )
            )
            .textFieldStyle(.plain)
            .focused($focusedField, equals: .replacement)
            .font(MonknotTypography.rowTitle(theme: theme, zoomScale: zoomScale))
            .foregroundStyle(canConfigureReplace ? theme.foregroundColor : theme.disabledForegroundColor)
            .disabled(!canConfigureReplace)

            if canConfigureReplace, !state.replaceText.isEmpty {
                MonknotTabCloseButton(label: "Clear Replacement", theme: theme, zoomScale: zoomScale) {
                    state.setReplaceText("")
                }
            }
        }
        .monknotField(
            isFocused: focusedField == .replacement,
            isDisabled: !canConfigureReplace,
            trailingPadding: canConfigureReplace && !state.replaceText.isEmpty ? 6 : 8,
            theme: theme,
            zoomScale: zoomScale
        )
    }

    private var replaceActions: some View {
        HStack(spacing: scaled(MonknotMetrics.Spacing.s)) {
            replaceScopeMenu
            Spacer(minLength: 0)
            reviewReplaceButton
        }
    }

    /// Where Replace All applies: the shared pop-up.
    private var replaceScopeMenu: some View {
        MonknotPopUpButton(
            label: "Replace scope",
            selection: Binding(
                get: { state.replaceScope.rawValue },
                set: { rawValue in
                    if let scope = WorkspaceReplaceScope(rawValue: rawValue) {
                        state.replaceScope = scope
                        state.clearReplaceStatus()
                    }
                }
            ),
            items: WorkspaceReplaceScope.allCases.map { MonknotPopUpItem(id: $0.rawValue, title: $0.title) },
            theme: theme,
            zoomScale: zoomScale
        )
        .disabled(!canConfigureReplace)
        .help("Where to replace")
    }

    /// Opens a confirmation listing every file first, so it is a secondary button with an ellipsis.
    private var reviewReplaceButton: some View {
        MonknotActionButton(
            title: "Replace…",
            role: .secondary,
            theme: theme,
            zoomScale: zoomScale,
            size: .bar,
            isDisabled: !canReviewReplace
        ) {
            guard let preview = makeReplacePreview() else { return }
            if preview.hasMatches {
                replaceConfirmation = preview
            } else {
                state.setReplaceStatusMessage(WorkspaceReplacePreview.summaryMessage(for: preview))
            }
        }
    }

    /// What was found, on the rows' glyph edge, then the search's options, ending on the list's edge.
    private var searchStatusRow: some View {
        HStack(spacing: scaled(MonknotMetrics.barItemGapBase)) {
            Text(state.errorMessage ?? WorkspaceSearchStatus.text(for: state))
                .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                .monospacedDigit()
                .foregroundStyle(state.errorMessage == nil ? theme.tertiaryForegroundColor : theme.dangerColor)
                .lineLimit(1)
                .help(state.errorMessage ?? "")
                .frame(maxWidth: .infinity, alignment: .leading)

            if !state.results.isEmpty {
                MonknotIconButton(
                    icon: didCopyResults ? .check : .copy,
                    label: didCopyResults ? "Results Copied" : "Copy Search Results",
                    theme: theme,
                    zoomScale: zoomScale,
                    isDisabled: state.isSearching,
                    size: .small,
                    action: copySearchResults
                )
            }
            searchOptionButton(icon: .matchCase, label: "Match Case", isActive: searchOptions.isCaseSensitive) {
                searchOptions.isCaseSensitive.toggle()
            }
            searchOptionButton(icon: .wholeWord, label: "Match Whole Word", isActive: searchOptions.isWholeWord) {
                searchOptions.isWholeWord.toggle()
            }
            MonknotIconButton(
                icon: .replace,
                label: isReplaceExpanded ? "Hide Replace" : "Replace",
                theme: theme,
                zoomScale: zoomScale,
                size: .small
            ) {
                isReplaceExpanded.toggle()
                focusedField = isReplaceExpanded ? .replacement : .query
            }
        }
        .padding(.leading, scaled(MonknotMetrics.rowPaddingBase))
        .frame(height: scaled(MonknotMetrics.rowHeightBase))
    }

    private var hasQuery: Bool {
        !state.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The status row carries every state in one quiet line; the body only ever holds results, a hint
    /// before the first search, or Try Again after an error.
    @ViewBuilder
    private var searchBody: some View {
        if state.errorMessage != nil {
            HStack {
                MonknotActionButton(
                    title: "Try Again",
                    role: .secondary,
                    theme: theme,
                    zoomScale: zoomScale,
                    size: .bar
                ) {
                    state.refresh(
                        options: searchOptions,
                        documents: documents,
                        dirtyTextByDocumentID: dirtyTextByDocumentID,
                        dirtyPDFDataByDocumentID: dirtyPDFDataByDocumentID
                    )
                }
                Spacer(minLength: 0)
            }
            .padding(scaled(16))
            .frame(maxHeight: .infinity, alignment: .top)
        } else if !hasQuery || state.results.isEmpty {
            skippedFilesNote
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            // While a new search runs, the previous results stay in place, dimmed, until the new
            // ones replace them.
            ScrollViewReader { proxy in
                MonknotScrollView(theme: theme) {
                    VStack(alignment: .leading, spacing: 0) {
                        resultList
                        skippedFilesNote
                    }
                }
                .onChange(of: state.selectionMoveSerial) { _, _ in
                    guard let id = state.selectedResult?.id else { return }
                    proxy.scrollTo(WorkspaceSearchListItem.ID.match(id))
                }
            }
            .scrollContentBackground(.hidden)
            // Only the dimming fades; the new results replace the old ones at once.
            .monknotStateOpacity(state.showsPreviousResults ? Self.staleResultsOpacity : 1)
            .allowsHitTesting(!state.showsPreviousResults)
        }
    }

    @ViewBuilder
    private var skippedFilesNote: some View {
        if hasQuery, let skipped = WorkspaceSearchStatus.skippedFiles(for: state) {
            Text(skipped)
                .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                .foregroundStyle(theme.tertiaryForegroundColor)
                .padding(.horizontal, scaled(MonknotMetrics.listGutterBase + MonknotMetrics.rowPaddingBase))
                .frame(height: scaled(WorkspaceSearchLayoutPolicy.rowHeightBase))
        }
    }

    /// One flat lazy list of file headers and matches, each with a fixed height, so the lazy stack
    /// estimates its length correctly. Rows are equatable: moving the selection redraws two rows.
    private var resultList: some View {
        let query = state.resultsQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(state.resultListItems) { item in
                switch item {
                case .header(let group):
                    WorkspaceSearchFileRow(
                        group: group,
                        isTruncated: state.truncatedDocumentIDs.contains(group.documentID),
                        theme: theme,
                        zoomScale: zoomScale
                    )
                case .match(let match):
                    WorkspaceSearchResultRow(
                        match: match,
                        query: query,
                        searchOptions: searchOptions,
                        isSelected: match.index == state.selectedResultIndex,
                        theme: theme,
                        zoomScale: zoomScale
                    ) {
                        state.selectResult(at: match.index)
                        openResult(match.result)
                    }
                    .equatable()
                }
            }
        }
        .padding(.horizontal, scaled(MonknotMetrics.listGutterBase))
        .padding(.vertical, scaled(MonknotMetrics.listTopInsetBase))
        .background(WorkspaceSearchScrollAnchor(
            itemIDs: state.resultListItems.map(\.id),
            resultsSerial: state.resultsSerial,
            topInset: scaled(MonknotMetrics.listTopInsetBase),
            rowPitch: scaled(WorkspaceSearchLayoutPolicy.rowHeightBase)
        ))
    }

    private func focusSearchField() {
        DispatchQueue.main.async {
            focusedField = .query
        }
    }

    private func copySearchResults() {
        copyResults()
        copyFeedbackTask?.cancel()
        didCopyResults = true
        copyFeedbackTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 1_400_000_000)
            } catch {
                return
            }
            didCopyResults = false
            copyFeedbackTask = nil
        }
    }
}

/// The line under the search field: what was found, or what is still being read before anything is.
enum WorkspaceSearchStatus {
    @MainActor
    static func text(for state: WorkspaceSearchState) -> String {
        if state.isSearching, state.results.isEmpty || state.showsPreviousResults {
            let names = state.unreadPDFNames
            if names.count > 1 { return "Reading \(names.count) PDFs…" }
            if let name = names.first { return "Reading \(name)…" }
            // A search of files at hand takes milliseconds: the last count stays until the next.
            guard !state.results.isEmpty else { return "" }
        }
        guard !state.results.isEmpty else { return "No matches" }
        let count = "\(state.results.count)\(state.reachedMatchLimit ? "+" : "")"
        let files = state.resultGroups.count
        return files == 1 ? "\(count) match\(count == "1" ? "" : "es")" : "\(count) in \(files) files"
    }

    /// Files the search left out, under the results.
    @MainActor
    static func skippedFiles(for state: WorkspaceSearchState) -> String? {
        let count = state.skippedLargeFileCount
        guard !state.isSearching, count > 0 else { return nil }
        return "\(count) large file\(count == 1 ? "" : "s") not searched"
    }
}

/// Keeps the rows in view still while results arrive above them: the row under the pointer, or the
/// first row in view once the list is scrolled. The results of another query start at the top.
private struct WorkspaceSearchScrollAnchor: FillingViewRepresentable {
    let itemIDs: [WorkspaceSearchListItem.ID]
    let resultsSerial: Int
    let topInset: CGFloat
    /// Every row is this far from the next.
    let rowPitch: CGFloat

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.anchor = self
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        view.update(to: self)
    }

    final class AnchorView: NSView {
        fileprivate var anchor: WorkspaceSearchScrollAnchor?
        /// Where the list goes once it has its new length.
        private var pendingOffset: CGFloat?

        fileprivate func update(to next: WorkspaceSearchScrollAnchor) {
            defer { anchor = next }
            guard let anchor, let clipView = enclosingScrollView?.contentView else { return }
            if next.resultsSerial != anchor.resultsSerial {
                pendingOffset = 0
            } else if next.itemIDs != anchor.itemIDs, let rowsAdded = rowsAdded(above: clipView, from: anchor, to: next) {
                pendingOffset = clipView.bounds.minY + CGFloat(rowsAdded) * next.rowPitch
            }
            if pendingOffset != nil {
                needsLayout = true
            }
        }

        private func rowsAdded(
            above clipView: NSClipView,
            from anchor: WorkspaceSearchScrollAnchor,
            to next: WorkspaceSearchScrollAnchor
        ) -> Int? {
            let visible = clipView.bounds
            var y = visible.minY
            if let window {
                let pointer = clipView.convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if visible.contains(pointer) { y = pointer.y }
            }
            guard y > anchor.topInset, !anchor.itemIDs.isEmpty else { return nil }
            let row = min(Int((y - anchor.topInset) / anchor.rowPitch), anchor.itemIDs.count - 1)
            guard let nextRow = next.itemIDs.firstIndex(of: anchor.itemIDs[row]), nextRow != row else { return nil }
            return nextRow - row
        }

        override func layout() {
            super.layout()
            guard let offset = pendingOffset, let scrollView = enclosingScrollView else { return }
            pendingOffset = nil
            guard scrollView.contentView.bounds.minY != offset else { return }
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }
}

private struct WorkspaceReplaceConfirmationSheet: View {
    let preview: WorkspaceReplacePreview
    let theme: AppTheme
    let zoomScale: Double
    let cancel: () -> Void
    let confirm: () -> Void

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        MonknotSheetLayout(
            title: "Replace \(preview.totalReplacements) match\(preview.totalReplacements == 1 ? "" : "es") in \(preview.affectedFileCount) file\(preview.affectedFileCount == 1 ? "" : "s")?",
            message: "These files change on disk. ⌘Z undoes the replace while Monknot stays open.",
            theme: theme,
            zoomScale: zoomScale
        ) {
            VStack(alignment: .leading, spacing: scaled(8)) {
                MonknotScrollView(theme: theme) {
                    VStack(spacing: 0) {
                        ForEach(Array(preview.fileResults.enumerated()), id: \.element.documentID) { index, result in
                            HStack(spacing: scaled(MonknotMetrics.rowGlyphGapBase)) {
                                MonknotRowGlyph(icon: WorkspaceFileGlyph(path: result.documentID).icon, theme: theme, zoomScale: zoomScale)
                                    .foregroundStyle(theme.tertiaryForegroundColor)

                                Text(result.relativePath)
                                    .font(MonknotTypography.rowTitle(theme: theme, zoomScale: zoomScale))
                                    .foregroundStyle(theme.foregroundColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)

                                Spacer(minLength: scaled(12))

                                Text("\(result.replacementCount)")
                                    .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.tertiaryForegroundColor)
                            }
                            .padding(.horizontal, scaled(10))
                            .frame(height: scaled(MonknotMetrics.menuRowHeightBase))
                            .overlay(alignment: .bottom) {
                                if index < preview.fileResults.count - 1 {
                                    Rectangle()
                                        .fill(theme.separatorColor)
                                        .frame(height: 1)
                                        .padding(.leading, scaled(36))
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: scaled(220))
                .background(
                    theme.controlTrackFillColor,
                    in: RoundedRectangle(cornerRadius: theme.chromeRadius(MonknotMetrics.cardCornerRadius, zoomScale: zoomScale))
                )

                if preview.skippedDirtyCount > 0 || preview.skippedLargeFileCount > 0 {
                    Text(skippedMessage)
                        .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                        .foregroundStyle(theme.tertiaryForegroundColor)
                }
            }
        } buttons: {
            MonknotActionButton(title: "Cancel", role: .secondary, theme: theme, zoomScale: zoomScale, action: cancel)
                .keyboardShortcut(.cancelAction)
            MonknotActionButton(title: "Replace All", role: .destructive, theme: theme, zoomScale: zoomScale, action: confirm)
                .keyboardShortcut(.defaultAction)
        }
    }

    private var skippedMessage: String {
        var parts: [String] = []
        if preview.skippedDirtyCount > 0 {
            parts.append("\(preview.skippedDirtyCount) unsaved file\(preview.skippedDirtyCount == 1 ? "" : "s")")
        }
        if preview.skippedLargeFileCount > 0 {
            parts.append("\(preview.skippedLargeFileCount) large file\(preview.skippedLargeFileCount == 1 ? "" : "s")")
        }
        return parts.joined(separator: " and ") + " will be skipped."
    }
}

struct IndexedWorkspaceSearchResult {
    let index: Int
    let result: WorkspaceSearchResult
    /// Which match on its line this is (0 for the first), so a row can show its own occurrence.
    var occurrenceInLine = 0
}

struct WorkspaceSearchResultGroup: Identifiable {
    let documentID: String
    let relativePath: String
    let kind: WorkspaceSearchResultKind
    var matches: [IndexedWorkspaceSearchResult]

    var id: String { documentID }
}

enum WorkspaceSearchListItem: Identifiable {
    enum ID: Hashable {
        case file(String)
        /// By the result's own ID, so a row stays itself when results arrive above it.
        case match(String)
    }

    case header(WorkspaceSearchResultGroup)
    case match(IndexedWorkspaceSearchResult)

    var id: ID {
        switch self {
        case .header(let group): .file(group.documentID)
        case .match(let match): .match(match.result.id)
        }
    }
}

enum WorkspaceSearchResultGrouping {
    /// Each file's header followed by its matches, as one flat sequence.
    static func listItems(from groups: [WorkspaceSearchResultGroup]) -> [WorkspaceSearchListItem] {
        groups.flatMap { group in
            [.header(group)] + group.matches.map { .match($0) }
        }
    }

    static func groups(from results: [WorkspaceSearchResult]) -> [WorkspaceSearchResultGroup] {
        var groups: [WorkspaceSearchResultGroup] = []
        var groupIndexByDocumentID: [String: Int] = [:]

        for (index, result) in results.enumerated() {
            var indexedResult = IndexedWorkspaceSearchResult(index: index, result: result)

            if let groupIndex = groupIndexByDocumentID[result.documentID] {
                // For a PDF `line` is the page, so the line's text has to match too.
                if let previous = groups[groupIndex].matches.last,
                   previous.result.line == result.line,
                   previous.result.kind == result.kind,
                   previous.result.preview == result.preview {
                    indexedResult.occurrenceInLine = previous.occurrenceInLine + 1
                }
                groups[groupIndex].matches.append(indexedResult)
            } else {
                groupIndexByDocumentID[result.documentID] = groups.count
                groups.append(WorkspaceSearchResultGroup(
                    documentID: result.documentID,
                    relativePath: result.relativePath,
                    kind: result.kind,
                    matches: [indexedResult]
                ))
            }
        }

        return groups
    }
}

/// A file in the results: its glyph, its name and its folder.
private struct WorkspaceSearchFileRow: View {
    let group: WorkspaceSearchResultGroup
    /// The file has more matches than the list shows.
    let isTruncated: Bool
    let theme: AppTheme
    let zoomScale: Double

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    private var fileName: String {
        (group.relativePath as NSString).lastPathComponent
    }

    private var folderPath: String {
        (group.relativePath as NSString).deletingLastPathComponent
    }

    private var name: some View {
        MonknotRowName(name: fileName, theme: theme, zoomScale: zoomScale)
            .foregroundStyle(theme.foregroundColor)
    }

    var body: some View {
        HStack(spacing: scaled(8)) {
            MonknotRowGlyph(icon: WorkspaceFileGlyph(path: group.documentID).icon, theme: theme, zoomScale: zoomScale)
                .foregroundStyle(theme.tertiaryForegroundColor)
                .accessibilityHidden(true)

            // The folder only when the whole name fits beside it; a clipped stub of a path reads as noise.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: scaled(6)) {
                    name.fixedSize()
                    if !folderPath.isEmpty {
                        Text(folderPath)
                            .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                            .foregroundStyle(theme.tertiaryForegroundColor)
                            .lineLimit(1)
                            .truncationMode(.head)
                            .frame(minWidth: scaled(40), alignment: .leading)
                    }
                }
                name
            }
            .help(group.relativePath)

            Spacer(minLength: scaled(4))

            if isTruncated {
                Text("\(group.matches.count)+")
                    .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                    .monospacedDigit()
                    .foregroundStyle(theme.tertiaryForegroundColor)
            }
        }
        .padding(.horizontal, scaled(MonknotMetrics.rowPaddingBase))
        .frame(height: scaled(WorkspaceSearchLayoutPolicy.rowHeightBase))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(group.relativePath), \(group.matches.count)\(isTruncated ? "+" : "") matches")
    }
}

/// The text shown for a match: its line without the Markdown that starts it, clipped at the front so this
/// occurrence is in view, with the occurrence's range. Two matches on one line therefore read differently.
enum WorkspaceSearchSnippet {
    /// Characters of context kept before the match when the line is clipped, and the least it keeps.
    /// A 240 sidebar shows about 20 characters, so the match itself stays in view there too.
    static let leadingContext = 12
    static let minimumContext = 2
    /// A heading's, a list item's, a task's or a quote's marker.
    private static let lineMarker = #/\s*(?:#{1,6}|>|[-*+](?:\s+\[[ xX]\])?|\d{1,3}[.)])\s+/#

    static func make(
        preview: String,
        query: String,
        options: MonknotSearchOptions,
        occurrence: Int
    ) -> (text: String, match: Range<String.Index>?) {
        let ranges = MonknotTextSearch.matchingRanges(of: query, in: preview, options: options)
        guard !ranges.isEmpty,
              let match = Range(ranges[min(occurrence, ranges.count - 1)], in: preview)
        else { return (preview, nil) }

        if let marker = preview.prefixMatch(of: lineMarker), marker.range.upperBound <= match.lowerBound {
            let text = String(preview[marker.range.upperBound...])
            let skipped = preview[..<marker.range.upperBound].utf16.count
            let range = NSRange(match, in: preview)
            return clipped(text, to: Range(NSRange(location: range.location - skipped, length: range.length), in: text))
        }
        return clipped(preview, to: match)
    }

    private static func clipped(_ preview: String, to match: Range<String.Index>?) -> (text: String, match: Range<String.Index>?) {
        guard let match else { return (preview, nil) }
        let offset = preview.distance(from: preview.startIndex, to: match.lowerBound)
        guard offset > leadingContext else { return (preview, match) }

        // Clip at a word boundary shortly before the match, then mark the cut with an ellipsis.
        var start = preview.index(match.lowerBound, offsetBy: -leadingContext)
        if let space = preview[start..<match.lowerBound].firstIndex(of: " "),
           preview.distance(from: space, to: match.lowerBound) > minimumContext {
            start = preview.index(after: space)
        }
        let text = "…" + preview[start...]
        let shift = preview.distance(from: start, to: match.lowerBound) + 1
        let lower = text.index(text.startIndex, offsetBy: shift)
        let upper = text.index(lower, offsetBy: preview.distance(from: match.lowerBound, to: match.upperBound))
        return (text, lower..<upper)
    }
}

/// One match under its file's name: a line of text with this occurrence marked in `sel` (design.md
/// §1.3 keeps accent off search matches), and for a PDF the page it is on.
private struct WorkspaceSearchResultRow: View, Equatable {
    let match: IndexedWorkspaceSearchResult
    let query: String
    let searchOptions: MonknotSearchOptions
    let isSelected: Bool
    let theme: AppTheme
    let zoomScale: Double
    let open: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.match.index == rhs.match.index
            && lhs.match.result == rhs.match.result
            && lhs.match.occurrenceInLine == rhs.match.occurrenceInLine
            && lhs.query == rhs.query
            && lhs.searchOptions == rhs.searchOptions
            && lhs.isSelected == rhs.isSelected
            && lhs.theme == rhs.theme
            && lhs.zoomScale == rhs.zoomScale
    }

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: scaled(8)) {
                WorkspaceSearchSnippetText(snippet: snippet, isSelected: isSelected, theme: theme, zoomScale: zoomScale)

                if match.result.kind == .pdf {
                    Text(match.result.locationLabel)
                        .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                        .monospacedDigit()
                        .foregroundStyle(theme.tertiaryForegroundColor)
                        .fixedSize()
                }
            }
            // On the text edge of the file's name above.
            .padding(.leading, scaled(MonknotMetrics.rowPaddingBase + MonknotMetrics.rowIconColumnWidthBase + MonknotMetrics.rowGlyphGapBase))
            .padding(.trailing, scaled(MonknotMetrics.rowPaddingBase))
            .frame(height: scaled(WorkspaceSearchLayoutPolicy.rowHeightBase))
            .contentShape(Rectangle())
        }
        .buttonStyle(MonknotListRowButtonStyle(theme: theme, zoomScale: zoomScale, isSelected: isSelected))
        .help(match.result.preview)
        .accessibilityLabel("\(match.result.displayName), \(accessibilityLocation), \(match.result.preview)")
    }

    private var accessibilityLocation: String {
        match.result.kind == .text ? "line \(match.result.line)" : "page \(match.result.line)"
    }

    private var snippet: AttributedString {
        let parts = WorkspaceSearchSnippet.make(
            preview: match.result.preview,
            query: query,
            options: searchOptions,
            occurrence: match.occurrenceInLine
        )
        var attributed = AttributedString(parts.text)
        if let range = parts.match,
           let lower = AttributedString.Index(range.lowerBound, within: attributed),
           let upper = AttributedString.Index(range.upperBound, within: attributed) {
            attributed[lower..<upper].foregroundColor = theme.foregroundColor
            // On a selected row the match sits on `sel` already, so it takes the press tint instead.
            attributed[lower..<upper].backgroundColor = isSelected ? theme.pressedFillColor : theme.selectedRowColor
        }
        return attributed
    }
}

/// A match's line in a result row: 13 `ink2`, `ink` while its row is selected, hovered or held, as every
/// list row's label.
private struct WorkspaceSearchSnippetText: View {
    let snippet: AttributedString
    let isSelected: Bool
    let theme: AppTheme
    let zoomScale: Double
    @Environment(\.monknotRowIsHighlighted) private var isHighlighted

    var body: some View {
        Text(snippet)
            .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
            .foregroundStyle(isSelected || isHighlighted ? theme.foregroundColor : theme.mutedForegroundColor)
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
