import AppKit
import MonknotCore
import SwiftUI
import UniformTypeIdentifiers

enum EditorFlowEligibility {
    static func sourceMode(for document: WorkspaceDocument) -> FlowSourceMode? {
        if document.kind == .markdown {
            return .markdown
        }
        guard document.kind == .text else { return nil }
        switch document.url.pathExtension.lowercased() {
        case "txt", "text": return .plainText
        default: return nil
        }
    }
}

struct EditorPaneView: View {
    @ObservedObject var store: WorkspaceStore
    @Binding var editorMode: EditorMode
    @Binding var isSplitViewEnabled: Bool
    @StoredPreference(VisualExternalChangeReviewPreference.key)
    private var visualExternalChangeReviewEnabled = VisualExternalChangeReviewPreference.defaultValue
    @StoredPreference(EditorTextCheckingOptions.spellingPreferenceKey)
    private var checksSpelling = EditorTextCheckingOptions.defaultChecksSpelling
    @StoredPreference(EditorTextCheckingOptions.grammarPreferenceKey)
    private var checksGrammar = EditorTextCheckingOptions.defaultChecksGrammar
    @StoredPreference(EditorTextCheckingOptions.inlinePredictionsPreferenceKey)
    private var inlinePredictions = EditorTextCheckingOptions.defaultInlinePredictions
    @StoredPreference(EditorTextCheckingOptions.onDeviceProseCompletionsPreferenceKey)
    private var onDeviceProseCompletions = EditorTextCheckingOptions.defaultOnDeviceProseCompletions
    /// Preview's undo history; it outlives the page, so switching to Source and back keeps it.
    @State private var visualEditingSession = MarkdownVisualEditingSession()
    @State private var notebookMarkdown = NotebookMarkdownCache()
    /// Writing Tools asked for in Preview; Source opens them once it is showing.
    @State private var sourceWritingToolsRequested = false
    @State private var splitScrollSyncLock = false
    @State private var splitSourcePaneRatio = DocumentSplitViewPersistence.defaultSourcePaneRatio
    @State private var previewSyncLine: Int?
    @State private var sourceSyncLine: Int?
    /// Held, not observed: only the outline rail observes the visible line, so scrolling past a
    /// line never re-runs the editor bridge (which would cancel an animated scroll-bar page click).
    @State private var outlinePosition = MarkdownOutlinePosition()
    /// The outline rail sits left of the document's vertical scroll bar; laid over it, the bar could
    /// not be grabbed or clicked. The width follows the "Show scroll bars" preference.
    @State private var documentScrollBarWidth = Self.systemScrollBarWidth()
    let theme: AppTheme
    let zoomScale: Double
    let codeFontSize: CGFloat
    let contentWidthPercent: Double
    let showsDocumentOutline: Bool
    let usePointerCursors: Bool
    let fontSmoothing: Bool
    let activeViewportState: DocumentViewportState?
    /// A document's stored state, read when its view is made. `activeViewportState` may still be the
    /// previous document's then: this view sees a new selection before its parent hands it new values.
    var storedViewportState: (String) -> DocumentViewportState? = { _ in nil }
    let pdfViewportCaptureBridge: PDFViewportCaptureBridge
    let updateViewportState: (String, DocumentViewportStateChange) -> Void
    let pdfUndoCommandSerial: Int
    let pdfRedoCommandSerial: Int
    let updatePDFAnnotationUndoState: (Bool, Bool) -> Void
    @Binding var sourceLocation: MarkdownSourceLocation?
    @Binding var previewLocation: MarkdownSourceLocation?
    @Binding var pdfSearchTarget: WorkspaceSearchPDFTarget?
    let pdfPageNavigationRequest: PDFPageNavigationRequest?
    let pdfNavigatorToggleCommandSerial: Int
    @Binding var documentSearch: DocumentSearchState
    let searchOptions: MonknotSearchOptions
    let newMarkdown: () -> Void
    let bootstrapStarterWorkspace: () -> Void
    let openFolder: () -> Void
    let saveDocument: () -> Void
    let outlineItems: [MarkdownOutlineItem]
    let textStatistics: MarkdownTextStatistics?
    let selectOutlineItem: (MarkdownOutlineItem) -> Void
    let onPreviewSourceJump: (MarkdownSourceLocation) -> Void
    let copyPDFLinkedExcerpt: (PDFSelectionSnapshot) -> Void
    let updatePDFSelectionSnapshot: (PDFSelectionSnapshot?) -> Void
    let consumePDFPageNavigationRequest: (PDFPageNavigationRequest) -> Void
    let onMarkdownSelectionChange: (MarkdownEditorSelectionSnapshot) -> Void
    let onMarkdownLinkRequest: (MarkdownEditorLinkRequest) -> Void
    let onInspectLinks: (() -> Void)?
    let onMarkdownImagePasteRequest: (MarkdownImagePasteRequest) -> Void
    let onMarkdownFileDropRequest: (MarkdownFileDropRequest) -> Void
    let onMarkdownPreviewLinkRequest: (MarkdownPreviewLinkRequest) -> Void
    let onMarkdownTaskRequest: (MarkdownPreviewTaskRequest) -> Void

