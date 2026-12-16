import AppKit
import MonknotCore
import SwiftUI
import UniformTypeIdentifiers

/// Where keyboard focus goes when a file is opened from the sidebar.
enum SidebarDocumentOpenFocus {
    /// A click, on a row or in Recents: focus stays in the tree, as in a Finder window, so the Edit
    /// menu's Copy, Cut and Paste and the tree's keys act on the file. A click in the document starts
    /// typing.
    case tree
    /// ⌘↓: a document shown for typing takes focus (`movesFocusToDocument`).
    case document

    /// Whether a document opened with ⌘↓ takes keyboard focus: one shown for typing does, ready for
    /// it. Any other file, such as an image, a PDF, a video or an HTML preview, leaves focus in the
    /// tree. Markdown Preview is edited in place, so it is shown for typing too.
    static func movesFocusToDocument(
        _ document: WorkspaceDocument,
        editorMode: EditorMode,
        isSplitViewEnabled: Bool
    ) -> Bool {
        guard document.capabilities.canEditText else { return false }
        return !document.hasPreviewMode || document.kind == .markdown || editorMode == .source || isSplitViewEnabled
    }
}

@MainActor
final class TerminalFocusRestorer: ObservableObject {
    private weak var window: NSWindow?
    private weak var responder: NSResponder?
    private var generation: UInt = 0

    func capture(from window: NSWindow?) {
        generation &+= 1
        guard !hasValidSavedTarget else { return }
        self.window = window
        responder = Self.preferredResponder(in: window)
    }

    /// Search surfaces call this as focus moves. A newly selected editor or
    /// terminal replaces the saved target; search chrome never does.
    func capturePrimaryInput(from window: NSWindow?) {
        if let primaryResponder = Self.currentPrimaryInputResponder(in: window) {
            guard self.window !== window || responder !== primaryResponder else { return }
            generation &+= 1
            self.window = window
            responder = primaryResponder
            return
        }
        guard !hasValidSavedTarget else { return }
        generation &+= 1
        self.window = window
        responder = Self.fallbackDocumentFocusTarget(in: window)
    }

    static func firstResponder(
        in window: NSWindow?,
        isInside regionIdentifier: NSUserInterfaceItemIdentifier
    ) -> Bool {
        guard let view = focusOwningView(for: window?.firstResponder) else { return false }
        var candidate: NSView? = view
        while let current = candidate {
            if current.identifier == regionIdentifier {
                return true
            }
            candidate = current.superview
        }
        return false
    }

    static func hasVisibleContentResponder(in window: NSWindow?) -> Bool {
        guard let window,
              let root = window.contentView,
              let view = focusOwningView(for: window.firstResponder),
              view.window === window
        else {
            return false
        }
        return isVisible(view, within: root)
    }

    func restore(fallbackFrom fallbackWindow: NSWindow? = nil) {
        if !hasValidSavedTarget {
            generation &+= 1
            window = fallbackWindow
            responder = Self.fallbackDocumentFocusTarget(in: fallbackWindow)
        }

        guard let window, let responder else {
            clear()
            return
        }

        let restoreGeneration = generation
        DispatchQueue.main.async { [weak self, weak window, weak responder] in
            guard let self, self.generation == restoreGeneration else { return }
            defer { self.clear() }
            guard let window else { return }
            // The saved view can leave the window before this runs (an overlay
            // field, or a document view that was replaced); focus the document.
            if let responder, Self.isRestorable(responder, in: window) {
                window.makeFirstResponder(responder)
            } else if let fallback = Self.fallbackDocumentFocusTarget(in: window) {
                window.makeFirstResponder(fallback)
            }
        }
    }

    func discard() {
        generation &+= 1
        clear()
    }

    /// Restores the saved target when the surface that captured it closes, or forgets it when
    /// another surface takes focus instead.
    func finish(restoringFocus: Bool, fallbackFrom window: NSWindow?) {
        if restoringFocus {
            restore(fallbackFrom: window)
        } else {
            discard()
        }
    }

    /// Drops the saved target and focuses the visible document instead, for
    /// overlays whose chosen result lives in the document.
    func focusDocument(in window: NSWindow?) {
        discard()
        restore(fallbackFrom: window)
    }

    /// Gives the document `documentID` keyboard focus once its view shows, as after it was opened
    /// for typing from the sidebar. A document still loading has no view yet: it takes focus as its
    /// view mounts (`documentViewDidMount`), unless focus moved meanwhile.
    static func focusDocumentWhenShown(_ documentID: String, in window: NSWindow?) {
        guard let window else { return }
        awaitedDocumentFocus = AwaitedDocumentFocus(documentID: documentID, window: window, responder: window.firstResponder)
        DispatchQueue.main.async { [weak window] in
            guard let window,
                  window.attachedSheet == nil,
                  let awaited = awaitedDocumentFocus,
                  awaited.documentID == documentID,
                  awaited.window === window,
                  let target = fallbackDocumentFocusTarget(in: window)
            else {
                return
            }
            awaitedDocumentFocus = nil
            window.makeFirstResponder(target)
        }
    }

    /// A document's view has mounted. It takes keyboard focus if it was asked for while loading and
    /// focus has not moved since; otherwise only when nothing in the window holds focus.
    static func documentViewDidMount(_ documentID: String, in window: NSWindow?) {
        let awaited = awaitedDocumentFocus
        awaitedDocumentFocus = nil
        if let awaited, awaited.documentID == documentID, awaited.window === window,
           window?.firstResponder === awaited.responder {
            focusVisibleDocumentLater(in: window, onlyIfUnfocused: false)
        } else {
            focusDocumentIfUnfocused(in: window)
        }
    }

    /// Gives the visible document keyboard focus when nothing in the window
    /// holds it, such as after the focused view was replaced by another one.
    static func focusDocumentIfUnfocused(in window: NSWindow?) {
        focusVisibleDocumentLater(in: window, onlyIfUnfocused: true)
    }

    /// A document asked for focus before its view mounted, and the responder that held focus then.
    private struct AwaitedDocumentFocus {
        let documentID: String
        weak var window: NSWindow?
        weak var responder: NSResponder?
    }

    private static var awaitedDocumentFocus: AwaitedDocumentFocus?

    private static func focusVisibleDocumentLater(in window: NSWindow?, onlyIfUnfocused: Bool) {
        DispatchQueue.main.async { [weak window] in
            guard let window,
                  window.attachedSheet == nil,
                  !onlyIfUnfocused || !hasVisibleContentResponder(in: window),
                  let target = fallbackDocumentFocusTarget(in: window)
            else {
                return
            }
            window.makeFirstResponder(target)
        }
    }

    private var hasValidSavedTarget: Bool {
        guard let window, let responder else { return false }
        return Self.isRestorable(responder, in: window)
    }

    private static func isRestorable(_ responder: NSResponder, in window: NSWindow) -> Bool {
        guard let view = responder as? NSView else { return true }
        guard view.window === window, let root = window.contentView else { return false }
        return isVisible(view, within: root)
    }

    private static func preferredResponder(in window: NSWindow?) -> NSResponder? {
        guard let window else { return nil }
        // A text field's shared field editor moves to whichever field edits
        // next (an overlay's search field); save the field that owns it.
        if let view = focusOwningView(for: window.firstResponder), view.window === window {
            return view
        }
        return fallbackDocumentFocusTarget(in: window)
    }

    private static func currentPrimaryInputResponder(in window: NSWindow?) -> NSResponder? {
        guard let responder = window?.firstResponder else { return nil }
        var current: NSResponder? = responder
        while let candidate = current {
            if candidate is TerminalWKWebView {
                return responder
            }
            if let view = candidate as? NSView {
                var ancestor: NSView? = view
                while let currentView = ancestor {
                    if currentView.identifier == .monknotDocumentFocusTarget
                        || currentView is TerminalWKWebView {
                        return responder
                    }
                    ancestor = currentView.superview
                }
            }
            current = candidate.nextResponder
        }
        return nil
    }

    private static func focusOwningView(for responder: NSResponder?) -> NSView? {
        var candidate = responder
        while let current = candidate {
            if let fieldEditor = current as? NSTextView,
               fieldEditor.isFieldEditor,
               let owner = fieldEditor.delegate as? NSView {
                return owner
            }
            if let view = current as? NSView {
                return view
            }
            candidate = current.nextResponder
        }
        return nil
    }

    private static func fallbackDocumentFocusTarget(in window: NSWindow?) -> NSResponder? {
        guard let window, let contentView = window.contentView else { return nil }
        return firstDocumentFocusTarget(in: contentView, expectedWindow: window, root: contentView)
    }

    private static func firstDocumentFocusTarget(
        in view: NSView,
        expectedWindow: NSWindow,
        root: NSView
    ) -> NSView? {
        if view.identifier == .monknotDocumentFocusTarget,
           view.window === expectedWindow,
           isVisible(view, within: root) {
            return view
        }
        // Source is mounted before preview in split mode. Preserving depth-first
        // order makes the keyboard-oriented fallback deterministic when a Menu
        // has already discarded the exact first responder.
        for subview in view.subviews {
            if let target = firstDocumentFocusTarget(
                in: subview,
                expectedWindow: expectedWindow,
                root: root
            ) {
                return target
            }
        }
        return nil
    }

    private static func isVisible(_ view: NSView, within root: NSView) -> Bool {
        var candidate: NSView? = view
        while let current = candidate {
            if current.isHidden { return false }
            if current === root { return true }
            candidate = current.superview
        }
        return false
    }

    private func clear() {
        window = nil
        responder = nil
    }
}

enum EditorWritingToolsPresentationPolicy {
    static func resolvedMode(_ storedMode: EditorMode, writingToolsActive: Bool) -> EditorMode {
        writingToolsActive ? .source : storedMode
    }
}

