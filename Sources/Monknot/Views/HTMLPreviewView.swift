import AppKit
import MonknotCore
import SwiftUI
import WebKit

/// What an HTML document's Preview shows: its file on disk, or its unsaved text.
struct HTMLPreviewSource: Equatable {
    /// The document's text, or nil while the store holds none (it is loading, or the editor cannot
    /// open the file).
    var text: String?
    var hasUnsavedChanges: Bool
    /// The file as the store last saw it on disk.
    var fileSignature: WorkspaceFileSignature?

    /// Whether a page that shows this source already shows `next`. Text decides where both have it,
    /// so saving, or touching the file, never reloads the page.
    func alreadyShows(_ next: HTMLPreviewSource) -> Bool {
        if let text, let nextText = next.text { return text == nextText }
        if next.hasUnsavedChanges { return false }
        return next.fileSignature == nil || next.fileSignature == fileSignature
    }
}

/// An HTML file as Safari shows it when it opens the same file: WebKit loads the file from its URL,
/// so its scripts run and its files load from inside the workspace, under WebKit's own rules for
/// `file:` pages. Unsaved text shows on the same URL. The page keeps its own layout; Monknot's
/// script works beside it in a content world the page cannot see.
///
/// One web view shows one document (`EditorPaneView` gives each its own), so a page stops for good
/// when its tab is left.
struct HTMLPreviewView: FillingViewRepresentable {
    let fileURL: URL
    let source: HTMLPreviewSource
    /// The workspace: the page loads files from inside it only.
    let resourceRoot: URL?
    let theme: AppTheme
    /// The page's zoom, its own rather than the workspace's.
    let zoom: HTMLPageZoom
    let scrollPosition: DocumentScrollPosition?
    /// The part of the page after `#`: a section, or the slide of a deck.
    let fragment: String?
    let syncScrollEnabled: Bool
    let syncScrollTargetLine: Int?
    let sourceLineCount: Int
    @Binding var searchState: DocumentSearchState
    let searchOptions: MonknotSearchOptions
    /// A link the user followed out of the page, as an absolute URL.
    let onOpenLink: (String) -> Void
    let onScrollPositionChange: (DocumentScrollPosition) -> Void
    let onFragmentChange: (String?) -> Void
    let onVisibleSourceLineChange: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            fileURL: fileURL,
            readableURL: resourceRoot ?? fileURL,
            scrollPosition: scrollPosition,
            fragment: fragment
        )
    }

    func makeNSView(context: Context) -> HTMLPreviewWebView {
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = .audio
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(
            context.coordinator,
            contentWorld: Coordinator.world,
            name: Coordinator.messageHandlerName
        )
        configuration.userContentController.addUserScript(Coordinator.pageScript)

        let webView = HTMLPreviewWebView(frame: .zero, configuration: configuration)
        webView.identifier = .monknotDocumentFocusTarget
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsMagnification = true
        webView.zoom = zoom
        zoom.webView = webView
        context.coordinator.attach(to: webView)
        return webView
    }

    func updateNSView(_ webView: HTMLPreviewWebView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onOpenLink = onOpenLink
        coordinator.onScrollPositionChange = onScrollPositionChange
        coordinator.onFragmentChange = onFragmentChange
        coordinator.onVisibleSourceLineChange = onVisibleSourceLineChange
        coordinator.onSearchResult = WebViewBridge.searchResultPublisher(for: $searchState)
        coordinator.syncScrollEnabled = syncScrollEnabled
        coordinator.backdrop = NSColor(theme.surfaceColor)

        coordinator.show(source)
        coordinator.applySearch(searchState, options: searchOptions)
        coordinator.applySync(targetLine: syncScrollTargetLine, lineCount: sourceLineCount)
    }

    static func dismantleNSView(_ webView: HTMLPreviewWebView, coordinator: Coordinator) {
        webView.tearDownPaneTransitions()
        coordinator.tearDown()
    }
}

/// Tells its coordinator when its window closes, which stops the page, and when a context menu was
/// just used, which counts as the user's press for the link the menu opens.
final class HTMLPreviewWebView: PaneTransitionWebView {
    weak var coordinator: HTMLPreviewView.Coordinator?
    weak var zoom: HTMLPageZoom?
    private var windowObservers: [NSObjectProtocol] = []
    private var isContextMenuOpen = false
    private var contextMenuClosedAt = Date.distantPast