    private var textCheckingOptions: EditorTextCheckingOptions {
        EditorTextCheckingOptions(
            checksSpelling: checksSpelling,
            checksGrammar: checksGrammar,
            inlinePredictions: inlinePredictions,
            onDeviceProseCompletions: onDeviceProseCompletions
        )
    }

    var body: some View {
        editorColumn
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(theme.surfaceColor)
            .onAppear {
                if let documentID = store.selectedDocument?.id,
                   supportsSplitViewRatioPersistence(forDocumentID: documentID) {
                    splitSourcePaneRatio = DocumentSplitViewPersistence.sourcePaneRatio(forDocumentPath: documentID)
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSScroller.preferredScrollerStyleDidChangeNotification)) { _ in
                documentScrollBarWidth = Self.systemScrollBarWidth()
            }
            .onChange(of: store.selectedDocument?.id) { oldDocumentID, newDocumentID in
                // The new document's editor may already have reported its restored line.
                if outlinePosition.documentID != newDocumentID {
                    outlinePosition.update(1, documentID: nil)
                }
                if let oldDocumentID,
                   supportsSplitViewRatioPersistence(forDocumentID: oldDocumentID) {
                    DocumentSplitViewPersistence.setSourcePaneRatio(
                        splitSourcePaneRatio,
                        forDocumentPath: oldDocumentID
                    )
                }
                if let newDocumentID,
                   supportsSplitViewRatioPersistence(forDocumentID: newDocumentID) {
                    splitSourcePaneRatio = DocumentSplitViewPersistence.sourcePaneRatio(forDocumentPath: newDocumentID)
                } else {
                    splitSourcePaneRatio = DocumentSplitViewPersistence.defaultSourcePaneRatio
                }
            }
            .sheet(item: Binding(
                get: { store.externalDocumentReview },
                set: { value in
                    if value == nil {
                        store.cancelExternalDocumentReview()
                    }
                }
            )) { _ in
                ExternalDocumentReconciliationSheet(
                    store: store,
                    theme: theme,
                    zoomScale: zoomScale,
                    saveCopy: saveExternalTextCopy
                )
            }
    }

    /// An editable Markdown document shows its word count in every view mode. Formatting has no
    /// docked toolbar: Preview formats from the floating bar over a selection, its block menus and
    /// slash commands; Source from the keyboard (design.md §10.10).
    private var showsWordCount: Bool {
        guard let document = store.selectedDocument else { return false }
        return document.kind == .markdown && document.capabilities.canEditText
    }

    /// Preview edits an editable Markdown document in place. Beside Source it stays a preview, so
    /// one document never has two places taking typing at once.
    private var isPreviewEditable: Bool {
        guard let document = store.selectedDocument,
              document.kind == .markdown,
              document.capabilities.canEditText
        else { return false }
        return editorMode == .preview && !isSplitViewEnabled && store.activeWritingToolsDocumentID == nil
    }

    private func supportsSplitViewRatioPersistence(forDocumentID documentID: String) -> Bool {
        guard let document = store.document(id: documentID) else { return false }
        return document.hasPreviewMode
    }

    private var editorColumn: some View {
        editorContent
            .frame(
                minWidth: 0,
                maxWidth: .infinity,
                minHeight: 0,
                maxHeight: .infinity,
                alignment: .top
            )
            .clipped()
            .overlay {
                if showsWordCount {
                    GeometryReader { proxy in
                        if wordCountFits(paneWidth: proxy.size.width) {
                            MarkdownWordCountLabel(theme: theme, zoomScale: zoomScale, statistics: textStatistics)
                                .padding(.trailing, MonknotMetrics.interfaceDensity(14, theme: theme, zoomScale: zoomScale))
                                .padding(.bottom, MonknotMetrics.interfaceDensity(10, theme: theme, zoomScale: zoomScale))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        }
                    }
                }
            }
    }

    /// The word count sits beside the text column, never over it: it shows only while the margin
    /// right of the column holds it.
    private func wordCountFits(paneWidth: CGFloat) -> Bool {
        let column = ContentWidthPreference.textColumnWidth(
            viewportWidth: paneWidth,
            contentWidthPercent: contentWidthPercent,
            fontSize: codeFontSize * CGFloat(WorkspaceZoomPolicy.documentScale(zoomScale))
        )
        let margin = (paneWidth - column) / 2
        return margin >= MonknotMetrics.interfaceDensity(112, theme: theme, zoomScale: zoomScale)
    }

