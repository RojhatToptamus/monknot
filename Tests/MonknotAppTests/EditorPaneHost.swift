import MonknotCore
import SwiftUI
@testable import MonknotApp

/// What `ContentView` keeps for its editor pane, held by a test instead.
@MainActor
class EditorPaneModel: ObservableObject {
    let store: WorkspaceStore
    var theme = AppTheme.defaultLight
    var contentWidthPercent = 88.0
    var showsDocumentOutline = false
    @Published var editorMode: EditorMode
    @Published var isSplitViewEnabled = false
    @Published var zoomScale = 1.0
    @Published var sourceLocation: MarkdownSourceLocation?
    @Published var previewLocation: MarkdownSourceLocation?
    @Published var pdfSearchTarget: WorkspaceSearchPDFTarget?
    @Published var documentSearch = DocumentSearchState()
    @Published var pdfNavigatorToggleSerial = 0
    /// What the shown document was left with: its scroll position and selection.
    var activeViewportState: DocumentViewportState?
    /// The place each HTML page reported.
    var viewportStates: [String: DocumentViewportState] = [:]
    /// The links and imports the pane asked the app for.
    var linkRequests: [MarkdownPreviewLinkRequest] = []
    var fileDropRequests: [MarkdownFileDropRequest] = []

    init(store: WorkspaceStore, editorMode: EditorMode = .preview) {
        self.store = store
        self.editorMode = editorMode
    }
}

/// The editor pane as `ContentView` mounts it.
struct EditorPaneHost: View {
    @ObservedObject var model: EditorPaneModel
    @StateObject private var pdfViewportCaptureBridge = PDFViewportCaptureBridge()

    var body: some View {
        EditorPaneView(
            store: model.store,
            editorMode: $model.editorMode,
            isSplitViewEnabled: $model.isSplitViewEnabled,
            theme: model.theme,
            zoomScale: model.zoomScale,
            codeFontSize: 13,
            contentWidthPercent: model.contentWidthPercent,
            showsDocumentOutline: model.showsDocumentOutline,
            usePointerCursors: false,
            fontSmoothing: true,
            activeViewportState: model.activeViewportState,
            storedViewportState: { model.viewportStates[$0] },
            pdfViewportCaptureBridge: pdfViewportCaptureBridge,
            updateViewportState: { documentID, change in
                switch change {
                case .htmlPreviewScrollPosition(let position):
                    model.viewportStates[documentID, default: DocumentViewportState()].htmlPreviewScrollPosition = position
                case .htmlPreviewZoom(let zoom):
                    model.viewportStates[documentID, default: DocumentViewportState()].htmlPreviewZoom = zoom
                case .htmlPreviewFragment(let fragment):
                    model.viewportStates[documentID, default: DocumentViewportState()].htmlPreviewFragment = fragment
                default:
                    break
                }
            },
            pdfUndoCommandSerial: 0,
            pdfRedoCommandSerial: 0,
            updatePDFAnnotationUndoState: { _, _ in },
            sourceLocation: $model.sourceLocation,
            previewLocation: $model.previewLocation,
            pdfSearchTarget: $model.pdfSearchTarget,
            pdfPageNavigationRequest: nil,
            pdfNavigatorToggleCommandSerial: model.pdfNavigatorToggleSerial,
            documentSearch: $model.documentSearch,
            searchOptions: MonknotSearchOptions(),
            newMarkdown: {},
            bootstrapStarterWorkspace: {},
            openFolder: {},
            saveDocument: { model.store.saveSelectedFile() },
            outlineItems: [],
            textStatistics: nil,
            selectOutlineItem: { _ in },
            onPreviewSourceJump: { _ in },
            copyPDFLinkedExcerpt: { _ in },
            updatePDFSelectionSnapshot: { _ in },
            consumePDFPageNavigationRequest: { _ in },
            onMarkdownSelectionChange: { _ in },
            onMarkdownLinkRequest: { _ in },
            onInspectLinks: nil,
            onMarkdownImagePasteRequest: { _ in },
            onMarkdownFileDropRequest: { model.fileDropRequests.append($0) },
            onMarkdownPreviewLinkRequest: { model.linkRequests.append($0) },
            onMarkdownTaskRequest: { _ in }
        )
    }
}