    var contextMenuWasJustUsed: Bool {
        isContextMenuOpen || Date().timeIntervalSince(contextMenuClosedAt) < 1
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        guard let window else { return }
        func observe(_ name: Notification.Name, _ action: @escaping @MainActor () -> Void) {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { _ in
                MainActor.assumeIsolated(action)
            })
        }
        observe(NSWindow.willCloseNotification) { [weak self] in self?.coordinator?.windowWillClose() }
        observe(NSWindow.didBecomeKeyNotification) { [weak self] in self?.coordinator?.windowDidReopen() }
    }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        zoom?.pageWasMagnified()
    }

    override func smartMagnify(with event: NSEvent) {
        super.smartMagnify(with: event)
        // WebKit animates to the part of the page that was tapped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.zoom?.pageWasMagnified() }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        isContextMenuOpen = true
    }

    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        isContextMenuOpen = false
        contextMenuClosedAt = Date()
    }
}

extension HTMLPreviewView {
    @MainActor
    final class Coordinator: NSObject {
        static let world = WKContentWorld.world(name: "Monknot")
        static let messageHandlerName = "monknotHTMLPreview"
        /// How long typing in Source rests before the page shows the new text.
        static let typingPause: TimeInterval = 0.4
        /// A page still loading after this shows as far as it has come.
        private static let longestCover: TimeInterval = 1.5
        /// A page that answers nothing for this long when it has to leave is stuck in a script.
        private static let longestSilence: TimeInterval = 2

        var onOpenLink: (String) -> Void = { _ in }
        var onScrollPositionChange: (DocumentScrollPosition) -> Void = { _ in }
        var onFragmentChange: (String?) -> Void = { _ in }
        var onVisibleSourceLineChange: (Int) -> Void = { _ in }
        var onSearchResult: (DocumentSearchResult) -> Void = { _ in }
        var syncScrollEnabled = false
        var backdrop = NSColor.textBackgroundColor

        private let fileURL: URL
        private let readableURL: URL
        private let openingURL: URL
        private weak var webView: HTMLPreviewWebView?
        private var urlObservation: NSKeyValueObservation?

        /// What the page shows, or is loading.
        private var shown: HTMLPreviewSource?
        /// Unsaved text waiting for typing to pause.
        private var awaited: HTMLPreviewSource?
        private var typingTimer: DispatchWorkItem?
        /// The load in progress or last finished that Monknot started, not the page.
        private var ownNavigation: WKNavigation?
        /// The load of the saved file that comes before unsaved text in a new web view.
        private var openingNavigation: WKNavigation?
        /// WebKit lets the page read the workspace once a file has loaded from its URL.
        private var canReadWorkspace = false
        private var isWindowClosed = false
        private var lastCrash = Date.distantPast

        /// A load has started and the page on screen is still the one before it.
        private var awaitsPage = false
        /// The page's document is parsed and its script answers.
        private var isReady = false
        private var scrollPosition: DocumentScrollPosition?
        /// Where the page being loaded goes back to.
        private var place: DocumentScrollPosition?
        /// The page has shown before, so a load of it keeps the match find shows.
        private var hasSettled = false
        private var lastSearch: DocumentSearchRequest?
        private var search = (state: DocumentSearchState(), options: MonknotSearchOptions())
        private var sourceLineCount = 1
        private var pageLineCount: Int?
        private var targetLine: Int?
        private var appliedTargetLine: Int?
        private var lastSourceLine: Int?

        private var cover: NSView?
        private var coverGeneration = 0
        private var sheets: [NSWindow] = []
        private var dialogCount = 0
        private var refusesDialogs = false

        init(fileURL: URL, readableURL: URL, scrollPosition: DocumentScrollPosition?, fragment: String?) {
            self.fileURL = fileURL
            self.readableURL = readableURL
            self.scrollPosition = scrollPosition
            var components = URLComponents(url: fileURL, resolvingAgainstBaseURL: false)
            components?.fragment = fragment
            openingURL = components?.url ?? fileURL
        }

        func attach(to webView: HTMLPreviewWebView) {
            self.webView = webView
            webView.coordinator = self
            webView.navigationDelegate = self
            webView.uiDelegate = self
            urlObservation = webView.observe(\.url) { [weak self] webView, _ in
                MainActor.assumeIsolated {
                    guard let self, let url = webView.url, self.isThisPage(url) else { return }
                    self.onFragmentChange(URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment)
                }
            }
        }

        // MARK: Loading

        /// Shows `next`: the file at once, unsaved text once typing pauses.
        func show(_ next: HTMLPreviewSource) {
            guard !isWindowClosed else { return }
            guard var current = shown else {
                load(next)
                return
            }
            if current.alreadyShows(next) {
                stopWaitingForTyping()
                current.text = next.text ?? current.text
                current.fileSignature = next.fileSignature ?? current.fileSignature
                current.hasUnsavedChanges = next.hasUnsavedChanges
                shown = current
            } else if !next.hasUnsavedChanges {
                load(next)
            } else if awaited != next {
                stopWaitingForTyping()
                awaited = next
                let timer = DispatchWorkItem { [weak self] in self?.load(next) }
                typingTimer = timer
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.typingPause, execute: timer)
            }
        }