    @ViewBuilder
    private var editorContent: some View {
        VStack(spacing: 0) {
            if store.selectedDocumentExternalChange {
                ExternalDocumentChangeBanner(
                    isRemovedExternally: store.isSelectedDocumentRemovedExternally,
                    isSaving: store.isSaving,
                    documentKind: store.selectedDocument?.kind,
                    visualReviewEnabled: visualExternalChangeReviewEnabled,
                    theme: theme,
                    zoomScale: zoomScale,
                    review: { store.prepareExternalDocumentReview() },
                    saveTextCopy: saveExternalTextCopy,
                    keepLocalText: {
                        store.resolveSelectedExternalDocumentWithoutReview(.keepLocal)
                    },
                    useDiskText: {
                        store.resolveSelectedExternalDocumentWithoutReview(.useDisk)
                    },
                    reloadPDF: { store.reloadSelectedDocumentFromDisk() },
                    savePDFCopy: {
                        guard let document = store.selectedDocument,
                              document.kind == .pdf
                        else { return }
                        pdfViewportCaptureBridge.commitActiveFreeTextEdit(
                            documentID: document.id
                        )
                        store.exportAnnotatedPDFCopy(for: document)
                    }
                )
            }

            if let selectedDocument = store.selectedDocument {
                if editorMode == .preview || isSplitViewEnabled, store.previewsFromDisk(selectedDocument) {
                    documentEditor(for: selectedDocument)
                } else {
                    loadedText(of: selectedDocument) {
                        documentEditor(for: selectedDocument)
                    }
                }
            } else {
                EmptyDetailView(
                    theme: theme,
                    zoomScale: zoomScale,
                    hasWorkspace: store.workspaceURL != nil,
                    isLoadingWorkspace: store.isWorkspaceOpening,
                    canBootstrapStarterWorkspace: store.canBootstrapStarterWorkspace,
                    newMarkdown: newMarkdown,
                    bootstrapStarterWorkspace: bootstrapStarterWorkspace,
                    openFolder: openFolder
                )
            }
        }
    }

    private func documentEditor(for document: WorkspaceDocument) -> some View {
        editor(for: document)
            .background(
                DocumentFocusClaim(documentID: document.id)
                    .id("\(document.id)|\(editorMode)|\(isSplitViewEnabled)")
            )
    }

    /// `content` once the document's text is in the store; until then its loading state, or why the
    /// text could not be read.
    @ViewBuilder
    private func loadedText<Content: View>(
        of document: WorkspaceDocument,
        @ViewBuilder content: () -> Content
    ) -> some View {
        if let failure = store.documentLoadFailure, failure.documentID == document.id {
            UnsupportedDocumentView(
                document: document,
                detail: failure.message,
                theme: theme,
                zoomScale: zoomScale
            )
        } else if store.isDocumentLoading, document.capabilities.canEditText {
            DocumentLoadingPlaceholder(
                documentName: document.displayName,
                theme: theme,
                zoomScale: zoomScale
            )
        } else {
            content()
        }
    }