struct ContentView: View {
    @ObservedObject var store: WorkspaceStore
    @ObservedObject var themeStore: ThemeSettingsStore
    @ObservedObject var workspaceLibrary: WorkspaceLibraryStore
    let terminationCoordinator: ApplicationTerminationCoordinator
    @StoredPreference("Monknot.editorMode") private var editorModeRawValue = EditorMode.source.rawValue
    @StoredPreference("Monknot.themePreference") private var themePreferenceRawValue = ThemePreference.defaultValue.rawValue
    @StoredPreference("Monknot.zoomScale") private var persistedZoomScale = WorkspaceZoomPolicy.defaultValue
    @StoredPreference(ContentWidthPreference.key) private var contentWidthPercent = ContentWidthPreference.initialValue()
    @StoredPreference("Monknot.showDocumentOutline") private var showDocumentOutline = true
    @State private var isMarkdownSplitViewEnabled = false
    @StoredPreference("Monknot.usePointerCursors") private var usePointerCursors = false
    @StoredPreference("Monknot.fontSmoothing") private var fontSmoothing = true
    @StoredPreference(TerminalWorkingDirectoryPreference.key)
    private var terminalWorkingDirectory = TerminalWorkingDirectoryPreference.defaultValue.rawValue
    /// The side panes this window asks for (design.md §10.0). `SceneStorage` restores them with the
    /// window but takes no writes outside a scene (a SwiftUI preview, a window hosted by a test), so a
    /// choice the window makes is held in `@State` and the stored value is read until it makes one.
    @SceneStorage("Monknot.isTerminalDrawerOpen") private var storedTerminalPreference = false
    @State private var sessionTerminalPreference: Bool?
    @State private var isTerminalVisible = false
    @State private var isTerminalFullscreen = false
    @State private var terminalRevealRequest: UInt = 0
    /// Held, not observed: the card edge moves on every frame of a pane transition, and only the tab
    /// strip that follows it should redraw.
    @State private var chromeAlignment = ChromeAlignmentModel()
    @StateObject private var terminalFocusRestorer = TerminalFocusRestorer()
    @StateObject private var goToLineFocusRestorer = TerminalFocusRestorer()
    @StateObject private var searchFocusRestorer = TerminalFocusRestorer()
    @StateObject private var paletteFocusRestorer = TerminalFocusRestorer()
    @StateObject private var terminalSessions = TerminalSessionCollectionStore()
    @StateObject private var workspaceSearch = WorkspaceSearchState()
    @StateObject private var quickOpen = WorkspaceQuickOpenState()
    @StateObject private var symbolQuickOpen = MarkdownSymbolQuickOpenState()
    @StateObject private var outlineStore = MarkdownOutlineStore()
    @StateObject private var linkInspection = MarkdownLinkInspectionState()
    @State private var isGoToLinePresented = false
    @State private var pendingSourceLocation: MarkdownSourceLocation?
    @State private var pendingPreviewLocation: MarkdownSourceLocation?
    @State private var pendingPDFSearchTarget: WorkspaceSearchPDFTarget?
    @State private var pendingPDFPageNavigationRequest: PDFPageNavigationRequest?
    @State private var pdfPageNavigationSerial = 0
    @State private var pdfNavigatorToggleCommandSerial = 0
    /// Each change opens the sidebar's workspace switcher.
    @State private var workspaceSwitcherRequest = 0
    @State private var pdfSelectionSnapshot: PDFSelectionSnapshot?
    @State private var pdfExcerptCopyTask: Task<Void, Never>?
    /// Observable only when the editor selection goes between empty and non-empty, which is all the
    /// menu needs; the snapshot itself lives in `viewportCache`.
    @State private var hasMarkdownEditorSelection = false
    @State private var deferredWorkspaceHeadingJump: DeferredWorkspaceHeadingJump?
    @State private var ambiguousMarkdownLinkRequest: AmbiguousMarkdownLinkRequest?
    @State private var missingWikilinkCreationRequest: MissingWikilinkCreationRequest?
    @State private var pendingMarkdownFileDropConfirmation: PendingMarkdownFileDropConfirmation?
    @State private var deferredWorkspaceSourceJump: DeferredWorkspaceSourceJump?
    @State private var tabState = WorkspaceTabState()
    @State private var closedTabHistory = WorkspaceClosedTabHistory()
    @State private var documentNavigationHistory = DocumentNavigationHistory()
    @State private var restoredTabStateWorkspacePath: String?
    @State private var pendingTabStatePersistenceTask: Task<Void, Never>?
    @State private var viewportCache = DocumentViewportStateCache()
    @State private var restoredViewportStateWorkspacePath: String?
    @StateObject private var pdfViewportCaptureBridge = PDFViewportCaptureBridge()
    @State private var pdfUndoCommandSerial = 0
    @State private var pdfRedoCommandSerial = 0
    @State private var canUndoPDFAnnotation = false
    @State private var canRedoPDFAnnotation = false
    @State private var documentSearch = DocumentSearchState()
    @State private var searchOptions = MonknotSearchOptions()
    @State private var isSidebarVisible = true
    @SceneStorage("Monknot.sidebarPreferredVisible") private var storedSidebarPreference = true
    @State private var sessionSidebarPreference: Bool?
    @State private var sidebarRevealRequest: UInt = 0
    @State private var sidebarNewItemRequest: SidebarNewItemRequest?
    /// Each change selects every row the sidebar's tree shows.
    @State private var sidebarSelectAllRequest = 0
    @State private var successNotice: SuccessNotice?
    @State private var pendingWorkspaceRemoval: SavedWorkspaceRemoval?
    @State private var pendingPDFExportDocument: WorkspaceDocument?
    @State private var pdfExportOptions = MarkdownPDFExportOptions.loadLastUsed()
    @State private var isExportingPDF = false
    @State private var isResolvingUnsavedChanges = false
    @State private var isKeyboardShortcutsHelpPresented = false
    /// `InitialLayout.overlay`, until the first document shows.
    @State private var pendingInitialOverlay: InitialLayout.Overlay?
    @ObservedObject private var systemAppearance = SystemAppearanceMonitor.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openSettings) private var openSettings
    private let tabStatePersistence = WorkspaceTabStatePersistence()
    private let viewportStatePersistence = DocumentViewportStatePersistence()

    /// Which side panes a new window shows before its scene has stored a choice of its own (a
    /// restored window keeps what it had). Previews and the UI tour start in other layouts.
    struct InitialLayout: Equatable {
        var showsSidebar = true
        var showsTerminal = false
        /// An overlay shown once the first document is open, for the UI tour's design reviews.
        var overlay: Overlay?

        enum Overlay: Equatable {
            case quickOpen
            case documentSearch(String)
            case workspaceSearch(String)
            case keyboardShortcuts
            case workspaceSwitcher
            case pdfNavigator
            /// Toggles the sidebar, animated, at each of these seconds after the document shows, so
            /// the tour can record the transitions.
            case toggleSidebar(at: [Double])
            /// Toggles the terminal the same way.
            case toggleTerminal(at: [Double])
            /// Toggles the terminal's fullscreen the same way.
            case toggleTerminalFullscreen(at: [Double])
        }

        static let standard = InitialLayout()
    }

    init(
        store: WorkspaceStore,
        themeStore: ThemeSettingsStore,
        workspaceLibrary: WorkspaceLibraryStore,
        terminationCoordinator: ApplicationTerminationCoordinator,
        initialLayout: InitialLayout = .standard
    ) {
        _store = ObservedObject(wrappedValue: store)
        _themeStore = ObservedObject(wrappedValue: themeStore)
        _workspaceLibrary = ObservedObject(wrappedValue: workspaceLibrary)
        self.terminationCoordinator = terminationCoordinator
        _storedSidebarPreference = SceneStorage(wrappedValue: initialLayout.showsSidebar, "Monknot.sidebarPreferredVisible")
        _isSidebarVisible = State(initialValue: initialLayout.showsSidebar)
        _storedTerminalPreference = SceneStorage(wrappedValue: initialLayout.showsTerminal, "Monknot.isTerminalDrawerOpen")
        _pendingInitialOverlay = State(initialValue: initialLayout.overlay)
    }

    private var sidebarPreferredVisible: Bool {
        get { sessionSidebarPreference ?? storedSidebarPreference }
        nonmutating set {
            sessionSidebarPreference = newValue
            storedSidebarPreference = newValue
        }
    }

    private var terminalPreferredVisible: Bool {
        get { sessionTerminalPreference ?? storedTerminalPreference }
        nonmutating set {
            sessionTerminalPreference = newValue
            storedTerminalPreference = newValue
        }
    }

    private func presentPendingInitialOverlay() {
        guard let overlay = pendingInitialOverlay,
              store.selectedDocument != nil,
              !store.isBusy,
              !store.isDocumentLoading else { return }
        pendingInitialOverlay = nil
        switch overlay {
        case .quickOpen:
            showQuickOpen()
        case let .documentSearch(query):
            showDocumentSearch()
            documentSearch.setQuery(query)
        case let .workspaceSearch(query):
            showWorkspaceSearch()
            workspaceSearch.setQuery(
                query,
                options: searchOptions,
                documents: store.documents,
                dirtyTextByDocumentID: store.dirtyTextByDocumentID,
                dirtyPDFDataByDocumentID: store.dirtyPDFDataByDocumentID
            )
        case .keyboardShortcuts:
            isKeyboardShortcutsHelpPresented = true
        case .workspaceSwitcher:
            // After the window's first layout, as a click would come, so the popover finds its anchor.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                workspaceSwitcherRequest &+= 1
            }
        case .pdfNavigator:
            // Once the PDF viewer is on screen; it ignores toggles sent before it appeared.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                pdfNavigatorToggleCommandSerial &+= 1
            }
        case let .toggleSidebar(at: delays):
            for delay in delays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    toggleSidebar(animated: true)
                }
            }
        case let .toggleTerminal(at: delays):
            for delay in delays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    toggleTerminalDrawer(animated: true)
                }
            }
        case let .toggleTerminalFullscreen(at: delays):
            for delay in delays {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    toggleTerminalFullscreen(animated: true)
                }
            }
        }
    }

    private var zoomScale: Double {
        get { WorkspaceZoomPolicy.clamp(persistedZoomScale) }
        nonmutating set { persistedZoomScale = WorkspaceZoomPolicy.clamp(newValue) }
    }

    private var editorMode: EditorMode {
        get {
            EditorWritingToolsPresentationPolicy.resolvedMode(
                EditorMode(rawValue: editorModeRawValue) ?? .source,
                writingToolsActive: store.activeWritingToolsDocumentID != nil
            )
        }
        nonmutating set {
            guard newValue != editorMode else { return }
            guard store.activeWritingToolsDocumentID == nil else {
                store.errorMessage = "Finish Writing Tools before changing editor views."
                return
            }
            editorModeRawValue = newValue.rawValue
        }
    }

    private var markdownSplitViewBinding: Binding<Bool> {
        Binding(
            get: { isMarkdownSplitViewEnabled },
            set: { setMarkdownSplitViewEnabled($0) }
        )
    }

    private var themePreference: ThemePreference {
        get { ThemePreference.resolved(rawValue: themePreferenceRawValue) }
        nonmutating set { themePreferenceRawValue = newValue.rawValue }
    }

    private var activeTheme: AppTheme {
        themeStore.activeTheme(
            themePreference: themePreference,
            systemAppearance: systemAppearance.appearance
        )
    }

    var body: some View {
        alertContent
    }

    private var chromeContent: AnyView {
        AnyView(rootContent
            .ignoresSafeArea(.container, edges: .top)
            .background(activeTheme.chromeSurfaceColor)
            .background(WindowChromeConfigurator(
                surfaceColor: activeTheme.chromeSurfaceColor,
                isDark: activeTheme.isDark,
                trafficLightRowHeight: MonknotMetrics.chromeHeight(
                    theme: activeTheme,
                    zoomScale: zoomScale
                ),
                trafficLightLeadingInset: MonknotMetrics.titlebarLeadingInset(
                    theme: activeTheme,
                    zoomScale: zoomScale
                ),
                enablesStandardWindowControls: true
            ))
            .background(WindowCloseGuard(
                terminationCoordinator: terminationCoordinator,
                shouldClose: { await prepareForWindowClose() }
            ))
            .background(KeyboardShortcutMonitor(handler: handleKeyDown))
            .background(MonknotContextMenuAppearance(theme: activeTheme, zoomScale: zoomScale))
            .accentColor(activeTheme.accentColor)
        )
    }

    /// The modifier chain is split into stages so each one type-checks quickly.
    private var documentLifecycleContent: AnyView {
        AnyView(chromeContent
            .onChange(of: store.selectedDocument?.id) { oldDocumentID, newDocumentID in
                handleSelectedDocumentChange(from: oldDocumentID, to: newDocumentID)
            }
            .onChange(of: isMarkdownSplitViewEnabled) { _, isEnabled in
                guard let documentID = store.selectedDocument?.id,
                      supportsSplitView(store.selectedDocument)
                else {
                    return
                }
                DocumentSplitViewPersistence.setEnabled(isEnabled, forDocumentPath: documentID)
            }
            .onChange(of: store.documentText) { _, _ in
                updateOutline()
                refreshLinkInspection()
                fulfillDeferredWorkspaceSourceJump()
                fulfillDeferredWorkspaceHeadingJump()
            }
            .onChange(of: store.isDocumentLoading) { _, isLoading in
                if !isLoading {
                    updateOutline()
                }
                fulfillDeferredWorkspaceSourceJump()
                fulfillDeferredWorkspaceHeadingJump()
            }
        )
    }

    private var lifecycleContent: AnyView {
        AnyView(documentLifecycleContent
            .onChange(of: store.documents) { _, documents in
                refreshWorkspaceSearch(documents: documents)
                quickOpen.refresh(documents: documents)
                reconcileTabsWithStore()
                refreshLinkInspection()
            }
            .onChange(of: store.workspaceSearchContentChangeSerial) { _, _ in
                refreshWorkspaceSearch(documents: store.documents)
            }
            .onChange(of: store.workspaceURL?.standardizedFileURL.path ?? "") { previousPath, newPath in
                handleWorkspaceChange(from: previousPath, to: newPath)
            }
            .onChange(of: store.removedDirtyOpenDocumentIDs) { _, _ in
                reconcileTabsWithStore()
            }
            .onChange(of: store.documentIDRemapEvent?.serial ?? 0) { _, _ in
                applyDocumentIDRemapEvent()
            }
            .onChange(of: store.pendingDocumentOpenIDs) { _, _ in
                openRequestedDocuments()
            }
            .onChange(of: store.isBusy) { _, _ in
                openRequestedDocuments()
            }
            .onDisappear {
                cancelPDFExcerptCopy()
                flushPendingTabStatePersistence()
                flushPendingViewportStatePersistence()
            }
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                flushPendingTabStatePersistence()
                flushPendingViewportStatePersistence()
            }
            .focusedSceneValue(\.monknotCommandActions, commandActions)
        )
    }

    private func handleSelectedDocumentChange(from oldDocumentID: String?, to newDocumentID: String?) {
        dismissGoToLine(restoreFocus: false)
        linkInspection.dismiss()
        missingWikilinkCreationRequest = nil
        pendingMarkdownFileDropConfirmation = nil
        if documentNavigationHistory.currentDocumentID != newDocumentID {
            documentNavigationHistory.replaceCurrent(with: newDocumentID)
        }
        resetPDFAnnotationShortcutState()
        pendingPDFSearchTarget = nil
        cancelPDFExcerptCopy()
        pdfSelectionSnapshot = nil
        hasMarkdownEditorSelection = false
        if let oldDocumentID, supportsSplitView(store.document(id: oldDocumentID)) {
            DocumentSplitViewPersistence.setEnabled(
                isMarkdownSplitViewEnabled,
                forDocumentPath: oldDocumentID
            )
        }
        if let newDocumentID, supportsSplitView(store.document(id: newDocumentID)) {
            isMarkdownSplitViewEnabled = DocumentSplitViewPersistence.isEnabled(forDocumentPath: newDocumentID)
        } else {
            isMarkdownSplitViewEnabled = false
        }
        syncSelectedTabWithStore()
        if !canShowDocumentSearch {
            dismissDocumentSearch(restoreFocus: false)
        } else if documentSearch.currentIndex != 0 || documentSearch.totalCount != 0 {
            documentSearch.updateResult(.init())
        }
        updateOutline()
        fulfillDeferredWorkspaceSourceJump()
        fulfillDeferredWorkspaceHeadingJump()
    }

    private func refreshWorkspaceSearch(documents: [WorkspaceDocument]) {
        workspaceSearch.refresh(
            options: searchOptions,
            documents: documents,
            dirtyTextByDocumentID: store.dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: store.dirtyPDFDataByDocumentID
        )
    }

    private func handleWorkspaceChange(from previousPath: String, to newPath: String) {
        cancelPDFExcerptCopy()
        linkInspection.dismiss()
        if !previousPath.isEmpty {
            flushPendingViewportStatePersistence(
                for: URL(fileURLWithPath: previousPath, isDirectory: true)
            )
        }
        tabState.reset()
        closedTabHistory.reset()
        documentNavigationHistory.reset()
        restoredTabStateWorkspacePath = nil
        restoredViewportStateWorkspacePath = nil
        viewportCache.pendingPersistenceTask?.cancel()
        viewportCache.pendingPersistenceTask = nil
        pendingMarkdownFileDropConfirmation = nil
        viewportCache.states.removeAll()
        publishOpenTabIDs(persistTabs: false)
        terminalSessions.stopAll()
        if !newPath.isEmpty {
            workspaceLibrary.markActive(URL(fileURLWithPath: newPath, isDirectory: true))
            if terminalPreferredVisible {
                terminalSessions.ensureActiveTerminal(
                    in: activeTerminalDirectory,
                    workspaceRoot: store.workspaceURL
                )
            }
        }
        // The selected-document handler may already have opened a tab
        // in this update; the reset above discarded it.
        syncSelectedTabWithStore()
    }

    private var alertContent: AnyView {
        AnyView(lifecycleContent
            .alert("Monknot", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) {
                    store.errorMessage = nil
                }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .alert(
                "Create Note?",
                isPresented: Binding(
                    get: { missingWikilinkCreationRequest != nil },
                    set: { if !$0 { missingWikilinkCreationRequest = nil } }
                ),
                presenting: missingWikilinkCreationRequest
            ) { request in
                Button("Create Note") {
                    createMissingWikilink(request)
                }
                .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {
                    missingWikilinkCreationRequest = nil
                }
            } message: { request in
                Text("Create “\(request.fileName)” at \(request.relativePath)?")
            }
            .confirmationDialog(
                "Import Files?",
                isPresented: Binding(
                    get: { pendingMarkdownFileDropConfirmation != nil },
                    set: { if !$0 { pendingMarkdownFileDropConfirmation = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingMarkdownFileDropConfirmation
            ) { pending in
                Button("Import and Insert") {
                    commitMarkdownFileDrop(pending)
                }
                .keyboardShortcut(.defaultAction)
                Button("Cancel", role: .cancel) {
                    pendingMarkdownFileDropConfirmation = nil
                }
            } message: { pending in
                Text(pending.confirmationMessage)
            }
            .sheet(item: $pendingPDFExportDocument) { document in
                MarkdownPDFExportOptionsSheet(
                    document: document,
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    options: $pdfExportOptions,
                    isExporting: isExportingPDF,
                    cancel: {
                        guard !isExportingPDF else { return }
                        pendingPDFExportDocument = nil
                    },
                    export: {
                        performMarkdownPDFExport(document, options: pdfExportOptions)
                    }
                )
            }
        )
    }

    private var rootContent: some View {
        rootContentStack
            .onAppear {
                persistedZoomScale = WorkspaceZoomPolicy.clamp(persistedZoomScale)
            }
            .onChange(of: store.isDocumentLoading) { _, _ in
                presentPendingInitialOverlay()
            }
            .onChange(of: store.isBusy) { _, _ in
                presentPendingInitialOverlay()
            }
    }

    private var rootContentStack: some View {
        ZStack {
            VStack(spacing: 0) {
                // The titlebar is part of the frame around the cards: no rule under it.
                primaryTitlebar
                    .background(activeTheme.chromeSurfaceColor)

                WorkspaceSplitView(
                    isSidebarPresented: sidebarPreferredVisible,
                    isTerminalPresented: terminalPreferredVisible,
                    isTerminalFullscreen: isTerminalFullscreen,
                    layoutScale: activeTheme.layoutScale(zoomScale: zoomScale),
                    handleInkColor: NSColor(hex: activeTheme.foreground),
                    onDocumentLeadingEdgeChange: { edge in
                        if chromeAlignment.documentLeadingEdge != edge {
                            chromeAlignment.documentLeadingEdge = edge
                        }
                    },
                    cardStyle: WorkspaceCardStyle(
                        documentBackground: NSColor(activeTheme.surfaceColor),
                        terminalBackground: NSColor(activeTheme.surfaceColor),
                        border: NSColor(activeTheme.cardRingColor),
                        cornerRadius: MonknotMetrics.cardCornerRadius,
                        inset: WorkspaceSplitMetrics.dividerThickness
                    ),
                    sidebarRevealRequest: sidebarRevealRequest,
                    terminalRevealRequest: terminalRevealRequest,
                    onSidebarPresentationChange: { isPresented, userInitiated in
                        handleNativeSidebarPresentationChange(
                            isPresented,
                            userInitiated: userInitiated
                        )
                    },
                    onTerminalPresentationChange: { isPresented, userInitiated in
                        handleNativeTerminalPresentationChange(
                            isPresented,
                            userInitiated: userInitiated
                        )
                    }
                ) {
                    sidebarContent
                } detail: {
                    detailContent
                } terminal: {
                    terminalContent
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            if let successNotice {
                SuccessToast(
                    notice: successNotice,
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    showInFinder: {
                        guard let revealURL = successNotice.revealURL else { return }
                        NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                        dismissSuccessNotice()
                    },
                    performAction: {
                        undoWorkspaceRemoval()
                    },
                    dismiss: {
                        dismissSuccessNotice()
                    }
                )
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(MonknotMotion.toastTransition(reduceMotion: reduceMotion))
                .zIndex(3)
            }

            if quickOpen.isPresented {
                WorkspaceQuickOpenView(
                    state: quickOpen,
                    documents: store.documents,
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    close: { dismissQuickOpen(restoreFocus: true) },
                    openDocument: { documentID in
                        quickOpen.dismiss()
                        openDocumentTab(id: documentID)
                        paletteFocusRestorer.focusDocument(in: responderWindow)
                    }
                )
                .transition(.opacity)
            }

            if isKeyboardShortcutsHelpPresented {
                MonknotKeyboardShortcutsHelpView(
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    close: { isKeyboardShortcutsHelpPresented = false }
                )
                .transition(.opacity)
            }

            if symbolQuickOpen.isPresented {
                MarkdownSymbolQuickOpenView(
                    state: symbolQuickOpen,
                    items: outlineStore.items,
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    close: { dismissGoToSymbol(restoreFocus: true) },
                    selectItem: { item in
                        symbolQuickOpen.dismiss()
                        openOutlineItem(item)
                        paletteFocusRestorer.focusDocument(in: responderWindow)
                    }
                )
                .transition(.opacity)
            }

            if isGoToLinePresented {
                GoToLineView(
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    close: { dismissGoToLine(restoreFocus: true) },
                    go: goToLine(_:)
                )
                .transition(.opacity)
            }

            if let ambiguousMarkdownLinkRequest {
                AmbiguousMarkdownLinkPicker(
                    documents: ambiguousMarkdownLinkRequest.documentIDs.compactMap(store.document(id:)),
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    close: { self.ambiguousMarkdownLinkRequest = nil },
                    open: { documentID in
                        let request = ambiguousMarkdownLinkRequest
                        self.ambiguousMarkdownLinkRequest = nil
                        openResolvedMarkdownDocument(
                            documentID: documentID,
                            normalizedFragment: request.normalizedFragment,
                            rawFragment: request.rawFragment,
                            preferredMode: request.preferredMode
                        )
                    }
                )
                .transition(.opacity)
            }

        }
        .task(id: successNotice?.id) {
            guard successNotice != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            dismissSuccessNotice()
        }
    }

    private var primaryTitlebar: some View {
        TopNavigationBar(
            editorMode: Binding(
                get: { editorMode },
                set: { editorMode = $0 }
            ),
            isSplitViewEnabled: markdownSplitViewBinding,
            selectedDocument: store.selectedDocument,
            isBusy: store.isBusy,
            isDocumentLoading: store.isDocumentLoading,
            isSaving: store.isSaving,
            theme: activeTheme,
            zoomScale: zoomScale,
            isTerminalPresented: isTerminalVisible,
            isSidebarVisible: isSidebarVisible,
            toggleTerminal: { toggleTerminalDrawer(animated: true) },
            toggleSidebar: { toggleSidebar(animated: true) },
            toggleSplitView: toggleMarkdownSplitView,
            documentSearch: $documentSearch,
            searchOptions: $searchOptions,
            dismissDocumentSearch: { dismissDocumentSearch(restoreFocus: true) },
            documentSearchFocusChanged: searchFieldFocusChanged,
            tabs: tabState.tabs,
            activeTabID: tabState.selectedDocumentID,
            missingTabIDs: store.removedDirtyOpenDocumentIDs,
            saveState: { store.saveState(for: $0) },
            selectTab: activateTab(id:),
            closeTab: closeTab(id:),
            togglePinTab: togglePinTab(id:),
            reorderTab: reorderTab(draggedID:targetID:),
            tabMenu: DocumentTabMenuActions(
                closeOtherTabs: closeOtherTabs(keeping:),
                location: { documentID in
                    let url = URL(fileURLWithPath: documentID)
                    return (
                        copyPath: { copyPath(url) },
                        copyRelativePath: { copyRelativePath(url) },
                        revealInFinder: { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    )
                }
            ),
            chromeAlignment: chromeAlignment,
            navigateBack: navigateBack,
            navigateForward: navigateForward,
            canNavigateBack: canNavigateBack,
            canNavigateForward: canNavigateForward
        )
    }

    private var sidebarContent: some View {
        SidebarView(
            store: store,
            workspaceLibrary: workspaceLibrary,
            workspaceSearch: workspaceSearch,
            searchOptions: $searchOptions,
            theme: activeTheme,
            zoomScale: zoomScale,
            openFolder: openFolderPanel,
            switchWorkspace: requestWorkspaceSwitch(_:),
            removeWorkspace: removeWorkspace(_:),
            manageWorkspaces: openWorkspaceSettings,
            newMarkdown: createMarkdownFile,
            exportPDF: exportMarkdownPDF(_:),
            openDocument: openDocumentFromSidebar(id:focus:),
            openWorkspaceSearchResult: openWorkspaceSearchResult(_:),
            showWorkspaceSearch: showWorkspaceSearch,
            dismissWorkspaceSearch: { dismissWorkspaceSearch(restoreFocus: true) },
            workspaceSearchFocusChanged: searchFieldFocusChanged,
            copyPath: copyPaths(_:),
            copyRelativePath: copyRelativePaths(_:),
            newItemRequest: $sidebarNewItemRequest,
            workspaceSwitcherRequest: workspaceSwitcherRequest,
            selectAllRequest: sidebarSelectAllRequest
        )
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }

    private var detailContent: some View {
        HStack(spacing: 0) {
            EditorPaneView(
                store: store,
                editorMode: Binding(
                    get: { editorMode },
                    set: { editorMode = $0 }
                ),
                isSplitViewEnabled: markdownSplitViewBinding,
                theme: activeTheme,
                zoomScale: zoomScale,
                codeFontSize: CGFloat(activeTheme.codeFontSize),
                contentWidthPercent: contentWidthPercent,
                showsDocumentOutline: showDocumentOutline,
                usePointerCursors: usePointerCursors,
                fontSmoothing: fontSmoothing,
                activeViewportState: activeDocumentViewportState,
                pdfViewportCaptureBridge: pdfViewportCaptureBridge,
                updateViewportState: updateDocumentViewportState(documentID:change:),
                pdfUndoCommandSerial: pdfUndoCommandSerial,
                pdfRedoCommandSerial: pdfRedoCommandSerial,
                updatePDFAnnotationUndoState: updatePDFAnnotationShortcutState(canUndo:canRedo:),
                sourceLocation: $pendingSourceLocation,
                previewLocation: $pendingPreviewLocation,
                pdfSearchTarget: $pendingPDFSearchTarget,
                pdfPageNavigationRequest: pendingPDFPageNavigationRequest,
                pdfNavigatorToggleCommandSerial: pdfNavigatorToggleCommandSerial,
                documentSearch: $documentSearch,
                searchOptions: searchOptions,
                newMarkdown: createMarkdownFile,
                bootstrapStarterWorkspace: { store.bootstrapStarterWorkspace() },
                openFolder: openFolderPanel,
                saveDocument: saveSelectedDocument,
                outlineItems: outlineStore.items,
                textStatistics: outlineStore.statistics,
                selectOutlineItem: openOutlineItem(_:),
                onPreviewSourceJump: openSourceFromPreview(location:),
                copyPDFLinkedExcerpt: { selection in
                    updatePDFSelectionSnapshot(selection)
                    copyPDFLinkedExcerpt(selection)
                },
                updatePDFSelectionSnapshot: updatePDFSelectionSnapshot(_:),
                consumePDFPageNavigationRequest: { request in
                    if pendingPDFPageNavigationRequest == request {
                        pendingPDFPageNavigationRequest = nil
                    }
                },
                onMarkdownSelectionChange: handleMarkdownEditorSelection(_:),
                onMarkdownLinkRequest: handleMarkdownEditorLink(_:),
                onInspectLinks: canInspectLinks ? { toggleLinkInspection() } : nil,
                onMarkdownImagePasteRequest: handleMarkdownImagePaste(_:),
                onMarkdownFileDropRequest: handleMarkdownFileDrop(_:),
                onMarkdownPreviewLinkRequest: handleMarkdownPreviewLink(_:),
                onMarkdownTaskRequest: handleMarkdownTaskRequest(_:)
            )
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)

            if linkInspection.isPresented, let document = store.selectedDocument, document.kind == .markdown {
                MarkdownLinkInspectionPanel(
                    state: linkInspection,
                    document: document,
                    documentsByID: Dictionary(uniqueKeysWithValues: store.documents.map { ($0.id, $0) }),
                    theme: activeTheme,
                    zoomScale: zoomScale,
                    refresh: { refreshLinkInspection(debounce: false) },
                    close: { linkInspection.dismiss() },
                    openSource: openLinkInspectionSource(documentID:location:),
                    openTarget: openLinkInspectionTarget(documentID:)
                )
            }
        }
        .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
    }

    /// Stays mounted while a session exists, so the panel keeps its terminal while it slides
    /// closed and shows it at once when it opens again.
    @ViewBuilder
    private var terminalContent: some View {
        if terminalPreferredVisible || terminalSessions.activeSession != nil {
            TerminalDrawerView(
                sessions: terminalSessions,
                workingDirectory: activeTerminalDirectory,
                workspaceRoot: store.workspaceURL,
                theme: activeTheme,
                zoomScale: zoomScale,
                usePointerCursors: usePointerCursors,
                fontSmoothing: fontSmoothing,
                showsChrome: true,
                isFullscreen: isTerminalFullscreen,
                toggleFullscreen: { toggleTerminalFullscreen(animated: true) },
                close: { setTerminalDrawerPresented(false, animated: true) }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(activeTheme.surfaceColor)
        }
    }

    private var activeTerminalDirectory: URL? {
        TerminalWorkingDirectoryPolicy.directory(
            preference: TerminalWorkingDirectoryPreference(rawValue: terminalWorkingDirectory)
                ?? .defaultValue,
            workspaceURL: store.workspaceURL,
            selectedDocumentURL: store.selectedDocument?.url
        )
    }

    private func copyPath(_ url: URL) {
        do {
            try WorkspacePasteboardExportService.copyPlainText(url.path)
            showSuccessNotice("Copied \(url.path)")
        } catch {
            store.errorMessage = "Could not copy the path: \(error.localizedDescription)"
        }
    }

    private func copyRelativePath(_ url: URL) {
        guard let workspaceURL = store.workspaceURL else {
            store.errorMessage = "Open a workspace before copying a relative path."
            return
        }
        do {
            let relativePath = try WorkspacePasteboardExportService.copyRelativePath(
                for: url,
                in: workspaceURL
            )
            showSuccessNotice("Copied \(relativePath)")
        } catch {
            store.errorMessage = "Could not copy the relative path: \(error.localizedDescription)"
        }
    }

    /// Copy Path for the sidebar's items: one path, or several one per line.
    private func copyPaths(_ urls: [URL]) {
        guard urls.count > 1 else {
            urls.first.map(copyPath(_:))
            return
        }
        do {
            try WorkspacePasteboardExportService.copyPlainText(urls.map(\.path).joined(separator: "\n"))
            showSuccessNotice("Copied \(urls.count) paths")
        } catch {
            store.errorMessage = "Could not copy the paths: \(error.localizedDescription)"
        }
    }

    private func copyRelativePaths(_ urls: [URL]) {
        guard urls.count > 1 else {
            urls.first.map(copyRelativePath(_:))
            return
        }
        guard let workspaceURL = store.workspaceURL else {
            store.errorMessage = "Open a workspace before copying a relative path."
            return
        }
        do {
            let relativePaths = try urls.map { try WorkspaceDocumentSupport.validatedRelativePath(for: $0, in: workspaceURL) }
            try WorkspacePasteboardExportService.copyPlainText(relativePaths.joined(separator: "\n"))
            showSuccessNotice("Copied \(urls.count) relative paths")
        } catch {
            store.errorMessage = "Could not copy the relative paths: \(error.localizedDescription)"
        }
    }

    private func showSuccessNotice(_ message: String, revealURL: URL? = nil) {
        pendingWorkspaceRemoval = nil
        showSuccessNotice(message, revealURL: revealURL, actionTitle: nil)
    }

    private func showSuccessNotice(
        _ message: String,
        revealURL: URL? = nil,
        actionTitle: String?
    ) {
        withAnimation(MonknotMotion.hoverAnimation) {
            successNotice = SuccessNotice(
                message: message,
                revealURL: revealURL,
                actionTitle: actionTitle
            )
        }
        NSAccessibility.post(
            element: NSApp as Any,
            notification: .announcementRequested,
            userInfo: [
                .announcement: message,
                .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ]
        )
    }

    private func openFolderPanel() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Add"
        panel.message = "Choose a folder to add as a workspace."

        if panel.runModal() == .OK, let url = panel.url {
            Task { @MainActor in
                guard await resolveAllOpenUnsavedChanges() else { return }
                flushWorkspacePresentationState()
                _ = workspaceLibrary.add(url)
                store.openWorkspace(url)
            }
        }
    }

    private func requestWorkspaceSwitch(_ entry: SavedWorkspaceEntry) {
        Task { @MainActor in
            await switchWorkspace(entry)
        }
    }

    private func switchWorkspace(_ entry: SavedWorkspaceEntry) async {
        if store.workspaceURL?.standardizedFileURL.path == entry.path {
            return
        }

        let workspaceURL: URL
        do {
            workspaceURL = try workspaceLibrary.resolveURL(for: entry)
        } catch {
            handleUnavailableWorkspace(entry)
            return
        }

        guard await resolveAllOpenUnsavedChanges() else { return }
        flushWorkspacePresentationState()
        store.openWorkspace(workspaceURL)
    }

    private func flushWorkspacePresentationState() {
        flushPendingTabStatePersistence()
        flushPendingViewportStatePersistence()
    }

    private func handleUnavailableWorkspace(_ entry: SavedWorkspaceEntry) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Workspace Folder Not Found"
        alert.informativeText = "Locate the folder for \(entry.displayName), or remove it from Monknot."
        alert.addButton(withTitle: "Locate Folder…")
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            locateWorkspaceFolder(entry)
        case .alertSecondButtonReturn:
            removeWorkspace(entry)
        default:
            break
        }
    }

    private func locateWorkspaceFolder(_ entry: SavedWorkspaceEntry) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "Locate"
        panel.message = "Choose the folder for \(entry.displayName)."

        guard panel.runModal() == .OK, let url = panel.url,
              let relocated = workspaceLibrary.relocate(id: entry.id, to: url)
        else {
            return
        }
        requestWorkspaceSwitch(relocated)
    }

    private func removeWorkspace(_ entry: SavedWorkspaceEntry) {
        guard let removal = workspaceLibrary.remove(id: entry.id) else { return }
        pendingWorkspaceRemoval = removal
        showSuccessNotice(
            "Removed “\(entry.displayName)”",
            actionTitle: "Undo"
        )
    }

    private func undoWorkspaceRemoval() {
        guard let removal = pendingWorkspaceRemoval else { return }
        workspaceLibrary.restore(removal)
        dismissSuccessNotice()
    }

    /// A toast leaves the way it came, however it is dismissed (design.md §11).
    private func dismissSuccessNotice() {
        pendingWorkspaceRemoval = nil
        withAnimation(MonknotMotion.hoverAnimation) {
            successNotice = nil
        }
    }

    private func openWorkspaceSettings() {
        UserDefaults.standard.set("Workspaces", forKey: "Monknot.settingsSection")
        openSettings()
    }

    private enum UnsavedChangesResolution {
        case save
        case discard
        case cancel
    }

    private func presentUnsavedChangesAlert(for document: WorkspaceDocument) -> UnsavedChangesResolution {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Do you want to save the changes you made to \(document.displayName)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .save
        case .alertSecondButtonReturn:
            return .discard
        default:
            return .cancel
        }
    }

    private func resolveUnsavedChangesIfNeeded(for documentID: String) async -> Bool {
        guard store.activeWritingToolsDocumentID != documentID else {
            store.errorMessage = "Finish Writing Tools before closing this document."
            return false
        }
        guard !store.saveState(for: documentID).isClean else { return true }
        guard let document = store.document(id: documentID) else { return true }

        switch presentUnsavedChangesAlert(for: document) {
        case .save:
            return await saveDocument(id: documentID)
        case .discard:
            if document.kind.opensInPDFViewer {
                pdfViewportCaptureBridge.cancelActiveFreeTextEdit(documentID: documentID)
            }
            store.discardUnsavedChanges(for: documentID)
            return true
        case .cancel:
            return false
        }
    }

    private func resolveAllOpenUnsavedChanges() async -> Bool {
        guard !isResolvingUnsavedChanges else { return false }
        isResolvingUnsavedChanges = true
        defer { isResolvingUnsavedChanges = false }

        guard store.activeWritingToolsDocumentID == nil else {
            store.errorMessage = "Finish Writing Tools before closing the window or changing workspaces."
            return false
        }

        for documentID in tabState.tabs.map(\.documentID) where !store.saveState(for: documentID).isClean {
            guard await resolveUnsavedChangesIfNeeded(for: documentID) else {
                return false
            }
        }

        return true
    }

    private func prepareForWindowClose() async -> Bool {
        guard await resolveAllOpenUnsavedChanges() else { return false }
        flushPendingTabStatePersistence()
        flushPendingViewportStatePersistence()
        return true
    }

    private func exportMarkdownPDF(_ document: WorkspaceDocument) {
        guard store.activeWritingToolsDocumentID != document.id else {
            store.errorMessage = "Finish Writing Tools before exporting this document."
            return
        }
        pdfExportOptions = MarkdownPDFExportOptions.loadLastUsed()
        pendingPDFExportDocument = document
    }

    private func exportSelectedMarkdownPDF() {
        guard let document = store.selectedDocument, document.capabilities.canExportPDF else {
            return
        }

        exportMarkdownPDF(document)
    }

    private func performMarkdownPDFExport(_ document: WorkspaceDocument, options: MarkdownPDFExportOptions) {
        Task { @MainActor in
            isExportingPDF = true
            defer {
                isExportingPDF = false
            }

            guard let destinationURL = pdfExportDestination(for: document) else {
                pendingPDFExportDocument = nil
                return
            }

            do {
                pdfExportOptions = options
                options.saveLastUsed()
                let exportTheme = pdfExportTheme(for: options)
                let markdown = try await store.markdownTextForExport(document)
                let exporter = try MarkdownPDFExportService.makeDefault()
                try await exporter.exportPDF(for: MarkdownPDFExportRequest(
                    markdown: markdown,
                    baseURL: document.url.deletingLastPathComponent(),
                    resourceRoot: store.workspaceURL,
                    theme: exportTheme,
                    usePointerCursors: usePointerCursors,
                    fontSmoothing: fontSmoothing,
                    options: options
                ), to: destinationURL)

                if isInsideWorkspace(destinationURL) {
                    store.refresh()
                }

                showSuccessNotice(
                    "Exported \(destinationURL.lastPathComponent)",
                    revealURL: destinationURL
                )
                pendingPDFExportDocument = nil
            } catch {
                store.errorMessage = "Could not export \(document.displayName) as PDF: \(error.localizedDescription)"
            }
        }
    }

    private func pdfExportTheme(for options: MarkdownPDFExportOptions) -> AppTheme {
        switch options.themeMode {
        case .current:
            return activeTheme
        case .light:
            return themeStore.effectiveTheme(for: .light)
        case .dark:
            return themeStore.effectiveTheme(for: .dark)
        }
    }

    private func pdfExportDestination(for document: WorkspaceDocument) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.directoryURL = document.url.deletingLastPathComponent()
        panel.nameFieldStringValue = document.url.deletingPathExtension().lastPathComponent + ".pdf"
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Export"
        panel.message = "Export the rendered Markdown document as a PDF."

        return panel.runModal() == .OK ? panel.url : nil
    }

    private func isInsideWorkspace(_ url: URL) -> Bool {
        guard let workspaceURL = store.workspaceURL?.standardizedFileURL else {
            return false
        }

        let workspacePath = workspaceURL.path.hasSuffix("/") ? workspaceURL.path : workspaceURL.path + "/"
        return url.standardizedFileURL.path.hasPrefix(workspacePath)
    }

    private func adjustZoom(by delta: Double) {
        zoomScale = WorkspaceZoomPolicy.stepped(zoomScale, by: delta)
    }

    private var canNavigateBack: Bool {
        !store.isBusy && documentNavigationHistory.canGoBack
    }

    private var canNavigateForward: Bool {
        !store.isBusy && documentNavigationHistory.canGoForward
    }

    private func recordDocumentNavigation(from previousDocumentID: String?, to documentID: String) {
        if documentNavigationHistory.currentDocumentID != previousDocumentID {
            documentNavigationHistory.replaceCurrent(with: previousDocumentID)
        }
        documentNavigationHistory.recordSelection(documentID)
    }

    private func navigateBack() {
        navigateHistory(destination: documentNavigationHistory.backDocumentID) {
            documentNavigationHistory.goBack()
        }
    }

    private func navigateForward() {
        navigateHistory(destination: documentNavigationHistory.forwardDocumentID) {
            documentNavigationHistory.goForward()
        }
    }

    private func navigateHistory(
        destination documentID: String?,
        commit: () -> String?
    ) {
        guard !store.isBusy,
              let documentID,
              let document = store.document(id: documentID),
              store.selectDocument(id: documentID)
        else {
            return
        }

        guard commit() == documentID else { return }
        tabState.open(document)
        publishOpenTabIDs()
    }

    private func openDocumentTab(id documentID: String) {
        guard !store.isBusy, let document = store.document(id: documentID) else { return }
        let previousDocumentID = store.selectedDocumentID
        guard store.selectDocument(id: documentID) else { return }
        recordDocumentNavigation(from: previousDocumentID, to: documentID)
        tabState.open(document)
        closedTabHistory.discard(documentID: documentID)
        publishOpenTabIDs()
    }

    /// A file chosen in the sidebar opens in its tab; opened with ⌘↓, one shown for typing also takes
    /// focus.
    private func openDocumentFromSidebar(id documentID: String, focus: SidebarDocumentOpenFocus) {
        openDocumentTab(id: documentID)
        if focus == .document,
           let document = store.document(id: documentID),
           SidebarDocumentOpenFocus.movesFocusToDocument(
               document,
               editorMode: editorMode,
               isSplitViewEnabled: DocumentSplitViewPersistence.isEnabled(forDocumentPath: documentID)
           ) {
            TerminalFocusRestorer.focusDocumentWhenShown(documentID, in: responderWindow)
        }
    }

    /// Opens documents asked for from Finder or the Dock once the workspace is ready, the last one
    /// selected. The workspace's saved tabs are restored first, so they join them rather than replace
    /// them. A document that is not in this workspace (it changed meanwhile) is skipped.
    private func openRequestedDocuments() {
        guard !store.pendingDocumentOpenIDs.isEmpty, !store.isBusy else { return }
        let documentIDs = store.takePendingDocumentOpens()
        syncSelectedTabWithStore()
        documentIDs.forEach(openDocumentTab(id:))
    }

    private func activateTab(id documentID: String) {
        guard !store.isBusy else { return }
        guard tabState.contains(documentID: documentID) else { return }
        let previousDocumentID = store.selectedDocumentID
        guard store.selectDocument(id: documentID) else { return }
        recordDocumentNavigation(from: previousDocumentID, to: documentID)

        if let document = store.document(id: documentID) {
            tabState.open(document)
        } else {
            tabState.activate(documentID: documentID)
        }
        publishOpenTabIDs()
    }

    private func closeTab(id documentID: String) {
        guard !store.isBusy, !isResolvingUnsavedChanges else { return }

        Task { @MainActor in
            isResolvingUnsavedChanges = true
            defer { isResolvingUnsavedChanges = false }

            guard await resolveUnsavedChangesIfNeeded(for: documentID) else { return }
            closeResolvedTab(id: documentID)
        }
    }

    /// Closes every unpinned tab but `documentID`'s, asking about each one's unsaved changes in turn;
    /// Cancel stops there and leaves the rest open. The kept tab becomes the active one.
    private func closeOtherTabs(keeping documentID: String) {
        guard !store.isBusy, !isResolvingUnsavedChanges else { return }
        let others = tabState.documentIDsClosedByCloseOthers(keeping: documentID)
        guard !others.isEmpty else { return }
        if tabState.selectedDocumentID != documentID {
            activateTab(id: documentID)
        }

        Task { @MainActor in
            isResolvingUnsavedChanges = true
            defer { isResolvingUnsavedChanges = false }

            for otherID in others where tabState.tab(for: otherID) != nil {
                guard await resolveUnsavedChangesIfNeeded(for: otherID) else { return }
                closeResolvedTab(id: otherID)
            }
        }
    }

    private func closeResolvedTab(id documentID: String) {
        let closedTab = tabState.tab(for: documentID)
        let wasActive = tabState.selectedDocumentID == documentID
        let nextDocumentID = tabState.close(documentID: documentID)
        if let closedTab {
            closedTabHistory.record(closedTab)
        }
        documentNavigationHistory.remove(documentID: documentID)
        viewportCache.states.removeValue(forKey: documentID)
        persistViewportStates()
        publishOpenTabIDs()

        if wasActive || store.selectedDocumentID == documentID {
            _ = store.selectDocument(id: nextDocumentID)
            documentNavigationHistory.replaceCurrent(with: nextDocumentID)
        }
    }

    private var canReopenClosedTab: Bool {
        !store.isBusy && closedTabHistory.hasAvailableTab(
            documentIDs: Set(store.documents.map(\.id))
        )
    }

    private func reopenClosedTab() {
        guard !store.isBusy else { return }
        let availableDocumentIDs = Set(store.documents.map(\.id))
        guard let closedTab = closedTabHistory.takeMostRecent(
            availableDocumentIDs: availableDocumentIDs
        ) else {
            return
        }

        openDocumentTab(id: closedTab.documentID)
        guard tabState.contains(documentID: closedTab.documentID) else {
            closedTabHistory.record(closedTab)
            return
        }
        if closedTab.isPinned,
           tabState.tab(for: closedTab.documentID)?.isPinned == false {
            tabState.togglePin(documentID: closedTab.documentID)
            persistTabState()
        }
    }

    /// File › Close Tab and ⌘W. A pinned tab stays open (design.md §10.3); its menu closes it.
    private func closeActiveTab() {
        switch tabState.closeCommandOutcome(recentDocumentIDs: documentNavigationHistory.backStack.reversed()) {
        case .close(let documentID):
            closeTab(id: documentID)
        case .activate(let documentID):
            activateTab(id: documentID)
        case .none:
            break
        }
    }

    private func togglePinTab(id documentID: String) {
        tabState.togglePin(documentID: documentID)
        persistTabState()
    }

    private func toggleActiveTabPin() {
        guard let selectedDocumentID = tabState.selectedDocumentID else { return }
        togglePinTab(id: selectedDocumentID)
    }

    private func reorderTab(draggedID: String, targetID: String?) {
        guard !store.isBusy else { return }
        tabState.moveTab(documentID: draggedID, before: targetID)
        persistTabState()
    }

    private func reconcileTabsWithStore() {
        guard !store.isBusy else { return }
        if restorePersistedTabsIfNeeded() {
            return
        }

        let previousState = tabState
        let availableDocumentIDs = Set(store.documents.map(\.id))
        tabState.updateSnapshots(from: store.documents)
        tabState.pruneUnavailableDocuments(
            availableDocumentIDs: availableDocumentIDs,
            preserving: store.removedDirtyOpenDocumentIDs
        )
        documentNavigationHistory.prune(
            availableDocumentIDs: availableDocumentIDs.union(store.removedDirtyOpenDocumentIDs)
        )
        pruneDocumentViewportStates()

        if let selectedDocument = store.selectedDocument, opensTab(for: selectedDocument) {
            tabState.open(selectedDocument)
        } else if store.selectedDocumentID == nil, tabState.tabs.isEmpty {
            tabState.activate(documentID: nil)
        }

        if tabState != previousState {
            publishOpenTabIDs()
        }

        if tabState.selectedDocumentID != store.selectedDocumentID {
            _ = store.selectDocument(id: tabState.selectedDocumentID, selectingInSidebar: false)
        }
    }

    /// The store's document has a tab, or gets one: always while other tabs are open, and with every
    /// tab closed only when it was asked for (a new file, today's note), so a closed strip stays
    /// closed through a reload but never swallows a file the user just made.
    private func opensTab(for document: WorkspaceDocument) -> Bool {
        tabState.contains(documentID: document.id)
            || !tabState.isEmptyByUserChoice
            || store.pendingDocumentOpenIDs.contains(document.id)
    }

    private func syncSelectedTabWithStore() {
        guard !store.isBusy else { return }
        if restorePersistedTabsIfNeeded() {
            return
        }
        // The store let go of a document that left the workspace; its tab closes and the next
        // tab takes its place, as when the tab is closed.
        if store.selectedDocumentID == nil,
           let tabDocumentID = tabState.selectedDocumentID,
           store.document(id: tabDocumentID) == nil,
           !store.removedDirtyOpenDocumentIDs.contains(tabDocumentID) {
            reconcileTabsWithStore()
            return
        }

        let previousState = tabState

        if let selectedDocument = store.selectedDocument, opensTab(for: selectedDocument) {
            tabState.open(selectedDocument)
        } else if store.selectedDocumentID == nil, tabState.tabs.isEmpty {
            tabState.activate(documentID: nil)
        }

        if tabState.selectedDocumentID != store.selectedDocumentID {
            _ = store.selectDocument(id: tabState.selectedDocumentID, selectingInSidebar: false)
        }

        if tabState != previousState {
            publishOpenTabIDs()
        }
    }

    private func applyDocumentIDRemapEvent() {
        guard let event = store.documentIDRemapEvent else { return }
        for mapping in event.mappings {
            DocumentSplitViewPersistence.remapDocumentPath(
                from: mapping.sourceID,
                to: mapping.destinationID
            )
            tabState.remapDocumentID(
                sourceID: mapping.sourceID,
                destinationID: mapping.destinationID,
                document: store.document(id: mapping.destinationID)
            )
            closedTabHistory.remapDocumentID(
                from: mapping.sourceID,
                to: mapping.destinationID,
                document: store.document(id: mapping.destinationID)
            )
            if let viewportState = viewportCache.states.removeValue(forKey: mapping.sourceID) {
                viewportCache.states[mapping.destinationID] = viewportState
            }
            documentNavigationHistory.remapDocumentID(
                from: mapping.sourceID,
                to: mapping.destinationID
            )
        }
        persistViewportStates()
        if let selectedDocumentID = store.selectedDocument?.id {
            if supportsSplitView(store.selectedDocument) {
                isMarkdownSplitViewEnabled = DocumentSplitViewPersistence.isEnabled(
                    forDocumentPath: selectedDocumentID
                )
            } else {
                isMarkdownSplitViewEnabled = false
            }
        }
        publishOpenTabIDs()
    }

    @discardableResult
    private func restorePersistedTabsIfNeeded() -> Bool {
        guard let workspaceURL = store.workspaceURL?.standardizedFileURL else { return false }
        let workspacePath = workspaceURL.path
        guard restoredTabStateWorkspacePath != workspacePath else { return false }
        restoredTabStateWorkspacePath = workspacePath

        restorePersistedViewportStatesIfNeeded(for: workspaceURL)

        guard var restoredState = tabStatePersistence.load(for: workspaceURL) else {
            return false
        }

        restoredState.updateSnapshots(from: store.documents)
        restoredState.pruneUnavailableDocuments(
            availableDocumentIDs: Set(store.documents.map(\.id)),
            preserving: store.removedDirtyOpenDocumentIDs
        )

        guard !restoredState.tabs.isEmpty || restoredState.isEmptyByUserChoice else {
            return false
        }

        tabState = restoredState
        pruneDocumentViewportStates()
        publishOpenTabIDs()

        if tabState.selectedDocumentID != store.selectedDocumentID {
            _ = store.selectDocument(id: tabState.selectedDocumentID, selectingInSidebar: false)
        }

        return true
    }

    private func publishOpenTabIDs(persistTabs: Bool = true) {
        store.setOpenDocumentIDs(tabState.openDocumentIDs)
        if persistTabs {
            persistTabState()
        }
    }

    private func persistTabState() {
        guard let workspaceURL = store.workspaceURL?.standardizedFileURL else { return }
        let state = tabState
        let persistence = tabStatePersistence
        pendingTabStatePersistenceTask?.cancel()
        pendingTabStatePersistenceTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 250_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            persistence.save(state, for: workspaceURL)
        }
    }

    private func flushPendingTabStatePersistence() {
        pendingTabStatePersistenceTask?.cancel()
        pendingTabStatePersistenceTask = nil
        guard let workspaceURL = store.workspaceURL?.standardizedFileURL else { return }
        tabStatePersistence.save(tabState, for: workspaceURL)
    }

    private func restorePersistedViewportStatesIfNeeded(for workspaceURL: URL) {
        let workspacePath = workspaceURL.standardizedFileURL.path
        guard restoredViewportStateWorkspacePath != workspacePath else { return }
        restoredViewportStateWorkspacePath = workspacePath

        let availableDocumentIDs = Set(store.documents.map(\.id))
        viewportCache.states = viewportStatePersistence
            .load(for: workspaceURL)
            .filter { availableDocumentIDs.contains($0.key) }
    }

    private func persistViewportStates() {
        guard let workspaceURL = store.workspaceURL?.standardizedFileURL else { return }
        let states = viewportCache.states
        let retainedDocumentIDs = tabState.tabs.map(\.documentID)
        let persistence = viewportStatePersistence

        viewportCache.pendingPersistenceTask?.cancel()
        viewportCache.pendingPersistenceTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 500_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            persistence.save(states, retaining: retainedDocumentIDs, for: workspaceURL)
        }
    }

    private func flushPendingViewportStatePersistence(for explicitWorkspaceURL: URL? = nil) {
        captureLivePDFViewportState()
        viewportCache.pendingPersistenceTask?.cancel()
        viewportCache.pendingPersistenceTask = nil
        guard let workspaceURL = explicitWorkspaceURL?.standardizedFileURL
            ?? store.workspaceURL?.standardizedFileURL
        else { return }
        viewportStatePersistence.save(
            viewportCache.states,
            retaining: tabState.tabs.map(\.documentID),
            for: workspaceURL
        )
    }

    private func captureLivePDFViewportState() {
        guard let capture = pdfViewportCaptureBridge.capture() else { return }
        updateDocumentViewportState(
            documentID: capture.documentID,
            change: .pdfViewportState(capture.state)
        )
    }

    private func commitActiveFreeTextEdit(for documentID: String) {
        pdfViewportCaptureBridge.commitActiveFreeTextEdit(documentID: documentID)
    }

    private func saveSelectedDocument() {
        if let document = store.selectedDocument, document.kind.opensInPDFViewer {
            commitActiveFreeTextEdit(for: document.id)
        }
        store.saveSelectedFile()
    }

    private func saveAllDocuments() {
        guard canSaveAllDocuments else { return }
        let documentIDs = tabState.tabs.map(\.documentID)
        if let document = store.selectedDocument, document.kind.opensInPDFViewer {
            commitActiveFreeTextEdit(for: document.id)
        }
        store.errorMessage = nil
        Task {
            _ = await store.saveDocumentsInOrder(documentIDs)
        }
    }

    private var canSaveAllDocuments: Bool {
        guard !store.isBusy, !store.isSaving else { return false }
        if let documentID = store.selectedDocumentID,
           pdfViewportCaptureBridge.hasActiveFreeTextEditor(documentID: documentID) {
            return true
        }
        return tabState.tabs.contains { !store.saveState(for: $0.documentID).isClean }
    }

    private func saveDocument(id documentID: String) async -> Bool {
        if store.document(id: documentID)?.kind.opensInPDFViewer == true {
            commitActiveFreeTextEdit(for: documentID)
        }
        return await store.saveDocument(id: documentID)
    }

    /// Keyed by the store's selection, which leads the tab selection by one update.
    private var activeDocumentViewportState: DocumentViewportState? {
        guard let selectedDocumentID = store.selectedDocumentID else { return nil }
        return viewportCache.states[selectedDocumentID]
    }

    private func updateDocumentViewportState(documentID: String, change: DocumentViewportStateChange) {
        guard shouldAcceptDocumentViewportUpdate(
            documentID: documentID,
            isCurrentWorkspaceDocument: store.document(id: documentID) != nil,
            removedDirtyDocumentIDs: store.removedDirtyOpenDocumentIDs
        ) else { return }

        var state = viewportCache.states[documentID] ?? DocumentViewportState()

        switch change {
        case .textScrollPosition(let position):
            guard position.isMeaningfullyDifferent(from: state.textScrollPosition) else { return }
            state.textScrollPosition = position
        case .textSelection(let selection):
            guard selection != state.textSelection else { return }
            state.textSelection = selection
        case .markdownPreviewScrollPosition(let position):
            guard position.isMeaningfullyDifferent(from: state.markdownPreviewScrollPosition) else { return }
            state.markdownPreviewScrollPosition = position
        case .htmlPreviewScrollPosition(let position):
            guard position.isMeaningfullyDifferent(from: state.htmlPreviewScrollPosition) else { return }
            state.htmlPreviewScrollPosition = position
        case .pdfViewportState(let viewportState):
            guard viewportState.isMeaningfullyDifferent(from: state.pdfViewportState) else { return }
            state.pdfViewportState = viewportState
        }

        viewportCache.states[documentID] = state
        persistViewportStates()
    }

    private func pruneDocumentViewportStates() {
        let retainedDocumentIDs = tabState.openDocumentIDs
            .union(store.removedDirtyOpenDocumentIDs)
            .union(store.selectedDocumentID.map { [$0] } ?? [])
        viewportCache.states = viewportCache.states.filter { retainedDocumentIDs.contains($0.key) }
        persistViewportStates()
    }

    private func openSourceFromPreview(location: MarkdownSourceLocation) {
        pendingSourceLocation = location
        editorMode = .source
    }

    private func handleMarkdownEditorSelection(_ selection: MarkdownEditorSelectionSnapshot) {
        guard selection.documentID == store.selectedDocumentID else { return }
        let hasSelection = selection.selectedRange.length > 0
        if hasMarkdownEditorSelection != hasSelection {
            hasMarkdownEditorSelection = hasSelection
        }
        updateDocumentViewportState(
            documentID: selection.documentID,
            change: .textSelection(DocumentTextSelection(
                location: selection.selectedRange.location,
                length: selection.selectedRange.length
            ))
        )
    }

    private func handleMarkdownEditorLink(_ request: MarkdownEditorLinkRequest) {
        guard request.documentID == store.selectedDocumentID,
              MarkdownWorkspaceLinkParser().links(in: store.documentText).contains(request.link)
        else {
            store.errorMessage = "The link changed before it could be opened."
            return
        }
        navigateMarkdownLink(
            request.link,
            sourceDocumentID: request.documentID,
            preferredMode: .source
        )
    }

    private func handleMarkdownPreviewLink(_ request: MarkdownPreviewLinkRequest) {
        guard request.identity.documentID == store.selectedDocumentID else { return }
        let link = MarkdownWorkspaceLink(
            kind: request.kind,
            destination: request.destination,
            label: request.destination,
            sourceRange: MarkdownSourceRange(location: 0, length: 0),
            destinationRange: MarkdownSourceRange(location: 0, length: 0)
        )
        navigateMarkdownLink(
            link,
            sourceDocumentID: request.identity.documentID,
            preferredMode: .preview
        )
    }

    private func navigateMarkdownLink(
        _ link: MarkdownWorkspaceLink,
        sourceDocumentID: String,
        preferredMode: EditorMode
    ) {
        guard let workspaceURL = store.workspaceURL,
              let sourceDocument = store.document(id: sourceDocumentID)
        else { return }

        let resolution = MarkdownWorkspaceLinkResolver().resolve(
            link,
            sourceDocument: sourceDocument,
            workspaceRootURL: workspaceURL,
            documents: store.documents
        )
        let rawFragment = link.destinationComponents.fragment?.removingPercentEncoding

        switch resolution {
        case .document(let documentID, let fragment):
            openResolvedMarkdownDocument(
                documentID: documentID,
                normalizedFragment: fragment,
                rawFragment: rawFragment,
                preferredMode: preferredMode
            )
        case .external(let url):
            guard NSWorkspace.shared.open(url) else {
                store.errorMessage = "macOS could not open this link."
                return
            }
        case .ambiguous(let documentIDs):
            ambiguousMarkdownLinkRequest = AmbiguousMarkdownLinkRequest(
                documentIDs: documentIDs,
                normalizedFragment: rawFragment.map(MarkdownHeadingFragment.normalized),
                rawFragment: rawFragment,
                preferredMode: preferredMode
            )
        case .missing:
            guard let currentLink = currentWikilink(
                matching: link,
                sourceDocumentID: sourceDocumentID
            ),
                  let targetURL = MarkdownWorkspaceLinkResolver().missingWikilinkCreationURL(
                      currentLink,
                      sourceDocument: sourceDocument,
                      workspaceRootURL: workspaceURL,
                      documents: store.documents
                  )
            else {
                store.errorMessage = "No workspace document matches this link."
                return
            }
            missingWikilinkCreationRequest = MissingWikilinkCreationRequest(
                sourceDocumentID: sourceDocumentID,
                destination: currentLink.destination,
                targetURL: targetURL,
                relativePath: WorkspaceDocumentSupport.relativePath(for: targetURL, in: workspaceURL)
            )
        case .invalid:
            store.errorMessage = "This link is not a safe workspace or web destination."
        }
    }

    private func createMissingWikilink(_ request: MissingWikilinkCreationRequest) {
        missingWikilinkCreationRequest = nil
        guard let workspaceURL = store.workspaceURL,
              store.selectedDocumentID == request.sourceDocumentID,
              let sourceDocument = store.document(id: request.sourceDocumentID),
              let link = MarkdownWorkspaceLinkParser().links(in: store.documentText).first(where: {
                  $0.kind == .wikilink && $0.destination == request.destination
              }),
              let currentTarget = MarkdownWorkspaceLinkResolver().missingWikilinkCreationURL(
                  link,
                  sourceDocument: sourceDocument,
                  workspaceRootURL: workspaceURL,
                  documents: store.documents
              ),
              currentTarget.standardizedFileURL == request.targetURL.standardizedFileURL
        else {
            store.errorMessage = "The link target changed before the note could be created."
            return
        }
        store.createMarkdownFile(at: currentTarget)
    }

    private func currentWikilink(
        matching link: MarkdownWorkspaceLink,
        sourceDocumentID: String
    ) -> MarkdownWorkspaceLink? {
        guard store.selectedDocumentID == sourceDocumentID else { return nil }
        return MarkdownWorkspaceLinkParser().links(in: store.documentText).first {
            $0.kind == .wikilink && $0.destination == link.destination
        }
    }

    private func openResolvedMarkdownDocument(
        documentID: String,
        normalizedFragment: String?,
        rawFragment: String?,
        preferredMode: EditorMode
    ) {
        guard let document = store.document(id: documentID) else {
            store.errorMessage = "The linked document is no longer available."
            return
        }
        openDocumentTab(id: documentID)

        if document.kind == .pdf, let rawFragment {
            guard let pageNumber = pdfPageNumber(from: rawFragment) else {
                if rawFragment.hasPrefix("page=") {
                    store.errorMessage = "The PDF page link is not valid."
                }
                return
            }
            pdfPageNavigationSerial &+= 1
            pendingPDFPageNavigationRequest = PDFPageNavigationRequest(
                serial: pdfPageNavigationSerial,
                documentID: documentID,
                pageNumber: pageNumber
            )
            return
        }

        guard document.kind == .markdown, let normalizedFragment else { return }
        editorMode = preferredMode
        deferredWorkspaceHeadingJump = DeferredWorkspaceHeadingJump(
            documentID: documentID,
            normalizedFragment: normalizedFragment,
            preferredMode: preferredMode
        )
        fulfillDeferredWorkspaceHeadingJump()
    }

    private func fulfillDeferredWorkspaceHeadingJump() {
        guard let jump = deferredWorkspaceHeadingJump,
              store.selectedDocumentID == jump.documentID,
              !store.isDocumentLoading
        else { return }
        deferredWorkspaceHeadingJump = nil
        guard let location = MarkdownHeadingFragment.sourceLocation(
            for: jump.normalizedFragment,
            in: store.documentText
        ) else {
            store.errorMessage = "The linked heading no longer exists in this document."
            return
        }
        if jump.preferredMode == .preview {
            pendingPreviewLocation = location
        } else {
            pendingSourceLocation = location
        }
    }

    private func handleMarkdownTaskRequest(_ request: MarkdownPreviewTaskRequest) {
        guard request.identity.documentID == store.selectedDocumentID,
              let replacement = MarkdownTaskSourceMutation.replacement(
                in: store.documentText,
                sourceLine: request.sourceLine,
                expectedChecked: request.expectedChecked,
                desiredChecked: request.desiredChecked
              ),
              let undoMutation = store.applyTextMutation(
                documentID: request.identity.documentID,
                range: replacement.range.nsRange,
                expectedText: replacement.expectedText,
                replacement: replacement.replacementText
              )
        else {
            store.errorMessage = "The task changed before it could be updated."
            return
        }
        WorkspaceTextMutationUndo.register(
            undoMutation,
            store: store,
            undoManager: NSApp.keyWindow?.undoManager,
            actionName: "Toggle Task"
        )
    }

    private func handleMarkdownImagePaste(_ request: MarkdownImagePasteRequest) {
        guard request.documentID == store.selectedDocumentID,
              request.sourceText == store.documentText,
              let pngData = WorkspacePasteboardImportService.pngData(for: request.image)
        else {
            store.errorMessage = "The image or insertion point is no longer available."
            return
        }
        store.createMarkdownImageAsset(
            pngData: pngData,
            documentID: request.documentID
        ) { asset in
            request.insertMarkdown(asset.markdown)
        }
    }

    private func handleMarkdownFileDrop(_ request: MarkdownFileDropRequest) {
        guard request.documentID == store.selectedDocumentID,
              request.sourceText == store.documentText,
              let workspaceURL = store.workspaceURL,
              let document = store.document(id: request.documentID),
              document.kind == .markdown
        else {
            store.errorMessage = "The files or insertion point are no longer available."
            return
        }

        do {
            let plan = try MarkdownImageAssetService.planFileDrop(
                request.urls,
                workspaceURL: workspaceURL,
                markdownDocumentURL: document.url
            )
            let pending = PendingMarkdownFileDropConfirmation(request: request, plan: plan)
            if plan.requiresImportConfirmation {
                pendingMarkdownFileDropConfirmation = pending
            } else {
                commitMarkdownFileDrop(pending)
            }
        } catch {
            store.errorMessage = "Could not insert the files: \(error.localizedDescription)"
        }
    }

    private func commitMarkdownFileDrop(_ pending: PendingMarkdownFileDropConfirmation) {
        pendingMarkdownFileDropConfirmation = nil
        store.createMarkdownFileDropAssets(
            plan: pending.plan,
            documentID: pending.request.documentID
        ) { result in
            pending.request.insertMarkdown(result.markdown)
        }
    }

    private var commandActions: MonknotCommandActions {
        MonknotCommandActions(
            newMarkdown: createMarkdownFile,
            newDailyNote: { store.createDailyNote() },
            newFile: { requestSidebarNewItem(.file) },
            newFolder: { requestSidebarNewItem(.folder) },
            canCreateItems: canEditWorkspace,
            openFolder: openFolderPanel,
            workspaceNames: workspaceLibrary.entries.map(\.displayName),
            switchWorkspaceAtIndex: { index in
                guard workspaceLibrary.entries.indices.contains(index) else { return }
                requestWorkspaceSwitch(workspaceLibrary.entries[index])
            },
            exportPDF: { exportSelectedMarkdownPDF() },
            canExportPDF: store.selectedDocument?.capabilities.canExportPDF == true,
            exportPDFAnnotationsMarkdown: {
                if let document = store.selectedDocument {
                    if document.kind == .pdf {
                        commitActiveFreeTextEdit(for: document.id)
                    }
                    store.exportPDFAnnotationsToMarkdown(for: document)
                }
            },
            canExportPDFAnnotationsMarkdown: store.selectedDocument?.kind == .pdf,
            exportAllPDFAnnotationsMarkdown: {
                if let document = store.selectedDocument, document.kind == .pdf {
                    commitActiveFreeTextEdit(for: document.id)
                }
                store.exportAllPDFAnnotationsToMarkdown()
            },
            canExportAllPDFAnnotationsMarkdown: !store.isBusy
                && store.hasPDFDocuments
                && store.activeWritingToolsDocumentID == nil,
            exportAnnotatedPDFCopy: {
                if let document = store.selectedDocument {
                    if document.kind == .pdf {
                        commitActiveFreeTextEdit(for: document.id)
                    }
                    store.exportAnnotatedPDFCopy(for: document)
                }
            },
            canExportAnnotatedPDFCopy: store.selectedDocument?.kind == .pdf,
            saveDocument: saveSelectedDocument,
            saveAllDocuments: saveAllDocuments,
            canSaveAllDocuments: canSaveAllDocuments,
            undoPDFAnnotation: { pdfUndoCommandSerial &+= 1 },
            canUndoPDFAnnotation: isPDFViewerDocumentSelected && canUndoPDFAnnotation,
            redoPDFAnnotation: { pdfRedoCommandSerial &+= 1 },
            canRedoPDFAnnotation: isPDFViewerDocumentSelected && canRedoPDFAnnotation,
            isPDFDocumentActive: isPDFViewerDocumentSelected,
            cut: { _ = cutFromCommand() },
            copy: { _ = copyFromCommand() },
            copyRenderedMarkdown: {
                _ = MonknotNativeMarkdownCommand.copyRenderedSelection()
            },
            canCopyRenderedMarkdown: canCopyRenderedMarkdown,
            paste: { _ = pasteFromCommand() },
            selectAll: { selectAllFromCommand() },
            refreshWorkspace: { store.refresh() },
            navigateBack: navigateBack,
            canNavigateBack: canNavigateBack,
            navigateForward: navigateForward,
            canNavigateForward: canNavigateForward,
            closeTab: { closeActiveTab() },
            canCloseTab: canActOnSelectedTab,
            reopenClosedTab: reopenClosedTab,
            canReopenClosedTab: canReopenClosedTab,
            togglePinTab: { toggleActiveTabPin() },
            canTogglePinTab: canActOnSelectedTab,
            zoomIn: { adjustZoom(by: WorkspaceZoomPolicy.step) },
            zoomOut: { adjustZoom(by: -WorkspaceZoomPolicy.step) },
            resetZoom: { zoomScale = WorkspaceZoomPolicy.defaultValue },
            showFind: { showDocumentSearch() },
            canShowFind: canShowDocumentSearch,
            showWorkspaceSearch: { showWorkspaceSearch() },
            showQuickOpen: { showQuickOpen() },
            canShowQuickOpen: canEditWorkspace,
            showGoToLine: showGoToLine,
            canShowGoToLine: canShowGoToLine,
            toggleLinkInspection: toggleLinkInspection,
            canInspectLinks: canInspectLinks,
            findNext: { findInFocusedSearch(previous: false) },
            findPrevious: { findInFocusedSearch(previous: true) },
            isSearchCaseSensitive: searchOptions.isCaseSensitive,
            setSearchCaseSensitive: { searchOptions.isCaseSensitive = $0 },
            isSearchWholeWord: searchOptions.isWholeWord,
            setSearchWholeWord: { searchOptions.isWholeWord = $0 },
            canConfigureSearch: documentSearch.isPresented || workspaceSearch.isPresented,
            toggleTerminal: { toggleTerminalDrawer(animated: true) },
            toggleTerminalFullscreen: { toggleTerminalFullscreen(animated: true) },
            canToggleTerminalFullscreen: isTerminalVisible,
            toggleSidebar: { toggleSidebar(animated: true) },
            toggleSplitView: { toggleMarkdownSplitView() },
            canToggleSplitView: canToggleMarkdownSplitView,
            togglePDFNavigator: {
                pdfNavigatorToggleCommandSerial &+= 1
            },
            canTogglePDFNavigator: store.selectedDocument?.kind == .pdf,
            copyPDFLinkedExcerpt: {
                if let pdfSelectionSnapshot,
                   pdfSelectionSnapshot.documentID == store.selectedDocumentID {
                    copyPDFLinkedExcerpt(pdfSelectionSnapshot)
                }
            },
            canCopyPDFLinkedExcerpt: store.selectedDocument?.kind == .pdf
                && pdfSelectionSnapshot?.documentID == store.selectedDocumentID,
            showKeyboardShortcutsHelp: {
                dismissGoToLine(restoreFocus: false)
                dismissPalettes()
                isKeyboardShortcutsHelpPresented = true
            },
            undoWorkspaceReplace: { store.undoLastWorkspaceReplace() },
            canUndoWorkspaceReplace: canUndoWorkspaceReplace,
            undoFileOperation: { store.undoFileOperation() },
            redoFileOperation: { store.redoFileOperation() },
            fileOperationUndoActionName: store.canUndoFileOperation ? store.fileOperationUndo.undoActionName : nil,
            fileOperationRedoActionName: store.canRedoFileOperation ? store.fileOperationUndo.redoActionName : nil,
            fileOperationUndoPrecedesWorkspaceReplace: store.fileOperationUndo.undoPrecedesWorkspaceReplace
        )
    }

    /// The workspace accepts new items and Quick Open: one is open and no operation runs.
    private var canEditWorkspace: Bool {
        store.workspaceURL != nil && !store.isBusy
    }

    private var canActOnSelectedTab: Bool {
        tabState.selectedDocumentID != nil && !store.isBusy
    }

    private var isPDFViewerDocumentSelected: Bool {
        store.selectedDocument?.kind.opensInPDFViewer == true
    }

    private var canUndoWorkspaceReplace: Bool {
        store.canUndoWorkspaceReplace && !store.isBusy
    }

    /// Where ⌘Z (or ⇧⌘Z) goes now, as the Edit menu decides it.
    private func undoCommandDestination(redo: Bool) -> MonknotUndoCommandDestination {
        monknotUndoCommandDestination(
            isPDFDocumentActive: isPDFViewerDocumentSelected,
            hasNativeEditingFocus: MonknotNativePasteboardCommand.hasNativeEditingFocus,
            terminalHasFocus: MonknotNativeUndoCommand.terminalHasFocus,
            documentViewHasFocus: MonknotNativeUndoCommand.documentViewHasFocus,
            canPerformNative: redo ? MonknotNativeUndoCommand.canRedo : MonknotNativeUndoCommand.canUndo,
            canPerformWorkspaceReplace: !redo && canUndoWorkspaceReplace,
            canPerformFileOperation: redo ? store.canRedoFileOperation : store.canUndoFileOperation,
            fileOperationIsNewer: !redo && store.fileOperationUndo.undoPrecedesWorkspaceReplace,
            canPerformPDF: isPDFViewerDocumentSelected && (redo ? canRedoPDFAnnotation : canUndoPDFAnnotation)
        )
    }

    private var canToggleMarkdownSplitView: Bool {
        guard !store.isBusy else { return false }
        return supportsSplitView(store.selectedDocument)
    }

    /// The command copies the focused text view's live selection, so enablement only needs to
    /// know one exists.
    private var canCopyRenderedMarkdown: Bool {
        hasMarkdownEditorSelection && MonknotNativeMarkdownCommand.canCopyRenderedSelection
    }

    private func supportsSplitView(_ document: WorkspaceDocument?) -> Bool {
        guard let document else { return false }
        return document.hasPreviewMode
    }

    private func toggleMarkdownSplitView() {
        guard canToggleMarkdownSplitView else { return }
        setMarkdownSplitViewEnabled(!isMarkdownSplitViewEnabled)
    }

    private func setMarkdownSplitViewEnabled(_ isEnabled: Bool) {
        guard isEnabled != isMarkdownSplitViewEnabled else { return }
        guard store.activeWritingToolsDocumentID == nil else {
            store.errorMessage = "Finish Writing Tools before changing editor views."
            return
        }
        isMarkdownSplitViewEnabled = isEnabled
    }

    private var canInspectLinks: Bool {
        store.workspaceURL != nil
            && store.selectedDocument?.kind == .markdown
            && !store.isBusy
            && !store.isDocumentLoading
    }

    private var linkInspectionTextSnapshot: [String: String] {
        var texts = store.dirtyTextByDocumentID
        if let documentID = store.selectedDocumentID {
            texts[documentID] = store.documentText
        }
        return texts
    }

    private func toggleLinkInspection() {
        if linkInspection.isPresented {
            linkInspection.dismiss()
            return
        }
        guard canInspectLinks,
              let document = store.selectedDocument,
              let workspaceURL = store.workspaceURL
        else { return }
        linkInspection.present(
            document: document,
            workspaceRootURL: workspaceURL,
            documents: store.documents,
            textByDocumentID: linkInspectionTextSnapshot
        )
    }

    private func refreshLinkInspection(debounce: Bool = true) {
        guard linkInspection.isPresented,
              let document = store.selectedDocument,
              document.kind == .markdown,
              let workspaceURL = store.workspaceURL
        else { return }
        linkInspection.refresh(
            document: document,
            workspaceRootURL: workspaceURL,
            documents: store.documents,
            textByDocumentID: linkInspectionTextSnapshot,
            debounce: debounce
        )
    }

    private func openLinkInspectionSource(
        documentID: String,
        location: MarkdownSourceLocation
    ) {
        linkInspection.dismiss()
        editorMode = .source
        deferredWorkspaceSourceJump = DeferredWorkspaceSourceJump(
            documentID: documentID,
            location: location
        )
        openDocumentTab(id: documentID)
        fulfillDeferredWorkspaceSourceJump()
    }

    private func openLinkInspectionTarget(documentID: String) {
        linkInspection.dismiss()
        openDocumentTab(id: documentID)
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        captureSearchFocusRestorationTargets()
        guard let shortcutEvent = event.monknotKeyboardShortcutEvent,
              let action = MonknotKeyboardShortcutRouter.action(
                for: shortcutEvent,
                context: keyboardShortcutContext
              )
        else {
            return false
        }

        // ⌘Z and ⇧⌘Z go where the Edit menu sends them: focused text keeps its own undo (a
        // workspace Replace All is undone from it too once the text has nothing left to undo), the
        // terminal keeps them to itself, and the sidebar's moves and copies are undone from the
        // sidebar or with nothing focused.
        if action == .undoWorkspaceReplace || action == .undoPDFAnnotation || action == .redoPDFAnnotation {
            let isRedo = action == .redoPDFAnnotation
            switch undoCommandDestination(redo: isRedo) {
            case .native, .unavailable:
                return false
            case .fileOperation:
                if isRedo {
                    store.redoFileOperation()
                } else {
                    store.undoFileOperation()
                }
                return true
            case .workspaceReplace:
                store.undoLastWorkspaceReplace()
                return true
            case .pdf:
                break
            }
        }

        // ↑/↓ choose an input-method candidate while the search field is composing.
        if action == .selectPreviousPickerResult || action == .selectNextPickerResult,
           (event.window?.firstResponder as? NSTextView)?.hasMarkedText() == true {
            return false
        }

        if (action == .undoPDFAnnotation || action == .redoPDFAnnotation),
           let documentID = store.selectedDocumentID,
           pdfViewportCaptureBridge.hasActiveFreeTextEditor(documentID: documentID) {
            return false
        }

        return performKeyboardShortcutAction(action)
    }

    private func cutFromCommand() -> Bool {
        performClipboardCommand(
            native: MonknotNativePasteboardCommand.performCutIfAvailable,
            inFocusedDocument: #selector(NSText.cut(_:))
        ) {
            putSidebarSelectionOnPasteboard(cutting: true)
        }
    }

    private func copyFromCommand() -> Bool {
        performClipboardCommand(
            native: MonknotNativePasteboardCommand.performCopyIfAvailable,
            inFocusedDocument: #selector(NSText.copy(_:))
        ) {
            putSidebarSelectionOnPasteboard(cutting: false)
        }
    }

    private func pasteFromCommand() -> Bool {
        performClipboardCommand(
            native: MonknotNativePasteboardCommand.performPasteIfAvailable,
            inFocusedDocument: #selector(NSText.paste(_:))
        ) {
            store.pasteFromPasteboard(into: store.sidebarTargetFolderURL)
        }
    }

    /// Focused text takes the command, then a focused document view; only with neither does it act
    /// on workspace files. True when something took it.
    private func performClipboardCommand(
        native: () -> Bool,
        inFocusedDocument action: Selector,
        onWorkspace: () -> Bool
    ) -> Bool {
        if native() || MonknotNativePasteboardCommand.hasNativeEditingFocus {
            return true
        }
        if documentViewOwnsFocus {
            return performInFocusedDocument(action)
        }
        return onWorkspace()
    }

    /// New Markdown goes into the sidebar's target folder: the selected folder, or the selected
    /// document's folder.
    private func createMarkdownFile() {
        store.createMarkdownFile(in: store.sidebarTargetFolderURL)
    }

    /// New File and New Folder ask for a name in the sidebar, which shows first if it is hidden.
    private func requestSidebarNewItem(_ request: SidebarNewItemRequest) {
        guard canEditWorkspace else { return }
        requestSidebarPresentation(true, animated: true)
        sidebarNewItemRequest = request
    }

    private func selectAllFromCommand() {
        if MonknotNativePasteboardCommand.performSelectAllIfAvailable() {
            return
        }
        if documentViewOwnsFocus {
            _ = performInFocusedDocument(#selector(NSText.selectAll(_:)))
        } else if sidebarOwnsFocus {
            sidebarSelectAllRequest &+= 1
        }
    }

    /// The sidebar's tree (or another of its controls) has keyboard focus.
    private var sidebarOwnsFocus: Bool {
        TerminalFocusRestorer.firstResponder(in: responderWindow, isInside: .monknotSidebarFocusRegion)
    }

    /// A focused document (a PDF) takes the clipboard command or refuses it with the system beep;
    /// it never falls through to copying, moving or importing workspace files.
    private func performInFocusedDocument(_ action: Selector) -> Bool {
        if !NSApp.sendAction(action, to: nil, from: nil) {
            NSSound.beep()
        }
        return true
    }

    private func putSidebarSelectionOnPasteboard(cutting: Bool) -> Bool {
        let urls = store.sidebarSelectionURLs
        guard !urls.isEmpty, !store.isBusy else { return false }
        store.putItemsOnPasteboard(at: urls, cutting: cutting)
        return true
    }

    private var keyboardShortcutContext: MonknotKeyboardShortcutContext {
        let selectedDocument = store.selectedDocument
        return MonknotKeyboardShortcutContext(
            hasWorkspace: store.workspaceURL != nil,
            hasSelectedDocument: selectedDocument != nil,
            selectedDocumentKind: selectedDocument?.kind,
            canCloseTab: canActOnSelectedTab,
            canReopenClosedTab: canReopenClosedTab,
            canTogglePinTab: canActOnSelectedTab,
            canExportPDF: selectedDocument?.capabilities.canExportPDF == true,
            canUndoPDFAnnotation: isPDFViewerDocumentSelected && canUndoPDFAnnotation,
            canRedoPDFAnnotation: isPDFViewerDocumentSelected && canRedoPDFAnnotation,
            isDocumentSearchPresented: documentSearch.isPresented,
            isQuickOpenPresented: quickOpen.isPresented,
            isKeyboardShortcutsHelpPresented: isKeyboardShortcutsHelpPresented,
            isWorkspaceSearchPresented: workspaceSearch.isPresented,
            isWorkspaceSearchFocused: workspaceSearchOwnsFocus,
            isSymbolQuickOpenPresented: symbolQuickOpen.isPresented,
            isLinkInspectionPresented: linkInspection.isPresented,
            hasMarkdownOutline: store.selectedDocument?.kind == .markdown && !outlineStore.items.isEmpty,
            canToggleSplitView: canToggleMarkdownSplitView,
            canInspectLinks: canInspectLinks,
            canUndoWorkspaceReplace: canUndoWorkspaceReplace,
            canToggleTerminalFullscreen: isTerminalVisible,
            isBusy: store.isBusy
        )
    }

    /// Performs the shortcut's action. False, from a clipboard shortcut with nothing to act on,
    /// lets the key go on to the focused view.
    private func performKeyboardShortcutAction(_ action: MonknotKeyboardShortcutAction) -> Bool {
        switch action {
        case .newMarkdown:
            createMarkdownFile()
        case .newDailyNote:
            store.createDailyNote()
        case .openFolder:
            openFolderPanel()
        case .saveDocument:
            saveSelectedDocument()
        case .cutDocument:
            return cutFromCommand()
        case .copyDocument:
            return copyFromCommand()
        case .refreshWorkspace:
            store.refresh()
        case .closeTab:
            closeActiveTab()
        case .reopenClosedTab:
            reopenClosedTab()
        case .togglePinTab:
            toggleActiveTabPin()
        case .exportPDF:
            exportSelectedMarkdownPDF()
        case .showWorkspaceSearch:
            showWorkspaceSearch()
        case .showDocumentSearch:
            showDocumentSearch()
        case .findNext:
            navigateDocumentSearch(previous: false)
        case .findPrevious:
            navigateDocumentSearch(previous: true)
        case .zoomIn:
            adjustZoom(by: WorkspaceZoomPolicy.step)
        case .zoomOut:
            adjustZoom(by: -WorkspaceZoomPolicy.step)
        case .resetZoom:
            zoomScale = WorkspaceZoomPolicy.defaultValue
        case .importPasteboard:
            return pasteFromCommand()
        case .toggleTerminal:
            toggleTerminalDrawer(animated: true)
        case .toggleTerminalFullscreen:
            toggleTerminalFullscreen(animated: true)
        case .toggleSidebar:
            toggleSidebar(animated: true)
        case .undoPDFAnnotation:
            pdfUndoCommandSerial &+= 1
        case .redoPDFAnnotation:
            pdfRedoCommandSerial &+= 1
        case .showQuickOpen:
            showQuickOpen()
        case .dismissQuickOpen:
            dismissQuickOpen(restoreFocus: true)
        case .showGoToSymbol:
            showGoToSymbol()
        case .dismissGoToSymbol:
            dismissGoToSymbol(restoreFocus: true)
        case .selectPreviousPickerResult:
            movePickerSelection(by: -1)
        case .selectNextPickerResult:
            movePickerSelection(by: 1)
        case .workspaceSearchNext:
            workspaceSearch.selectNextResult()
        case .workspaceSearchPrevious:
            workspaceSearch.selectPreviousResult()
        case .dismissKeyboardShortcutsHelp:
            isKeyboardShortcutsHelpPresented = false
        case .toggleSplitView:
            toggleMarkdownSplitView()
        case .toggleLinkInspection:
            toggleLinkInspection()
        case .undoWorkspaceReplace:
            store.undoLastWorkspaceReplace()
        }
        return true
    }

    private func resetPDFAnnotationShortcutState() {
        canUndoPDFAnnotation = false
        canRedoPDFAnnotation = false
    }

    private func updatePDFAnnotationShortcutState(canUndo: Bool, canRedo: Bool) {
        if canUndoPDFAnnotation != canUndo {
            canUndoPDFAnnotation = canUndo
        }
        if canRedoPDFAnnotation != canRedo {
            canRedoPDFAnnotation = canRedo
        }
    }

    private func showQuickOpen() {
        guard canEditWorkspace else { return }
        isKeyboardShortcutsHelpPresented = false
        dismissGoToLine(restoreFocus: false)
        symbolQuickOpen.dismiss()
        dismissWorkspaceSearch(restoreFocus: false)
        paletteFocusRestorer.capture(from: responderWindow)
        quickOpen.present(documents: store.documents)
    }

    private func showGoToSymbol() {
        guard store.selectedDocument?.kind == .markdown, !outlineStore.items.isEmpty else { return }
        isKeyboardShortcutsHelpPresented = false
        dismissGoToLine(restoreFocus: false)
        quickOpen.dismiss()
        dismissWorkspaceSearch(restoreFocus: false)
        paletteFocusRestorer.capture(from: responderWindow)
        symbolQuickOpen.present(items: outlineStore.items)
    }

    private func dismissQuickOpen(restoreFocus: Bool) {
        guard quickOpen.isPresented else { return }
        quickOpen.dismiss()
        paletteFocusRestorer.finish(restoringFocus: restoreFocus, fallbackFrom: responderWindow)
    }

    private func dismissGoToSymbol(restoreFocus: Bool) {
        guard symbolQuickOpen.isPresented else { return }
        symbolQuickOpen.dismiss()
        paletteFocusRestorer.finish(restoringFocus: restoreFocus, fallbackFrom: responderWindow)
    }

    /// Another surface is taking focus; a palette left open behind it would
    /// keep claiming ↑/↓ and Escape.
    private func dismissPalettes() {
        dismissQuickOpen(restoreFocus: false)
        dismissGoToSymbol(restoreFocus: false)
    }

    private func movePickerSelection(by offset: Int) {
        if quickOpen.isPresented {
            quickOpen.moveSelection(by: offset)
        } else if symbolQuickOpen.isPresented {
            symbolQuickOpen.moveSelection(by: offset)
        }
    }

    private func showGoToLine() {
        guard canShowGoToLine else { return }
        isKeyboardShortcutsHelpPresented = false
        dismissPalettes()
        dismissWorkspaceSearch(restoreFocus: false)
        goToLineFocusRestorer.capture(from: NSApp.keyWindow)
        isGoToLinePresented = true
    }

    private func dismissGoToLine(restoreFocus: Bool) {
        guard isGoToLinePresented else { return }
        isGoToLinePresented = false
        goToLineFocusRestorer.finish(restoringFocus: restoreFocus, fallbackFrom: NSApp.keyWindow)
    }

    private var canShowGoToLine: Bool {
        store.selectedDocument?.capabilities.canEditText == true
            && !store.isBusy
            && !store.isDocumentLoading
    }

    private func goToLine(_ input: String) -> String? {
        switch MarkdownSourceLocationInputParser.parse(input, in: store.documentText) {
        case let .success(location):
            isGoToLinePresented = false
            goToLineFocusRestorer.discard()
            editorMode = .source
            pendingSourceLocation = location
            return nil
        case .failure(.invalidFormat):
            return "Enter a line or line:column. Numbers start at 1."
        case let .failure(.lineOutOfRange(maximum)):
            return "Line must be between 1 and \(maximum)."
        case let .failure(.columnOutOfRange(maximum)):
            return "Column must be between 1 and \(maximum)."
        }
    }

    private func showDocumentSearch() {
        guard canShowDocumentSearch else { return }
        dismissGoToLine(restoreFocus: false)
        dismissPalettes()
        searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        documentSearch.present()
    }

    private func dismissDocumentSearch(restoreFocus: Bool) {
        guard documentSearch.isPresented else { return }
        if restoreFocus {
            searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        }
        documentSearch.dismiss()
        if restoreFocus {
            searchFocusRestorer.restore(fallbackFrom: responderWindow)
        } else if !workspaceSearch.isPresented {
            searchFocusRestorer.discard()
        }
    }

    private var canShowDocumentSearch: Bool {
        guard let document = store.selectedDocument, !store.isBusy else { return false }
        return document.capabilities.canSearchText ||
            document.capabilities.canPreviewHTML ||
            document.capabilities.canSearchPDF
    }

    private func showWorkspaceSearch() {
        guard store.workspaceURL != nil else { return }
        dismissGoToLine(restoreFocus: false)
        dismissPalettes()
        searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        requestSidebarPresentation(true, animated: false)
        workspaceSearch.present(
            options: searchOptions,
            documents: store.documents,
            dirtyTextByDocumentID: store.dirtyTextByDocumentID,
            dirtyPDFDataByDocumentID: store.dirtyPDFDataByDocumentID
        )
    }

    private func dismissWorkspaceSearch(restoreFocus: Bool) {
        guard workspaceSearch.isPresented else { return }
        if restoreFocus {
            searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        }
        workspaceSearch.dismiss()
        if restoreFocus {
            searchFocusRestorer.restore(fallbackFrom: responderWindow)
        } else if !documentSearch.isPresented {
            searchFocusRestorer.discard()
        }
    }

    /// The main window, else the key window as the Edit menu reads it, which a test points at its own
    /// window since a test process is never the active app.
    private var responderWindow: NSWindow? {
        NSApp.mainWindow ?? MonknotKeyFocus.window()
    }

    private var workspaceSearchOwnsFocus: Bool {
        workspaceSearch.isPresented
            && TerminalFocusRestorer.firstResponder(
                in: responderWindow,
                isInside: .monknotSidebarFocusRegion
            )
    }

    /// A focused document view that is not a text view (the PDF view) handles Cut, Copy and
    /// Paste itself. Files are cut, copied and pasted only from the sidebar or when nothing has
    /// focus: Cut and Copy take the sidebar's selection, and Paste goes into its target folder.
    private var documentViewOwnsFocus: Bool {
        TerminalFocusRestorer.firstResponder(in: responderWindow, isInside: .monknotDocumentFocusTarget)
    }

    private var terminalPanelOwnsFocus: Bool {
        TerminalFocusRestorer.firstResponder(
            in: responderWindow,
            isInside: .monknotTerminalFocusRegion
        )
    }

    private func captureSearchFocusRestorationTargets() {
        if workspaceSearch.isPresented || documentSearch.isPresented {
            searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        }
    }

    private func searchFieldFocusChanged(_ isFocused: Bool) {
        guard !isFocused else { return }
        DispatchQueue.main.async {
            captureSearchFocusRestorationTargets()
        }
    }

    private func findInFocusedSearch(previous: Bool) {
        if workspaceSearchOwnsFocus {
            if previous {
                workspaceSearch.selectPreviousResult()
            } else {
                workspaceSearch.selectNextResult()
            }
            return
        }
        navigateDocumentSearch(previous: previous)
    }

    private func navigateDocumentSearch(previous: Bool) {
        guard canShowDocumentSearch else { return }
        if !documentSearch.isPresented {
            searchFocusRestorer.capturePrimaryInput(from: responderWindow)
        }
        if previous {
            documentSearch.findPrevious()
        } else {
            documentSearch.findNext()
        }
    }

    private func openWorkspaceSearchResult(_ result: WorkspaceSearchResult) {
        let query = workspaceSearch.query

        if result.kind == .text || result.kind == .pdf {
            documentSearch.present()
            documentSearch.setQuery(query)
        }

        if result.kind == .text {
            editorMode = .source
        }

        openDocumentTab(id: result.documentID)
        if result.kind == .text {
            deferredWorkspaceSourceJump = DeferredWorkspaceSourceJump(
                documentID: result.documentID,
                location: MarkdownSourceLocation(line: result.line, offset: result.column)
            )
            fulfillDeferredWorkspaceSourceJump()
        } else if result.kind == .pdf {
            pendingPDFSearchTarget = result.pdfTarget
        }
    }

    private func copyPDFLinkedExcerpt(_ selection: PDFSelectionSnapshot) {
        cancelPDFExcerptCopy()

        guard let workspaceURL = store.workspaceURL?.standardizedFileURL,
              store.selectedDocumentID == selection.documentID,
              let sourceDocument = store.document(id: selection.documentID),
              sourceDocument.kind == .pdf,
              selection.contentVersion == store.pdfContentVersion(for: selection.documentID)
        else {
            store.errorMessage = "The PDF source or selection is no longer available. Select the text again and retry."
            return
        }

        let sourceURL = sourceDocument.url.standardizedFileURL
        let sourceRelativePath = sourceDocument.relativePath
        let dirtyPDFData = store.dirtyPDFData(for: sourceDocument.id)
        let dirtyPDFEditVersion = store.dirtyPDFEditVersion(for: sourceDocument.id)
        guard (dirtyPDFData == nil) == (dirtyPDFEditVersion == nil),
              let sourceRevision = PDFLinkedExcerptSourceRevision.capture(
                sourceURL: sourceURL,
                workspaceURL: workspaceURL,
                expectedRelativePath: sourceRelativePath,
                dirtyEditVersion: dirtyPDFEditVersion
              )
        else {
            store.errorMessage = "The PDF source or selection is no longer available. Select the text again and retry."
            return
        }

        pdfExcerptCopyTask = Task { @MainActor in
            let validationTask = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                let data: Data
                if let dirtyPDFData {
                    data = dirtyPDFData
                } else {
                    do {
                        data = try Data(contentsOf: sourceURL, options: [.mappedIfSafe])
                    } catch {
                        throw PDFLinkedExcerptSourceValidationError.unreadablePDF
                    }
                }
                try Task.checkCancellation()
                let markdown = try PDFLinkedExcerptFormatter().validatedMarkdown(
                    for: selection,
                    sourceRelativePath: sourceRelativePath,
                    pdfData: data
                )
                if dirtyPDFData == nil {
                    guard let currentData = try? Data(contentsOf: sourceURL, options: [.mappedIfSafe]),
                          currentData == data
                    else {
                        throw PDFLinkedExcerptSourceValidationError.selectionChanged
                    }
                }
                return markdown
            }

            let markdown: String
            do {
                markdown = try await withTaskCancellationHandler {
                    try await validationTask.value
                } onCancel: {
                    validationTask.cancel()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                pdfExcerptCopyTask = nil
                store.errorMessage = "The linked excerpt was not copied: \(error.localizedDescription)"
                return
            }

            guard !Task.isCancelled else { return }
            pdfExcerptCopyTask = nil
            let currentSourceDocument = store.document(id: selection.documentID)
            guard store.workspaceURL?.standardizedFileURL == workspaceURL,
                  store.selectedDocumentID == selection.documentID,
                  currentSourceDocument?.kind == .pdf,
                  currentSourceDocument?.url.standardizedFileURL == sourceURL,
                  currentSourceDocument?.relativePath == sourceRelativePath,
                  selection.contentVersion == store.pdfContentVersion(for: selection.documentID),
                  pdfSelectionSnapshot == selection
            else {
                store.errorMessage = "The PDF source or selection changed before the excerpt was copied. The clipboard was not changed."
                return
            }

            guard sourceRevision.stillMatches(
                sourceURL: sourceURL,
                workspaceURL: workspaceURL,
                expectedRelativePath: sourceRelativePath,
                dirtyEditVersion: store.dirtyPDFEditVersion(for: selection.documentID)
            ) else {
                store.errorMessage = "The PDF source or annotation edits changed before the excerpt was copied. The clipboard was not changed."
                return
            }

            do {
                try WorkspacePasteboardExportService.copyPlainText(markdown)
                showSuccessNotice("Copied linked excerpt")
            } catch {
                store.errorMessage = "Could not copy the linked excerpt: \(error.localizedDescription)"
            }
        }
    }

    private func updatePDFSelectionSnapshot(_ snapshot: PDFSelectionSnapshot?) {
        guard pdfSelectionSnapshot != snapshot else { return }
        cancelPDFExcerptCopy()
        pdfSelectionSnapshot = snapshot
    }

    private func cancelPDFExcerptCopy() {
        pdfExcerptCopyTask?.cancel()
        pdfExcerptCopyTask = nil
    }

    private func fulfillDeferredWorkspaceSourceJump() {
        guard let deferredWorkspaceSourceJump else { return }
        guard store.selectedDocumentID == deferredWorkspaceSourceJump.documentID else { return }
        guard !store.isDocumentLoading else { return }

        self.deferredWorkspaceSourceJump = nil
        guard let location = MarkdownSourceLocationValidator.validated(
            deferredWorkspaceSourceJump.location,
            in: store.documentText
        ) else {
            store.errorMessage = "The requested line or column no longer exists in this document."
            return
        }
        pendingSourceLocation = location
    }

    private func openOutlineItem(_ item: MarkdownOutlineItem) {
        if editorMode == .preview {
            pendingPreviewLocation = item.location
        } else {
            editorMode = .source
            pendingSourceLocation = item.location
        }
    }

    private func updateOutline() {
        outlineStore.update(
            markdown: store.documentText,
            isMarkdown: store.selectedDocument?.kind == .markdown && !store.isDocumentLoading,
            documentID: store.selectedDocumentID
        )
    }

    private func toggleTerminalDrawer(animated: Bool) {
        setTerminalDrawerPresented(!isTerminalVisible, animated: animated)
    }

    private func toggleTerminalFullscreen(animated: Bool) {
        guard isTerminalVisible else { return }
        // The same transition as a pane opening or closing (design.md §11).
        updateChromeState(animated: animated) {
            isTerminalFullscreen.toggle()
        }
    }

    private func setTerminalDrawerPresented(_ isPresented: Bool, animated: Bool) {
        guard terminalPreferredVisible != isPresented || isTerminalVisible != isPresented else { return }
        let wasEffectivelyVisible = isTerminalVisible
        if isPresented {
            dismissPalettes()
            terminalFocusRestorer.capture(from: responderWindow)
        }
        let terminalOwnedFocus = terminalPanelOwnsFocus
        updateChromeState(animated: animated) {
            terminalPreferredVisible = isPresented
            // The button reflects the request at once; a pane that cannot open reports back.
            isTerminalVisible = isPresented
            if isPresented {
                terminalRevealRequest &+= 1
            } else {
                isTerminalFullscreen = false
            }
        }
        if !isPresented {
            if wasEffectivelyVisible, terminalOwnedFocus {
                terminalFocusRestorer.restore(fallbackFrom: responderWindow)
            } else {
                terminalFocusRestorer.discard()
            }
        }
    }

    private func handleNativeTerminalPresentationChange(
        _ isPresented: Bool,
        userInitiated: Bool
    ) {
        let updatesPreference = userInitiated && terminalPreferredVisible != isPresented
        let updatesEffectiveState = isTerminalVisible != isPresented
        guard updatesPreference || updatesEffectiveState else {
            if !userInitiated, !isPresented, terminalPreferredVisible {
                // A pane AppKit keeps closed cancels the focus capture without
                // moving keyboard focus.
                terminalFocusRestorer.discard()
            }
            return
        }

        if userInitiated, isPresented {
            terminalFocusRestorer.capture(from: responderWindow)
        }

        // A pane AppKit closes on its own, for a reveal that can't fit or a narrowing window,
        // takes focus back only if it had it.
        let shouldRestoreDocumentFocus = isTerminalVisible && !isPresented
            && (terminalPanelOwnsFocus
                || (userInitiated && !TerminalFocusRestorer.hasVisibleContentResponder(in: responderWindow)))
        updateChromeState(animated: false) {
            if userInitiated {
                terminalPreferredVisible = isPresented
            }
            if !isPresented {
                isTerminalFullscreen = false
            }
            isTerminalVisible = isPresented
        }
        if shouldRestoreDocumentFocus {
            terminalFocusRestorer.restore(fallbackFrom: responderWindow)
        } else if !isPresented {
            terminalFocusRestorer.discard()
        }
    }

    private func toggleSidebar(animated: Bool) {
        requestSidebarPresentation(!isSidebarVisible, animated: animated)
    }

    private func requestSidebarPresentation(_ isPresented: Bool, animated: Bool) {
        guard sidebarPreferredVisible != isPresented || isSidebarVisible != isPresented else { return }
        updateChromeState(animated: animated) {
            sidebarPreferredVisible = isPresented
            isSidebarVisible = isPresented
            if isPresented {
                sidebarRevealRequest &+= 1
            }
        }
    }

    private func handleNativeSidebarPresentationChange(
        _ isPresented: Bool,
        userInitiated: Bool
    ) {
        let updatesPreference = userInitiated && sidebarPreferredVisible != isPresented
        let updatesEffectiveState = isSidebarVisible != isPresented
        guard updatesPreference || updatesEffectiveState else { return }
        updateChromeState(animated: false) {
            if userInitiated {
                sidebarPreferredVisible = isPresented
            }
            isSidebarVisible = isPresented
        }
    }

    private func updateChromeState(animated: Bool, updates: () -> Void) {
        if animated, let animation = MonknotMotion.paneTransition(reduceMotion: reduceMotion) {
            withAnimation(animation, updates)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction, updates)
        }
    }

}

