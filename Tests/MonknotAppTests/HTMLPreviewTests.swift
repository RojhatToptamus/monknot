import AppKit
import MonknotCore
import Network
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

/// An HTML file in Preview is the page Safari shows for the same file: its scripts run, its files
/// load from inside the workspace, its layout is its own, and it stops with its tab. Each test hosts
/// the real editor pane on files on disk.
@MainActor
final class HTMLPreviewTests: WorkspaceStoreTestCase {
    private var panes: [Pane] = []
    private var folders: [URL] = []

    override func setUp() async throws {
        try await super.setUp()
        _ = NSApplication.shared
    }

    override func tearDown() async throws {
        panes.forEach { $0.close() }
        panes.removeAll()
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders.removeAll()
        try await super.tearDown()
    }

    func testAPageRunsItsScriptsWithFilesFromItsWorkspaceOnly() async throws {
        let root = try makeWorkspace([
            "site/page.html": """
            <!doctype html><title>Report</title>
            <link rel="stylesheet" href="../assets/style.css">
            <script src="../assets/data.js"></script>
            <script src="../../outside.js"></script>
            <main id="list">empty</main>
            <script>
              document.getElementById('list').textContent = (window.items || ['missing']).join(', ');
              fetch('notes.txt').then(r => r.text(), () => 'refused').then(text => window.fetched = text);
            </script>
            """,
            "site/notes.txt": "private",
            "assets/style.css": "main { color: rgb(10, 20, 30); }",
            "assets/data.js": "window.items = ['north', 'south'];",
            "../outside.js": "window.outside = true;",
        ])
        let pane = try await openPane(root, "page.html", contentWidthPercent: 60)

        await pane.waitForPage("document.getElementById('list').textContent", toBe: "north, south")
        await pane.waitForPage("getComputedStyle(document.querySelector('main')).color", toBe: "rgb(10, 20, 30)")
        await pane.waitForPage("String(window.outside)", toBe: "undefined")
        await pane.waitForPage("String(window.fetched)", toBe: "refused")
        // Nothing of Monknot's shows in the page, and its layout is its own.
        await pane.waitForPage("String(window.webkit && Object.keys(window.webkit.messageHandlers || {}).length)", toBe: "undefined")
        await pane.waitForPage("Object.getOwnPropertyNames(window).filter(name => /monknot/i.test(name)).join()", toBe: "")
        await pane.waitForPage("String(document.querySelectorAll('[id*=monknot], [class*=monknot]').length)", toBe: "0")
        await pane.waitForPage("""
        (() => {
          const body = getComputedStyle(document.body);
          return [body.marginLeft, body.maxWidth, body.boxSizing, getComputedStyle(document.documentElement).overflowY].join(' ');
        })()
        """, toBe: "8px none content-box visible")
    }

    func testUnsavedTextShowsWithItsFilesOnceTypingPauses() async throws {
        let body = "<style>p { height: 3000px }</style><script>sessionStorage.runs = Number(sessionStorage.runs || 0) + 1</script>"
        func page(_ text: String) -> String {
            "<!doctype html><link rel=\"stylesheet\" href=\"style.css\"><p id=\"text\">\(text)</p>" + body
        }
        let root = try makeWorkspace(["page.html": page("saved"), "style.css": "p { color: rgb(1, 2, 3); }"])
        let pane = try await openPane(root, "page.html", split: true)
        await pane.waitForPage("document.getElementById('text')?.textContent", toBe: "saved")
        let webView = pane.webView
        // A page in a window that no display shows (a CI runner's) sends no scroll events and lays
        // out no further, so the place it keeps is checked only on a Mac's display.
        let checksPlace = ProcessInfo.processInfo.environment["CI"] != "true"
        if checksPlace {
            // The page may still be loading, and too short to scroll.
            await pane.waitForPage("(scrollTo(0, 900), String(scrollY))", toBe: "900")
            // Monknot hears of a scroll from the page a moment later; a reader takes longer to start typing.
            let heard = await waitWhileTheAppRuns {
                pane.store.selectedDocumentID.flatMap { pane.model.viewportStates[$0]?.htmlPreviewScrollPosition?.y } == 900
            }
            XCTAssertTrue(heard)
        }

        for count in 1...10 {
            pane.store.setDocumentText(page("draft \(count)"))
            try await Task.sleep(nanoseconds: 40_000_000)
        }
        await pane.waitForPage("document.getElementById('text').textContent", toBe: "draft 10")
        await pane.waitForPage("getComputedStyle(document.getElementById('text')).color", toBe: "rgb(1, 2, 3)")
        if checksPlace {
            await pane.waitForPage("String(scrollY)", toBe: "900")
        }
        await pane.waitForPage("sessionStorage.runs", toBe: "2")
        XCTAssertTrue(pane.webView === webView)

        // A preview opened on text that is already unsaved shows that text, with its files.
        pane.model.isSplitViewEnabled = false
        pane.model.editorMode = .source
        let closed = await waitWhileTheAppRuns { pane.webView == nil }
        XCTAssertTrue(closed)
        pane.model.editorMode = .preview
        await pane.waitForPage("document.getElementById('text').textContent", toBe: "draft 10")
        await pane.waitForPage("getComputedStyle(document.getElementById('text')).color", toBe: "rgb(1, 2, 3)")
    }