    private func saveExternalTextCopy() {
        guard let document = store.selectedDocument,
              document.capabilities.canEditText
        else { return }

        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let sourceURL = document.url
        let fileExtension = sourceURL.pathExtension
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = fileExtension.isEmpty
            ? "\(baseName) Copy"
            : "\(baseName) Copy.\(fileExtension)"

        let completion: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let destinationURL = panel.url else { return }
            store.saveExternalDocumentCopy(to: destinationURL)
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
        }
    }

    @ViewBuilder
    private func editor(for selectedDocument: WorkspaceDocument) -> some View {
        switch selectedDocument.kind {
        case .markdown:
            markdownEditor(for: selectedDocument)
        case .text:
            if selectedDocument.capabilities.canPreviewHTML {
                htmlEditor(for: selectedDocument)
            } else if selectedDocument.capabilities.canPreviewNotebook {
                notebookEditor(for: selectedDocument)
            } else {
                textEditor(for: selectedDocument)
            }
        case .pdf, .image:
            // Images use the PDF viewer's zoom and markup tools on a page that draws the image.
            PDFPreviewView(
                document: selectedDocument,
                theme: theme,
                zoomScale: zoomScale,
                saveState: store.saveState(for: selectedDocument.id),
                dirtyData: store.dirtyPDFData(for: selectedDocument.id),
                savedEditCheckpoint: store.pdfSavedEditCheckpoint(for: selectedDocument.id),
                contentVersion: store.pdfContentVersion(for: selectedDocument.id),
                viewportState: activeViewportState?.pdfViewportState,
                viewportCaptureBridge: pdfViewportCaptureBridge,
                externalUndoCommandSerial: pdfUndoCommandSerial,
                externalRedoCommandSerial: pdfRedoCommandSerial,
                searchState: $documentSearch,
                searchOptions: searchOptions,
                searchTarget: $pdfSearchTarget,
                markEdited: { previousData, data, editCheckpoint in
                    store.markPDFDocumentEdited(
                        id: selectedDocument.id,
                        previousData: previousData,
                        data: data,
                        editCheckpoint: editCheckpoint
                    )
                },
                restoreSavedEditCheckpoint: { checkpoint in
                    store.restorePDFSavedEditCheckpoint(
                        id: selectedDocument.id,
                        checkpoint: checkpoint
                    )
                },
                reportError: { message in
                    store.reportPDFAnnotationError(message)
                },
                saveDocument: {
                    saveDocument()
                },
                pageNavigationRequest: pdfPageNavigationRequest,
                externalNavigatorToggleCommandSerial: pdfNavigatorToggleCommandSerial,
                copyLinkedExcerpt: copyPDFLinkedExcerpt,
                onSelectionSnapshotChange: updatePDFSelectionSnapshot,
                onPageNavigationRequestConsumed: consumePDFPageNavigationRequest,
                onViewportStateChange: { state in
                    updateViewportState(selectedDocument.id, .pdfViewportState(state))
                },
                updateAnnotationUndoState: updatePDFAnnotationUndoState
            )
        case .media:
            // One player per document, so switching tabs releases the previous file.
            MediaPlayerView(document: selectedDocument, theme: theme, zoomScale: zoomScale)
                .id(selectedDocument.id)
        case .unsupported:
            UnsupportedDocumentView(
                document: selectedDocument,
                theme: theme,
                zoomScale: zoomScale
            )
        }
    }

    @ViewBuilder
    private func htmlEditor(for selectedDocument: WorkspaceDocument) -> some View {
        if isSplitViewEnabled {
            HSplitView {
                loadedText(of: selectedDocument) {
                    htmlSourceEditor(for: selectedDocument)
                }
                .frame(minWidth: 240)
                .background(
                    splitViewRatioAccessor(for: selectedDocument)
                )
                htmlPreviewPane(for: selectedDocument)
                    .frame(minWidth: 240)
            }
        } else {
            switch editorMode {
            case .source:
                htmlSourceEditor(for: selectedDocument)
            case .preview:
                htmlPreviewPane(for: selectedDocument)
            }
        }
    }

    private func htmlSourceEditor(for selectedDocument: WorkspaceDocument) -> some View {
        MarkdownTextEditor(
            documentID: selectedDocument.id,
            text: Binding(
                get: { store.documentText },
                set: { store.setDocumentText($0) }
            ),
            theme: theme,
            fontSize: codeFontSize * WorkspaceZoomPolicy.documentScale(zoomScale),
            zoomScale: zoomScale,
            contentWidthPercent: contentWidthPercent,
            fontSmoothing: fontSmoothing,
            textCheckingOptions: textCheckingOptions,
            scrollPosition: activeViewportState?.textScrollPosition,
            sourceLocation: $sourceLocation,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            onScrollPositionChange: { position in
                updateViewportState(selectedDocument.id, .textScrollPosition(position))
            },
            syncScrollEnabled: isSplitViewEnabled,
            syncScrollTargetLine: sourceSyncLine,
            onVisibleTopLineChange: { line in
                syncHTMLPreviewScroll(to: line, in: store.documentText)
            }
        )
    }

    /// The page loads from disk, so it shows while the store still reads the text, and when the
    /// editor refuses the file (too large, not UTF-8).
    private func htmlPreviewPane(for selectedDocument: WorkspaceDocument) -> some View {
        let hasText = !store.isDocumentLoading && !store.hasLoadFailure(for: selectedDocument)
        let documentID = selectedDocument.id
        let viewportState = storedViewportState(documentID)
        return HTMLPreviewView(
            fileURL: URL(fileURLWithPath: documentID),
            source: HTMLPreviewSource(
                text: hasText ? store.documentText : nil,
                hasUnsavedChanges: store.hasUnsavedChanges,
                fileSignature: store.selectedDocumentSignature
            ),
            resourceRoot: store.workspaceURL,
            theme: theme,
            zoomScale: zoomScale,
            scrollPosition: viewportState?.htmlPreviewScrollPosition,
            fragment: viewportState?.htmlPreviewFragment,
            syncScrollEnabled: isSplitViewEnabled,
            syncScrollTargetLine: previewSyncLine,
            sourceLineCount: isSplitViewEnabled ? HTMLScrollSync.totalLines(in: store.documentText) : 1,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            onOpenLink: { destination in
                onMarkdownPreviewLinkRequest(MarkdownPreviewLinkRequest(
                    identity: MarkdownPreviewRenderIdentity(documentID: documentID, renderID: 0),
                    kind: .markdown,
                    destination: destination
                ))
            },
            onScrollPositionChange: { position in
                updateViewportState(documentID, .htmlPreviewScrollPosition(position))
            },
            onFragmentChange: { fragment in
                updateViewportState(documentID, .htmlPreviewFragment(fragment))
            },
            onVisibleSourceLineChange: { line in
                syncSourceScroll(to: line)
            }
        )
        // A page of its own per document, so leaving a tab ends its page.
        .id(documentID)
    }

    /// A notebook's source is its JSON; Preview renders its cells read-only. The two have no lines
    /// in common, so split view does not sync their scrolling.
    @ViewBuilder
    private func notebookEditor(for selectedDocument: WorkspaceDocument) -> some View {
        if isSplitViewEnabled {
            HSplitView {
                textEditor(for: selectedDocument)
                    .frame(minWidth: 240)
                    .background(
                        splitViewRatioAccessor(for: selectedDocument)
                    )
                notebookPreviewPane(for: selectedDocument)
                    .frame(minWidth: 240)
            }
        } else {
            switch editorMode {
            case .source:
                textEditor(for: selectedDocument)
            case .preview:
                notebookPreviewPane(for: selectedDocument)
            }
        }
    }

    private func notebookPreviewPane(for selectedDocument: WorkspaceDocument) -> some View {
        MarkdownPreviewView(
            documentID: selectedDocument.id,
            markdown: notebookMarkdown.markdown(forNotebookText: store.documentText, documentID: selectedDocument.id),
            baseURL: URL(fileURLWithPath: selectedDocument.id).deletingLastPathComponent(),
            resourceRoot: store.workspaceURL,
            theme: theme,
            zoomScale: zoomScale,
            codeFontSize: Double(codeFontSize),
            contentWidthPercent: contentWidthPercent,
            usePointerCursors: usePointerCursors,
            fontSmoothing: fontSmoothing,
            scrollPosition: activeViewportState?.markdownPreviewScrollPosition,
            syncScrollEnabled: false,
            syncScrollTargetLine: nil,
            openingTopLine: nil,
            sourceLocation: $previewLocation,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            // The page's lines are the rendered notebook's, not the JSON's.
            onSourceJump: { _ in },
            onLinkRequest: onMarkdownPreviewLinkRequest,
            onTaskRequest: { _ in },
            onScrollPositionChange: { position in
                updateViewportState(selectedDocument.id, .markdownPreviewScrollPosition(position))
            },
            onVisibleSourceLineChange: { _ in },
            editing: nil
        )
    }

    private func textEditor(for selectedDocument: WorkspaceDocument) -> some View {
        MarkdownTextEditor(
            documentID: selectedDocument.id,
            text: Binding(
                get: { store.documentText },
                set: { store.setDocumentText($0) }
            ),
            theme: theme,
            fontSize: codeFontSize * WorkspaceZoomPolicy.documentScale(zoomScale),
            zoomScale: zoomScale,
            contentWidthPercent: contentWidthPercent,
            fontSmoothing: fontSmoothing,
            textCheckingOptions: textCheckingOptions,
            scrollPosition: activeViewportState?.textScrollPosition,
            sourceLocation: $sourceLocation,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            onScrollPositionChange: { position in
                updateViewportState(selectedDocument.id, .textScrollPosition(position))
            },
            flowSourceMode: EditorFlowEligibility.sourceMode(for: selectedDocument),
            onWritingToolsTextCommit: { documentID, text in
                store.commitWritingToolsText(text, documentID: documentID)
            },
            onWritingToolsStateChange: { documentID, isActive in
                store.setWritingToolsActive(isActive, documentID: documentID)
            }
        )
    }

    @ViewBuilder
    private func markdownEditor(for selectedDocument: WorkspaceDocument) -> some View {
        ZStack(alignment: .trailing) {
            if isSplitViewEnabled {
                HSplitView {
                    markdownSourceEditor(for: selectedDocument)
                        .frame(minWidth: 240)
                        .background(
                            splitViewRatioAccessor(for: selectedDocument)
                        )
                    markdownPreviewPane(for: selectedDocument)
                        .frame(minWidth: 240)
                }
            } else {
                switch editorMode {
                case .source:
                    markdownSourceEditor(for: selectedDocument)
                case .preview:
                    markdownPreviewPane(for: selectedDocument)
                }
            }

            if showsDocumentOutline, outlineItems.count >= 2 {
                MarkdownOutlineRail(
                    documentID: selectedDocument.id,
                    items: outlineItems,
                    position: outlinePosition,
                    theme: theme,
                    zoomScale: zoomScale,
                    select: { item in
                        outlinePosition.update(item.location.line, documentID: selectedDocument.id)
                        selectOutlineItem(item)
                    }
                )
                .equatable()
                .frame(maxHeight: .infinity)
                .padding(.trailing, documentScrollBarWidth)
                .zIndex(5)
            }
        }
    }

    private func markdownSourceEditor(for selectedDocument: WorkspaceDocument) -> some View {
        NativeMarkdownEditorView(
            documentID: selectedDocument.id,
            text: Binding(
                get: { store.documentText },
                set: { store.setDocumentText($0) }
            ),
            theme: theme,
            fontSize: codeFontSize * WorkspaceZoomPolicy.documentScale(zoomScale),
            zoomScale: zoomScale,
            contentWidthPercent: contentWidthPercent,
            fontSmoothing: fontSmoothing,
            textCheckingOptions: textCheckingOptions,
            flowSourceMode: EditorFlowEligibility.sourceMode(for: selectedDocument),
            scrollPosition: activeViewportState?.textScrollPosition,
            textSelection: activeViewportState?.textSelection,
            syncScrollEnabled: isSplitViewEnabled,
            syncScrollTargetLine: sourceSyncLine,
            openingTopLine: outlinePosition.visibleLine(in: selectedDocument.id),
            sourceLocation: $sourceLocation,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            wikilinkDocuments: store.markdownDocuments,
            onSelectionChange: onMarkdownSelectionChange,
            onOpenLink: onMarkdownLinkRequest,
            onInspectLinks: onInspectLinks,
            onImagePasteRequest: onMarkdownImagePasteRequest,
            onFileDropRequest: onMarkdownFileDropRequest,
            onWritingToolsTextCommit: { documentID, text in
                store.commitWritingToolsText(text, documentID: documentID)
            },
            onWritingToolsStateChange: { documentID, isActive in
                store.setWritingToolsActive(isActive, documentID: documentID)
            },
            writingToolsRequested: $sourceWritingToolsRequested,
            onScrollPositionChange: { position in
                updateViewportState(selectedDocument.id, .textScrollPosition(position))
            },
            onVisibleTopLineChange: { line in
                outlinePosition.update(line, documentID: selectedDocument.id)
                syncPreviewScroll(to: line)
            }
        )
    }

    private func markdownPreviewPane(for selectedDocument: WorkspaceDocument) -> some View {
        MarkdownPreviewView(
            documentID: selectedDocument.id,
            markdown: store.documentText,
            baseURL: URL(fileURLWithPath: selectedDocument.id).deletingLastPathComponent(),
            resourceRoot: store.workspaceURL,
            theme: theme,
            zoomScale: zoomScale,
            codeFontSize: Double(codeFontSize),
            contentWidthPercent: contentWidthPercent,
            usePointerCursors: usePointerCursors,
            fontSmoothing: fontSmoothing,
            scrollPosition: activeViewportState?.markdownPreviewScrollPosition,
            syncScrollEnabled: isSplitViewEnabled,
            syncScrollTargetLine: previewSyncLine,
            openingTopLine: outlinePosition.visibleLine(in: selectedDocument.id),
            sourceLocation: $previewLocation,
            searchState: $documentSearch,
            searchOptions: searchOptions,
            onSourceJump: onPreviewSourceJump,
            onLinkRequest: onMarkdownPreviewLinkRequest,
            onTaskRequest: onMarkdownTaskRequest,
            onScrollPositionChange: { position in
                updateViewportState(selectedDocument.id, .markdownPreviewScrollPosition(position))
            },
            onVisibleSourceLineChange: { line in
                outlinePosition.update(line, documentID: selectedDocument.id)
                syncSourceScroll(to: line)
            },
            editing: isPreviewEditable ? visualEditingConfiguration(for: selectedDocument) : nil
        )
    }

    private func visualEditingConfiguration(for document: WorkspaceDocument) -> MarkdownVisualEditingConfiguration {
        let documentID = document.id
        return MarkdownVisualEditingConfiguration(
            session: visualEditingSession,
            initialSelection: activeViewportState?.textSelection,
            currentText: { store.documentText },
            applyChange: { patch in
                let before = store.documentText
                // The store can decline without saying so (while it is busy); then the text is the same.
                return store.applyTextMutation(
                    documentID: documentID,
                    range: NSRange(location: patch.location, length: (patch.removed as NSString).length),
                    expectedText: patch.removed,
                    replacement: patch.inserted
                ) != nil && store.documentText != before
            },
            onSelectionChange: { selection, selectedMarkdown in
                onMarkdownSelectionChange(MarkdownEditorSelectionSnapshot(
                    documentID: documentID,
                    revision: 0,
                    selectedRange: selection.range,
                    selectedMarkdown: selectedMarkdown
                ))
            },
            onImagePasteRequest: onMarkdownImagePasteRequest,
            onFileDropRequest: onMarkdownFileDropRequest,
            wikilinkDocuments: store.markdownDocuments,
            createPage: { [store] name in
                try await store.createPage(named: name, besideDocumentAt: URL(fileURLWithPath: documentID))
            },
            textCheckingOptions: textCheckingOptions,
            showWritingTools: {
                editorMode = .source
                sourceWritingToolsRequested = true
            }
        )
    }

    private func syncPreviewScroll(to line: Int) {
        guard isSplitViewEnabled, !splitScrollSyncLock, line > 0 else { return }
        splitScrollSyncLock = true
        previewSyncLine = line
        DispatchQueue.main.async {
            splitScrollSyncLock = false
        }
    }

    private func syncHTMLPreviewScroll(to line: Int, in text: String) {
        guard isSplitViewEnabled, !splitScrollSyncLock, line > 0 else { return }
        splitScrollSyncLock = true
        previewSyncLine = line
        DispatchQueue.main.async {
            splitScrollSyncLock = false
        }
    }

    private func syncSourceScroll(to line: Int) {
        guard isSplitViewEnabled, !splitScrollSyncLock, line > 0 else { return }
        splitScrollSyncLock = true
        sourceSyncLine = line
        DispatchQueue.main.async {
            splitScrollSyncLock = false
        }
    }

    private static func systemScrollBarWidth() -> CGFloat {
        NSScroller.scrollerWidth(for: .regular, scrollerStyle: NSScroller.preferredScrollerStyle)
    }

    private func splitViewRatioAccessor(for document: WorkspaceDocument) -> some View {
        DocumentSplitViewRatioAccessor(
            sourcePaneRatio: $splitSourcePaneRatio,
            minPaneWidth: 240,
            onCommit: { ratio in
                DocumentSplitViewPersistence.setSourcePaneRatio(
                    ratio,
                    forDocumentPath: document.id
                )
            }
        )
    }

}

