import MonknotCore
import SwiftUI
import WebKit

struct MarkdownPreviewRenderIdentity: Equatable, Hashable {
    let documentID: String
    let renderID: Int
}

struct MarkdownPreviewLinkRequest: Equatable {
    let identity: MarkdownPreviewRenderIdentity
    let kind: MarkdownWorkspaceLinkKind
    let destination: String
}

struct MarkdownPreviewTaskRequest: Equatable {
    let identity: MarkdownPreviewRenderIdentity
    let sourceLine: Int
    let expectedChecked: Bool
    let desiredChecked: Bool
}

enum MarkdownPreviewBridgeInteraction: Equatable {
    case link(MarkdownPreviewLinkRequest)
    case task(MarkdownPreviewTaskRequest)
}

struct MarkdownPreviewView: FillingViewRepresentable {
    let documentID: String
    let markdown: String
    let baseURL: URL?
    /// The workspace root; local images and other files load from inside it only.
    let resourceRoot: URL?
    let theme: AppTheme
    let zoomScale: Double
    let codeFontSize: Double
    let contentWidthPercent: Double
    let usePointerCursors: Bool
    let fontSmoothing: Bool
    let scrollPosition: DocumentScrollPosition?
    let syncScrollEnabled: Bool
    let syncScrollTargetLine: Int?
    /// The source line to show at the top when the preview is created for a document already on
    /// screen (Source, Preview or split changed), instead of its own saved offset.
    let openingTopLine: Int?
    @Binding var sourceLocation: MarkdownSourceLocation?
    @Binding var searchState: DocumentSearchState
    let searchOptions: MonknotSearchOptions
    let onSourceJump: (MarkdownSourceLocation) -> Void
    let onScrollPositionChange: (DocumentScrollPosition) -> Void
    let onVisibleSourceLineChange: ((Int) -> Void)?
    let onLinkRequest: (MarkdownPreviewLinkRequest) -> Void
    let onTaskRequest: (MarkdownPreviewTaskRequest) -> Void
    /// Present when Preview edits the document in place.
    let editing: MarkdownVisualEditingConfiguration?

    init(
        documentID: String,
        markdown: String,
        baseURL: URL?,
        resourceRoot: URL? = nil,
        theme: AppTheme,
        zoomScale: Double,
        codeFontSize: Double,
        contentWidthPercent: Double,
        usePointerCursors: Bool,
        fontSmoothing: Bool,
        scrollPosition: DocumentScrollPosition?,
        syncScrollEnabled: Bool,
        syncScrollTargetLine: Int?,
        openingTopLine: Int? = nil,
        sourceLocation: Binding<MarkdownSourceLocation?>,
        searchState: Binding<DocumentSearchState>,
        searchOptions: MonknotSearchOptions = MonknotSearchOptions(),
        onSourceJump: @escaping (MarkdownSourceLocation) -> Void,
        onLinkRequest: @escaping (MarkdownPreviewLinkRequest) -> Void = { _ in },
        onTaskRequest: @escaping (MarkdownPreviewTaskRequest) -> Void = { _ in },
        onScrollPositionChange: @escaping (DocumentScrollPosition) -> Void,
        onVisibleSourceLineChange: ((Int) -> Void)?,
        editing: MarkdownVisualEditingConfiguration? = nil
    ) {
        self.documentID = documentID
        self.markdown = markdown
        self.baseURL = baseURL
        self.resourceRoot = resourceRoot
        self.theme = theme
        self.zoomScale = zoomScale
        self.codeFontSize = codeFontSize
        self.contentWidthPercent = contentWidthPercent
        self.usePointerCursors = usePointerCursors
        self.fontSmoothing = fontSmoothing
        self.scrollPosition = scrollPosition
        self.syncScrollEnabled = syncScrollEnabled
        self.syncScrollTargetLine = syncScrollTargetLine
        self.openingTopLine = openingTopLine
        self._sourceLocation = sourceLocation
        self._searchState = searchState
        self.searchOptions = searchOptions
        self.onSourceJump = onSourceJump
        self.onLinkRequest = onLinkRequest
        self.onTaskRequest = onTaskRequest
        self.onScrollPositionChange = onScrollPositionChange
        self.onVisibleSourceLineChange = onVisibleSourceLineChange
        self.editing = editing
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(onSourceJump: onSourceJump)
    }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.add(context.coordinator, name: Coordinator.sourceJumpHandlerName)
        configuration.userContentController.add(context.coordinator, name: Coordinator.scrollPositionHandlerName)
        configuration.userContentController.add(context.coordinator, name: Coordinator.interactionHandlerName)
        configuration.userContentController.add(context.coordinator, name: Coordinator.editorHandlerName)
        configuration.userContentController.addUserScript(Coordinator.scrollTrackingScript)
        if #available(macOS 15.0, *), editing != nil,
           configuration.responds(to: NSSelectorFromString("setWritingToolsBehavior:")) {
            // Writing Tools would rewrite the page directly; the editor changes it only through
            // source patches. Source keeps Writing Tools. The property is declared only for a
            // macOS 15 deployment target, hence key-value coding.
            configuration.setValue(NSWritingToolsBehavior.none.rawValue, forKey: "writingToolsBehavior")
        }
        // WebKit would show and commit its own predictions in the page, in code and links too and
        // beside the editor's completion (design.md §10.10).
        configuration.allowsInlinePredictions = false

        configuration.setURLSchemeHandler(
            context.coordinator.resourceHandler,
            forURLScheme: WorkspaceResourceSchemeHandler.scheme
        )

        let webView = MarkdownEditorWebView(frame: .zero, configuration: configuration)
        webView.visualEditingSession = editing?.session
        webView.identifier = .monknotDocumentFocusTarget
        webView.navigationDelegate = context.coordinator
        webView.allowsBackForwardNavigationGestures = true
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let isNewPreview = !context.coordinator.hasDocument
        let didChangeDocument = context.coordinator.prepareForDocument(documentID, in: webView)
        if isNewPreview {
            context.coordinator.openAtLine(openingTopLine, ignoringSyncLine: syncScrollTargetLine)
        }
        context.coordinator.onSourceJump = onSourceJump
        context.coordinator.onScrollPositionChange = onScrollPositionChange
        context.coordinator.onVisibleSourceLineChange = onVisibleSourceLineChange
        context.coordinator.onLinkRequest = onLinkRequest
        context.coordinator.onTaskRequest = onTaskRequest
        context.coordinator.syncScrollEnabled = syncScrollEnabled
        context.coordinator.onSearchResult = WebViewBridge.searchResultPublisher(for: $searchState)
        context.coordinator.onSourceRevealConsumed = {
            DispatchQueue.main.async {
                self.sourceLocation = nil
            }
        }
        context.coordinator.setPendingSearchOptions(searchOptions)
        context.coordinator.setPendingSourceReveal(sourceLocation)
        context.coordinator.setPendingScrollPosition(scrollPosition, force: didChangeDocument)
        context.coordinator.applySyncScrollTargetLine(syncScrollTargetLine, in: webView)
        context.coordinator.configureEditing(
            editing,
            documentID: documentID,
            in: webView,
            flowDependencies: context.environment.markdownPreviewFlowDependencies
        )