    /// Text with a script that never returns stops the page from loading anything; the next text
    /// replaces it all the same.
    func testAPageStuckInALoopGivesWayToTheNextText() async throws {
        let root = try makeWorkspace(["page.html": "<!doctype html><p>saved</p>"])
        let pane = try await openPane(root, "page.html", split: true)
        await pane.waitForPage("document.querySelector('p')?.textContent", toBe: "saved")
        pane.store.setDocumentText("<!doctype html><p>stuck</p><script>while (true) {}</script>")
        try await Task.sleep(nanoseconds: 1_000_000_000)
        pane.store.setDocumentText("<!doctype html><p>fixed</p>")
        // The typing pause, the stuck page's two silent seconds and a new web process.
        await pane.waitForPage("document.querySelector('p')?.textContent", toBe: "fixed", timeout: 15)
    }

    func testSourceAndThePageScrollTogether() async throws {
        let lines = (1...400).map { "<p>Line \($0)</p>" }.joined(separator: "\n")
        let root = try makeWorkspace(["page.html": "<!doctype html>\n\(lines)\n<script>window.scrollTo = null; window.requestAnimationFrame = null</script>"])
        let pane = try await openPane(root, "page.html", split: true)
        await pane.waitForPage("document.querySelector('p')?.textContent", toBe: "Line 1")
        let isHidden = try await pane.value("document.visibilityState") as? String == "hidden"
        try XCTSkipIf(isHidden, "WebKit sends a page no scroll events while no display shows it")
        let source = try XCTUnwrap(pane.window.contentView?.allDescendantsForTesting().compactMap { $0 as? NSTextView }.first)
        let scrollView = try XCTUnwrap(source.enclosingScrollView)

        try await pane.run("document.documentElement.scrollTop = document.documentElement.scrollHeight")
        let followed = await waitWhileTheAppRuns { scrollView.documentVisibleRect.minY > source.frame.height / 2 }
        XCTAssertTrue(followed, "Source is at \(scrollView.documentVisibleRect.minY) of \(source.frame.height)")
        let place = pane.store.selectedDocumentID.flatMap { pane.model.viewportStates[$0]?.htmlPreviewScrollPosition }
        XCTAssertGreaterThan(place?.y ?? 0, 1_000, "The tab keeps the page's place")

        try await Task.sleep(nanoseconds: 300_000_000)
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: source.frame.height / 4))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        await pane.waitForPage("String(Math.round(scrollY / (document.documentElement.scrollHeight - innerHeight) * 4))", toBe: "1")
    }

    func testFindCountsWhatThePagesScriptsWroteAndLeavesThePageAlone() async throws {
        let root = try makeWorkspace(["page.html": """
        <!doctype html><ul id="rows"></ul><p style="display: none">harbour</p>
        <script>
          for (let row = 0; row < 40; row += 1) {
            const item = document.createElement('li');
            item.innerHTML = row % 10 === 0 ? '<b>har</b>bour ' + row : 'row ' + row;
            document.getElementById('rows').append(item);
          }
          document.createTreeWalker = null;
          window.getComputedStyle = null;
          window.scrollTo = null;
          Array.prototype.push = () => { throw new Error('page'); };
        </script>
        """])
        let pane = try await openPane(root, "page.html")
        await pane.waitForPage("String(document.querySelectorAll('li').length)", toBe: "40")
        let before = try await pane.value("document.body.innerHTML + document.documentElement.scrollHeight") as? String

        pane.model.documentSearch.present()
        pane.model.documentSearch.setQuery("Harbour")
        let counted = await waitWhileTheAppRuns { pane.model.documentSearch.totalCount == 4 }
        XCTAssertTrue(counted, "Found \(pane.model.documentSearch.countText)")
        pane.model.documentSearch.findPrevious()
        let wrapped = await waitWhileTheAppRuns { pane.model.documentSearch.currentIndex == 4 }
        XCTAssertTrue(wrapped, "Shows \(pane.model.documentSearch.countText)")
        let after = try await pane.value("document.body.innerHTML + document.documentElement.scrollHeight") as? String
        XCTAssertEqual(after, before, "Highlights never change the page")
    }

    func testAFileOverTheTextLimitShowsInPreviewAndReloadsWhenItChanges() async throws {
        let padding = "<!--" + String(repeating: "x", count: Int(WorkspaceStore.interactiveTextOpenMaxBytes)) + "-->"
        let root = try makeWorkspace(["page.html": "<!doctype html><p id=\"text\">large</p>" + padding])
        let pane = try await openPane(root, "page.html")
        await pane.waitForPage("document.getElementById('text')?.textContent", toBe: "large")
        XCTAssertEqual(pane.store.documentText, "", "The store never reads a file this large")

        let file = root.appendingPathComponent("page.html")
        try ("<!doctype html><p id=\"text\">larger</p>" + padding).write(to: file, atomically: true, encoding: .utf8)
        pane.announceChange(to: file)
        await pane.waitForPage("document.getElementById('text')?.textContent", toBe: "larger")

        pane.model.editorMode = .source
        let closed = await waitWhileTheAppRuns { pane.webView == nil }
        XCTAssertTrue(closed)
        XCTAssertEqual(pane.store.documentLoadFailure?.message.contains("opens text files up to 4.0 MB"), true)
    }

    func testAChangeOnDiskReloadsThePageWhereItWas() async throws {
        let root = try makeWorkspace(["page.html": "<!doctype html><p id=\"text\" style=\"height: 3000px\">first</p>"])
        let pane = try await openPane(root, "page.html")
        await pane.waitForPage("document.getElementById('text')?.textContent", toBe: "first")
        let webView = pane.webView
        // The page may still be loading, and too short to scroll.
        await pane.waitForPage("(scrollTo(0, 700), String(scrollY))", toBe: "700")

        let file = root.appendingPathComponent("page.html")
        try "<!doctype html><p id=\"text\" style=\"height: 3000px\">second</p>".write(to: file, atomically: true, encoding: .utf8)
        pane.announceChange(to: file)
        await pane.waitForPage("document.getElementById('text')?.textContent", toBe: "second")
        await pane.waitForPage("String(scrollY)", toBe: "700")
        XCTAssertTrue(pane.webView === webView, "The page reloads in place")
    }

    func testLinksOpenThroughMonknotAndOnlyWhenClicked() async throws {
        let root = try makeWorkspace([
            "page.html": """
            <!doctype html><style>a { display: block; width: 200px; height: 30px }</style>
            <a id="web" href="https://example.invalid/guide">Guide</a>
            <a id="file" href="other.html#part" target="_blank">Other</a>
            <button id="button" onclick="location.href = 'other.html'">Next</button>
            <a id="section" href="#end">End</a>
            <p id="end" style="margin-top: 3000px; height: 2000px">end</p>
            <script>
              document.getElementById('web').click();
              document.getElementById('file').click();
              window.opened = String(window.open('https://example.invalid/popup'));
              location.href = 'other.html';
              window.settled = true;
            </script>
            """,
            "other.html": "<p>other</p>",
        ])
        let pane = try await openPane(root, "page.html")
        await pane.waitForPage("String(window.settled) + window.opened", toBe: "truenull")
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(pane.openedLinks, [], "A page opens nothing on its own")

        try await pane.click("#web")
        let openedWeb = await waitWhileTheAppRuns { pane.openedLinks == ["https://example.invalid/guide"] }
        XCTAssertTrue(openedWeb, "\(pane.openedLinks)")
        try await pane.click("#file")
        let file = root.appendingPathComponent("other.html").absoluteString + "#part"
        let openedFile = await waitWhileTheAppRuns { pane.openedLinks.last == file }
        XCTAssertTrue(openedFile, "\(pane.openedLinks)")
        try await pane.click("#button")
        let followedScript = await waitWhileTheAppRuns { pane.openedLinks.count == 3 }
        XCTAssertTrue(followedScript, "A button's script may leave the page as a link does")
        try await pane.click("#section")
        await pane.waitForPage("location.hash + (scrollY > 1000)", toBe: "#endtrue")
        XCTAssertEqual(pane.openedLinks.count, 3)
        await pane.waitForPage("String(window.settled)", toBe: "true")
    }

    /// From a link in one page to the part of another, through the window's own link handling. Coming
    /// back to a tab shows the part it was left at.
    func testALinkedPageOpensAtThePartItNames() async throws {
        let modeKey = "Monknot.editorMode"
        let previousMode = UserDefaults.standard.object(forKey: modeKey)
        UserDefaults.standard.set(EditorMode.preview.rawValue, forKey: modeKey)
        defer { UserDefaults.standard.set(previousMode, forKey: modeKey) }
        let root = try makeWorkspace([
            "index.html": "<!doctype html><a id=\"link\" href=\"deck.html#3\">Slide 3</a>",
            "deck.html": "<!doctype html><p id=\"slide\"></p><script>(onhashchange = () => document.getElementById('slide').textContent = 'slide ' + location.hash.slice(1))()</script>",
        ])
        defer {
            WorkspaceTabStatePersistence().remove(for: root)
            UserDefaults.standard.removeObject(forKey: WorkspaceTreeExpansionPersistence().key(for: root))
            UserDefaults.standard.removeObject(forKey: DocumentViewportStatePersistence().key(for: root))
        }
        let defaultsName = "HTMLPreviewTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        let store = makeWorkspaceStore()
        let pane = Pane(store: store, content: ContentView(
            store: store,
            themeStore: ThemeSettingsStore(defaults: defaults),
            workspaceLibrary: WorkspaceLibraryStore(userDefaults: defaults),
            terminationCoordinator: ApplicationTerminationCoordinator(),
            initialLayout: .init(showsSidebar: false, showsTerminal: false)
        ))
        panes.append(pane)
        store.openWorkspace(root, selecting: root.appendingPathComponent("index.html"))
        await pane.waitForPage("document.querySelector('a')?.textContent", toBe: "Slide 3")
        store.testing_stopFileWatcher()

        try await pane.click("#link")
        await pane.waitForPage("document.getElementById('slide')?.textContent", toBe: "slide 3")
        try await pane.run("location.hash = '4'")
        await pane.waitForPage("document.getElementById('slide').textContent", toBe: "slide 4")
        try await pane.open("index.html")
        await pane.waitForPage("document.querySelector('a')?.textContent", toBe: "Slide 3")
        try await pane.open("deck.html")
        await pane.waitForPage("document.getElementById('slide')?.textContent", toBe: "slide 4")
    }

    func testAPagesDialogsAndDownloadsAreSheets() async throws {
        let root = try makeWorkspace(["page.html": """
        <!doctype html><button id="save">Save</button>
        <script>
          function save() {
            const link = document.createElement('a');
            link.href = URL.createObjectURL(new Blob(['text']));
            link.download = 'notes.txt';
            link.click();
          }
          save();
          document.getElementById('save').onclick = save;
          setTimeout(() => { alert('Saved'); window.answers = [confirm('Continue?'), prompt('Name?', 'Ada')].join(); }, 400);
        </script>
        """])
        let pane = try await openPane(root, "page.html")
        for (message, accepts) in [("Saved", true), ("Continue?", false), ("Name?", true)] {
            let shown = await waitWhileTheAppRuns { pane.sheetText.contains(message) }
            guard shown else { return XCTFail("No sheet for \(message)") }
            try pane.answerSheet(accepting: accepts)
        }
        await pane.waitForPage("window.answers", toBe: "false,Ada")

        // The download the page started on its own never showed; one the user asks for asks where to.
        let idle = await waitWhileTheAppRuns { pane.window.attachedSheet == nil }
        XCTAssertTrue(idle)
        try await pane.click("#save")
        let asksWhere = await waitWhileTheAppRuns { (pane.window.attachedSheet as? NSSavePanel)?.nameFieldStringValue == "notes.txt" }
        XCTAssertTrue(asksWhere)
    }

    func testThePageStopsWithItsTabAndItsWindow() async throws {
        let server = try TickServer()
        defer { server.stop() }
        let port = try await server.port()
        let root = try makeWorkspace([
            "page.html": """
            <!doctype html><p>Clock</p>
            <script>let n = 0; setInterval(() => { new Image().src = 'http://127.0.0.1:\(port)/' + (n += 1); }, 30)</script>
            """,
            "other.html": "<p>other</p>",
            "note.txt": "note",
        ])
        for next in ["other.html", "note.txt", nil] {
            let pane = try await openPane(root, "page.html")
            // Held here, so the page stops because its view went away, not because WebKit freed it.
            let webView = try XCTUnwrap(pane.webView)
            let ticking = await waitWhileTheAppRuns { server.count > 3 }
            XCTAssertTrue(ticking)
            if let next {
                try await pane.open(next)
            } else {
                pane.window.close()
            }
            try await Task.sleep(nanoseconds: 300_000_000)
            server.reset()
            try await Task.sleep(nanoseconds: 500_000_000)
            XCTAssertEqual(server.count, 0, "The page still runs after \(next ?? "its window closed")")
            if next == nil {
                NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: pane.window)
                let runsAgain = await waitWhileTheAppRuns { server.count > 3 }
                XCTAssertTrue(runsAgain, "A window that shows again shows its page again")
            }
            withExtendedLifetime(webView) {}
            pane.close()
        }
    }

    func testAPageStartsQuietAndFollowsTheWindowsAppearance() async throws {
        let root = try makeWorkspace(["page.html": """
        <!doctype html><p>Sound</p><audio id="sound" src="tone.wav" autoplay></audio>
        <script>document.getElementById('sound').play().then(() => window.sound = 'plays', error => window.sound = error.name)</script>
        """])
        try DocumentFileTypeFixtures.writeWAV(to: root.appendingPathComponent("tone.wav"))
        let pane = try await openPane(root, "page.html", appearance: .darkAqua)
        await pane.waitForPage("window.sound", toBe: "NotAllowedError")
        await pane.waitForPage("String(matchMedia('(prefers-color-scheme: dark)').matches)", toBe: "true")
        // As in a browser, a page that names no colours is black on white in a dark window too.
        let image = try await XCTUnwrap(pane.webView).takeSnapshot(configuration: nil)
        let pixels = try XCTUnwrap(image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:)))
        let corner = try XCTUnwrap(pixels.colorAt(x: pixels.pixelsWide - 30, y: pixels.pixelsHigh - 30)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(corner.brightnessComponent, 0.98)

        pane.window.appearance = NSAppearance(named: .aqua)
        await pane.waitForPage("String(matchMedia('(prefers-color-scheme: dark)').matches)", toBe: "false")
    }

    /// A page zooms on its own: the workspace's zoom leaves it alone, the zoom keys leave the workspace
    /// alone, and it keeps its zoom and its place. In Source the keys are the workspace's.
    func testAPageZoomsApartFromTheWorkspace() async throws {
        let root = try makeWorkspace(["page.html": "<!doctype html><div style='height: 6000px'></div>", "other.html": "<p>other</p>"])
        let pane = try await openPane(root, "page.html")
        await pane.waitForPage("String(document.documentElement.scrollHeight > 5000)", toBe: "true")
        let innerWidth = try await pane.value("innerWidth") as? Double
        let width = try XCTUnwrap(innerWidth)
        func waitForZoom(_ zoom: Double) async {
            await pane.waitForPage("String(Math.round(\(width) / innerWidth * 100))", toBe: String(Int((zoom * 100).rounded())))
        }
        pane.model.zoomScale = 1.5
        await waitForZoom(1)

        XCTAssertTrue(MonknotPageZoomCommand.perform(.zoomIn, in: pane.window), "No page has focus, so the one shown zooms")
        XCTAssertTrue(pane.window.makeFirstResponder(pane.webView))
        XCTAssertTrue(MonknotPageZoomCommand.perform(.zoomIn, in: pane.window))
        await waitForZoom(1.25)
        XCTAssertEqual(pane.model.zoomScale, 1.5)

        // A pinch counts in the percentage, and the next step goes on from there.
        let webView = try XCTUnwrap(pane.webView as? HTMLPreviewWebView)
        webView.magnification = 1.2
        webView.zoom?.pageWasMagnified()
        XCTAssertEqual(webView.zoom?.value ?? 0, 1.5, accuracy: 0.001)
        MonknotPageZoomCommand.perform(.zoomIn, in: pane.window)
        XCTAssertEqual(webView.magnification, 1)
        await waitForZoom(1.75)

        try await pane.open("other.html")
        await pane.waitForPage("document.querySelector('p')?.textContent", toBe: "other")
        await waitForZoom(1)
        try await pane.open("page.html")
        await waitForZoom(1.75)
        MonknotPageZoomCommand.perform(.actualSize, in: pane.window)
        await waitForZoom(1)

        pane.model.editorMode = .source
        let editor = await waitWhileTheAppRuns {
            pane.window.contentView?.allDescendantsForTesting().contains { ($0 as? NSTextView).map(pane.window.makeFirstResponder) == true } == true
        }
        XCTAssertTrue(editor)
        XCTAssertFalse(MonknotPageZoomCommand.perform(.zoomIn, in: pane.window))
    }

    // MARK: - Fixtures

    /// A workspace outside the temporary folders, which WebKit's pages may read whatever the
    /// workspace is. `../name` writes beside the workspace.
    private func makeWorkspace(_ files: [String: String]) throws -> URL {
        let folder = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("MonknotHTMLPreviewTests-\(UUID().uuidString)", isDirectory: true)
        folders.append(folder)
        let root = folder.appendingPathComponent("workspace", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (path, contents) in files {
            let file = root.appendingPathComponent(path).standardizedFileURL
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: file, atomically: true, encoding: .utf8)
        }
        return root
    }

    private func openPane(
        _ root: URL,
        _ name: String,
        split: Bool = false,
        contentWidthPercent: Double = 100,
        appearance: NSAppearance.Name = .aqua
    ) async throws -> Pane {
        let store = makeWorkspaceStore()
        store.openWorkspace(root)
        let loaded = await waitWhileTheAppRuns { !store.isBusy && store.workspaceURL != nil }
        XCTAssertTrue(loaded, "Workspace did not load")
        store.testing_stopFileWatcher()
        let pane = Pane(store: store, split: split, contentWidthPercent: contentWidthPercent, appearance: appearance)
        panes.append(pane)
        try await pane.open(name)
        return pane
    }
}