/// The Markdown of the last notebook text the preview showed, so the view's other updates (a
/// scroll, a theme change) do not parse the notebook again. While the JSON is invalid, as it is
/// part way through an edit in split view, the notebook's last readable cells stay shown.
@MainActor
private final class NotebookMarkdownCache {
    private var documentID: String?
    private var text: String?
    private var markdown = ""
    private var isReadable = false

    func markdown(forNotebookText text: String, documentID: String) -> String {
        guard text != self.text || documentID != self.documentID else { return markdown }
        let keepsLastReadable = documentID == self.documentID && isReadable
        self.documentID = documentID
        self.text = text
        if let parsed = JupyterNotebookMarkdown.markdown(fromNotebookText: text) {
            markdown = parsed
            isReadable = true
        } else if !keepsLastReadable {
            markdown = JupyterNotebookMarkdown.unreadableMarkdown
            isReadable = false
        }
        return markdown
    }
}

/// A file Monknot lists but does not show (an archive, an Office document, a binary file), or one
/// whose bytes could not be read as text: it opens in the app macOS uses for it.
struct UnsupportedDocumentView: View {
    let document: WorkspaceDocument
    /// The file's name and "can't show" unless the caller says what went wrong.
    var systemImage = "doc"
    var title: String?
    var detail = "Monknot can't show this kind of file."
    let theme: AppTheme
    let zoomScale: Double

