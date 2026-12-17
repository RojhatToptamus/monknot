import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

/// The workspace's panes in a real window (design.md §10.0, §11).
@MainActor
final class WorkspacePanesTests: WorkspaceStoreTestCase {
    private var defaults: UserDefaults!
    private var defaultsName = ""

    override func setUp() async throws {
        try await super.setUp()
        defaultsName = "WorkspacePanesTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: defaultsName)
        try await super.tearDown()
    }

    /// On every frame of every movement the titlebar's copy of the document's edge is the card's, each
    /// edge moves one way, the sidebar keeps its width, and the movement ends where an instant change
    /// puts everything. A web view, which cannot follow each frame, hears once where the card ends and
    /// once that it is there.
    func testEveryFrameOfAMovementAgreesAndItEndsWhereAnInstantChangeDoes() throws {
        let (window, panes, container) = makeWindow()
        let (stillWindow, still, stillContainer) = makeWindow()
        defer {
            window.orderOut(nil)
            stillWindow.orderOut(nil)
        }
        var edge: CGFloat?
        panes.onDocumentLeadingEdgeChange = { edge = $0 }
        var posted: [(name: Notification.Name, cardEnd: NSRect)] = []
        let names: [Notification.Name] = [.workspacePaneTransitionWillBegin, .workspacePaneTransitionDidStart, .workspacePaneTransitionDidEnd]
        let observers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { note in
                let transition = note.userInfo?[WorkspacePaneTransition.userInfoKey] as? WorkspacePaneTransition
                posted.append((name, transition?.cardEnd ?? .zero))
            }
        }
        defer { observers.forEach(NotificationCenter.default.removeObserver) }