        private func stopWaitingForTyping() {
            typingTimer?.cancel()
            typingTimer = nil
            awaited = nil
        }

        private func load(_ source: HTMLPreviewSource) {
            guard let webView else { return }
            stopWaitingForTyping()
            coverPage()
            place = scrollPosition
            endPageIfStuck()
            shown = source
            shown?.fileSignature = WorkspaceStore.fileSignature(for: fileURL)
            // A load that has not let the page read the workspace yet goes on, then shows this text.
            guard openingNavigation == nil else { return }
            awaitsPage = true
            if !source.hasUnsavedChanges {
                // A reload reads the page's stylesheets and scripts again too.
                ownNavigation = canReadWorkspace
                    ? webView.reload()
                    : webView.loadFileURL(pageURL, allowingReadAccessTo: readableURL)
            } else if canReadWorkspace {
                showUnsavedText()
            } else {
                openingNavigation = webView.loadFileURL(pageURL, allowingReadAccessTo: readableURL)
            }
        }

        private func showUnsavedText() {
            guard let webView, let text = shown?.text else { return }
            awaitsPage = true
            ownNavigation = webView.loadSimulatedRequest(URLRequest(url: pageURL), responseHTML: text)
        }

        /// The page's URL with the query and fragment it has now. A load must name it exactly: for
        /// another fragment WebKit would only scroll.
        private var pageURL: URL {
            webView?.url.flatMap { isThisPage($0) ? $0 : nil } ?? openingURL
        }

        private func isThisPage(_ url: URL) -> Bool {
            url.isFileURL && url.path == fileURL.path
        }

        /// The document is parsed: put it where it was, search it and follow Source.
        private func pageIsReady() {
            isReady = true
            settlePage()
            uncoverPage()
        }

        private func settlePage() {
            if let place {
                run("restoreScroll(\(place.x), \(place.y))")
            }
            lastSearch = nil
            applySearch(search.state, options: search.options, isNewPage: true)
            pageLineCount = nil
            applySync(targetLine: targetLine, lineCount: sourceLineCount)
            hasSettled = true
        }

        // MARK: Stopping

        func windowWillClose() {
            isWindowClosed = true
            stopPage()
        }

        /// A closed window that shows again shows its page again.
        func windowDidReopen() {
            guard isWindowClosed, let webView else { return }
            isWindowClosed = false
            webView.navigationDelegate = self
            webView.uiDelegate = self
            webView.setAllMediaPlaybackSuspended(false)
            if let stopped = shown {
                shown = nil
                show(stopped)
            }
        }

        func tearDown() {
            stopPage()
            urlObservation = nil
            guard let controller = webView?.configuration.userContentController else { return }
            controller.removeScriptMessageHandler(forName: Self.messageHandlerName, contentWorld: Self.world)
            controller.removeAllUserScripts()
        }

        /// Leaves the page, so its scripts, timers and sound end now and not when WebKit frees it.
        private func stopPage() {
            stopWaitingForTyping()
            removeCover()
            isReady = false
            canReadWorkspace = false
            openingNavigation = nil
            ownNavigation = nil
            sheets.forEach { $0.sheetParent?.endSheet($0, returnCode: .cancel) }
            guard let webView else { return }
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.stopLoading()
            webView.setAllMediaPlaybackSuspended(true)
            webView.loadHTMLString("", baseURL: nil)
            endPageIfStuck()
        }

        /// Asks the page that is about to leave where it is scrolled to. A script that never returns
        /// keeps its page from answering and leaving, and its process busy even once the web view is
        /// gone, so such a page ends with its process; WebKit offers that only privately.
        private func endPageIfStuck() {
            guard let webView, shown != nil, sheets.isEmpty else { return }
            let hasPlace = isReady
            var answers = false
            webView.evaluateJavaScript("({ x: window.scrollX, y: window.scrollY })", in: nil, in: Self.world) { [weak self] result in
                answers = true
                guard hasPlace, let self, self.awaitsPage, let position = try? result.get() else { return }
                self.place = WebViewBridge.scrollPosition(from: position)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.longestSilence) { [weak self] in
                let endProcess = NSSelectorFromString("_killWebContentProcessAndResetState")
                guard !answers, self?.sheets.isEmpty != false, webView.responds(to: endProcess) else { return }
                self?.lastCrash = .distantPast
                webView.perform(endProcess)
            }
        }

        // MARK: Cover

