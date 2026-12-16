import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

@MainActor
final class DocumentTabBarLayoutTests: XCTestCase {
    func testNativeTrafficLightsStayCenteredAndHitTestableInTheAdaptiveWorkspaceChromeBand() {
        for zoomScale in WorkspaceZoomPolicy.supportedLevels {
            let chromeHeight = MonknotMetrics.chromeHeight(
                theme: .defaultLight,
                zoomScale: zoomScale
            )
            let leadingInset = MonknotMetrics.titlebarLeadingInset(
                theme: .defaultLight,
                zoomScale: zoomScale
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 900, height: 620),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true

            let originalButtonOrigins = [
                window.standardWindowButton(.closeButton),
                window.standardWindowButton(.miniaturizeButton),
                window.standardWindowButton(.zoomButton),
            ].compactMap { $0?.frame.minX }

            let coordinator = WindowChromeConfigurator.Coordinator(
                trafficLightRowHeight: chromeHeight,
                trafficLightLeadingInset: leadingInset
            )
            window.layoutIfNeeded()
            coordinator.configureWindowChrome(in: window)

            XCTAssertNil(
                window.toolbar,
                "A second native toolbar would cover the custom workspace row"
            )

            guard let closeButton = window.standardWindowButton(.closeButton),
                  let titlebarView = closeButton.superview,
                  let titlebarContainer = titlebarView.superview,
                  let themeFrame = titlebarContainer.superview
            else {
                XCTFail("Missing AppKit-owned native close button")
                continue
            }

            XCTAssertEqual(titlebarView.bounds.height, chromeHeight, accuracy: 0.001)
            XCTAssertEqual(titlebarContainer.bounds.height, chromeHeight, accuracy: 0.001)

            let buttons = [
                window.standardWindowButton(.closeButton),
                window.standardWindowButton(.miniaturizeButton),
                window.standardWindowButton(.zoomButton),
            ].compactMap { $0 }

            let closeOpticalLeadingEdge = closeButton.frame.minX
                + (closeButton.frame.width - NativeWindowChromeGeometry.trafficLightDiameter) / 2
            XCTAssertEqual(
                closeOpticalLeadingEdge,
                leadingInset,
                accuracy: 0.001,
                "The native traffic lights and trailing chrome control must share one edge inset"
            )
            let shiftedButtonOrigins = buttons.map(\.frame.minX)
            XCTAssertEqual(shiftedButtonOrigins.count, originalButtonOrigins.count)
            for index in 1..<min(shiftedButtonOrigins.count, originalButtonOrigins.count) {
                XCTAssertEqual(
                    shiftedButtonOrigins[index] - shiftedButtonOrigins[index - 1],
                    originalButtonOrigins[index] - originalButtonOrigins[index - 1],
                    accuracy: 0.001,
                    "Horizontal balancing must retain AppKit's native inter-button spacing"
                )
            }

            for button in buttons {
                XCTAssertTrue(button.superview === titlebarView)
                let centerFromTop = titlebarView.isFlipped
                    ? button.frame.midY - titlebarView.bounds.minY
                    : titlebarView.bounds.maxY - button.frame.midY
                XCTAssertEqual(
                    centerFromTop,
                    chromeHeight / 2,
                    accuracy: 0.001,
                    "Every native traffic light must share Monknot's primary chrome centerline"
                )

                let centerInThemeFrame = button.convert(
                    NSPoint(x: button.bounds.midX, y: button.bounds.midY),
                    to: themeFrame
                )
                XCTAssertTrue(
                    themeFrame.hitTest(centerInThemeFrame) === button,
                    "The visible native traffic light must receive its own pointer events"
                )
            }
            XCTAssertFalse(
                titlebarView.clipsToBounds,
                "AppKit's native controls must remain visible throughout the adaptive chrome row"
            )
        }
    }

    func testLongTabTitlesUseAStableCappedWidth() {
        let metrics = DocumentTabMetrics(theme: .defaultDark, zoomScale: 1)
        let shortWidth = width(of: "README.md", metrics: metrics)
        let longWidth = width(of: String(repeating: "Quarterly_Plan_", count: 40) + ".pdf", metrics: metrics)

        XCTAssertGreaterThan(longWidth, shortWidth)
        XCTAssertLessThanOrEqual(longWidth, metrics.maximumWidth)
    }