        let steps: [(name: String, change: (WorkspacePanes, _ animated: Bool) -> Void)] = [
            ("the sidebar closes", { $0.setShown(.sidebar, false, animated: $1) }),
            ("the terminal opens", { $0.setShown(.terminal, true, animated: $1) }),
            ("the sidebar opens", { $0.setShown(.sidebar, true, animated: $1) }),
            ("the terminal closes", { $0.setShown(.terminal, false, animated: $1) }),
            ("the terminal opens again", { $0.setShown(.terminal, true, animated: $1) }),
            ("the terminal takes the full width", { $0.setTerminalFullWidth(true, animated: $1) }),
            ("the terminal gives it back", { $0.setTerminalFullWidth(false, animated: $1) }),
            ("the terminal takes the full width again", { $0.setTerminalFullWidth(true, animated: $1) }),
            ("the terminal closes at full width", { $0.setShown(.terminal, false, animated: $1) }),
            ("the terminal opens beside the document", { $0.setShown(.terminal, true, animated: $1) }),
        ]
        var place = Placement(container)
        for step in steps {
            let start = place
            posted = []
            step.change(panes, true)
            XCTAssertTrue(panes.isMoving, step.name)
            var frames = [start]
            playToTheEnd(container) {
                place = Placement(container)
                frames.append(place)
                XCTAssertEqual(edge ?? -1, container.convert(container.documentCard.frame.origin, to: nil).x, accuracy: 0.51, step.name)
                XCTAssertEqual(container.sidebarView.frame.width, start.sidebarWidth, accuracy: 0.51, "\(step.name): the sidebar squeezes")
            }
            for (part, edges) in [
                ("the document's leading edge", frames.compactMap { $0.document?.minX }),
                ("the document's trailing edge", frames.compactMap { $0.document?.maxX }),
                ("the terminal's leading edge", frames.compactMap { $0.terminal?.minX }),
            ] {
                XCTAssertTrue(edges == edges.sorted() || edges == edges.sorted(by: >), "\(step.name): \(part) turns back: \(edges)")
            }
            XCTAssertGreaterThan(Set(frames.compactMap { $0.document?.width }).count, 10, "\(step.name): the document changes in steps")

            step.change(still, false)
            XCTAssertFalse(still.isMoving, step.name)
            XCTAssertEqual(place, Placement(stillContainer), "\(step.name): the movement ends elsewhere")

            // Nothing is told of a document that the terminal covers before or after.
            if start.document != nil, let document = place.document {
                let end = container.convert(document, to: nil)
                XCTAssertEqual(posted.map(\.name), names, step.name)
                XCTAssertTrue(posted.allSatisfy { abs($0.cardEnd.minX - end.minX) < 0.51 && abs($0.cardEnd.maxX - end.maxX) < 0.51 }, "\(step.name): \(posted)")
            } else {
                XCTAssertEqual(posted.map(\.name), [], step.name)
            }
        }
    }

    func testAPaneReversedWhileItMovesNeverJumps() throws {
        for pane in WorkspaceSidePane.allCases {
            let (window, panes, container) = makeWindow(showsTerminal: true)
            defer { window.orderOut(nil) }
            let open = Placement(container)
            func edge() -> CGFloat { pane == .sidebar ? container.documentCard.frame.minX : container.terminalCard.frame.minX }
            let rest = edge()
            panes.setShown(pane, false, animated: true)
            container.advance(to: CACurrentMediaTime() + MonknotMotion.paneTransitionDuration / 4)
            let midway = edge()
            XCTAssertGreaterThan(abs(midway - rest), 20, "\(pane) has moved")

            panes.setShown(pane, true, animated: true)
            XCTAssertEqual(edge(), midway, accuracy: 0.51, "\(pane) turns round where it is")
            var last = midway
            playToTheEnd(container) {
                XCTAssertLessThanOrEqual(abs(edge() - rest), abs(last - rest) + 0.51, "\(pane) goes on back")
                last = edge()
            }
            XCTAssertEqual(Placement(container), open, "\(pane)")
        }
    }

    /// The window's views hear about a movement once, when it is over.
    func testPresentationChangesOnceAndOnlyAtRest() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        var changes = 0
        let subscription = panes.objectWillChange.sink {
            changes += 1
            XCTAssertFalse(panes.isMoving)
        }
        defer { subscription.cancel() }
        panes.setShown(.terminal, true, animated: true)
        panes.setShown(.sidebar, false, animated: true)
        playToTheEnd(container)
        let settled = await waitUntil { panes.presentation == .init(showsSidebar: false, showsTerminal: true) }
        XCTAssertTrue(settled)
        XCTAssertEqual(changes, 1)
    }

    /// Mouse events on a divider: the width follows the pointer and is remembered at zoom 1; a drag far
    /// under the minimum closes the pane, and back again opens it. VoiceOver moves it in steps.
    func testDraggingADividerResizesClosesAndRemembers() throws {
        for pane in WorkspaceSidePane.allCases {
            let (window, panes, container) = makeWindow(showsTerminal: true)
            defer { window.orderOut(nil) }
            let divider = pane == .sidebar ? container.sidebarDivider : container.terminalDivider
            let view: NSView = pane == .sidebar ? container.sidebarView : container.terminalCard
            /// The sidebar grows to the right, the terminal to the left.
            let outward: CGFloat = pane == .sidebar ? 1 : -1
            func width() -> CGFloat {
                pane == .sidebar
                    ? container.documentCard.frame.minX - WorkspacePaneLayout.gap
                    : container.bounds.width - container.terminalCard.frame.minX
            }
            func send(_ type: NSEvent.EventType, _ x: CGFloat) throws {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 200), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                switch type {
                case .leftMouseDown: divider.mouseDown(with: event)
                case .leftMouseDragged: divider.mouseDragged(with: event)
                default: divider.mouseUp(with: event)
                }
            }

            let start = width()
            let grab = divider.frame.minX + 3
            XCTAssertTrue(container.hitTest(NSPoint(x: grab, y: 200)) === divider, "\(pane)")
            try send(.leftMouseDown, grab)
            try send(.leftMouseDragged, grab + outward * 60)
            XCTAssertEqual(width(), start + 60, accuracy: 1, "\(pane) follows the pointer")
            try send(.leftMouseDragged, grab - outward * (start - 20))
            playToTheEnd(container)
            XCTAssertTrue(view.isHidden, "\(pane) closes")
            try send(.leftMouseDragged, grab + outward * 60)
            playToTheEnd(container)
            XCTAssertFalse(view.isHidden, "\(pane) opens again")
            try send(.leftMouseUp, grab + outward * 60)
            XCTAssertEqual(WorkspacePanes(defaults: defaults).layout[pane].width, start + 60, accuracy: 1, "\(pane) is remembered")

            XCTAssertTrue(divider.accessibilityPerformDecrement())
            XCTAssertEqual(width(), start + 40, accuracy: 1, "\(pane)")

            let edge = divider.frame.minX + 3
            try send(.leftMouseDown, edge)
            try send(.leftMouseDragged, edge - outward * (width() - 20))
            playToTheEnd(container)
            try send(.leftMouseUp, edge - outward * (width() - 20))
            panes.setShown(pane, true, animated: false)
            XCTAssertEqual(width(), start + 40, accuracy: 1, "\(pane) dragged closed opens at the width it had")

            panes.setShown(pane, false, animated: false)
            XCTAssertTrue(divider.isHidden, "A closed pane leaves the window's own edge free, so the window can be resized there")
        }
    }

    /// A window made too narrow hides the sidebar and gives it back, at its width, when it fits again.
    func testANarrowWindowHidesTheSidebarAndAWideOneRestoresIt() async throws {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        let wide = Placement(container)
        resize(window, to: NSSize(width: 420, height: 500), container)
        XCTAssertTrue(container.sidebarView.isHidden)
        XCTAssertTrue(panes.isWanted(.sidebar))
        let hidden = await waitUntil { !panes.presentation.showsSidebar }
        XCTAssertTrue(hidden)

        resize(window, to: NSSize(width: 1_200, height: 600), container)
        XCTAssertEqual(Placement(container), wide)
        let restored = await waitUntil { panes.presentation.showsSidebar }
        XCTAssertTrue(restored)
    }

    func testReduceMotionMakesEveryChangeInstant() {
        let (window, panes, container) = makeWindow()
        defer { window.orderOut(nil) }
        panes.reducesMotion = true
        panes.setShown(.sidebar, false, animated: true)
        XCTAssertFalse(panes.isMoving)
        XCTAssertTrue(container.sidebarView.isHidden)
        XCTAssertEqual(container.documentCard.frame, NSRect(x: 6, y: 6, width: 1_188, height: 594), "A card keeps 6 from the window's edges and reaches its top")
        panes.setShown(.terminal, true, animated: true)
        panes.setTerminalFullWidth(true, animated: true)
        XCTAssertFalse(panes.isMoving)
        XCTAssertTrue(container.documentCard.isHidden)
        XCTAssertEqual(container.terminalCard.frame, NSRect(x: 6, y: 6, width: 1_188, height: 594))
    }

    /// A running terminal keeps its view, and with it its screen, whatever the panes do; while it is
    /// closed, Tab and the window's shortcuts for a focused terminal pass it by.
    func testTheTerminalsViewStaysThroughEveryChange() throws {
        let terminal = FocusableView()
        let (window, panes, container) = makeWindow(showsTerminal: true, terminal: HostedView(view: terminal))
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(terminal))
        XCTAssertTrue(TerminalFocusRestorer.firstResponder(in: window, isInside: .monknotTerminalFocusRegion))
        XCTAssertFalse(TerminalFocusRestorer.firstResponder(in: window, isInside: .monknotSidebarFocusRegion))

        for (name, shows, change) in [
            ("closed", false, { panes.setShown(.terminal, false, animated: false) }),
            ("opened", true, { panes.setShown(.terminal, true, animated: false) }),
            ("at full width", true, { panes.setTerminalFullWidth(true, animated: false) }),
            ("closed at full width", false, { panes.setShown(.terminal, false, animated: false) }),
            ("opened beside the document", true, { panes.setShown(.terminal, true, animated: false) }),
            ("in a window too narrow for it", false, { self.resize(window, to: NSSize(width: 300, height: 500), container) }),
            ("in a wide one again", true, { self.resize(window, to: NSSize(width: 1_200, height: 600), container) }),
        ] as [(String, Bool, () -> Void)] {
            change()
            XCTAssertTrue(terminal.window === window && terminal.isDescendant(of: container.terminalCard), name)
            XCTAssertEqual(terminal.canBecomeKeyView, shows, name)
        }
    }

    /// The sidebar's scroll thumb lies in its gutter, partly under the divider: a click on the thumb
    /// scrolls, and one beside it takes the divider.
    func testTheDividerLeavesTheSidebarsScrollThumbToScroll() async throws {
        let list = MonknotChromeScrollView()
        list.hasVerticalScroller = true
        MonknotScrollbarStyle.applyGutter(to: list, thumbColor: .labelColor)
        list.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 3_000))
        let (window, _, container) = makeWindow(sidebar: HostedView(view: list))
        defer { window.orderOut(nil) }
        let laidOut = await waitUntil { list.frame.height == container.bounds.height }
        XCTAssertTrue(laidOut)
        let scroller = try XCTUnwrap(list.verticalScroller as? MonknotScroller)
        let thumb = MonknotScroller.thumbRect(knob: scroller.rect(for: .knob), bounds: scroller.bounds, isVertical: true, isHovered: false)
        let divider = container.sidebarDivider.frame
        let onThumb = scroller.convert(NSPoint(x: thumb.maxX - 0.5, y: thumb.midY), to: container)
        XCTAssertTrue(divider.contains(onThumb), "The thumb at \(onThumb) is beside the divider at \(divider)")
        XCTAssertFalse(container.hitTest(onThumb) === container.sidebarDivider)
        let otherEnd = thumb.midY > scroller.bounds.midY ? scroller.bounds.minY + 20 : scroller.bounds.maxY - 20
        let besideThumb = scroller.convert(NSPoint(x: thumb.maxX - 0.5, y: otherEnd), to: container)
        XCTAssertTrue(container.hitTest(besideThumb) === container.sidebarDivider)
    }

    /// The window's own shortcut moves its panes, and the traffic lights stay where they are.
    func testTheSidebarShortcutMovesThePanesAndNotTheTrafficLights() async throws {
        let root = try makeTemporaryDirectory()
        try Data("# Note\\n".utf8).write(to: root.appendingPathComponent("note.md"))
        let store = makeWorkspaceStore()
        let (window, host) = try showWorkspaceWindow(store, root: root)
        store.openWorkspace(root)
        let opened = await waitUntil(timeout: 10) { !store.isBusy && store.rootNode != nil }
        XCTAssertTrue(opened)
        store.testing_stopFileWatcher()
        let container = try XCTUnwrap(host.allDescendantsForTesting().lazy.compactMap { $0 as? WorkspacePaneContainerView }.first)
        func lights() -> [NSRect] {
            [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { button in
                window.standardWindowButton(button).map { $0.convert($0.bounds, to: nil) }
            }
        }
        let before = lights()
        XCTAssertEqual(before.count, 3)
        for isHidden in [true, false] {
            press("s", [.command, .control], keyCode: 1, in: window)
            _ = await waitUntil { container.isMoving || container.sidebarView.isHidden == isHidden }
            playToTheEnd(container)
            XCTAssertEqual(container.sidebarView.isHidden, isHidden, "⌃⌘S did not \(isHidden ? "close" : "open") the sidebar")
            XCTAssertEqual(lights(), before)
        }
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

    func testASavedWidthThatCannotBeIsReplaced() {
        let limits = WorkspacePaneLayout.limits(of: .sidebar)
        for (saved, width) in [
            ("wide" as Any, limits.standard), (0, limits.standard), (-40, limits.standard), (Double.nan, limits.standard),
            (5_000, limits.maximum), (1, limits.minimum),
        ] {
            defaults.set(saved, forKey: WorkspacePaneWidthStore.sidebarKey)
            XCTAssertEqual(WorkspacePanes(defaults: defaults).layout.sidebar.width, width, "\(saved)")
        }
        defaults.removeObject(forKey: WorkspacePaneWidthStore.sidebarKey)
        for frames in [["0, 0, 300"], ["", "", ""], ["0, 0, wide, 9", "", "0, 0, , 9"]] {
            defaults.set(frames, forKey: WorkspacePaneWidthStore.splitViewFramesKey)
            XCTAssertEqual(WorkspacePanes(defaults: defaults).layout.sidebar.width, limits.standard, "\(frames)")
        }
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

    private func makeWindow<Sidebar: View, Terminal: View>(
        showsTerminal: Bool = false,
        sidebar: Sidebar = Color.gray,
        terminal: Terminal = Color.black
    ) -> (NSWindow, WorkspacePanes, WorkspacePaneContainerView) {
        let panes = WorkspacePanes(defaults: defaults)
        panes.begin(showsSidebar: true, showsTerminal: showsTerminal, scale: 1)
        let controller = WorkspaceSplitViewController(panes: panes, sidebar: sidebar, detail: Color.white, terminal: terminal)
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
        return (window, panes, controller.container)
    }

    /// Shows the rest of a movement frame by frame, at made-up times, before this Mac's display asks for
    /// one: how many frames it draws is not the test's to say.
    private func playToTheEnd(_ container: WorkspacePaneContainerView, eachFrame: () -> Void = {}) {
        var time = CACurrentMediaTime()
        for _ in 0..<60 where container.isMoving {
            time += 1 / 120
            container.advance(to: time)
            eachFrame()
        }
        XCTAssertFalse(container.isMoving, "The movement never ends")
    }

    private func resize(_ window: NSWindow, to size: NSSize, _ container: WorkspacePaneContainerView) {
        window.setContentSize(size)
        window.layoutIfNeeded()
        playToTheEnd(container)
    }

    /// Where the panes are; nil for a card that does not show.
    private struct Placement: Equatable {
        let showsSidebar: Bool
        let sidebarWidth: CGFloat
        let document: NSRect?
        let terminal: NSRect?

        @MainActor
        init(_ container: WorkspacePaneContainerView) {
            showsSidebar = !container.sidebarView.isHidden
            sidebarWidth = container.sidebarView.frame.width
            document = container.documentCard.isHidden ? nil : container.documentCard.frame
            terminal = container.terminalCard.isHidden ? nil : container.terminalCard.frame
        }
    }
}

private final class FocusableView: NSView {
    override var acceptsFirstResponder: Bool { true }
}

/// An AppKit view that fills a pane.
private struct HostedView: NSViewRepresentable {
    let view: NSView

    func makeNSView(context _: Context) -> NSView { view }
    func updateNSView(_: NSView, context _: Context) {}
}