    /// The name of the app macOS opens the file with, or nil when none is set. A program is never
    /// offered (opening it runs it), and neither is Monknot itself, which has just failed to show it.
    private var defaultApplicationName: String? {
        let contentType = try? document.url.resourceValues(forKeys: [.contentTypeKey]).contentType
        guard contentType?.conforms(to: .executable) != true,
              !FileManager.default.isExecutableFile(atPath: document.url.path),
              let applicationURL = NSWorkspace.shared.urlForApplication(toOpen: document.url),
              applicationURL.standardizedFileURL != Bundle.main.bundleURL.standardizedFileURL,
              Bundle(url: applicationURL)?.bundleIdentifier != Bundle.main.bundleIdentifier
        else { return nil }
        let name = FileManager.default.displayName(atPath: applicationURL.path)
        return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
    }

    var body: some View {
        MonknotEmptyState(
            systemImage: systemImage,
            title: title ?? document.displayName,
            detail: detail,
            theme: theme,
            zoomScale: zoomScale
        ) {
            VStack(spacing: MonknotMetrics.interfaceDensity(8, theme: theme, zoomScale: zoomScale)) {
                if let defaultApplicationName {
                    MonknotActionButton(
                        title: "Open in \(defaultApplicationName)",
                        role: .primary,
                        theme: theme,
                        zoomScale: zoomScale
                    ) {
                        NSWorkspace.shared.open(document.url)
                    }
                }
                MonknotActionButton(
                    title: "Reveal in Finder",
                    systemImage: MonknotWorkspaceIcons.revealInFinder,
                    role: defaultApplicationName == nil ? .secondary : .quiet,
                    theme: theme,
                    zoomScale: zoomScale
                ) {
                    NSWorkspace.shared.activateFileViewerSelecting([document.url])
                }
            }
        }
        .background(theme.surfaceColor)
    }
}