    func testDocumentTabsSizeToTheirMeasuredTitles() {
        let metrics = DocumentTabMetrics(theme: .defaultDark, zoomScale: 1)
        let short = width(of: "a.json", metrics: metrics)
        let long = width(of: "02-garden-plan-may.md", metrics: metrics)

        XCTAssertGreaterThan(long, short + 40)
        XCTAssertLessThanOrEqual(long, MonknotMetrics.tabMaxWidthBase)
    }

    func testLabelsThatFitAreNeverElidedAtAnyZoom() {
        for zoomScale in [0.85, 1, 1.25, 1.5] {
            let metrics = DocumentTabMetrics(theme: .defaultDark, zoomScale: zoomScale)
            for name in ["data.csv", "README.md", "Untitled 4.md"] {
                for isPinned in [false, true] {
                    XCTAssertEqual(metrics.fittedLabel(name, isPinned: isPinned, isMissing: true), name)
                }
            }
        }
    }

    func testOverlongLabelsAreMiddleElidedKeepingTheExtension() {
        let metrics = DocumentTabMetrics(theme: .defaultDark, zoomScale: 1)
        let name = String(repeating: "planting-vegetables-", count: 6) + "month-by-month.md"

        let fitted = metrics.fittedLabel(name, isPinned: false, isMissing: false)

        XCTAssertTrue(fitted.hasPrefix("planting-veg"), fitted)
        XCTAssertTrue(fitted.hasSuffix(".md"))
        XCTAssertEqual(fitted.filter { $0 == "\u{2026}" }.count, 1)
        XCTAssertLessThanOrEqual(
            metrics.width(fittedLabel: fitted, isPinned: false, isMissing: false),
            metrics.maximumWidth
        )
    }

    private func width(of name: String, metrics: DocumentTabMetrics) -> CGFloat {
        let fitted = metrics.fittedLabel(name, isPinned: false, isMissing: false)
        return metrics.width(fittedLabel: fitted, isPinned: false, isMissing: false)
    }

    func testPinnedTabsRetainTheirTitleAndPinAffordanceWidth() {
        let metrics = DocumentTabMetrics(theme: .defaultDark, zoomScale: 1)
        let short = metrics.width(fittedLabel: "a.md", isPinned: true, isMissing: false)
        let readme = metrics.width(fittedLabel: "README.md", isPinned: true, isMissing: false)

        XCTAssertGreaterThan(readme, short)
        XCTAssertLessThanOrEqual(readme, MonknotMetrics.tabMaxWidthBase)
    }

    /// A pinned tab's hover button is its pin, which unpins it; only an unpinned tab's closes.
    func testAPinnedTabsHoverButtonUnpinsInsteadOfClosing() {
        var closed = 0
        var toggled = 0
        let pinned = MonknotTab.HoverButton.documentTab(
            isPinned: true, label: "a.md", close: { closed += 1 }, togglePin: { toggled += 1 }
        )
        XCTAssertEqual(pinned.label, "Unpin a.md")
        XCTAssertEqual(pinned.systemImage, "pin.slash")
        pinned.action()
        XCTAssertEqual(toggled, 1)
        XCTAssertEqual(closed, 0, "Clicking a pinned tab's pin never closes it")

        let unpinned = MonknotTab.HoverButton.documentTab(
            isPinned: false, label: "a.md", close: { closed += 1 }, togglePin: { toggled += 1 }
        )
        XCTAssertEqual(unpinned.label, "Close a.md")
        XCTAssertEqual(unpinned.systemImage, "xmark")
        unpinned.action()
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(toggled, 1)
    }