/// `waitUntil`, with the window's own events delivered meanwhile as a running app would: a sheet
/// opens and a page loads through them.
@MainActor
private func waitWhileTheAppRuns(timeout: TimeInterval = 5, _ condition: @MainActor () async -> Bool) async -> Bool {
    await waitUntil(timeout: timeout) {
        deliverPendingAppKitEvents()
        return await condition()
    }
}

/// The editor pane in a window of its own, as `ContentView` mounts it, or the whole `ContentView`.
@MainActor
private final class Pane {
    let store: WorkspaceStore
    let model: EditorPaneModel
    let window: NSWindow

    convenience init(store: WorkspaceStore, split: Bool, contentWidthPercent: Double, appearance: NSAppearance.Name) {
        let model = EditorPaneModel(store: store)
        model.contentWidthPercent = contentWidthPercent
        model.isSplitViewEnabled = split
        self.init(
            store: store,
            model: model,
            content: EditorPaneHost(model: model).frame(width: 900, height: 600),
            appearance: appearance
        )
    }

    init<Content: View>(store: WorkspaceStore, model: EditorPaneModel? = nil, content: Content, appearance: NSAppearance.Name = .aqua) {
        self.store = store
        self.model = model ?? EditorPaneModel(store: store)
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = NSHostingView(rootView: content)
        window.orderFront(nil)
    }