        guard let service = context.coordinator.service else {
            webView.loadHTMLString(Self.errorHTML("Preview resources could not be loaded."), baseURL: nil)
            return
        }

        context.coordinator.resourceHandler.rootURL = resourceRoot
        let isEditable = editing != nil && service.supportsVisualEditing
        let shellRequest = PreviewShellRequest(
            baseURL: WorkspaceResourceSchemeHandler.pageBaseURL(forDirectory: baseURL),
            isEditable: isEditable
        )
        let appearanceRequest = PreviewAppearanceRequest(
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.documentScale(zoomScale),
            codeFontSize: codeFontSize,
            contentWidthPercent: contentWidthPercent,
            usePointerCursors: usePointerCursors,
            fontSmoothing: fontSmoothing,
            legacyScrollbars: context.coordinator.systemShowsLegacyScrollbars
        )
        let contentRequest = PreviewContentRequest(
            documentID: documentID,
            markdown: markdown
        )

        if context.coordinator.shouldLoadShell(
            shellRequest,
            pendingAppearance: appearanceRequest,
            pendingContent: contentRequest,
            pendingSearch: searchState,
            pendingSourceReveal: sourceLocation
        ) {
            let renderTask = Task { [weak webView, service] in
                do {
                    let html = try await Task.detached(priority: .userInitiated) {
                        try service.htmlDocument(
                            markdown: "",
                            appTheme: appearanceRequest.theme,
                            zoomScale: appearanceRequest.zoomScale,
                            baseFontSize: appearanceRequest.proseFontSize,
                            contentWidthPercent: appearanceRequest.contentWidthPercent,
                            usePointerCursors: appearanceRequest.usePointerCursors,
                            fontSmoothing: appearanceRequest.fontSmoothing,
                            editable: shellRequest.isEditable,
                            legacyScrollbars: appearanceRequest.legacyScrollbars,
                            baseURL: shellRequest.baseURL
                        )
                    }.value

                    guard !Task.isCancelled else { return }
                    await MainActor.run {
                        _ = webView?.loadHTMLString(html, baseURL: shellRequest.baseURL)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    let html = Self.errorHTML(error.localizedDescription)
                    await MainActor.run {
                        _ = webView?.loadHTMLString(html, baseURL: nil)
                    }
                }
            }
            context.coordinator.setShellTask(renderTask)
            return
        }

        applyAppearance(appearanceRequest, in: webView, coordinator: context.coordinator)

        if context.coordinator.syncEditorIfActive(contentRequest, in: webView) {
            applySearch(searchState, options: searchOptions, in: webView, coordinator: context.coordinator)
            applySourceReveal(in: webView, coordinator: context.coordinator)
            applyScrollPositionIfNeeded(in: webView, coordinator: context.coordinator)
            return
        }

        guard context.coordinator.shouldRenderContent(contentRequest) else {
            applySearch(searchState, options: searchOptions, in: webView, coordinator: context.coordinator)
            applySourceReveal(in: webView, coordinator: context.coordinator)
            applyScrollPositionIfNeeded(in: webView, coordinator: context.coordinator)
            return
        }
        renderContent(
            contentRequest,
            themeName: appearanceRequest.themeName,
            searchState: searchState,
            sourceLocation: sourceLocation,
            in: webView,
            coordinator: context.coordinator
        )
    }

    private func applyAppearance(_ request: PreviewAppearanceRequest, in webView: WKWebView, coordinator: Coordinator) {
        coordinator.appearanceWebView = webView
        coordinator.setPendingAppearance(request)
        guard coordinator.isShellLoaded else { return }
        guard coordinator.shouldApplyAppearance(request) else { return }
        coordinator.applyAppearance(request, in: webView)
    }

    private func renderContent(
        _ request: PreviewContentRequest,
        themeName: String,
        searchState: DocumentSearchState,
        sourceLocation: MarkdownSourceLocation?,
        in webView: WKWebView,
        coordinator: Coordinator
    ) {
        coordinator.setPendingContent(request)
        coordinator.setPendingScrollPosition(scrollPosition)

        guard coordinator.isShellLoaded else { return }

        coordinator.scheduleContentRender(
            request,
            themeName: themeName,
            searchState: searchState,
            sourceLocation: sourceLocation,
            in: webView
        ) {
            self.sourceLocation = nil
        }
    }

    private func applySearch(
        _ state: DocumentSearchState,
        options: MonknotSearchOptions,
        in webView: WKWebView,
        coordinator: Coordinator
    ) {
        guard coordinator.isShellLoaded else { return }
        coordinator.applySearch(state, options: options, in: webView)
    }

    private func applySourceReveal(in webView: WKWebView, coordinator: Coordinator) {
        guard coordinator.isShellLoaded else { return }
        coordinator.applyPendingSourceReveal(in: webView) {
            self.sourceLocation = nil
        }
    }