struct WindowNavigationControls: View {
    let navigateBack: () -> Void
    let navigateForward: () -> Void
    let canNavigateBack: Bool
    let canNavigateForward: Bool
    let theme: AppTheme
    let zoomScale: Double

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        // Two bar buttons, 2 apart (design.md §5.1).
        HStack(spacing: scaled(MonknotMetrics.barItemGapBase)) {
            MonknotIconButton(
                systemImage: MonknotWorkspaceIcons.back,
                label: "Back",
                theme: theme,
                zoomScale: zoomScale,
                isDisabled: !canNavigateBack,
                size: .regular,
                action: navigateBack
            )

            MonknotIconButton(
                systemImage: MonknotWorkspaceIcons.forward,
                label: "Forward",
                theme: theme,
                zoomScale: zoomScale,
                isDisabled: !canNavigateForward,
                size: .regular,
                action: navigateForward
            )
        }
        .frame(height: MonknotMetrics.chromeHeight(theme: theme, zoomScale: zoomScale))
        .fixedSize(horizontal: true, vertical: false)
    }
}

func shouldAcceptDocumentViewportUpdate(
    documentID: String,
    isCurrentWorkspaceDocument: Bool,
    removedDirtyDocumentIDs: Set<String>
) -> Bool {
    isCurrentWorkspaceDocument || removedDirtyDocumentIDs.contains(documentID)
}

