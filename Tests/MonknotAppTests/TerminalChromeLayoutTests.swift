import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

@MainActor
final class TerminalChromeLayoutTests: XCTestCase {
    func testTerminalHeaderDragGapDragsWithoutZoomingTheWindow() throws {
        let host = NSHostingView(
            rootView: WindowTitleBarDragArea(doubleClickZoomsWindow: false)
        )
        host.frame = NSRect(x: 0, y: 0, width: 300, height: 44)
        let window = WindowInteractionRecordingWindow(
            contentRect: host.frame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        let dragView = try XCTUnwrap(
            host.allDescendantsForTesting()
                .compactMap { $0 as? WindowTitleBarDragArea.NativeTitleBarDragView }
                .first
        )

        dragView.mouseDown(with: titleBarMouseEvent(clickCount: 1, windowNumber: window.windowNumber))
        dragView.mouseDown(with: titleBarMouseEvent(clickCount: 2, windowNumber: window.windowNumber))

        XCTAssertEqual(window.dragCallCount, 1)
        XCTAssertEqual(window.zoomCallCount, 0)
    }

    func testMountedTerminalTabsKeepManualHorizontalScrollPosition() async {
        let theme = AppTheme.defaultDark
        let sessions = TerminalSessionCollectionStore()
        for _ in 0..<10 {
            XCTAssertNotNil(sessions.createTerminal(in: FileManager.default.temporaryDirectory))
        }
        defer { sessions.stopAll() }

        let chromeHeight = MonknotMetrics.chromeHeight(
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.maximum
        )
        let host = NSHostingView(rootView: TerminalDrawerChromeRow(
            sessions: sessions,
            workingDirectory: FileManager.default.temporaryDirectory,
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.maximum,
            close: {}
        ).frame(width: 180, height: chromeHeight))
        host.frame = NSRect(x: 0, y: 0, width: 180, height: chromeHeight)

        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        try? await Task.sleep(nanoseconds: 150_000_000)
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()

        let horizontalScrollView = host.allDescendantsForTesting()
            .compactMap { $0 as? NSScrollView }
            .first { scrollView in
                guard let documentView = scrollView.documentView else { return false }
                return documentView.frame.width > scrollView.contentView.bounds.width + 1
            }

        guard let horizontalScrollView,
              let documentView = horizontalScrollView.documentView
        else {
            return XCTFail("Mounted terminal overflow must expose a horizontal scroll container")
        }

        let maximumOffset = documentView.frame.width - horizontalScrollView.contentView.bounds.width
        XCTAssertGreaterThan(maximumOffset, 80)

        // The active tab is the last: once the tabs are laid out, the strip scrolls it into view.
        let revealDeadline = Date().addingTimeInterval(3)
        while horizontalScrollView.contentView.bounds.origin.x < 1, Date() < revealDeadline {
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertGreaterThan(horizontalScrollView.contentView.bounds.origin.x, 1, "Mounting reveals the active tab")

        horizontalScrollView.contentView.scroll(to: NSPoint(x: 60, y: 0))
        horizontalScrollView.reflectScrolledClipView(horizontalScrollView.contentView)
        let manualOffset = horizontalScrollView.contentView.bounds.origin.x
        XCTAssertEqual(manualOffset, 60, accuracy: 1)

        try? await Task.sleep(nanoseconds: 150_000_000)

        XCTAssertEqual(
            horizontalScrollView.contentView.bounds.origin.x,
            manualOffset,
            accuracy: 1,
            "Manual terminal-tab scrolling was overridden by active-tab reveal"
        )
    }

    func testTerminalFontUsesTheSameWorkspaceZoomAsDocumentContent() {
        let theme = AppTheme.defaultDark
        let minimum = TerminalDrawerView.terminalFontSize(
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.minimum
        )
        let normal = TerminalDrawerView.terminalFontSize(theme: theme, zoomScale: 1)
        let maximum = TerminalDrawerView.terminalFontSize(
            theme: theme,
            zoomScale: WorkspaceZoomPolicy.maximum
        )
        let maximumDocumentFont = TerminalDrawerView.fontSizeBase
            * WorkspaceZoomPolicy.documentScale(WorkspaceZoomPolicy.maximum)

        XCTAssertLessThan(minimum, normal)
        XCTAssertEqual(normal, TerminalDrawerView.fontSizeBase, accuracy: 0.001)
        XCTAssertEqual(maximum, 27, accuracy: 0.001)
        XCTAssertGreaterThan(maximum, normal)
        XCTAssertEqual(maximum, maximumDocumentFont, accuracy: 0.001)
    }
}