        /// Holds what is on screen over the page while it loads, so a reload never flashes white or
        /// shows the page's top before its place is found. A new web view holds the theme's surface.
        private func coverPage() {
            guard let webView else { return }
            coverGeneration &+= 1
            defer { removeCover(after: Self.longestCover) }
            guard cover == nil else { return }
            let cover = PageCover(frame: webView.bounds)
            cover.autoresizingMask = [.width, .height]
            cover.wantsLayer = true
            if shown == nil {
                cover.layer?.backgroundColor = backdrop.cgColor
            } else if let window = webView.window, webView.bounds.width >= 1, webView.bounds.height >= 1,
                      let picture = webView.bitmapImageRepForCachingDisplay(in: webView.bounds) {
                webView.cacheDisplay(in: webView.bounds, to: picture)
                cover.layer?.contents = picture.cgImage
                cover.layer?.contentsGravity = .topLeft
                cover.layer?.contentsScale = window.backingScaleFactor
            } else {
                return
            }
            webView.addSubview(cover)
            self.cover = cover
        }

        /// Takes the cover away once the page has drawn twice, or soon if it never does.
        private func uncoverPage() {
            guard cover != nil, let webView else { return }
            let generation = coverGeneration
            webView.callAsyncJavaScript(
                "await new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done))); return true;",
                arguments: [:],
                in: nil,
                in: Self.world
            ) { [weak self] _ in
                guard let self, generation == self.coverGeneration else { return }
                self.removeCover()
            }
            removeCover(after: 0.25)
        }

        private func removeCover(after delay: TimeInterval) {
            let generation = coverGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, generation == self.coverGeneration else { return }
                self.removeCover()
            }
        }

        private func removeCover() {
            coverGeneration &+= 1
            cover?.removeFromSuperview()
            cover = nil
        }

        private final class PageCover: NSView {
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
            override func isAccessibilityElement() -> Bool { false }
        }

        // MARK: Page script

        /// Runs one of the page script's functions. Nothing the page defines can stand in for it.
        private func run(_ call: String, then report: ((Any?) -> Void)? = nil) {
            webView?.evaluateJavaScript("monknotPreview.\(call) ?? null", in: nil, in: Self.world) { result in
                report?(try? result.get())
            }
        }

        func applySearch(_ state: DocumentSearchState, options: MonknotSearchOptions, isNewPage: Bool = false) {
            search = (state, options)
            guard isReady else { return }
            let request = DocumentSearchRequest(state, options: options)
            guard request != lastSearch else { return }
            lastSearch = request
            var payload = WebViewBridge.searchPayload(request)
            payload["keepsPlace"] = isNewPage && (hasSettled || place != nil)
            payload["shownIndex"] = isNewPage && hasSettled ? state.currentIndex : 0
            guard let json = try? WebViewBridge.literal(payload) else { return }
            run("search(\(json))") { [weak self] value in
                self?.onSearchResult(WebViewBridge.searchResult(from: value))
            }
        }

        func applySync(targetLine: Int?, lineCount: Int) {
            sourceLineCount = max(lineCount, 1)
            self.targetLine = targetLine
            guard isReady, syncScrollEnabled else { return }
            if pageLineCount != sourceLineCount {
                pageLineCount = sourceLineCount
                run("setLineCount(\(sourceLineCount))")
            }
            guard let targetLine, targetLine > 0, targetLine != appliedTargetLine else { return }
            appliedTargetLine = targetLine
            place = nil
            run("scrollToLine(\(targetLine))")
        }

        // MARK: Links

        /// Opens a link the user followed. Scripts can click links and change the page's address too,
        /// so a link counts only right after a press in its frame, or a choice in the context menu.
        private func openLink(_ url: URL, from frame: WKFrameInfo) {
            guard let webView else { return }
            let destination = url.absoluteString
            guard destination.utf8.count <= 16_384 else { return }
            if webView.contextMenuWasJustUsed {
                onOpenLink(destination)
                return
            }
            webView.evaluateJavaScript("monknotPreview.wasJustPressed()", in: frame, in: Self.world) { [weak self] result in
                if (try? result.get()) as? Bool == true { self?.onOpenLink(destination) }
            }
        }

        // MARK: Sheets

        private typealias SheetAnswer = (NSApplication.ModalResponse) -> Void

        /// Shows a sheet with `begin` and keeps track of it, so that a page that stops takes its
        /// sheet with it, answered as cancelled.
        private func present(_ sheet: NSWindow, with begin: (@escaping SheetAnswer) -> Void, answer: @escaping SheetAnswer) {
            sheets.append(sheet)
            begin { [weak self] response in
                self?.sheets.removeAll { $0 === sheet }
                answer(response)
            }
        }

        /// A page's alert, confirm or prompt. From the second on, the sheet offers to stop them, so a
        /// page that keeps asking cannot hold the window.
        private func askForPage(_ message: String, canCancel: Bool, field: NSTextField? = nil, _ answer: @escaping (Bool) -> Void) {
            guard !refusesDialogs, let window = webView?.window, window.isVisible else {
                answer(false)
                return
            }
            dialogCount += 1
            let alert = NSAlert()
            alert.messageText = fileURL.lastPathComponent
            alert.informativeText = message
            alert.addButton(withTitle: "OK")
            if canCancel { alert.addButton(withTitle: "Cancel") }
            alert.accessoryView = field
            alert.window.initialFirstResponder = field
            alert.showsSuppressionButton = dialogCount > 1
            alert.suppressionButton?.title = "Stop messages from this page"
            present(alert.window, with: { alert.beginSheetModal(for: window, completionHandler: $0) }) { [weak self] response in
                if alert.suppressionButton?.state == .on { self?.refusesDialogs = true }
                answer(response == .alertFirstButtonReturn)
            }
        }
    }
}