func pdfPageNumber(from fragment: String) -> Int? {
    let expression = try? NSRegularExpression(pattern: #"^page=([1-9][0-9]*)$"#)
    let range = NSRange(location: 0, length: (fragment as NSString).length)
    guard let match = expression?.firstMatch(in: fragment, range: range),
          let valueRange = Range(match.range(at: 1), in: fragment),
          let page = Int(fragment[valueRange]),
          page > 0
    else { return nil }
    return page
}

@MainActor
enum WorkspaceTextMutationUndo {
    static func register(
        _ mutation: WorkspaceTextMutation,
        store: WorkspaceStore,
        undoManager: UndoManager?,
        actionName: String
    ) {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: store) { target in
            MainActor.assumeIsolated {
                guard let inverse = target.applyTextMutation(
                    documentID: mutation.documentID,
                    range: mutation.range,
                    expectedText: mutation.expectedText,
                    replacement: mutation.replacement
                ) else {
                    NSSound.beep()
                    return
                }
                register(
                    inverse,
                    store: target,
                    undoManager: undoManager,
                    actionName: actionName
                )
            }
        }
        undoManager.setActionName(actionName)
    }
}

private struct SuccessNotice: Identifiable, Equatable {
    let id = UUID()
    let message: String
    let revealURL: URL?
    let actionTitle: String?
}