    func testConstrainedMaximumZoomKeepsTheTabViewportInsideTheTopBarAllocation() throws {
        let theme = AppTheme.defaultDark
        let zoomScale = WorkspaceZoomPolicy.maximum
        let chromeHeight = MonknotMetrics.chromeHeight(theme: theme, zoomScale: zoomScale)
        let allocationWidth: CGFloat = 1_230
        let tab = WorkspaceTabItem(
            documentID: "/README.md",
            displayName: "README.md",
            relativePath: "README.md",
            kind: .markdown
        )
        let topBar = TopNavigationBar(
            editorMode: .constant(.source),
            isSplitViewEnabled: .constant(false),
            selectedDocument: nil,
            isBusy: false,
            isDocumentLoading: false,
            isSaving: false,
            theme: theme,
            zoomScale: zoomScale,
            isTerminalPresented: true,
            isSidebarVisible: true,
            toggleTerminal: {},
            toggleSidebar: {},
            toggleSplitView: {},
            documentSearch: .constant(DocumentSearchState()),
            searchOptions: .constant(MonknotSearchOptions()),
            dismissDocumentSearch: {},
            documentSearchFocusChanged: { _ in },
            tabs: [tab],
            activeTabID: tab.documentID,
            missingTabIDs: [],
            saveState: { _ in .clean },
            selectTab: { _ in },
            closeTab: { _ in },
            togglePinTab: { _ in },
            reorderTab: { _, _ in }
        )
        let host = NSHostingView(
            rootView: topBar.frame(width: allocationWidth, height: chromeHeight)
        )
        host.frame = NSRect(x: 0, y: 0, width: allocationWidth, height: chromeHeight)
        host.layoutSubtreeIfNeeded()

        let tabScroller = try XCTUnwrap(
            host.allDescendantsForTesting().compactMap { $0 as? NSScrollView }.first
        )
        let viewportFrame = tabScroller.convert(tabScroller.bounds, to: host)
        XCTAssertGreaterThan(viewportFrame.width, 0)
        XCTAssertGreaterThan(viewportFrame.height, 0)
        XCTAssertGreaterThanOrEqual(viewportFrame.minX, host.bounds.minX - 1)
        XCTAssertLessThanOrEqual(viewportFrame.maxX, host.bounds.maxX + 1)
        XCTAssertGreaterThanOrEqual(viewportFrame.minY, host.bounds.minY - 1)
        XCTAssertLessThanOrEqual(viewportFrame.maxY, host.bounds.maxY + 1)
        XCTAssertEqual(host.fittingSize.height, chromeHeight, accuracy: 0.01)
    }

    func testDocumentSearchIsFindOnlyAndKeepsScrollableFileTabsMountedInThePrimaryRow() {
        let theme = AppTheme.defaultDark
        var search = DocumentSearchState()
        search.present()
        let tab = WorkspaceTabItem(
            documentID: "/README.md",
            displayName: "README.md",
            relativePath: "README.md",
            kind: .markdown
        )
        let topBar = TopNavigationBar(
            editorMode: .constant(.source),
            isSplitViewEnabled: .constant(false),
            selectedDocument: nil,
            isBusy: false,
            isDocumentLoading: false,
            isSaving: false,
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.maximum,
            isTerminalPresented: false,
            isSidebarVisible: true,
            toggleTerminal: {},
            toggleSidebar: {},
            toggleSplitView: {},
            documentSearch: .constant(search),
            searchOptions: .constant(MonknotSearchOptions()),
            dismissDocumentSearch: {},
            documentSearchFocusChanged: { _ in },
            tabs: [tab],
            activeTabID: tab.documentID,
            missingTabIDs: [],
            saveState: { _ in .clean },
            selectTab: { _ in },
            closeTab: { _ in },
            togglePinTab: { _ in },
            reorderTab: { _, _ in }
        )
        let host = NSHostingView(rootView: topBar.frame(width: 920))
        host.layoutSubtreeIfNeeded()

        XCTAssertTrue(
            host.allDescendantsForTesting().contains { $0 is NSScrollView },
            "File tabs must retain horizontal scrolling while document search is visible"
        )
        XCTAssertEqual(
            host.allDescendantsForTesting().filter { $0 is NSTextField }.count,
            1,
            "The in-document search bar must expose only its find field"
        )
        XCTAssertEqual(
            host.fittingSize.height,
            MonknotMetrics.chromeHeight(theme: theme, zoomScale: WorkspaceZoomPolicy.maximum),
            accuracy: 0.01
        )
    }