// MARK: - Navigation

extension HTMLPreviewView.Coordinator: WKNavigationDelegate {
    /// The web view only ever shows this document: its own page, at any query or fragment. What else
    /// the page leads to opens through Monknot, when the user followed it.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        // The saved file a new web view loads first is never seen, so its scripts do not run.
        preferences.allowsContentJavaScript = openingNavigation == nil
        guard let url = action.request.url else {
            decisionHandler(.cancel, preferences)
            return
        }
        if action.shouldPerformDownload {
            webView.evaluateJavaScript("monknotPreview.wasJustPressed()", in: action.sourceFrame, in: Self.world) { result in
                decisionHandler((try? result.get()) as? Bool == true ? .download : .cancel, preferences)
            }
        } else if let frame = action.targetFrame, !frame.isMainFrame {
            let schemes = ["http", "https", "file", "about", "data", "blob"]
            decisionHandler(schemes.contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel, preferences)
        } else if action.targetFrame != nil, isThisPage(url) {
            decisionHandler(.allow, preferences)
        } else {
            decisionHandler(.cancel, preferences)
            // Opening a form's address without what it posts would not be what the user sent.
            if action.request.httpMethod != "POST" { openLink(url, from: action.sourceFrame) }
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        isReady = false
        if let openingNavigation, navigation === openingNavigation {
            self.openingNavigation = nil
            canReadWorkspace = true
            if shown?.hasUnsavedChanges == true {
                showUnsavedText()
            } else if let shown {
                load(shown)
            }
        } else if navigation !== ownNavigation, shown?.hasUnsavedChanges == true {
            // The page reloaded itself, from disk.
            coverPage()
            place = scrollPosition
            showUnsavedText()
        } else {
            awaitsPage = false
            if navigation !== ownNavigation { place = nil }
            canReadWorkspace = canReadWorkspace || shown?.hasUnsavedChanges == false
        }
    }

    /// Scripts and images have had their turn, so the page has its full height and text.
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard isReady else { return }
        settlePage()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadDidFail(navigation)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        loadDidFail(navigation)
    }

    private func loadDidFail(_ navigation: WKNavigation?) {
        guard let navigation else { return }
        if navigation === openingNavigation {
            // The file is gone. Its unsaved text still shows, without the files it uses.
            openingNavigation = nil
            showUnsavedText()
        } else if navigation === ownNavigation {
            removeCover()
        }
    }

    /// Loads a page whose process ended again, but not one that ends it each time.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isReady = false
        canReadWorkspace = false
        openingNavigation = nil
        let isRepeated = Date().timeIntervalSince(lastCrash) < 10
        lastCrash = Date()
        if !isRepeated, let shown { load(shown) } else { removeCover() }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        HTMLPreviewDownload.start(download, over: webView.window)
    }
}

// MARK: - Dialogs and files

extension HTMLPreviewView.Coordinator: WKUIDelegate {
    /// A page gets no window of its own: what it would show there opens as a link does.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = action.request.url, !url.absoluteString.isEmpty, url.absoluteString != "about:blank" {
            openLink(url, from: action.sourceFrame)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        askForPage(message, canCancel: false) { _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        askForPage(message, canCancel: true, completionHandler)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        let field = NSTextField(string: defaultText ?? "")
        field.frame = NSRect(x: 0, y: 0, width: 240, height: 24)
        askForPage(prompt, canCancel: true, field: field) { completionHandler($0 ? field.stringValue : nil) }
    }