private struct SuccessToast: View {
    let notice: SuccessNotice
    let theme: AppTheme
    let zoomScale: Double
    let showInFinder: () -> Void
    let performAction: () -> Void
    let dismiss: () -> Void

    private func scaled(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.scale(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        HStack(spacing: scaled(MonknotMetrics.rowGlyphGapBase)) {
            MonknotFileKindGlyph(systemImage: "checkmark", theme: theme, zoomScale: zoomScale)
                .foregroundStyle(Color(hex: theme.semanticColors.diffAdded))
                .accessibilityHidden(true)

            Text(notice.message)
                .font(MonknotTypography.rowTitle(theme: theme, zoomScale: zoomScale))
                .foregroundStyle(theme.foregroundColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: scaled(230), alignment: .leading)
                .accessibilityLabel(notice.message)

            if notice.revealURL != nil {
                MonknotActionButton(
                    title: "Show in Finder",
                    role: .quiet,
                    theme: theme,
                    zoomScale: zoomScale,
                    size: .bar,
                    action: showInFinder
                )
            }

            if let actionTitle = notice.actionTitle {
                MonknotActionButton(
                    title: actionTitle,
                    role: .quiet,
                    theme: theme,
                    zoomScale: zoomScale,
                    size: .bar,
                    action: performAction
                )
            }

            MonknotIconButton(
                systemImage: "xmark",
                label: "Dismiss notification",
                theme: theme,
                zoomScale: zoomScale,
                size: .small,
                focusRingPlacement: .contained,
                action: dismiss
            )
        }
        .padding(.leading, scaled(12))
        .padding(.trailing, scaled(8))
        .padding(.vertical, scaled(8))
        .monknotFloatingSurface(
            .e2,
            cornerRadius: theme.chromeRadius(MonknotMetrics.cardCornerRadius, zoomScale: zoomScale),
            fill: theme.elevatedSurfaceColor,
            theme: theme
        )
        .frame(maxWidth: scaled(420))
        .accessibilityElement(children: .contain)
    }
}

private struct DeferredWorkspaceSourceJump: Equatable {
    let documentID: String
    let location: MarkdownSourceLocation
}

private struct DeferredWorkspaceHeadingJump: Equatable {
    let documentID: String
    let normalizedFragment: String
    let preferredMode: EditorMode
}

private struct AmbiguousMarkdownLinkRequest: Equatable {
    let documentIDs: [String]
    let normalizedFragment: String?
    let rawFragment: String?
    let preferredMode: EditorMode
}

private struct MissingWikilinkCreationRequest: Equatable {
    let sourceDocumentID: String
    let destination: String
    let targetURL: URL
    let relativePath: String