    func testDocumentTabsUseSharedChromeHeightAtEverySupportedZoom() {
        let theme = AppTheme.defaultDark

        for zoomScale in WorkspaceZoomPolicy.supportedLevels {
            let tabBar = DocumentTabBar(
                tabs: [
                    WorkspaceTabItem(
                        documentID: "/README.md",
                        displayName: "README.md",
                        relativePath: "README.md",
                        kind: .markdown
                    )
                ],
                selectedDocumentID: "/README.md",
                missingDocumentIDs: [],
                theme: theme,
                zoomScale: zoomScale,
                isDisabled: false,
                saveState: { _ in .clean },
                selectTab: { _ in },
                closeTab: { _ in },
                togglePin: { _ in },
                reorderTab: { _, _ in }
            )
            let host = NSHostingView(rootView: tabBar.frame(width: 600))

            XCTAssertEqual(
                host.fittingSize.height,
                MonknotMetrics.chromeHeight(theme: theme, zoomScale: zoomScale),
                accuracy: 0.01,
                "Tab chrome height drifted at zoom \(zoomScale)"
            )
        }
    }

    func testHorizontalTabOverflowStateReportsOnlyClippedTabsAndCorrectEdges() {
        let state = HorizontalTabOverflowState(
            frames: [
                "left": CGRect(x: -36, y: 0, width: 100, height: 44),
                "middle": CGRect(x: 64, y: 0, width: 100, height: 44),
                "right": CGRect(x: 164, y: 0, width: 100, height: 44),
            ],
            viewportWidth: 220
        )

        XCTAssertEqual(state.hiddenIDs, ["left", "right"])
        XCTAssertTrue(state.hasLeadingOverflow)
        XCTAssertTrue(state.hasTrailingOverflow)
    }

    func testHorizontalTabOverflowStateStaysQuietWhenEveryTabFits() {
        let state = HorizontalTabOverflowState(
            frames: [
                "a": CGRect(x: 0, y: 0, width: 100, height: 44),
                "b": CGRect(x: 100, y: 0, width: 100, height: 44),
            ],
            viewportWidth: 200
        )

        XCTAssertTrue(state.hiddenIDs.isEmpty)
        XCTAssertFalse(state.hasLeadingOverflow)
        XCTAssertFalse(state.hasTrailingOverflow)
    }

    /// A request scrolls once, so it never fights the user's own scrolling, and leaves the tab clear of
    /// the fade at either end of the strip.
    func testRevealingATabHappensOnceAndClearsTheFades() throws {
        func offset(_ frame: CGRect, _ others: [CGRect]) -> CGFloat? {
            var request = HorizontalTabRevealRequest()
            request.request("active")
            XCTAssertNil(request.consume(frames: [:], viewportWidth: 300, fade: 24), "waits until the tab is measured")
            var frames = ["active": frame]
            for (index, other) in others.enumerated() { frames["\(index)"] = other }
            let action = request.consume(frames: frames, viewportWidth: 300, fade: 24)
            XCTAssertNil(request.pendingID)
            XCTAssertNil(request.consume(frames: frames, viewportWidth: 300, fade: 24))
            return action.map { $0.anchor.x * (300 - frame.width) }
        }
        let before = CGRect(x: -80, y: 0, width: 70, height: 28)
        let after = CGRect(x: 320, y: 0, width: 70, height: 28)
        let trailing = try XCTUnwrap(offset(CGRect(x: 240, y: 0, width: 70, height: 28), [before, after]))
        XCTAssertEqual(trailing, 300 - 24 - 70, accuracy: 0.01)
        let leading = try XCTUnwrap(offset(CGRect(x: -20, y: 0, width: 70, height: 28), [before, after]))
        XCTAssertEqual(leading, 24, accuracy: 0.01)
        XCTAssertNotNil(offset(CGRect(x: 10, y: 0, width: 70, height: 28), [before]), "under the leading fade")
        XCTAssertNil(offset(CGRect(x: 100, y: 0, width: 70, height: 28), [before, after]), "in view")
    }