    private func applyScrollPositionIfNeeded(in webView: WKWebView, coordinator: Coordinator) {
        guard coordinator.isShellLoaded, sourceLocation == nil else { return }
        coordinator.applyPendingScrollPositionIfNeeded(in: webView)
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.evaluateJavaScript(
            "window.monknotTearDown && window.monknotTearDown(); window.monknotScrollTrackingTeardown && window.monknotScrollTrackingTeardown();"
        )
        webView.stopLoading()
        (webView as? PaneTransitionWebView)?.tearDownPaneTransitions()
        coordinator.tearDown()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.sourceJumpHandlerName)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.scrollPositionHandlerName)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.interactionHandlerName)
        webView.configuration.userContentController.removeScriptMessageHandler(forName: Coordinator.editorHandlerName)
        webView.configuration.userContentController.removeAllUserScripts()
        (webView as? MarkdownEditorWebView)?.visualEditingSession = nil
        (webView as? MarkdownEditorWebView)?.previewCommands = nil
    }

    private static func errorHTML(_ message: String) -> String {
        """
        <!doctype html>
        <html>
        <body style="font: 14px -apple-system; padding: 24px;">
          <strong>Preview error</strong>
          <p>\(message.replacingOccurrences(of: "<", with: "&lt;"))</p>
        </body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, MarkdownVisualEditorChannel {
        static let editorHandlerName = "monknotEditor"
        static let sourceJumpHandlerName = "monknotSourceJump"
        static let scrollPositionHandlerName = "monknotScrollPosition"
        static let interactionHandlerName = "monknotInteraction"
        static let scrollTrackingScript = WKUserScript(
            source: """
            (() => {
              window.monknotScrollTrackingTeardown?.();
              let pending = false;
              const publish = () => {
                pending = false;
                const payload = {
                  x: window.scrollX || 0,
                  y: window.scrollY || 0
                };
                const identity = window.monknotCurrentIdentity?.();
                if (identity) {
                  payload.documentID = identity.documentID;
                  payload.renderID = identity.renderID;
                }
                if (window.monknotVisibleSourceLine) {
                  payload.sourceLine = window.monknotVisibleSourceLine();
                }
                window.webkit.messageHandlers.monknotScrollPosition.postMessage(payload);
              };
              const handleScroll = () => {
                if (pending) return;
                pending = true;
                window.requestAnimationFrame(publish);
              };
              window.addEventListener('scroll', handleScroll, { passive: true });
              window.monknotScrollTrackingTeardown = () => {
                window.removeEventListener('scroll', handleScroll);
                window.monknotScrollTrackingTeardown = undefined;
              };
            })();
            """,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )

        let service = try? MarkdownRenderService()
        var onSourceJump: (MarkdownSourceLocation) -> Void
        var onScrollPositionChange: (DocumentScrollPosition) -> Void = { _ in }
        var onVisibleSourceLineChange: ((Int) -> Void)?
        var onLinkRequest: (MarkdownPreviewLinkRequest) -> Void = { _ in }
        var onTaskRequest: (MarkdownPreviewTaskRequest) -> Void = { _ in }
        var syncScrollEnabled = false
        var onSearchResult: (DocumentSearchResult) -> Void = { _ in }
        var onSourceRevealConsumed: () -> Void = {}
        private var shellTask: Task<Void, Never>?
        private var renderTask: Task<Void, Never>?
        private var renderSerial = 0
        private var activeRenderID: Int?
        private var documentID: String?
        private var isTornDown = false
        private var lastShellRequest: PreviewShellRequest?
        private var lastAppliedAppearance: PreviewAppearanceRequest?
        private var lastRenderedContent: PreviewContentRequest?
        private var scheduledRenderContent: PreviewContentRequest?
        private var lastSearchRequest: DocumentSearchRequest?
        private var loadingAppearance: PreviewAppearanceRequest?
        private var pendingAppearance: PreviewAppearanceRequest?
        private var pendingContent: PreviewContentRequest?
        private var pendingSearch: DocumentSearchState?
        private var pendingSearchOptions = MonknotSearchOptions()
        private var pendingSourceReveal: MarkdownSourceLocation?
        private var pendingScrollPosition: DocumentScrollPosition?
        private var shouldRestorePendingScrollPosition = false
        private var lastPublishedScrollPosition: DocumentScrollPosition?
        private var lastPublishedSourceLine: Int?
        private var lastAppliedSyncScrollLine: Int?
        /// A source line to show at the top once content has rendered: a split-view line that
        /// arrived while the preview was loading, or a rebuilt preview's opening line.
        private var pendingSyncScrollLine: Int?
        private var suppressesNextSourceLine = false
        private(set) var isShellLoaded = false

        let resourceHandler = WorkspaceResourceSchemeHandler()

        /// "Show scroll bars: Always": the page then draws Monknot's slim thumb instead of WebKit's
        /// legacy bar with its opaque track (design.md §5.7). Kept current as the setting or the
        /// attached mouse changes.
        private(set) var systemShowsLegacyScrollbars = NSScroller.preferredScrollerStyle == .legacy
        weak var appearanceWebView: WKWebView?
        private var scrollerStyleObserver: NSObjectProtocol?

        init(onSourceJump: @escaping (MarkdownSourceLocation) -> Void) {
            self.onSourceJump = onSourceJump
            super.init()
            scrollerStyleObserver = NotificationCenter.default.addObserver(
                forName: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.preferredScrollerStyleDidChange()
                }
            }
        }

        deinit {
            if let scrollerStyleObserver {
                NotificationCenter.default.removeObserver(scrollerStyleObserver)
            }
        }

        private func preferredScrollerStyleDidChange() {
            let legacy = NSScroller.preferredScrollerStyle == .legacy
            guard legacy != systemShowsLegacyScrollbars else { return }
            systemShowsLegacyScrollbars = legacy
            guard !isTornDown, isShellLoaded, let webView = appearanceWebView, var request = lastAppliedAppearance else { return }
            request.legacyScrollbars = legacy
            applyAppearance(request, in: webView)
        }

        // MARK: - Visual editing

        /// The page's copy of the source as of the last change it reported (`mirror`, at version
        /// `acknowledged`), the patches sent to it that it has not applied yet (`pending`) and the
        /// text it will have once it has (`sentText`), which is the store's text: a store update
        /// the page caused, or one already sent, is recognised and not sent again.
        private final class EditorState {
            var configuration: MarkdownVisualEditingConfiguration
            var documentID: String
            var renderID = 0
            var mirror: String?
            var acknowledged = 0
            var sentText = ""
            var pending: [SentPatch] = []
            var awaitingReset: String?

            init(configuration: MarkdownVisualEditingConfiguration, documentID: String) {
                self.configuration = configuration
                self.documentID = documentID
            }

            /// A change the page made, as a patch on the store's text: moved past the patches the
            /// page had not applied when it made it, which move past it in turn, as `applyRemote`
            /// moves the app's patches past the page's edits. Nil when the two overlap.
            func rebase(_ change: MarkdownVisualEditorChange) -> MarkdownVisualEditorPatch? {
                var from = change.range.location
                var to = NSMaxRange(change.range)
                let delta = (change.inserted as NSString).length - change.range.length
                var moved = pending
                for index in moved.indices {
                    let sent = moved[index]
                    if to <= sent.from {
                        moved[index].from += delta
                        moved[index].to += delta
                    } else if from >= sent.to {
                        from += sent.delta
                        to += sent.delta
                    } else {
                        return nil
                    }
                }
                pending = moved
                return MarkdownVisualEditorPatch(location: from, removed: change.removed, inserted: change.inserted)
            }
        }

        /// A patch sent to the page, as a range on the mirror with the patches sent before it applied.
        private struct SentPatch {
            var from: Int
            var to: Int
            let length: Int

            var delta: Int { length - (to - from) }
        }

        private var editor: EditorState?
        private weak var editorWebView: WKWebView?
        private var wikilinkTask: Task<Void, Never>?
        /// Writing assistance while the page is editable (`MarkdownPreviewFlow.swift`).
        private var flow: MarkdownPreviewFlowCoordinator?

        var isEditing: Bool { editor != nil }

        fileprivate func configureEditing(
            _ configuration: MarkdownVisualEditingConfiguration?,
            documentID: String,
            in webView: WKWebView,
            flowDependencies: MarkdownPreviewFlowDependencies = .system
        ) {
            editorWebView = webView
            guard let configuration else {
                editor = nil
                flow?.tearDown()
                flow = nil
                return
            }
            configuration.session.prepare(documentID: documentID)
            configuration.session.channel = self
            (webView as? MarkdownEditorWebView)?.visualEditingSession = configuration.session
            (webView as? MarkdownEditorWebView)?.previewCommands = self
            let flow = self.flow ?? MarkdownPreviewFlowCoordinator(dependencies: flowDependencies)
            flow.host = self
            flow.prepare(documentID: documentID)
            flow.configure(options: configuration.textCheckingOptions)
            self.flow = flow
            if let editor, editor.documentID == documentID {
                editor.configuration = configuration
            } else {
                editor = EditorState(configuration: configuration, documentID: documentID)
            }
        }

        fileprivate func editorRenderPayload(for request: PreviewContentRequest) -> [String: Any] {
            guard let editor, editor.documentID == request.documentID else { return [:] }
            var payload: [String: Any] = ["editable": true]
            if let selection = editor.configuration.initialSelection {
                payload["selection"] = [
                    "anchor": selection.location,
                    "head": selection.location + selection.length
                ]
            }
            if let window = editorWebView?.window,
               window.firstResponder === editorWebView || window.firstResponder === window || window.firstResponder == nil {
                payload["focus"] = true
            }
            return payload
        }

        /// The page is about to show `request`. Its first messages (ready, focus) arrive while it
        /// renders, so they must already find this render's ID.
        fileprivate func editorWillRender(_ request: PreviewContentRequest, renderID: Int) {
            guard let editor, editor.documentID == request.documentID else { return }
            editor.renderID = renderID
            editor.mirror = request.markdown
            editor.sentText = request.markdown
            editor.pending = []
            editor.acknowledged = 0
            editor.awaitingReset = nil
            // The new page numbers its undo groups from the start again.
            editor.configuration.session.breakCoalescing()
            flow?.pageDidRender(text: request.markdown)
            if let webView = editorWebView {
                sendEditorIcons(to: webView)
            }
        }

        /// While the editor is showing this document, store changes reach the page as patches:
        /// nothing when the page made the change or was already sent it, otherwise the difference.
        /// True when the request was handled this way.
        fileprivate func syncEditorIfActive(_ request: PreviewContentRequest, in webView: WKWebView) -> Bool {
            guard let editor,
                  editor.documentID == request.documentID,
                  editor.mirror != nil,
                  lastRenderedContent?.documentID == request.documentID,
                  isShellLoaded
            else { return false }
            lastRenderedContent = request
            sendExternalChange(to: request.markdown, in: webView)
            return true
        }

        /// A change from outside the editor (the file changed on disk, a task toggled elsewhere).
        /// The undo history no longer fits the text, so it starts over.
        private func sendExternalChange(to text: String, in webView: WKWebView) {
            guard let editor, editor.awaitingReset == nil,
                  let patch = MarkdownTextDifference.patch(from: editor.sentText, to: text)
            else { return }
            editor.sentText = text
            editor.configuration.session.clearHistory()
            sendEditorPatch(patch, selection: nil, reason: .external, in: webView)
        }

        /// Undo and redo: the step applies to the store's text whole, or not at all, and then
        /// reaches the page as one patch.
        func applyFromApp(
            _ patches: [MarkdownVisualEditorPatch],
            selection: MarkdownVisualEditorSelection?,
            reason: MarkdownVisualEditorChange.Kind
        ) -> Bool {
            guard let editor, editor.mirror != nil, editor.awaitingReset == nil, let webView = editorWebView else { return false }
            let text = editor.configuration.currentText()
            // A store change not sent to the page yet clears the history as it goes out.
            guard text == editor.sentText,
                  let patch = MarkdownVisualEditorPatch.combined(patches, appliedTo: text)
            else { return false }
            guard patch.removed != patch.inserted else { return true }
            guard editor.configuration.applyChange(patch) else { return false }
            editor.sentText = editor.configuration.currentText()
            sendEditorPatch(patch, selection: selection, reason: reason, in: webView)
            return true
        }

        /// Sends the page a patch the store already has, on the text the page will have once it has
        /// applied the ones sent before.
        private func sendEditorPatch(
            _ patch: MarkdownVisualEditorPatch,
            selection: MarkdownVisualEditorSelection?,
            reason: MarkdownVisualEditorChange.Kind,
            in webView: WKWebView
        ) {
            guard let editor else { return }
            let to = patch.location + (patch.removed as NSString).length
            var payload: [String: Any] = [
                "base": editor.acknowledged,
                "from": patch.location,
                "to": to,
                "expected": patch.removed,
                "insert": patch.inserted,
                "reason": reason.rawValue
            ]
            if let selection {
                payload["selection"] = selection.payload
            }
            guard let json = try? WebViewBridge.literal(payload) else {
                resetEditor(in: webView)
                return
            }
            editor.pending.append(SentPatch(from: patch.location, to: to, length: (patch.inserted as NSString).length))
            webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.applyRemote(\(json));")
        }

        /// Replaces the page's document with the store's text, after a change the store refused or
        /// a version the two sides disagree on.
        private func resetEditor(in webView: WKWebView) {
            guard let editor else { return }
            flow?.pageWillRender()
            let text = editor.configuration.currentText()
            editor.awaitingReset = text
            guard let json = try? WebViewBridge.literal(["text": text]) else { return }
            webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.reset(\(json));")
        }

        private func sendEditorIcons(to webView: WKWebView) {
            guard let json = try? WebViewBridge.literal(MarkdownEditorSymbolAssets.icons()) else { return }
            webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.setIcons(\(json));")
        }

        private func handleEditorMessage(_ value: Any) {
            guard let editor,
                  let body = value as? [String: Any],
                  body["documentID"] as? String == editor.documentID,
                  WebViewBridge.integer(body["renderID"]) == editor.renderID,
                  let type = body["type"] as? String,
                  let webView = editorWebView
            else { return }

            switch type {
            case "ready":
                editor.acknowledged = WebViewBridge.integer(body["v"]) ?? 0
                if let focused = WebViewBridge.boolean(body["focused"]) {
                    flow?.pageDidChangeFocus(focused)
                }
            case "edit":
                guard editor.awaitingReset == nil else { return }
                guard let change = MarkdownVisualEditorChange.parse(body),
                      change.version == editor.acknowledged + 1,
                      let mirror = editor.mirror as NSString?,
                      NSMaxRange(change.range) <= mirror.length,
                      mirror.substring(with: change.range) == change.removed
                else {
                    resetEditor(in: webView)
                    return
                }
                let updated = mirror.replacingCharacters(in: change.range, with: change.inserted)
                editor.mirror = updated
                editor.acknowledged = change.version
                if change.kind.isReplay {
                    // The page applied the oldest patch it was sent; the store already has it.
                    guard let sent = editor.pending.first,
                          sent.from == change.range.location,
                          sent.to == NSMaxRange(change.range),
                          sent.length == (change.inserted as NSString).length
                    else {
                        resetEditor(in: webView)
                        return
                    }
                    editor.pending.removeFirst()
                } else {
                    guard let patch = editor.rebase(change)?.withContext(in: editor.sentText as NSString),
                          editor.configuration.applyChange(patch)
                    else {
                        resetEditor(in: webView)
                        return
                    }
                    editor.sentText = editor.configuration.currentText()
                    editor.configuration.session.record(change, patch: patch)
                }
                lastRenderedContent = PreviewContentRequest(documentID: editor.documentID, markdown: editor.sentText)
                flow?.pageDidChange(change, text: updated, version: change.version, inTableCell: WebViewBridge.boolean(body["cell"]))
            case "reset":
                guard let text = editor.awaitingReset else { return }
                editor.awaitingReset = nil
                editor.mirror = text
                editor.sentText = text
                editor.pending = []
                editor.acknowledged = WebViewBridge.integer(body["v"]) ?? editor.acknowledged
                lastRenderedContent = PreviewContentRequest(documentID: editor.documentID, markdown: text)
                flow?.pageDidReset(text: text, version: editor.acknowledged)
                // The store may have changed while the page was being reset.
                sendExternalChange(to: editor.configuration.currentText(), in: webView)
            case "conflict":
                guard editor.awaitingReset == nil else { return }
                let reason = (body["reason"] as? String).flatMap(MarkdownVisualEditorChange.Kind.init(rawValue:))
                if reason?.isReplay == true {
                    // The store already has the patch the page could not apply.
                    resetEditor(in: webView)
                } else if reason == .flow {
                    // A fix or completion the text moved past; the writing assistance decides.
                    flow?.pageDidRefuseApply()
                } else {
                    NSSound.beep()
                }
            case "selection":
                guard let selection = MarkdownVisualEditorSelection(body) else { return }
                editor.configuration.onSelectionChange(selection, (body["selectedMarkdown"] as? String) ?? "")
                flow?.pageDidChangeSelection(
                    selection,
                    version: WebViewBridge.integer(body["v"]),
                    focused: WebViewBridge.boolean(body["focused"]),
                    inTableCell: WebViewBridge.boolean(body["cell"])
                )
            case "focus":
                flow?.pageDidChangeFocus(WebViewBridge.boolean(body["focused"]) ?? false)
            case "menu":
                flow?.pageDidChangeMenu(open: WebViewBridge.boolean(body["open"]) ?? false)
            case "flow":
                flow?.handlePageMessage(body)
            case "undo":
                let manager = editor.configuration.session.undoManager
                if manager.canUndo { manager.undo() } else { NSSound.beep() }
            case "redo":
                let manager = editor.configuration.session.undoManager
                if manager.canRedo { manager.redo() } else { NSSound.beep() }
            case "wikilinkQuery":
                suggestWikilinks(
                    for: (body["query"] as? String) ?? "",
                    serial: WebViewBridge.integer(body["serial"]) ?? 0,
                    documents: editor.configuration.wikilinkDocuments,
                    in: webView
                )
            case "requestFile":
                let kind = (body["kind"] as? String).flatMap(MarkdownInsertedFileKind.init(rawValue:)) ?? .file
                requestFile(kind, at: MarkdownVisualEditorSelection(body["selection"]), in: webView)
            case "dropFiles":
                dropFiles(at: MarkdownVisualEditorSelection(body["selection"]))
            case "pasteImage":
                pasteImage(at: MarkdownVisualEditorSelection(body["selection"]), in: webView)
            case "createPage":
                createPage(named: (body["name"] as? String) ?? "", at: MarkdownVisualEditorSelection(body["selection"]))
            case "showEmoji":
                webView.window?.makeFirstResponder(webView)
                NSApp.orderFrontCharacterPalette(nil)
            case "copyText":
                guard let text = body["text"] as? String, !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            default:
                break
            }
        }

        /// Ranks the workspace's notes for the text after `[[` off the main actor, with Source's
        /// ranking, and answers with that query's serial; the page drops answers it no longer needs.
        private func suggestWikilinks(
            for query: String,
            serial: Int,
            documents: [WorkspaceDocument],
            in webView: WKWebView
        ) {
            wikilinkTask?.cancel()
            wikilinkTask = Task { [weak self, weak webView] in
                let titles = await Task.detached(priority: .userInitiated) {
                    WikilinkAutocompleteService.suggestions(partial: query, documents: documents)
                }.value
                await MainActor.run {
                    guard !Task.isCancelled, let self, self.editor != nil, let webView,
                          let json = try? WebViewBridge.literal(["serial": serial, "titles": titles])
                    else { return }
                    self.wikilinkTask = nil
                    webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.wikilinkSuggestions(\(json));")
                }
            }
        }

        /// Inserts Markdown at a selection the page reported, once a file is imported, if the page
        /// still shows the same document. If the text changed meanwhile, the page inserts at its
        /// current caret instead.
        private func insertion(
            at selection: MarkdownVisualEditorSelection,
            expectedLength: Int,
            label: String
        ) -> (String) -> Bool {
            let documentID = editor?.documentID
            return { [weak self] markdown in
                guard let self, let webView = self.editorWebView, let documentID,
                      self.editor?.documentID == documentID
                else { return false }
                let payload: [String: Any] = [
                    "markdown": markdown,
                    "selection": selection.payload,
                    "expectedLength": expectedLength,
                    "label": label
                ]
                guard let json = try? WebViewBridge.literal(payload) else { return false }
                webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.insertMarkdown(\(json));")
                return true
            }
        }

        /// The Image, Video, Audio and File blocks: a sheet to pick the file, which goes through the
        /// same import as a drop (copied into the workspace when it lives outside). A video or audio
        /// file is linked as `![…](…)`, which Preview plays.
        private func requestFile(
            _ kind: MarkdownInsertedFileKind,
            at selection: MarkdownVisualEditorSelection?,
            in webView: WKWebView
        ) {
            guard let editor, editor.configuration.onFileDropRequest != nil, let selection else { return }
            let documentID = editor.documentID
            let sourceText = editor.configuration.currentText()
            let panel = NSOpenPanel()
            panel.allowsMultipleSelection = false
            panel.canChooseDirectories = false
            if !kind.contentTypes.isEmpty {
                panel.allowedContentTypes = kind.contentTypes
            }
            panel.prompt = "Insert"
            panel.message = kind.panelMessage
            let complete: (NSApplication.ModalResponse) -> Void = { [weak self] response in
                guard response == .OK, let url = panel.url else { return }
                self?.importFiles([url], into: documentID, at: selection, in: sourceText, label: kind.undoLabel, markdown: kind.markdown(fromDropMarkdown:))
            }
            if let window = webView.window {
                panel.beginSheetModal(for: window, completionHandler: complete)
            } else {
                panel.begin(completionHandler: complete)
            }
        }

        /// Files dropped on the page: the drag's file URLs go through Source's drop import, linked
        /// where they were dropped.
        private func dropFiles(at selection: MarkdownVisualEditorSelection?) {
            guard let editor, let selection,
                  let urls = NSPasteboard(name: .drag).readObjects(
                      forClasses: [NSURL.self],
                      options: [.urlReadingFileURLsOnly: true]
                  ) as? [URL],
                  !urls.isEmpty
            else { return }
            importFiles(urls, into: editor.documentID, at: selection, in: editor.configuration.currentText(), label: "Drop", markdown: { $0 })
        }

        /// `sourceText` is the text of `documentID` the selection was reported in; nothing is
        /// imported once another document shows.
        private func importFiles(
            _ urls: [URL],
            into documentID: String,
            at selection: MarkdownVisualEditorSelection,
            in sourceText: String,
            label: String,
            markdown: @escaping (String) -> String
        ) {
            guard let editor, editor.documentID == documentID, let handler = editor.configuration.onFileDropRequest else { return }
            let insert = insertion(at: selection, expectedLength: (sourceText as NSString).length, label: label)
            handler(MarkdownFileDropRequest(
                documentID: editor.documentID,
                revision: 0,
                sourceText: sourceText,
                insertionRange: selection.range,
                urls: urls,
                insertion: { insert(markdown($0)) }
            ))
        }

        /// The Page block: a Markdown file named by the user, created beside this one and linked
        /// where the block was typed.
        private func createPage(named name: String, at selection: MarkdownVisualEditorSelection?) {
            guard let editor, let selection, let create = editor.configuration.createPage else { return }
            let sourceText = editor.configuration.currentText()
            let insert = insertion(at: selection, expectedLength: (sourceText as NSString).length, label: "New Page")
            Task { @MainActor in
                do {
                    let url = try await create(name)
                    let title = url.deletingPathExtension().lastPathComponent
                    let label = MarkdownImageAssetService.escapeMarkdownLabel(title)
                    let destination = MarkdownImageAssetService.percentEncodedMarkdownPath(url.lastPathComponent)
                    _ = insert("[\(label)](\(destination))")
                } catch {
                    NSSound.beep()
                    let alert = NSAlert()
                    alert.messageText = "Could not create the page"
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                }
            }
        }

        private func pasteImage(at selection: MarkdownVisualEditorSelection?, in webView: WKWebView) {
            guard let editor,
                  let selection,
                  let handler = editor.configuration.onImagePasteRequest,
                  let image = NSImage(pasteboard: .general)
            else {
                NSSound.beep()
                return
            }
            let sourceText = editor.configuration.currentText()
            handler(MarkdownImagePasteRequest(
                documentID: editor.documentID,
                revision: 0,
                sourceText: sourceText,
                selectedRange: selection.range,
                image: image,
                insertion: insertion(at: selection, expectedLength: (sourceText as NSString).length, label: "Paste Image")
            ))
        }

        fileprivate func prepareForDocument(_ nextDocumentID: String, in webView: WKWebView) -> Bool {
            guard documentID != nextDocumentID else { return false }
            WebViewBridge.readScrollPosition(of: webView, then: onScrollPositionChange)
            documentID = nextDocumentID
            activeRenderID = nil
            lastPublishedScrollPosition = nil
            shouldRestorePendingScrollPosition = true
            lastAppliedSyncScrollLine = nil
            pendingSyncScrollLine = nil
            return true
        }

        fileprivate func shouldLoadShell(
            _ request: PreviewShellRequest,
            pendingAppearance: PreviewAppearanceRequest,
            pendingContent: PreviewContentRequest,
            pendingSearch: DocumentSearchState,
            pendingSourceReveal: MarkdownSourceLocation?
        ) -> Bool {
            self.pendingAppearance = pendingAppearance
            self.pendingContent = pendingContent
            self.pendingSearch = pendingSearch
            self.pendingSourceReveal = pendingSourceReveal ?? self.pendingSourceReveal
            if request == lastShellRequest {
                if isShellLoaded || shellTask != nil {
                    return false
                }
            }

            lastShellRequest = request
            isShellLoaded = false
            lastRenderedContent = nil
            activeRenderID = nil
            scheduledRenderContent = nil
            lastAppliedAppearance = nil
            lastSearchRequest = nil
            loadingAppearance = pendingAppearance
            shellTask?.cancel()
            renderTask?.cancel()
            renderSerial += 1
            return true
        }

        fileprivate func shouldApplyAppearance(_ request: PreviewAppearanceRequest) -> Bool {
            request != lastAppliedAppearance
        }

        fileprivate func shouldRenderContent(_ request: PreviewContentRequest) -> Bool {
            guard request != lastRenderedContent else { return false }
            guard request != scheduledRenderContent else { return false }
            return true
        }

        fileprivate func setPendingAppearance(_ request: PreviewAppearanceRequest) {
            pendingAppearance = request
        }

        fileprivate func setPendingContent(_ request: PreviewContentRequest) {
            pendingContent = request
        }

        fileprivate func setPendingSourceReveal(_ location: MarkdownSourceLocation?) {
            guard let location else { return }
            pendingSourceReveal = location
        }

        fileprivate func setPendingScrollPosition(_ position: DocumentScrollPosition?, force: Bool = false) {
            pendingScrollPosition = position
            if force {
                shouldRestorePendingScrollPosition = true
            }
        }

        func setShellTask(_ task: Task<Void, Never>) {
            shellTask = task
        }

        func cancelShellLoad() {
            shellTask?.cancel()
            shellTask = nil
            renderTask?.cancel()
            renderTask = nil
            scheduledRenderContent = nil
            renderSerial += 1
        }

        func tearDown() {
            guard !isTornDown else { return }
            isTornDown = true
            if let scrollerStyleObserver {
                NotificationCenter.default.removeObserver(scrollerStyleObserver)
                self.scrollerStyleObserver = nil
            }
            appearanceWebView = nil
            cancelShellLoad()
            documentID = nil
            activeRenderID = nil
            onSourceJump = { _ in }
            onScrollPositionChange = { _ in }
            onVisibleSourceLineChange = nil
            onSearchResult = { _ in }
            onSourceRevealConsumed = {}
            onLinkRequest = { _ in }
            onTaskRequest = { _ in }
            if editor?.configuration.session.channel === self {
                editor?.configuration.session.channel = nil
            }
            editor = nil
            wikilinkTask?.cancel()
            wikilinkTask = nil
            flow?.tearDown()
            flow = nil
        }

        func markShellNeedsReload() {
            isShellLoaded = false
            lastShellRequest = nil
            shellTask = nil
            renderTask?.cancel()
            renderTask = nil
            scheduledRenderContent = nil
            activeRenderID = nil
            renderSerial += 1
        }

        fileprivate func markRenderedContent(_ request: PreviewContentRequest, renderID: Int) {
            lastRenderedContent = request
            activeRenderID = renderID
            scheduledRenderContent = nil
            lastSearchRequest = nil
        }

        fileprivate func markAppliedAppearance(_ request: PreviewAppearanceRequest) {
            lastAppliedAppearance = request
        }

        fileprivate func applyAppearance(_ request: PreviewAppearanceRequest, in webView: WKWebView) {
            guard let service else { return }
            let variables = Dictionary(uniqueKeysWithValues: service.themeVariableValues(
                for: request.theme,
                zoomScale: request.zoomScale,
                baseFontSize: request.proseFontSize,
                contentWidthPercent: request.contentWidthPercent,
                usePointerCursors: request.usePointerCursors,
                fontSmoothing: request.fontSmoothing
            ))
            let payload: [String: Any] = [
                "theme": request.themeName,
                "variables": variables,
                "scrollbars": request.legacyScrollbars ? "legacy" : "overlay"
            ]

            do {
                let json = try WebViewBridge.literal(payload)
                webView.evaluateJavaScript("window.monknotApplyAppearance && window.monknotApplyAppearance(\(json));") { [weak self] _, error in
                    if error == nil {
                        self?.markAppliedAppearance(request)
                    }
                }
            } catch {
                webView.loadHTMLString(MarkdownPreviewView.errorHTML(error.localizedDescription), baseURL: nil)
            }
        }

        fileprivate func applySearch(
            _ state: DocumentSearchState,
            options: MonknotSearchOptions = MonknotSearchOptions(),
            in webView: WKWebView
        ) {
            pendingSearch = state
            pendingSearchOptions = options
            let request = DocumentSearchRequest(state, options: options)
            guard request != lastSearchRequest else { return }
            lastSearchRequest = request

            do {
                let json = try WebViewBridge.literal(WebViewBridge.searchPayload(request))
                webView.evaluateJavaScript("window.monknotSearch && window.monknotSearch(\(json));") { [weak self] value, _ in
                    self?.onSearchResult(WebViewBridge.searchResult(from: value))
                }
            } catch {
                onSearchResult(.init())
            }
        }

        fileprivate func scheduleContentRender(
            _ request: PreviewContentRequest,
            themeName: String,
            searchState: DocumentSearchState,
            sourceLocation: MarkdownSourceLocation?,
            in webView: WKWebView,
            onSourceRevealConsumed: @escaping () -> Void
        ) {
            guard isShellLoaded else { return }

            renderSerial += 1
            let serial = renderSerial
            scheduledRenderContent = request
            pendingSearch = searchState
            setPendingSourceReveal(sourceLocation)
            renderTask?.cancel()

            let delayNanoseconds = Self.renderDebounceNanoseconds(
                for: request,
                lastRenderedContent: lastRenderedContent
            )
            renderTask = Task { [weak self, weak webView] in
                if delayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: delayNanoseconds)
                }

                guard !Task.isCancelled else { return }

                let latestThemeName = await MainActor.run {
                    self?.pendingAppearance?.themeName ?? themeName
                }

                let editorPayload = await MainActor.run { self?.editorRenderPayload(for: request) ?? [:] }
                let payload: String
                do {
                    var body: [String: Any] = [
                        "markdown": request.markdown,
                        "theme": latestThemeName,
                        "documentID": request.documentID,
                        "renderID": serial,
                    ]
                    body.merge(editorPayload) { _, new in new }
                    payload = try WebViewBridge.literal(body)
                } catch {
                    await MainActor.run {
                        _ = webView?.loadHTMLString(MarkdownPreviewView.errorHTML(error.localizedDescription), baseURL: nil)
                    }
                    return
                }

                guard !Task.isCancelled else { return }

                await MainActor.run {
                    guard let self, self.renderSerial == serial, let webView else { return }
                    self.editorWillRender(request, renderID: serial)
                    webView.evaluateJavaScript("window.monknotRender && window.monknotRender(\(payload));") { [weak self, weak webView] _, error in
                        guard let self, self.renderSerial == serial, let webView else { return }
                        self.renderTask = nil
                        if error != nil {
                            self.markShellNeedsReload()
                            return
                        }

                        self.markRenderedContent(request, renderID: serial)
                        self.applySearch(
                            self.pendingSearch ?? searchState,
                            options: self.pendingSearchOptions,
                            in: webView
                        )
                        self.setPendingSourceReveal(sourceLocation)
                        let isRevealingSource = sourceLocation != nil
                        self.applyPendingSourceReveal(in: webView, onConsumed: onSourceRevealConsumed)
                        if !isRevealingSource {
                            self.applyPendingScrollPositionIfNeeded(in: webView)
                        }
                    }
                }
            }
        }

        fileprivate func setPendingSearchOptions(_ options: MonknotSearchOptions) {
            pendingSearchOptions = options
        }

        private static func renderDebounceNanoseconds(
            for request: PreviewContentRequest,
            lastRenderedContent: PreviewContentRequest?
        ) -> UInt64 {
            guard lastRenderedContent?.documentID == request.documentID else {
                return 0
            }

            let byteCount = request.markdown.utf8.count
            if byteCount >= 500_000 {
                return 450_000_000
            }
            if byteCount >= 100_000 {
                return 180_000_000
            }
            return 0
        }

        fileprivate func applyPendingSourceReveal(in webView: WKWebView, onConsumed: @escaping () -> Void) {
            guard let location = pendingSourceReveal, lastRenderedContent != nil else { return }

            let payload: [String: Any] = [
                "line": location.line,
                "offset": location.offset
            ]

            do {
                let json = try WebViewBridge.literal(payload)
                webView.evaluateJavaScript("window.monknotRevealSourceLine && window.monknotRevealSourceLine(\(json));") { [weak self] value, _ in
                    let didReveal = (value as? NSNumber)?.boolValue ?? value as? Bool ?? false
                    guard didReveal else { return }
                    self?.pendingSourceReveal = nil
                    DispatchQueue.main.async {
                        onConsumed()
                    }
                }
            } catch {
                onConsumed()
            }
        }

        var hasDocument: Bool { documentID != nil }

        /// A rebuilt preview starts at this source line once its content renders. The split-sync
        /// line it is handed was set for an earlier view and would otherwise override it.
        fileprivate func openAtLine(_ line: Int?, ignoringSyncLine syncLine: Int?) {
            lastAppliedSyncScrollLine = syncLine
            guard let line, line > 0 else { return }
            pendingSyncScrollLine = line
        }

        fileprivate func applySyncScrollTargetLine(_ line: Int?, in webView: WKWebView) {
            guard syncScrollEnabled, let line, line > 0, line != lastAppliedSyncScrollLine else { return }
            scrollToLine(line, in: webView)
        }

        private func scrollToLine(_ line: Int, in webView: WKWebView) {
            // Not rendered yet: apply once the content loads.
            guard isShellLoaded, lastRenderedContent?.documentID == documentID else {
                pendingSyncScrollLine = line
                return
            }

            pendingSyncScrollLine = nil
            lastAppliedSyncScrollLine = line
            // Don't echo this programmatic scroll back to the source.
            suppressesNextSourceLine = true

            let payload: [String: Any] = ["line": line]
            do {
                let json = try WebViewBridge.literal(payload)
                webView.evaluateJavaScript("window.monknotScrollToLine && window.monknotScrollToLine(\(json));") { [weak self] _, _ in
                    // If nothing scrolled, no report comes; stop waiting for one.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        self?.suppressesNextSourceLine = false
                    }
                }
            } catch {
                suppressesNextSourceLine = false
            }
        }

        fileprivate func applyPendingScrollPositionIfNeeded(in webView: WKWebView) {
            if let line = pendingSyncScrollLine {
                // The source's line decides where a rebuilt or split preview starts.
                shouldRestorePendingScrollPosition = false
                scrollToLine(line, in: webView)
                return
            }
            guard shouldRestorePendingScrollPosition else { return }
            shouldRestorePendingScrollPosition = false
            WebViewBridge.scroll(webView, to: pendingScrollPosition)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !isTornDown else { return }
            shellTask = nil
            isShellLoaded = true
            lastAppliedAppearance = loadingAppearance
            if let pendingAppearance, pendingAppearance != loadingAppearance {
                applyAppearance(pendingAppearance, in: webView)
            }
            loadingAppearance = nil

            guard let pendingContent else { return }
            scheduleContentRender(
                pendingContent,
                themeName: pendingAppearance?.themeName ?? "light",
                searchState: pendingSearch ?? DocumentSearchState(),
                sourceLocation: pendingSourceReveal,
                in: webView,
                onSourceRevealConsumed: onSourceRevealConsumed
            )
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            shellTask = nil
            isShellLoaded = false
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            shellTask = nil
            isShellLoaded = false
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.navigationType == .linkActivated else {
                let allows = !isTornDown
                    && WorkspaceResourceSchemeHandler.allowsPreviewNavigation(navigationAction)
                decisionHandler(allows ? .allow : .cancel)
                return
            }

            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if Self.allowsActivatedNavigation(to: url, currentURL: webView.url) {
                decisionHandler(.allow)
                return
            }

            decisionHandler(.cancel)
            guard let identity = currentIdentity else { return }
            let destination = url.absoluteString
            guard !destination.isEmpty, destination.utf8.count <= 16_384 else { return }
            onLinkRequest(MarkdownPreviewLinkRequest(
                identity: identity,
                kind: .markdown,
                destination: destination
            ))
        }

        static func allowsActivatedNavigation(to url: URL, currentURL: URL?) -> Bool {
            let fragment = url.fragment?.lowercased() ?? ""
            guard fragment.hasPrefix("fn-") || fragment.hasPrefix("fnref-") else { return false }
            guard let currentURL else { return false }
            if url.isFileURL, currentURL.isFileURL {
                return url.standardizedFileURL.path == currentURL.standardizedFileURL.path
            }
            return url.scheme == currentURL.scheme
                && url.host == currentURL.host
                && url.path == currentURL.path
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !isTornDown else { return }
            if message.name == Self.scrollPositionHandlerName {
                guard validatedIdentity(from: message.body) != nil else { return }
                publishScrollPosition(from: message.body)
                return
            }

            if message.name == Self.interactionHandlerName {
                handleInteraction(message.body)
                return
            }

            if message.name == Self.editorHandlerName {
                handleEditorMessage(message.body)
                return
            }

            guard message.name == Self.sourceJumpHandlerName else { return }
            guard let body = message.body as? [String: Any],
                  validatedIdentity(from: body) != nil,
                  let line = WebViewBridge.integer(body["line"]),
                  line > 0
            else { return }
            let offset = max(0, WebViewBridge.integer(body["offset"]) ?? 0)
            let location = MarkdownSourceLocation(line: line, offset: offset)

            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isTornDown else { return }
                self.onSourceJump(location)
            }
        }

        private var currentIdentity: MarkdownPreviewRenderIdentity? {
            guard let documentID, let activeRenderID, activeRenderID > 0 else { return nil }
            return MarkdownPreviewRenderIdentity(documentID: documentID, renderID: activeRenderID)
        }

        private func validatedIdentity(from body: Any) -> MarkdownPreviewRenderIdentity? {
            guard let body = body as? [String: Any],
                  let messageDocumentID = body["documentID"] as? String,
                  !messageDocumentID.isEmpty,
                  let messageRenderID = WebViewBridge.integer(body["renderID"]),
                  messageRenderID > 0
            else { return nil }
            let identity = MarkdownPreviewRenderIdentity(
                documentID: messageDocumentID,
                renderID: messageRenderID
            )
            return identity == currentIdentity ? identity : nil
        }

        private func handleInteraction(_ value: Any) {
            guard let currentIdentity,
                  let interaction = Self.bridgeInteraction(from: value, expectedIdentity: currentIdentity)
            else { return }
            switch interaction {
            case .link(let request):
                onLinkRequest(request)
            case .task(let request):
                onTaskRequest(request)
            }
        }

        static func bridgeInteraction(
            from value: Any,
            expectedIdentity: MarkdownPreviewRenderIdentity
        ) -> MarkdownPreviewBridgeInteraction? {
            guard let body = value as? [String: Any],
                  messageIdentity(from: body) == expectedIdentity,
                  let action = body["action"] as? String
            else { return nil }
            switch action {
            case "link":
                guard let destination = body["destination"] as? String,
                      !destination.isEmpty,
                      destination.utf8.count <= 16_384
                else { return nil }
                let kind = (body["kind"] as? String).flatMap(MarkdownWorkspaceLinkKind.init(rawValue:))
                    ?? .markdown
                guard kind == .markdown || kind == .wikilink else { return nil }
                return .link(MarkdownPreviewLinkRequest(
                    identity: expectedIdentity,
                    kind: kind,
                    destination: destination
                ))
            case "task":
                guard let sourceLine = WebViewBridge.integer(body["sourceLine"]),
                      sourceLine > 0,
                      let expectedChecked = WebViewBridge.boolean(body["expectedChecked"]),
                      let desiredChecked = WebViewBridge.boolean(body["desiredChecked"]),
                      expectedChecked != desiredChecked
                else { return nil }
                return .task(MarkdownPreviewTaskRequest(
                    identity: expectedIdentity,
                    sourceLine: sourceLine,
                    expectedChecked: expectedChecked,
                    desiredChecked: desiredChecked
                ))
            default:
                return nil
            }
        }

        private static func messageIdentity(from body: [String: Any]) -> MarkdownPreviewRenderIdentity? {
            guard let documentID = body["documentID"] as? String,
                  !documentID.isEmpty,
                  let renderID = WebViewBridge.integer(body["renderID"]),
                  renderID > 0
            else { return nil }
            return MarkdownPreviewRenderIdentity(documentID: documentID, renderID: renderID)
        }

        private func publishScrollPosition(from body: Any) {
            let position = WebViewBridge.scrollPosition(from: body)
            guard position.isMeaningfullyDifferent(from: lastPublishedScrollPosition) else { return }
            lastPublishedScrollPosition = position
            onScrollPositionChange(position)

            let sourceLine = WebViewBridge.sourceLine(from: body)
            guard sourceLine > 0, sourceLine != lastPublishedSourceLine else { return }
            lastPublishedSourceLine = sourceLine
            if suppressesNextSourceLine {
                suppressesNextSourceLine = false
                return
            }
            onVisibleSourceLineChange?(sourceLine)
        }
    }
}

extension MarkdownPreviewView.Coordinator: MarkdownPreviewFlowHost, MarkdownPreviewEditorCommands {
    var flowFocusView: NSView? { editorWebView }

    var flowUndoManager: UndoManager? { editor?.configuration.session.undoManager }

    func sendFlow(_ message: [String: Any]) {
        guard let webView = editorWebView, let json = try? WebViewBridge.literal(message) else { return }
        webView.evaluateJavaScript("window.MonknotEditor && window.MonknotEditor.flow && window.MonknotEditor.flow(\(json));")
    }

    var canCheckDocumentNow: Bool { flow?.canCheckDocumentNow == true }

    func checkDocumentNow() -> Bool { flow?.checkDocumentNow() == true }

    var canShowWritingTools: Bool {
        editor?.configuration.showWritingTools != nil && flow?.canShowWritingTools == true
    }

    func showWritingTools() -> Bool {
        guard canShowWritingTools, let show = editor?.configuration.showWritingTools else { return false }
        show()
        return true
    }
}

fileprivate struct PreviewShellRequest: Equatable {
    let baseURL: URL?
    var isEditable = false
}

fileprivate struct PreviewAppearanceRequest: Equatable {
    let theme: AppTheme
    let zoomScale: Double
    let codeFontSize: Double
    let contentWidthPercent: Double
    let usePointerCursors: Bool
    let fontSmoothing: Bool
    /// "Show scroll bars: Always": the page draws Monknot's slim thumb instead of WebKit's legacy bar.
    var legacyScrollbars = false

    var themeName: String {
        theme.isDark ? "dark" : "light"
    }

    /// Preview sets prose a step above the source editor's 13pt (14pt at the default size): it is
    /// the reading and writing surface, and its headings scale from this size.
    var proseFontSize: Double {
        codeFontSize * 14 / 13
    }
}

fileprivate struct PreviewContentRequest: Equatable {
    let documentID: String
    let markdown: String
}