    var fileName: String {
        targetURL.lastPathComponent
    }
}

private struct PendingMarkdownFileDropConfirmation {
    let request: MarkdownFileDropRequest
    let plan: MarkdownFileDropPlan

    var confirmationMessage: String {
        let names = plan.externalItemNames
        let preview = names.prefix(3).joined(separator: ", ")
        let remainder = names.count > 3 ? " and \(names.count - 3) more" : ""
        let noun = names.count == 1 ? "file" : "files"
        return "Copy \(names.count) \(noun) into this workspace and insert Markdown links?\n\(preview)\(remainder)"
    }
}

private struct AmbiguousMarkdownLinkPicker: View {
    let documents: [WorkspaceDocument]
    let theme: AppTheme
    let zoomScale: Double
    let close: () -> Void
    let open: (String) -> Void
    @FocusState private var focusedDocumentID: String?

    private func scaled(_ value: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(value, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        MonknotCommandOverlay(
            theme: theme,
            zoomScale: zoomScale,
            panelHeight: MonknotCommandOverlayMetrics.panelHeight(
                rows: documents.count,
                hasFooter: false,
                theme: theme,
                zoomScale: zoomScale
            ),
            close: close
        ) {
            VStack(spacing: 0) {
                MonknotCommandOverlayTitle(title: "Choose Linked Note", theme: theme, zoomScale: zoomScale, close: close)

                Rectangle().fill(theme.separatorColor).frame(height: 1)

                MonknotScrollView(theme: theme) {
                    LazyVStack(spacing: scaled(2)) {
                        ForEach(documents) { document in
                            MonknotCommandOverlayRow(
                                leading: .glyph(document.fileGlyph.systemImage),
                                title: document.displayName,
                                detail: (document.relativePath as NSString).deletingLastPathComponent,
                                isSelected: focusedDocumentID == document.id,
                                theme: theme,
                                zoomScale: zoomScale
                            ) {
                                open(document.id)
                            }
                            .focused($focusedDocumentID, equals: document.id)
                        }
                    }
                    .padding(scaled(6))
                }
            }
        }
        .onAppear {
            focusedDocumentID = documents.first?.id
        }
    }
}

struct DocumentNavigationHistory: Equatable {
    static let maximumStackDepth = 100