    func testMouseWheelNotchBecomesHorizontalButTrackpadAndModifiedWheelsPassThrough() throws {
        let notch = try XCTUnwrap(Self.wheelEvent(units: .line, vertical: -3))
        let horizontal = try XCTUnwrap(HorizontalTabWheelScrolling.horizontalEvent(for: notch))
        XCTAssertEqual(horizontal.scrollingDeltaY, 0)
        XCTAssertEqual(horizontal.scrollingDeltaX, notch.scrollingDeltaY, accuracy: 0.001)
        XCTAssertNotEqual(horizontal.scrollingDeltaX, 0)

        let trackpad = try XCTUnwrap(Self.wheelEvent(units: .pixel, vertical: -12))
        XCTAssertTrue(trackpad.hasPreciseScrollingDeltas)
        XCTAssertNil(HorizontalTabWheelScrolling.horizontalEvent(for: trackpad))

        let shiftWheel = try XCTUnwrap(Self.wheelEvent(units: .line, vertical: -3, flags: .maskShift))
        XCTAssertNil(
            HorizontalTabWheelScrolling.horizontalEvent(for: shiftWheel),
            "AppKit already turns ⇧-wheel into a horizontal scroll"
        )
        let commandWheel = try XCTUnwrap(Self.wheelEvent(units: .line, vertical: -3, flags: .maskCommand))
        XCTAssertNil(HorizontalTabWheelScrolling.horizontalEvent(for: commandWheel))
    }

    func testMouseWheelOverOverflowingTabStripScrollsItSideways() async throws {
        let theme = AppTheme.defaultDark
        let tabs = (0..<12).map { index in
            WorkspaceTabItem(
                documentID: "tab-\(index)",
                displayName: "Long production document \(index).md",
                relativePath: "Long production document \(index).md",
                kind: .markdown
            )
        }
        let chromeHeight = MonknotMetrics.chromeHeight(theme: theme, zoomScale: 1)
        let host = NSHostingView(rootView: DocumentTabBar(
            tabs: tabs,
            selectedDocumentID: tabs[0].documentID,
            missingDocumentIDs: [],
            theme: theme,
            zoomScale: 1,
            isDisabled: false,
            saveState: { _ in .clean },
            selectTab: { _ in },
            closeTab: { _ in },
            togglePin: { _ in },
            reorderTab: { _, _ in }
        ).frame(width: 400, height: chromeHeight))
        host.frame = NSRect(x: 0, y: 0, width: 400, height: chromeHeight)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }
        try? await Task.sleep(nanoseconds: 150_000_000)
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()

        let bridge = try XCTUnwrap(
            host.allDescendantsForTesting().compactMap { $0 as? HorizontalTabWheelScrolling.MonitorView }.first
        )
        let scrollView = try XCTUnwrap(bridge.enclosingScrollView)
        let start = scrollView.contentView.bounds.origin.x

        let inside = scrollView.convert(NSPoint(x: scrollView.bounds.midX, y: scrollView.bounds.midY), to: nil)
        let notch = try XCTUnwrap(Self.wheelEvent(units: .line, vertical: -3))
        XCTAssertTrue(bridge.scrollStrip(for: notch, at: inside))
        // AppKit animates line scrolls, as it does for any mouse wheel.
        for _ in 0..<20 where scrollView.contentView.bounds.origin.x <= start {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThan(scrollView.contentView.bounds.origin.x, start, "Wheel down reveals later tabs")

        let trackpad = try XCTUnwrap(Self.wheelEvent(units: .pixel, vertical: -12))
        XCTAssertFalse(
            bridge.scrollStrip(for: trackpad, at: inside),
            "A trackpad's vertical swipe over the strip stays inert"
        )
        let outside = NSPoint(x: inside.x, y: inside.y + 200)
        XCTAssertFalse(bridge.scrollStrip(for: notch, at: outside), "Only a wheel over the strip moves it")
        withExtendedLifetime(window) {}
    }

