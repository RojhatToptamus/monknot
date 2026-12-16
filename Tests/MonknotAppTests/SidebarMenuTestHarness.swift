import AppKit
import MonknotCore
import SwiftUI
import XCTest
@testable import MonknotApp

/// A real `SidebarView` hosted in a window over a real `WorkspaceStore`, driven the way a person
/// drives it: right-clicks build the row's real context menu, menu items are performed, and rows
/// are identified by what their own "Copy Path" item reports.
///
/// The sidebar's Copy, Cut and Paste use the harness's own private `pasteboard`, never
/// `NSPasteboard.general`. Never performs Reveal in Finder; the store's Move to Trash, from
/// `makeWorkspaceStore`, leaves the user's Trash alone.
@MainActor
final class SidebarMenuHarness {
    let store: WorkspaceStore
    let window: NSWindow
    let host: NSView
    let root: URL
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("MonknotSidebarTests-\(UUID().uuidString)"))
    var copiedPaths: [URL] = []
    var copiedRelativePaths: [URL] = []
    var exportedPDFs: [String] = []
    var openedDocumentIDs: [String] = []
    /// Where each open asked keyboard focus to go.
    var openedDocumentFocus: [SidebarDocumentOpenFocus] = []
    private let defaultsSuiteName = "Monknot.SidebarTests.\(UUID().uuidString)"
    /// The saved workspaces the header's switcher lists.
    let library: WorkspaceLibraryStore
    /// What the switcher's rows did: the workspaces chosen and removed, Add Workspace… and Manage
    /// Workspaces….
    var switchedWorkspaces: [SavedWorkspaceEntry] = []
    var removedWorkspaces: [SavedWorkspaceEntry] = []
    var addWorkspaceCount = 0
    var manageWorkspacesCount = 0

    private enum SwitcherAction {
        case switched(SavedWorkspaceEntry)
        case removed(SavedWorkspaceEntry)
        case add
        case manage
    }

    /// `savedWorkspaces` go into the library in order; a removed one leaves it, as in the app.
    init(store: WorkspaceStore, root: URL, theme: AppTheme = .defaultDark, savedWorkspaces: [URL] = []) {
        self.store = store
        self.root = root
        let defaults = UserDefaults(suiteName: defaultsSuiteName)!
        let library = WorkspaceLibraryStore(userDefaults: defaults)
        for url in savedWorkspaces {
            library.add(url)
        }
        self.library = library
        let search = WorkspaceSearchState()
        var copiedPathsSink: (URL) -> Void = { _ in }
        var copiedRelativeSink: (URL) -> Void = { _ in }
        var exportSink: (WorkspaceDocument) -> Void = { _ in }
        var openSink: (String, SidebarDocumentOpenFocus) -> Void = { _, _ in }
        var switcherSink: (SwitcherAction) -> Void = { _ in }
        let view = SidebarView(
            store: store,
            workspaceLibrary: library,
            workspaceSearch: search,
            searchOptions: .constant(MonknotSearchOptions()),
            theme: theme,
            zoomScale: 1,
            openFolder: { switcherSink(.add) },
            switchWorkspace: { switcherSink(.switched($0)) },
            removeWorkspace: { switcherSink(.removed($0)) },
            manageWorkspaces: { switcherSink(.manage) },
            newMarkdown: {},
            exportPDF: { exportSink($0) },
            openDocument: { id, focus in openSink(id, focus) },
            openWorkspaceSearchResult: { _ in },
            showWorkspaceSearch: {},
            dismissWorkspaceSearch: {},
            workspaceSearchFocusChanged: { _ in },
            copyPath: { $0.forEach(copiedPathsSink) },
            copyRelativePath: { $0.forEach(copiedRelativeSink) },
            newItemRequest: .constant(nil),
            pasteboard: pasteboard
        )
        .frame(width: 280, height: 640)

        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 280, height: 640)
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        self.window = window
        self.host = host

        copiedPathsSink = { [weak self] in self?.copiedPaths.append($0.standardizedFileURL) }
        copiedRelativeSink = { [weak self] in self?.copiedRelativePaths.append($0.standardizedFileURL) }
        exportSink = { [weak self] in self?.exportedPDFs.append($0.id) }
        openSink = { [weak self] id, focus in
            self?.openedDocumentIDs.append(id)
            self?.openedDocumentFocus.append(focus)
            _ = store.selectDocument(id: id)
        }
        switcherSink = { [weak self] action in
            guard let self else { return }
            switch action {
            case .switched(let entry):
                self.switchedWorkspaces.append(entry)
            case .removed(let entry):
                self.removedWorkspaces.append(entry)
                _ = library.remove(id: entry.id)
            case .add:
                self.addWorkspaceCount += 1
            case .manage:
                self.manageWorkspacesCount += 1
            }
        }
    }

    /// Closes the window and removes what the sidebar saved: its library's defaults and the
    /// folders it kept open for this workspace.
    func close() {
        if let sheet = window.attachedSheet {
            window.endSheet(sheet)
        }
        window.orderOut(nil)
        window.contentView = nil
        pasteboard.releaseGlobally()
        UserDefaults().removePersistentDomain(forName: defaultsSuiteName)
        UserDefaults.standard.removeObject(forKey: WorkspaceTreeExpansionPersistence().key(for: root))
    }

    /// Waits until the tree shows its rows and its height holds still for a moment: the sidebar
    /// opens its saved folders and reports row frames after it first appears. False when it never
    /// settled.
    @discardableResult
    func waitUntilLaidOut(timeout: TimeInterval = 3) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var lastHeight: CGFloat = -1
        var stableChecks = 0
        while Date() < deadline {
            let height = treeDocumentView?.bounds.height ?? 0
            if height > 0, !rows.isEmpty {
                stableChecks = height == lastHeight ? stableChecks + 1 : 0
                if stableChecks >= 3, contextMenu(row: 0) != nil { return true }
            }
            lastHeight = height
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
        return false
    }

    // MARK: Geometry

    private func treeScrollView() -> NSScrollView? {
        func find(_ view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView, scroll.documentView != nil,
               String(describing: type(of: scroll)).contains("SidebarNativeScrollView") {
                return scroll
            }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(host)
    }

    var treeDocumentView: NSView? { treeScrollView()?.documentView }

    /// Window-coordinate rect of the tree row at `index` (0-based), from the row primitive's geometry.
    func rowRect(_ index: Int) -> NSRect? {
        guard let documentView = treeDocumentView else { return nil }
        let theme = AppTheme.defaultDark
        let rowHeight = MonknotMetrics.scale(MonknotMetrics.rowHeightBase, theme: theme, zoomScale: 1)
        let spacing = MonknotMetrics.scale(MonknotMetrics.rowGapBase, theme: theme, zoomScale: 1)
        let top = MonknotMetrics.scale(MonknotMetrics.listTopInsetBase, theme: theme, zoomScale: 1)
        let y = top + CGFloat(index) * (rowHeight + spacing)
        let local = NSRect(x: 20, y: y, width: documentView.bounds.width - 40, height: rowHeight)
        let flipped = documentView.isFlipped
            ? local
            : NSRect(x: local.minX, y: documentView.bounds.height - local.maxY, width: local.width, height: local.height)
        return documentView.convert(flipped, to: nil)
    }

    func rowCenter(_ index: Int) -> NSPoint? {
        rowRect(index).map { NSPoint(x: $0.midX, y: $0.midY) }
    }

    /// A point in the tree's empty space below the last row.
    func emptyTreePoint() -> NSPoint? {
        guard let scroll = treeScrollView() else { return nil }
        let frame = scroll.convert(scroll.bounds, to: nil)
        return NSPoint(x: frame.midX, y: frame.minY + 12)
    }

    // MARK: Context menus

    func rightMouseDown(at point: NSPoint) -> NSEvent? {
        NSEvent.mouseEvent(
            with: .rightMouseDown,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )
    }

    /// The context menu AppKit would show for a right-click at `point`: the hit view's menu, or
    /// the first one up its superview chain (NSView forwards an unanswered right-click upward).
    func contextMenu(at point: NSPoint) -> NSMenu? {
        guard let event = rightMouseDown(at: point),
              let contentView = window.contentView
        else { return nil }
        var view: NSView? = hitView(at: point, in: contentView)
        while let current = view {
            if let menu = current.menu(for: event) {
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                return menu
            }
            view = current.superview
        }
        return nil
    }

    /// `hitTest` takes a point in the receiver's superview's coordinates.
    func hitView(at windowPoint: NSPoint, in contentView: NSView) -> NSView? {
        let point = contentView.superview?.convert(windowPoint, from: nil) ?? windowPoint
        return contentView.hitTest(point)
    }

    func contextMenu(row index: Int) -> NSMenu? {
        rowCenter(index).flatMap(contextMenu(at:))
    }

    static func titles(_ menu: NSMenu?) -> [String] {
        (menu?.items ?? []).map { $0.isSeparatorItem ? "-" : $0.title }
    }

    static func item(_ title: String, in menu: NSMenu?) -> NSMenuItem? {
        menu?.items.first { $0.title == title }
    }

    @discardableResult
    func perform(_ title: String, in menu: NSMenu?) -> Bool {
        guard let menu, let index = menu.items.firstIndex(where: { $0.title == title }) else { return false }
        menu.performActionForItem(at: index)
        return true
    }

    /// The item the row at `index` acts on, as its own "Copy Path" item reports it.
    func rowURL(_ index: Int) -> URL? {
        guard let menu = contextMenu(row: index) else { return nil }
        let before = copiedPaths.count
        guard perform("Copy Path", in: menu), copiedPaths.count > before else { return nil }
        return copiedPaths.removeLast()
    }

    /// The rows the sidebar shows, from the folders it saves as open.
    var rows: [VisibleSidebarNode] {
        SidebarTreePresentation.visibleNodes(
            from: store.rootNode?.children ?? [],
            expandedFolderIDs: WorkspaceTreeExpansionPersistence().load(for: root) ?? []
        )
    }

    /// Their workspace-relative paths, top to bottom.
    var rowPaths: [String] {
        rows.map(\.dropTargetNode.relativePath)
    }

    /// The place of the row for `relativePath`, once the screen shows it there: after a file operation
    /// the tree is laid out again a moment later. Nil when it never does.
    func rowIndex(_ relativePath: String) -> Int? {
        let url = root.appendingPathComponent(relativePath).standardizedFileURL
        let deadline = Date().addingTimeInterval(2)
        repeat {
            if let index = rowPaths.firstIndex(of: relativePath), rowURL(index) == url { return index }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        } while Date() < deadline
        return nil
    }

    /// The same, read from the rows on screen: each row's own "Copy Path" item says what it is. A row
    /// builds its whole menu to answer, so only tests of the rows themselves read them this way.
    func rowPathsOnScreen(maxRows: Int = 16) -> [String] {
        var result: [String] = []
        for index in 0..<maxRows {
            guard let url = rowURL(index), url != root.standardizedFileURL else { break }
            let rel = String(url.path.dropFirst(root.standardizedFileURL.path.count + 1))
            if result.last == rel { break }
            result.append(rel)
        }
        return result
    }

    // MARK: Sheets

    var sheetWindow: NSWindow? { window.attachedSheet }

    func sheetTextField() -> NSTextField? {
        guard let content = sheetWindow?.contentView else { return nil }
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(content)
    }

    /// Replaces the sheet's name with `name` the way typing does, then presses Return.
    func submitSheet(name: String, expectClose: Bool = true) async {
        guard let sheet = sheetWindow, let field = sheetTextField() else { return }
        sheet.makeKey()
        sheet.makeFirstResponder(field)
        try? await Task.sleep(nanoseconds: 50_000_000)
        if let editor = field.currentEditor() as? NSTextView {
            editor.selectAll(nil)
            editor.insertText(name, replacementRange: editor.selectedRange())
        } else {
            field.stringValue = name
        }
        try? await Task.sleep(nanoseconds: 80_000_000)
        let returnDown = NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: sheet.windowNumber,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        )
        if let returnDown { sheet.sendEvent(returnDown) }
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard expectClose else { return }
        let deadline = Date().addingTimeInterval(2)
        while window.attachedSheet != nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Opens the sheet a menu item presents, waiting for any previous sheet to finish closing.
    func performAndWaitForSheet(_ title: String, in menu: NSMenu?) async -> Bool {
        var deadline = Date().addingTimeInterval(2)
        while window.attachedSheet != nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        guard perform(title, in: menu) else { return false }
        deadline = Date().addingTimeInterval(2)
        while window.attachedSheet == nil, Date() < deadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        return window.attachedSheet != nil
    }

    // MARK: Mouse

    func click(at point: NSPoint) async {
        await drag(from: point, to: point)
    }

    func drag(from start: NSPoint, to end: NSPoint, modifiers: NSEvent.ModifierFlags = []) async {
        var timestamp = ProcessInfo.processInfo.systemUptime
        func event(_ type: NSEvent.EventType, _ point: NSPoint, _ number: Int) -> NSEvent? {
            timestamp += 0.016
            return NSEvent.mouseEvent(
                with: type,
                location: point,
                modifierFlags: modifiers,
                timestamp: timestamp,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: number,
                clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            )
        }
        guard let down = event(.leftMouseDown, start, 1) else { return }
        window.sendEvent(down)
        try? await Task.sleep(nanoseconds: 30_000_000)
        if start != end {
            let steps = 12
            for step in 1...steps {
                let fraction = CGFloat(step) / CGFloat(steps)
                let point = NSPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
                if let dragged = event(.leftMouseDragged, point, 1 + step) {
                    window.sendEvent(dragged)
                }
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
        if let up = event(.leftMouseUp, end, 100) {
            window.sendEvent(up)
        }
    }
}

/// A scanner that can be held, so a file operation stays in flight while a test acts.
/// Holds scans until released. With `scansBeforeWaiting`, a held scan reads the disk first and
/// returns that result once released, as a scan that finishes after the disk changed does.
final class GatedWorkspaceScanner: WorkspaceDocumentScanning, @unchecked Sendable {
    private let base = WorkspaceDocumentScanner()
    private let lock = NSLock()
    private var gate: DispatchSemaphore?
    private var heldScanCount = 0
    let scansBeforeWaiting: Bool

    init(scansBeforeWaiting: Bool = false) {
        self.scansBeforeWaiting = scansBeforeWaiting
    }

    /// Scans waiting at the gate.
    var waitingScanCount: Int {
        lock.lock(); defer { lock.unlock() }
        return heldScanCount
    }

    func hold() {
        lock.lock(); gate = DispatchSemaphore(value: 0); lock.unlock()
    }

    func release() {
        lock.lock(); let current = gate; gate = nil; lock.unlock()
        current?.signal()
    }

    func scan(rootURL: URL) throws -> WorkspaceDocumentScanResult {
        let earlyResult = scansBeforeWaiting ? try base.scan(rootURL: rootURL) : nil
        lock.lock(); let current = gate; if current != nil { heldScanCount += 1 }; lock.unlock()
        if let current {
            _ = current.wait(timeout: .now() + 10)
            current.signal()
            lock.lock(); heldScanCount -= 1; lock.unlock()
        }
        return try earlyResult ?? base.scan(rootURL: rootURL)
    }
}

/// Shared helpers for the file-operation and sidebar menu suites: real stores on temporary workspaces.
@MainActor
class FileOperationsTestCase: WorkspaceStoreTestCase {
    // MARK: - Helpers

    func makeRoot() throws -> URL {
        try makeWorkspaceStoreTemporaryDirectory(prefix: "MonknotFileOperations").standardizedFileURL
    }

    func write(_ text: String, _ relativePath: String, in root: URL) throws {
        let url = root.appendingPathComponent(relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    func mkdir(_ relativePath: String, in root: URL) throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(relativePath), withIntermediateDirectories: true)
    }

    func names(_ relativePath: String, in root: URL) -> Set<String> {
        let path = relativePath.isEmpty ? root.path : root.appendingPathComponent(relativePath).path
        return Set((try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [])
    }

    func openStore(
        _ root: URL,
        scanner: (any WorkspaceDocumentScanning)? = nil,
        selecting: String? = nil,
        keepWatcher: Bool = false
    ) async throws -> WorkspaceStore {
        let store = scanner.map { makeWorkspaceStore(scanner: $0) } ?? makeWorkspaceStore()
        store.openWorkspace(root, selecting: selecting.map { root.appendingPathComponent($0) })
        let loaded = await waitUntil { !store.isBusy && store.rootNode != nil && store.workspaceURL != nil }
        XCTAssertTrue(loaded, "Workspace did not load")
        if !keepWatcher {
            store.testing_stopFileWatcher()
        }
        return store
    }

    func idle(_ store: WorkspaceStore) async {
        _ = await waitUntil { !store.isBusy }
    }

    func settle(_ store: WorkspaceStore) async {
        _ = await waitUntil { !store.isBusy }
        if let review = store.pendingMarkdownLinkMoveReview {
            store.confirmMarkdownLinkMoveReview(id: review.id)
            _ = await waitUntil { !store.isBusy }
        }
    }

    func doc(_ store: WorkspaceStore, _ relativePath: String) -> WorkspaceDocument? {
        store.documents.first { $0.relativePath == relativePath }
    }

    func makePasteboard() -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("MonknotFileOperations-\(UUID().uuidString)"))
    }

    func harness(_ store: WorkspaceStore, _ root: URL) async -> SidebarMenuHarness {
        let harness = SidebarMenuHarness(store: store, root: root)
        let laidOut = await harness.waitUntilLaidOut()
        XCTAssertTrue(laidOut, "The sidebar never showed its rows")
        return harness
    }
}

/// A Finder drag as AppKit hands it to a drop target, over a private pasteboard.
/// A drag from Finder, delivered straight to a drop target.
final class FakeDraggingInfo: NSObject, NSDraggingInfo {
    let pasteboard: NSPasteboard
    let location: NSPoint
    let sourceOperationMask: NSDragOperation
    weak var window: NSWindow?
    init(
        pasteboard: NSPasteboard,
        location: NSPoint,
        window: NSWindow,
        sourceOperationMask: NSDragOperation = [.copy, .move, .generic, .link]
    ) {
        self.pasteboard = pasteboard
        self.location = location
        self.window = window
        self.sourceOperationMask = sourceOperationMask
    }
    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { sourceOperationMask }
    var draggingLocation: NSPoint { location }
    var draggedImageLocation: NSPoint { location }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 4243 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination: Bool = false
    var numberOfValidItemsForDrop: Int = 1
    func enumerateDraggingItems(
        options enumOpts: NSDraggingItemEnumerationOptions = [],
        for view: NSView?,
        classes classArray: [AnyClass],
        searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
        using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

extension SidebarMenuHarness {
    /// The sidebar-wide Finder drop target (`FileURLDropTarget`).
    func sidebarDropView() -> NSView? {
        func find(_ view: NSView) -> NSView? {
            if String(describing: type(of: view)).contains("DropView") { return view }
            for sub in view.subviews { if let found = find(sub) { return found } }
            return nil
        }
        return find(host)
    }

    /// The tree scroll view's frame in window coordinates; Recents sit below it.
    func treeFrameInWindow() -> NSRect? {
        guard let documentView = treeDocumentView, let clip = documentView.superview, let scroll = clip.superview else { return nil }
        return scroll.convert(scroll.bounds, to: nil)
    }

    /// Context menus of the Recents rows, top to bottom (rows answer with an "Open" item).
    func recentsRowMenus() -> [NSMenu] {
        recentsRows().map(\.menu)
    }

    /// A point inside each Recents row, top to bottom, in window coordinates.
    func recentsRowPoints() -> [NSPoint] {
        recentsRows().map(\.point)
    }

    private func recentsRows() -> [(point: NSPoint, menu: NSMenu)] {
        guard let tree = treeFrameInWindow() else { return [] }
        var rows: [(point: NSPoint, menu: NSMenu)] = []
        var lastRowTop: CGFloat?
        var y = tree.minY - 2
        while y > 34 {
            let point = NSPoint(x: tree.midX, y: y)
            if let menu = contextMenu(at: point),
               menu.items.contains(where: { $0.title == "Open" }) {
                if lastRowTop == nil || lastRowTop! - y >= 30 {
                    rows.append((point, menu))
                    lastRowTop = y
                }
            }
            y -= 4
        }
        return rows
    }
}