    var webView: WKWebView? {
        window.contentView?.allDescendantsForTesting().lazy.compactMap { $0 as? WKWebView }.first
    }

    /// The addresses the page asked the app to open.
    var openedLinks: [String] { model.linkRequests.map(\.destination) }

    func open(_ name: String) async throws {
        let document = try XCTUnwrap(store.documents.first { $0.displayName == name })
        XCTAssertTrue(store.selectDocument(id: document.id))
        let showsPage = document.capabilities.canPreviewHTML && model.editorMode == .preview
        let opened = await waitWhileTheAppRuns { !self.store.isDocumentLoading && (self.webView != nil) == showsPage }
        XCTAssertTrue(opened)
    }

    func close() {
        window.attachedSheet.map(window.endSheet)
        window.orderOut(nil)
        window.contentView = nil
    }

    /// What the file watcher reports when another app writes `file`.
    func announceChange(to file: URL) {
        store.testing_clearWatcherSuppression()
        let path = file.standardizedFileURL.path
        store.testing_scheduleExternalWorkspaceRefresh(.init(
            changedPaths: [path],
            modifiedOnlyPaths: [path],
            requiresFullRescan: false
        ))
    }

    func value(_ script: String) async throws -> Any? {
        guard let webView else { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script) { value, error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: value) }
            }
        }
    }

    func run(_ script: String) async throws {
        _ = try await value("\(script); true")
    }

    func waitForPage(
        _ script: String,
        toBe expected: String,
        timeout: TimeInterval = 5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        var last: Any?
        let matched = await waitWhileTheAppRuns(timeout: timeout) {
            last = try? await self.value(script)
            return last as? String == expected
        }
        XCTAssertTrue(matched, "\(script) is \(String(describing: last)), not \(expected)", file: file, line: line)
    }

    /// Clicks an element. The web view gets the events itself: a window passes it no clicks while its
    /// app is not the active one.
    func click(_ selector: String) async throws {
        let webView = try XCTUnwrap(webView)
        let box = try await value("""
        (() => { const box = document.querySelector('\(selector)').getBoundingClientRect(); return [box.x + box.width / 2, box.y + box.height / 2]; })()
        """)
        let point = try XCTUnwrap(box as? [Double])
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(
                with: type,
                location: webView.convert(NSPoint(x: point[0], y: point[1]), to: nil),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0
            ))
        }
        webView.mouseDown(with: try event(.leftMouseDown))
        webView.mouseUp(with: try event(.leftMouseUp))
    }

    private var sheetViews: [NSView] {
        window.attachedSheet?.contentView?.allDescendantsForTesting() ?? []
    }

    var sheetText: [String] {
        sheetViews.compactMap { ($0 as? NSTextField)?.stringValue }
    }

    func answerSheet(accepting: Bool) throws {
        let title = accepting ? "OK" : "Cancel"
        let button = sheetViews.compactMap { $0 as? NSButton }.first { $0.title == title }
        try XCTUnwrap(button, "The sheet has no such button").performClick(nil)
    }
}

/// Counts the connections a page makes, so a test can tell whether its scripts still run.
private final class TickServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "HTMLPreviewTests.TickServer")
    private var connections = 0

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [self] connection in
            connections += 1
            connection.start(queue: queue)
            let answer = "HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
        listener.start(queue: queue)
    }

    var count: Int { queue.sync { connections } }
    func reset() { queue.sync { connections = 0 } }
    func stop() { listener.cancel() }

    func port() async throws -> UInt16 {
        for _ in 0..<200 {
            if case .ready = listener.state, let port = listener.port { return port.rawValue }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw URLError(.cannotConnectToHost)
    }
}