    private(set) var backStack: [String] = []
    private(set) var currentDocumentID: String?
    private(set) var forwardStack: [String] = []

    var backDocumentID: String? { backStack.last }
    var forwardDocumentID: String? { forwardStack.last }
    var canGoBack: Bool { backDocumentID != nil }
    var canGoForward: Bool { forwardDocumentID != nil }

    mutating func recordSelection(_ documentID: String) {
        guard documentID != currentDocumentID else { return }

        if let currentDocumentID {
            backStack.append(currentDocumentID)
            Self.trimOldestEntriesIfNeeded(in: &backStack)
        }
        currentDocumentID = documentID
        forwardStack.removeAll()
    }

    @discardableResult
    mutating func goBack() -> String? {
        guard let destination = backStack.popLast() else { return nil }
        if let currentDocumentID {
            forwardStack.append(currentDocumentID)
            Self.trimOldestEntriesIfNeeded(in: &forwardStack)
        }
        currentDocumentID = destination
        return destination
    }

    @discardableResult
    mutating func goForward() -> String? {
        guard let destination = forwardStack.popLast() else { return nil }
        if let currentDocumentID {
            backStack.append(currentDocumentID)
            Self.trimOldestEntriesIfNeeded(in: &backStack)
        }
        currentDocumentID = destination
        return destination
    }