    private static func wheelEvent(
        units: CGScrollEventUnit,
        vertical: Int32,
        flags: CGEventFlags = []
    ) -> NSEvent? {
        guard let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: units,
            wheelCount: 1,
            wheel1: vertical,
            wheel2: 0,
            wheel3: 0
        ) else { return nil }
        cgEvent.flags = flags
        return NSEvent(cgEvent: cgEvent)
    }

    func testTabMenuItemsAreDisabledWhileTabsAre() async throws {
        let theme = AppTheme.defaultDark
        var closed: [String] = []
        var pinned: [String] = []
        let bar = DocumentTabBar(
            tabs: [
                WorkspaceTabItem(documentID: "/w/a.md", displayName: "a.md", relativePath: "a.md", kind: .markdown),
                WorkspaceTabItem(documentID: "/w/b.md", displayName: "b.md", relativePath: "b.md", kind: .markdown),
            ],
            selectedDocumentID: "/w/a.md",
            missingDocumentIDs: [],
            theme: theme,
            zoomScale: 1,
            isDisabled: true,
            saveState: { _ in .clean },
            selectTab: { _ in },
            closeTab: { closed.append($0) },
            togglePin: { pinned.append($0) },
            reorderTab: { _, _ in }
        )
        let items = try await firstTabMenu(bar, theme: theme).items
        XCTAssertEqual(items.map(\.title), ["Close Tab", "Close Other Tabs", "", "Pin Tab"])
        XCTAssertEqual(items.map(\.isEnabled), [false, false, false, false])
        XCTAssertEqual(closed, [], "Building the menu runs nothing")
        XCTAssertEqual(pinned, [])
    }

    /// A tab's menu: Close Tab, Close Other Tabs while another unpinned tab is open, Pin Tab, then the
    /// location items every file's menu has, each acting on the right-clicked tab.
    func testTabMenuClosesOthersAndOffersTheLocationItemsOfItsFile() async throws {
        let theme = AppTheme.defaultDark
        var closedOthers: [String] = []
        var copied: [String] = []
        func makeBar(otherIsPinned: Bool) -> some View {
            DocumentTabBar(
                tabs: [
                    WorkspaceTabItem(documentID: "/w/a.md", displayName: "a.md", relativePath: "a.md", kind: .markdown),
                    WorkspaceTabItem(documentID: "/w/b.md", displayName: "b.md", relativePath: "b.md", kind: .markdown, isPinned: otherIsPinned),
                ],
                selectedDocumentID: "/w/b.md",
                missingDocumentIDs: [],
                theme: theme,
                zoomScale: 1,
                isDisabled: false,
                saveState: { _ in .clean },
                selectTab: { _ in },
                closeTab: { _ in },
                togglePin: { _ in },
                reorderTab: { _, _ in },
                menu: DocumentTabMenuActions(
                    closeOtherTabs: { closedOthers.append($0) },
                    location: { id in (copyPath: { copied.append(id) }, copyRelativePath: {}, revealInFinder: {}) }
                )
            )
        }

        let open = try await firstTabMenu(makeBar(otherIsPinned: false), theme: theme)
        XCTAssertEqual(open.items.map(\.title), ["Close Tab", "Close Other Tabs", "", "Pin Tab", "", "Copy Path", "Copy Relative Path", "Reveal in Finder"])
        open.performActionForItem(at: 1)
        XCTAssertEqual(closedOthers, ["/w/a.md"], "Close Other Tabs keeps the right-clicked tab")
        open.performActionForItem(at: 5)
        XCTAssertEqual(copied, ["/w/a.md"], "Copy Path copies the right-clicked tab's file")

        let pinnedOther = try await firstTabMenu(makeBar(otherIsPinned: true), theme: theme)
        XCTAssertFalse(pinnedOther.items.map(\.title).contains("Close Other Tabs"), "Pinned tabs are never closed by Close Other Tabs")
    }

    /// ⌘W and a click on its pin leave a pinned tab open, but its menu's Close Tab closes it, and its
    /// Close Other Tabs closes only the unpinned tabs.
    func testAPinnedTabsMenuClosesItExplicitly() async throws {
        let theme = AppTheme.defaultDark
        var closed: [String] = []
        var closedOthers: [String] = []
        var toggled: [String] = []
        let bar = DocumentTabBar(
            tabs: [
                WorkspaceTabItem(documentID: "/w/a.md", displayName: "a.md", relativePath: "a.md", kind: .markdown, isPinned: true),
                WorkspaceTabItem(documentID: "/w/b.md", displayName: "b.md", relativePath: "b.md", kind: .markdown),
            ],
            selectedDocumentID: "/w/a.md",
            missingDocumentIDs: [],
            theme: theme,
            zoomScale: 1,
            isDisabled: false,
            saveState: { _ in .clean },
            selectTab: { _ in },
            closeTab: { closed.append($0) },
            togglePin: { toggled.append($0) },
            reorderTab: { _, _ in },
            menu: DocumentTabMenuActions(closeOtherTabs: { closedOthers.append($0) })
        )

        let menu = try await firstTabMenu(bar, theme: theme)
        XCTAssertEqual(menu.items.map(\.title), ["Close Tab", "Close Other Tabs", "", "Unpin Tab"])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(closed, ["/w/a.md"], "Close Tab closes the pinned tab")
        XCTAssertEqual(toggled, [], "and does not merely unpin it")
        menu.performActionForItem(at: 1)
        XCTAssertEqual(closedOthers, ["/w/a.md"])
        menu.performActionForItem(at: 3)
        XCTAssertEqual(toggled, ["/w/a.md"])
    }

    /// A click on a tab that is not selected selects it, at both ends of the zoom.
    func testAClickOnAnotherTabSelectsIt() async throws {
        let theme = AppTheme.defaultDark
        for zoomScale in [1.0, WorkspaceZoomPolicy.maximum] {
            let chromeHeight = MonknotMetrics.chromeHeight(theme: theme, zoomScale: zoomScale)
            var selected: String?
            let host = NSHostingView(rootView: DocumentTabBar(
                tabs: [
                    WorkspaceTabItem(documentID: "/Notes.md", displayName: "A.md", relativePath: "Notes.md", kind: .markdown),
                    WorkspaceTabItem(documentID: "/Active.pdf", displayName: "Active.pdf", relativePath: "Active.pdf", kind: .pdf),
                ],
                selectedDocumentID: "/Active.pdf",
                missingDocumentIDs: [],
                theme: theme,
                zoomScale: zoomScale,
                isDisabled: false,
                saveState: { _ in .clean },
                selectTab: { selected = $0 },
                closeTab: { _ in },
                togglePin: { _ in },
                reorderTab: { _, _ in }
            ).frame(width: 600, height: chromeHeight))
            host.frame = NSRect(x: 0, y: 0, width: 600, height: chromeHeight)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            defer {
                window.orderOut(nil)
                window.contentView = nil
            }

            // Inside the first tab, clear of its close button.
            let point = host.convert(NSPoint(x: MonknotMetrics.interfaceDensity(42, theme: theme, zoomScale: zoomScale), y: chromeHeight / 2), to: nil)
            // SwiftUI takes clicks a pass of the run loop after it lays out, so the click is made again until then.
            let clicked = await waitUntil {
                for (type, number) in [(NSEvent.EventType.leftMouseDown, 1), (.leftMouseUp, 2)] {
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                        windowNumber: window.windowNumber, context: nil, eventNumber: number, clickCount: 1, pressure: number == 1 ? 1 : 0
                    ).map(window.sendEvent)
                }
                return selected == "/Notes.md"
            }
            XCTAssertTrue(clicked, "zoom \(zoomScale)")
        }
    }

    /// The right-click menu of the strip's first tab, from the real tab bar in a window.
    private func firstTabMenu(_ bar: some View, theme: AppTheme) async throws -> NSMenu {
        let chrome = MonknotMetrics.chromeHeight(theme: theme, zoomScale: 1)
        let host = NSHostingView(rootView: bar.frame(width: 600, height: chrome))
        host.frame = NSRect(x: 0, y: 0, width: 600, height: chrome)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        addTeardownBlock { @MainActor in window.orderOut(nil); window.contentView = nil }

        let point = host.convert(NSPoint(x: 40, y: chrome / 2), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: .rightMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1
        ))
        var menu: NSMenu?
        let shown = await waitUntil {
            var view: NSView? = host.hitTest(host.superview?.convert(point, from: nil) ?? point)
            while let current = view, menu == nil {
                menu = current.menu(for: event)
                view = current.superview
            }
            return menu != nil
        }
        XCTAssertTrue(shown, "The tab has a menu")
        menu?.update()
        return try XCTUnwrap(menu)
    }
}