    func webView(
        _ webView: WKWebView,
        runOpenPanelWith parameters: WKOpenPanelParameters,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor ([URL]?) -> Void
    ) {
        guard let window = webView.window else {
            completionHandler(nil)
            return
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        present(panel, with: { panel.beginSheetModal(for: window, completionHandler: $0) }) {
            completionHandler($0 == .OK ? panel.urls : nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        decisionHandler(.deny)
    }
}

/// One file a page offered, from the sheet that asks where to save it until it is there. It goes on
/// when the page's tab is left.
@MainActor
private final class HTMLPreviewDownload: NSObject, WKDownloadDelegate {
    private static var running: Set<HTMLPreviewDownload> = []

    private weak var window: NSWindow?
    private var destination: URL?
    /// The system's folder for replacing `destination`. The file is written there first, so a failed
    /// download never costs the file it replaces.
    private var replacementFolder: URL?
    private var part: URL? { replacementFolder?.appendingPathComponent("download") }

    static func start(_ download: WKDownload, over window: NSWindow?) {
        let delegate = HTMLPreviewDownload()
        delegate.window = window
        download.delegate = delegate
        running.insert(delegate)
    }

    func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping @MainActor (URL?) -> Void
    ) {
        guard let window else {
            completionHandler(nil)
            finish(with: nil)
            return
        }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = suggestedFilename
        panel.beginSheetModal(for: window) { response in
            self.destination = response == .OK ? panel.url : nil
            do {
                self.replacementFolder = try self.destination.map {
                    try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: $0, create: true)
                }
                completionHandler(self.part)
                // WebKit reports nothing more about a download refused in the sheet.
                if self.destination == nil { self.finish(with: nil) }
            } catch {
                completionHandler(nil)
                self.finish(with: error)
            }
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let part, let destination else { return }
        do {
            if FileManager.default.fileExists(atPath: destination.path) {
                _ = try FileManager.default.replaceItemAt(destination, withItemAt: part)
            } else {
                try FileManager.default.moveItem(at: part, to: destination)
            }
            finish(with: nil)
        } catch {
            finish(with: error)
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        finish(with: error)
    }

    private func finish(with error: Error?) {
        guard Self.running.remove(self) != nil else { return }
        if let replacementFolder { try? FileManager.default.removeItem(at: replacementFolder) }
        guard let error, let destination, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Could not save “\(destination.lastPathComponent)”"
        alert.informativeText = error.localizedDescription
        alert.beginSheetModal(for: window)
    }
}

// MARK: - Page script

extension HTMLPreviewView.Coordinator: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !isWindowClosed, let body = message.body as? [String: Any] else { return }
        if body["ready"] != nil {
            if !awaitsPage { pageIsReady() }
            return
        }
        guard isReady else { return }
        let position = WebViewBridge.scrollPosition(from: body)
        if position.isMeaningfullyDifferent(from: scrollPosition) {
            scrollPosition = position
            onScrollPositionChange(position)
        }
        let sourceLine = WebViewBridge.sourceLine(from: body)
        guard syncScrollEnabled, sourceLine > 0, sourceLine != lastSourceLine else { return }
        lastSourceLine = sourceLine
        onVisibleSourceLineChange(sourceLine)
    }

    /// Find, scrolling and the user's presses. It runs in Monknot's own content world: it shares the
    /// page's document but none of its globals, so neither sees or can change the other's functions.
    /// It never changes the document: matches are drawn with the CSS Custom Highlight API.
    static let pageScript = WKUserScript(
        source: #"""
        (() => {
          "use strict";

          let pressedAt = -Infinity;
          let hasMoved = false;
          for (const type of ["mousedown", "mouseup", "click", "keydown"]) {
            window.addEventListener(type, (event) => {
              if (event.isTrusted) pressedAt = performance.now();
            }, true);
          }
          for (const type of ["mousedown", "keydown", "wheel"]) {
            window.addEventListener(type, () => { hasMoved = true; }, { capture: true, passive: true });
          }
          const wasJustPressed = () => performance.now() - pressedAt < 1000;
          window.monknotPreview = { wasJustPressed };
          if (window !== window.top) return;

          const post = (message) => window.webkit.messageHandlers.monknotHTMLPreview.postMessage(message);

          // Scrolling

          let lineCount = 1;
          let isReporting = false;
          // Where Monknot last scrolled the page: that scroll is not the reader's, so Source stays.
          let ownTop = null;
          let restoring = null;

          window.addEventListener("scroll", () => {
            if (isReporting) return;
            isReporting = true;
            requestAnimationFrame(() => {
              isReporting = false;
              const message = { x: window.scrollX, y: window.scrollY };
              if (ownTop === null || Math.abs(window.scrollY - ownTop) >= 1) message.sourceLine = visibleLine();
              ownTop = null;
              post(message);
            });
          }, { passive: true });

          const scrollRange = () => Math.max(0, document.documentElement.scrollHeight - window.innerHeight);

          function visibleLine() {
            const range = scrollRange();
            const fraction = range > 0 ? window.scrollY / range : 0;
            return Math.max(1, Math.min(lineCount, Math.round(fraction * (lineCount - 1)) + 1));
          }

          function scrollPage(left, top) {
            window.scrollTo({ left, top, behavior: "instant" });
            ownTop = window.scrollY;
          }

          function scrollToLine(line) {
            const fraction = lineCount > 1 ? (Math.min(line, lineCount) - 1) / (lineCount - 1) : 0;
            scrollPage(window.scrollX, fraction * scrollRange());
          }

          // A page that its scripts or images still build is too short at first, so keep at it until
          // the place exists, the reader moves, or two seconds pass.
          function restoreScroll(x, y) {
            restoring?.disconnect();
            restoring = null;
            if (hasMoved) return;
            const reach = () => {
              if (!hasMoved) scrollPage(x, y);
              return hasMoved || Math.abs(window.scrollY - y) < 1;
            };
            if (reach()) return;
            const observer = new ResizeObserver(() => { if (reach()) observer.disconnect(); });
            observer.observe(document.documentElement);
            if (document.body) observer.observe(document.body);
            restoring = observer;
            setTimeout(() => observer.disconnect(), 2000);
          }

          // Find

          const highlights = typeof Highlight === "function" && window.CSS?.highlights;
          const matchName = "monknot-match";
          const currentName = "monknot-current-match";
          let sheet = null;
          let query = "";
          let optionsKey = "";
          let serial = -1;
          let matches = [];
          let current = 0;

          function search(request) {
            const nextQuery = request.isPresented ? fold(request.query.trim(), request.isCaseSensitive).text : "";
            const nextOptions = `${request.isCaseSensitive}/${request.isWholeWord}`;
            const isNewQuery = nextQuery !== query || nextOptions !== optionsKey;
            const isStep = request.navigationSerial !== serial;
            query = nextQuery;
            optionsKey = nextOptions;
            serial = request.navigationSerial;
            matches = query ? findMatches(request) : [];

            if (request.shownIndex > 0) {
              current = Math.max(0, Math.min(request.shownIndex, matches.length) - 1);
            } else if (isNewQuery || current >= matches.length) {
              current = 0;
            } else if (isStep) {
              current += request.direction === "previous" ? matches.length - 1 : 1;
              current %= matches.length;
            }
            draw();
            if (matches.length > 0 && (isNewQuery || isStep) && !request.keepsPlace) reveal(matches[current]);
            return { currentIndex: matches.length > 0 ? current + 1 : 0, totalCount: matches.length };
          }

          function draw() {
            if (!highlights) {
              // Before macOS 14.2 WebKit has no custom highlights: select the match shown.
              const selection = window.getSelection();
              if (matches.length > 0) {
                selection.removeAllRanges();
                selection.addRange(matches[current]);
              }
              return;
            }
            if (matches.length === 0) {
              highlights.delete(matchName);
              highlights.delete(currentName);
              return;
            }
            if (!sheet) {
              sheet = new CSSStyleSheet();
              sheet.replaceSync(`
                ::highlight(${matchName}) { background-color: rgba(255, 214, 10, 0.42); }
                ::highlight(${currentName}) { background-color: rgba(255, 149, 0, 0.72); }
              `);
            }
            if (!document.adoptedStyleSheets.includes(sheet)) {
              document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
            }
            const all = new Highlight();
            for (const match of matches) all.add(match);
            const shown = new Highlight(matches[current]);
            shown.priority = 1;
            highlights.set(matchName, all);
            highlights.set(currentName, shown);
          }

          /// Brings a match to the middle of the window, and into view in any box that scrolls it.
          function reveal(range) {
            hasMoved = true;
            for (let box = range.startContainer.parentElement; box && box !== document.scrollingElement; box = box.parentElement) {
              const style = getComputedStyle(box);
              if (!/auto|scroll/.test(style.overflowX + style.overflowY)) continue;
              const frame = box.getBoundingClientRect();
              const match = range.getBoundingClientRect();
              if (match.top < frame.top || match.bottom > frame.bottom) {
                box.scrollTop += match.top - frame.top - (frame.height - match.height) / 2;
              }
              if (match.left < frame.left || match.right > frame.right) {
                box.scrollLeft += match.left - frame.left - (frame.width - match.width) / 2;
              }
            }
            const match = range.getBoundingClientRect();
            const isWide = match.left < 0 || match.right > window.innerWidth;
            window.scrollBy({
              top: match.top - (window.innerHeight - match.height) / 2,
              left: isWide ? match.left - (window.innerWidth - match.width) / 2 : 0,
              behavior: matchMedia("(prefers-reduced-motion: reduce)").matches ? "instant" : "smooth"
            });
          }

          /// The ranges of the query in the text the page shows. Text reads on across inline
          /// elements, so a word or a line of code in several colours is still found.
          function findMatches(request) {
            const found = [];
            for (const run of textRuns()) {
              const text = fold(run.text, request.isCaseSensitive);
              for (let index = text.text.indexOf(query); index >= 0; index = text.text.indexOf(query, index + query.length)) {
                const start = text.starts[index];
                const end = text.ends[index + query.length - 1];
                if (request.isWholeWord && !isWholeWord(run.text, start, end)) continue;
                const range = new Range();
                range.setStart(...run.position(start, false));
                range.setEnd(...run.position(end, true));
                if (isShown(range)) found.push(range);
              }
            }
            return found;
          }

          function isShown(range) {
            return range.getClientRects().length > 0
              && getComputedStyle(range.startContainer.parentElement).visibility === "visible";
          }

          function* textRuns() {
            const root = document.body ?? document.documentElement;
            const blocks = new Map();
            const blockOf = (element) => {
              if (!blocks.has(element)) {
                const isInline = element !== root && /^(inline|contents)$/.test(getComputedStyle(element).display);
                blocks.set(element, isInline && element.parentElement ? blockOf(element.parentElement) : element);
              }
              return blocks.get(element);
            };
            const walker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT | NodeFilter.SHOW_ELEMENT, (node) =>
              node.nodeType === Node.ELEMENT_NODE && /^(script|style|noscript|template)$/i.test(node.localName)
                ? NodeFilter.FILTER_REJECT
                : NodeFilter.FILTER_ACCEPT
            );
            let run = null;
            let block = null;
            while (walker.nextNode()) {
              const node = walker.currentNode;
              const isText = node.nodeType === Node.TEXT_NODE;
              const nextBlock = isText ? blockOf(node.parentElement ?? root) : null;
              if (run && (isText ? nextBlock !== block : node.localName === "br")) {
                yield run;
                run = null;
              }
              if (!isText) continue;
              run ??= new TextRun();
              run.add(node);
              block = nextBlock;
            }
            if (run) yield run;
          }

          class TextRun {
            text = "";
            nodes = [];

            add(node) {
              this.nodes.push({ node, start: this.text.length });
              this.text += node.data;
            }

            /// The text node and offset at `index`; at a boundary, the end of the node before.
            position(index, isEnd) {
              let low = 0;
              let high = this.nodes.length - 1;
              while (low < high) {
                const middle = (low + high + 1) >> 1;
                const start = this.nodes[middle].start;
                if (isEnd ? start < index : start <= index) low = middle; else high = middle - 1;
              }
              return [this.nodes[low].node, index - this.nodes[low].start];
            }
          }

          /// `value` without accents, with white space as the page shows it, and in lower case unless
          /// case counts. `starts` and `ends` lead each of its characters back to `value`.
          function fold(value, isCaseSensitive) {
            const starts = [];
            const ends = [];
            let text = "";
            let end = 0;
            for (const character of value) {
              const start = end;
              end += character.length;
              let token = character;
              if (/\s/.test(character)) {
                token = " ";
              } else if (character > "\x7f") {
                token = character.normalize("NFD").replace(/\p{M}/gu, "");
              }
              if (token === "" || (token === " " && text.endsWith(" "))) {
                // An accent, or more white space, belongs to the character before it.
                if (ends.length > 0) ends[ends.length - 1] = end;
                continue;
              }
              if (!isCaseSensitive) token = token.toLocaleLowerCase();
              text += token;
              for (let offset = 0; offset < token.length; offset += 1) {
                starts.push(start);
                ends.push(end);
              }
            }
            return { text, starts, ends };
          }

          function isWholeWord(value, start, end) {
            const isWord = (character) => /[\p{L}\p{N}\p{M}\p{Pc}]/u.test(character ?? "");
            return !isWord([...value.slice(Math.max(0, start - 2), start)].pop())
              && !isWord([...value.slice(end, end + 2)].shift());
          }

          Object.assign(window.monknotPreview, {
            restoreScroll,
            scrollToLine,
            search,
            setLineCount(count) { lineCount = count; }
          });

          const ready = () => post({ ready: true });
          if (document.readyState === "loading") {
            document.addEventListener("DOMContentLoaded", ready, { once: true, capture: true });
          } else {
            ready();
          }
        })();
        """#,
        injectionTime: .atDocumentStart,
        forMainFrameOnly: false,
        in: world
    )
}