    mutating func replaceCurrent(with documentID: String?) {
        currentDocumentID = documentID
    }

    mutating func remove(documentID: String) {
        backStack.removeAll { $0 == documentID }
        forwardStack.removeAll { $0 == documentID }
        if currentDocumentID == documentID {
            currentDocumentID = nil
        }
    }

    mutating func prune(availableDocumentIDs: Set<String>) {
        backStack.removeAll { !availableDocumentIDs.contains($0) }
        forwardStack.removeAll { !availableDocumentIDs.contains($0) }
        if let currentDocumentID, !availableDocumentIDs.contains(currentDocumentID) {
            self.currentDocumentID = nil
        }
    }

    mutating func remapDocumentID(from sourceID: String, to destinationID: String) {
        guard sourceID != destinationID else { return }
        backStack = backStack.map { $0 == sourceID ? destinationID : $0 }
        forwardStack = forwardStack.map { $0 == sourceID ? destinationID : $0 }
        if currentDocumentID == sourceID {
            currentDocumentID = destinationID
        }
    }

    mutating func reset(currentDocumentID: String? = nil) {
        backStack.removeAll()
        self.currentDocumentID = currentDocumentID
        forwardStack.removeAll()
    }

    private static func trimOldestEntriesIfNeeded(in stack: inout [String]) {
        let overflow = stack.count - Self.maximumStackDepth
        if overflow > 0 {
            stack.removeFirst(overflow)
        }
    }
}
