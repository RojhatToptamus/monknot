import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

/// The workspace's panes in a real window (design.md §10.0, §11).
@MainActor
final class WorkspacePanesTests: XCTestCase {
    private var defaults: UserDefaults!
    private var defaultsName = ""

    override func setUp() async throws {
        defaultsName = "WorkspacePanesTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: defaultsName)
    }

    /// On every frame the document's card, its content and the titlebar's copy of the edge agree, the
    /// sidebar keeps its open width, and the movement ends exactly where an instant change does.
    func testEveryFrameOfAMovementAgreesAndItEndsWhereAnInstantChangeDoes() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        let start = container.documentCard.frame
        var published: [CGFloat] = []
        panes.onDocumentLeadingEdgeChange = { published.append($0) }
        var frames: [NSRect] = []
        let observer = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: container.documentCard, queue: nil
        ) { _ in
            MainActor.assumeIsolated {
                let card = container.documentCard.frame
                frames.append(card)
                XCTAssertEqual(published.last ?? -1, container.convert(card.origin, to: nil).x, accuracy: 0.5)
                XCTAssertEqual(container.sidebarView.frame.width, start.minX, accuracy: 0.5, "The sidebar never squeezes")
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        panes.setShown(.sidebar, false, animated: true)
        let closed = await waitUntil { !panes.presentation.showsSidebar }
        XCTAssertTrue(closed)
        XCTAssertGreaterThan(frames.count, 5)
        XCTAssertEqual(frames.map(\.minX), frames.map(\.minX).sorted(by: >), "The edge only moves one way")
        XCTAssertTrue(frames.allSatisfy { $0.maxX == start.maxX }, "The other edge stays")
        XCTAssertTrue(container.sidebarView.isHidden)
        let animated = container.documentCard.frame

        panes.setShown(.sidebar, true, animated: false)
        panes.setShown(.sidebar, false, animated: false)
        XCTAssertEqual(container.documentCard.frame, animated)
    }

    func testAPaneReversedWhileItMovesNeverJumps() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        let open = container.documentCard.frame
        panes.setShown(.sidebar, false, animated: true)
        let moved = await waitUntil { container.documentCard.frame.minX < open.minX - 20 }
        XCTAssertTrue(moved)
        let midway = container.documentCard.frame.minX
        panes.setShown(.sidebar, true, animated: true)
        XCTAssertEqual(container.documentCard.frame.minX, midway, accuracy: 0.5)
        let reopened = await waitUntil { !panes.isMoving }
        XCTAssertTrue(reopened)
        XCTAssertEqual(container.documentCard.frame, open)
        XCTAssertTrue(panes.presentation.showsSidebar)
    }

    /// The window's views hear about a movement once, when it is over.
    func testPresentationChangesOnceAndOnlyAtRest() async throws {
        let (window, panes, _) = makeWindow()
        defer { window.orderOut(nil) }
        var changes = 0
        let subscription = panes.objectWillChange.sink {
            changes += 1
            XCTAssertFalse(panes.isMoving)
        }
        defer { subscription.cancel() }
        panes.setShown(.terminal, true, animated: true)
        panes.setShown(.sidebar, false, animated: true)
        let settled = await waitUntil { panes.presentation == .init(showsSidebar: false, showsTerminal: true) }
        XCTAssertTrue(settled)
        XCTAssertEqual(changes, 1)
    }

    /// Mouse events on the divider: the width follows the pointer and is remembered at zoom 1; a
    /// drag far under the minimum closes the pane, and back again opens it.
    func testDraggingTheDividerResizesClosesAndRemembers() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        let width = container.documentCard.frame.minX - WorkspacePaneLayout.gap
        let grab = NSPoint(x: width + 3, y: 200)
        XCTAssertTrue(container.hitTest(grab) === container.sidebarDivider)
        func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: x, y: 200), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
            ))
            switch type {
            case .leftMouseDown: container.sidebarDivider.mouseDown(with: event)
            case .leftMouseDragged: container.sidebarDivider.mouseDragged(with: event)
            default: container.sidebarDivider.mouseUp(with: event)
            }
        }
        try send(.leftMouseDown, grab.x)
        try send(.leftMouseDragged, grab.x + 60)
        XCTAssertEqual(container.documentCard.frame.minX, width + 60 + WorkspacePaneLayout.gap, accuracy: 1)
        try send(.leftMouseDragged, 20)
        let closed = await waitUntil { container.sidebarView.isHidden }
        XCTAssertTrue(closed)
        try send(.leftMouseDragged, grab.x + 60)
        let reopened = await waitUntil { !panes.isMoving && !container.sidebarView.isHidden }
        XCTAssertTrue(reopened)
        try send(.leftMouseUp, grab.x + 60)
        XCTAssertEqual(WorkspacePanes(defaults: defaults).layout.sidebar.width, width + 60, accuracy: 1)

        // Dragged closed, it opens again at the width it had.
        try send(.leftMouseDown, width + 63)
        try send(.leftMouseDragged, width)
        try send(.leftMouseDragged, 20)
        try send(.leftMouseUp, 20)
        panes.setShown(.sidebar, true, animated: false)
        XCTAssertEqual(container.documentCard.frame.minX, width + 60 + WorkspacePaneLayout.gap, accuracy: 1)
    }

    /// A closed pane leaves the window's own edge free, so the window can be resized there.
    func testAClosedPaneHasNoDividerAtTheWindowsEdge() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        panes.setShown(.sidebar, false, animated: false)
        XCTAssertTrue(container.sidebarDivider.isHidden)
        XCTAssertTrue(container.terminalDivider.isHidden)
    }

    /// A window made too narrow hides the sidebar and gives it back, at its width, when it fits again.
    func testANarrowWindowHidesTheSidebarAndAWideOneRestoresIt() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        let wide = container.documentCard.frame
        window.setContentSize(NSSize(width: 420, height: 500))
        let hidden = await waitUntil { !panes.presentation.showsSidebar && container.sidebarView.isHidden }
        XCTAssertTrue(hidden)
        XCTAssertTrue(panes.isWanted(.sidebar))
        window.setContentSize(NSSize(width: 1_200, height: 600))
        let restored = await waitUntil { panes.presentation.showsSidebar && !panes.isMoving }
        XCTAssertTrue(restored)
        XCTAssertEqual(container.documentCard.frame, wide)
    }

    func testWidthsSavedByTheEarlierSplitViewCarryOver() {
        defaults.set(2.0, forKey: "Monknot.zoomScale")
        defaults.set(
            ["0.0, 0.0, 600.0, 900.0, NO, NO", "606.0, 0.0, 700.0, 900.0, NO, NO", "1312.0, 0.0, 1000.0, 900.0, YES, NO"],
            forKey: WorkspacePaneWidthStore.splitViewFramesKey
        )
        let layout = WorkspacePanes(defaults: defaults).layout
        XCTAssertEqual(layout.sidebar.width, 300)
        XCTAssertEqual(layout.terminal.width, 500)
    }

    /// A web view cannot follow an edge that moves every frame, so it keeps one size while a pane moves:
    /// still over the card's old and new areas (`.reflow`: Preview), or as wide as the card gets and
    /// riding its leading edge (`.ride`: an HTML file's page). It takes the card's area again, uncovered,
    /// once the transition ends.
    func testAWebViewKeepsItsSizeWhileThePaneMovesAndTakesTheCardAgainAfter() async throws {
        for mode in [WebViewPaneTransitionHold.Mode.reflow, .ride] {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1_000, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.animationBehavior = .none
            let content = NSView(frame: NSRect(x: 0, y: 0, width: 1_000, height: 600))
            window.contentView = content
            let card = NSView(frame: NSRect(x: 300, y: 0, width: 700, height: 600))
            content.addSubview(card)
            let webView: PaneTransitionWebView = mode == .reflow
                ? ReflowingWebView(frame: card.bounds, configuration: WKWebViewConfiguration())
                : PaneTransitionWebView(frame: card.bounds, configuration: WKWebViewConfiguration())
            webView.autoresizingMask = [.width, .height]
            card.addSubview(webView)
            window.orderFrontRegardless()
            defer {
                webView.tearDownPaneTransitions()
                window.orderOut(nil)
                window.contentView = nil
            }
            let subviewsAtRest = webView.subviews.count
            func inWindow() -> NSRect { webView.convert(webView.bounds, to: nil) }

            // The sidebar closes: the card grows to the window's leading edge.
            let start = inWindow()
            let end = NSRect(x: 0, y: 0, width: 1_000, height: 600)
            let transition = WorkspacePaneTransition(id: 1, cardStart: start, cardEnd: end, duration: 0.25, preparation: WorkspacePanePreparation(), startedAt: Date())
            let info = [WorkspacePaneTransition.userInfoKey: transition]
            NotificationCenter.default.post(name: .workspacePaneTransitionWillBegin, object: window, userInfo: info)
            NotificationCenter.default.post(name: .workspacePaneTransitionDidStart, object: window, userInfo: info)
            func held(_ cardMinX: CGFloat) -> NSRect {
                NSRect(x: mode == .reflow ? 0 : cardMinX, y: 0, width: 1_000, height: 600)
            }
            XCTAssertEqual(inWindow(), held(300), "\(mode): held from the start")
            card.frame = NSRect(x: 150, y: 0, width: 850, height: 600)
            XCTAssertEqual(inWindow(), held(150), "\(mode): the same size as the card moves")

            card.frame = end
            NotificationCenter.default.post(name: .workspacePaneTransitionDidEnd, object: window, userInfo: info)
            XCTAssertEqual(webView.frame, card.bounds, "\(mode): the card's area once it ends")
            let uncovered = await waitUntil(timeout: 2) { webView.subviews.count == subviewsAtRest }
            XCTAssertTrue(uncovered, "\(mode): no cover is left over the page")
        }
    }

    private final class ReflowingWebView: PaneTransitionWebView {
        override class var paneTransitionMode: WebViewPaneTransitionHold.Mode { .reflow }
    }

    private func makeWindow() -> (NSWindow, WorkspacePanes, WorkspacePaneContainerView) {
        let panes = WorkspacePanes(defaults: defaults)
        panes.begin(showsSidebar: true, showsTerminal: false, scale: 1)
        let controller = WorkspaceSplitViewController(panes: panes, sidebar: Color.gray, detail: Color.white, terminal: Color.black)
        let window = KeyTestWindow(
            contentRect: NSRect(x: 80, y: 80, width: 1_200, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 1_200, height: 600))
        window.orderFrontRegardless()
        window.layoutIfNeeded()
        controller.container.documentCard.postsFrameChangedNotifications = true
        return (window, panes, controller.container)
    }

    private func waitUntil(timeout: TimeInterval = 3, _ condition: @escaping @MainActor () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }
}