private struct DocumentLoadingPlaceholder: View {
    let documentName: String
    let theme: AppTheme
    let zoomScale: Double

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.scale(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        VStack(spacing: scaled(12)) {
            MonknotProgressIndicator(
                size: MonknotMetrics.interfaceControl(MonknotMetrics.loadingSpinnerSizeBase, theme: theme, zoomScale: zoomScale),
                theme: theme
            )

            Text(documentName)
                .font(MonknotTypography.rowDetail(theme: theme, zoomScale: zoomScale))
                .foregroundStyle(theme.tertiaryForegroundColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: scaled(280))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.surfaceColor)
    }
}

private struct EmptyDetailView: View {
    let theme: AppTheme
    let zoomScale: Double
    let hasWorkspace: Bool
    let isLoadingWorkspace: Bool
    let canBootstrapStarterWorkspace: Bool
    let newMarkdown: () -> Void
    let bootstrapStarterWorkspace: () -> Void
    let openFolder: () -> Void

    var body: some View {
        MonknotEmptyState(
            systemImage: hasWorkspace && !isLoadingWorkspace ? "doc.text" : MonknotWorkspaceIcons.openFolder,
            title: title,
            detail: detail,
            theme: theme,
            zoomScale: zoomScale
        ) {
            if isLoadingWorkspace {
                MonknotProgressIndicator(
                    size: MonknotMetrics.interfaceGlyph(16, theme: theme, zoomScale: zoomScale),
                    theme: theme
                )
            } else if hasWorkspace {
                VStack(spacing: MonknotMetrics.interfaceDensity(8, theme: theme, zoomScale: zoomScale)) {
                    MonknotShortcutActionButton(
                        title: "New Markdown",
                        shortcut: "⌘N",
                        theme: theme,
                        zoomScale: zoomScale,
                        action: newMarkdown
                    )
                    if canBootstrapStarterWorkspace {
                        MonknotActionButton(
                            title: "Add Starter Notes",
                            role: .quiet,
                            theme: theme,
                            zoomScale: zoomScale,
                            size: .bar,
                            action: bootstrapStarterWorkspace
                        )
                        .help("Adds a README, a project brief and an ideas note")
                    }
                }
            } else {
                MonknotShortcutActionButton(
                    title: "Open Folder…",
                    shortcut: "⌘O",
                    theme: theme,
                    zoomScale: zoomScale,
                    action: openFolder
                )
            }
        }
    }

    private var title: String {
        if isLoadingWorkspace {
            return "Opening workspace"
        }
        if canBootstrapStarterWorkspace {
            return "This workspace is empty"
        }
        return hasWorkspace ? "No document open" : "No workspace open"
    }

    private var detail: String {
        if isLoadingWorkspace {
            return "Reading files…"
        }
        if canBootstrapStarterWorkspace {
            return "Create a note to start writing."
        }
        return hasWorkspace
            ? "Choose a file in the sidebar, or create a note."
            : "Open a folder of Markdown, text and PDF files."
    }
}

/// Gives a newly shown document keyboard focus when it was opened for typing while it loaded, or
/// when nothing else in the window holds focus (`TerminalFocusRestorer.documentViewDidMount`). It
/// runs once AppKit attaches the view: a state-change hook runs before SwiftUI swaps the document
/// views. The `id` remounts it per document and mode.
private struct DocumentFocusClaim: FillingViewRepresentable {
    let documentID: String

    func makeNSView(context: Context) -> AttachmentView {
        AttachmentView(documentID: documentID)
    }

    func updateNSView(_ nsView: AttachmentView, context: Context) {}

    final class AttachmentView: NSView {
        private let documentID: String

        init(documentID: String) {
            self.documentID = documentID
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            TerminalFocusRestorer.documentViewDidMount(documentID, in: window)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}
