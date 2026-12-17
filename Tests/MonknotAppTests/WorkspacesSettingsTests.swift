import AppKit
import MonknotCore
import SwiftUI
import XCTest
@testable import MonknotApp

/// Settings › Workspaces.
@MainActor
final class WorkspacesSettingsTests: XCTestCase {
    private var library: WorkspaceLibraryStore!
    private var window: NSWindow!

    override func setUp() async throws {
        let suite = "WorkspacesSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        library = WorkspaceLibraryStore(userDefaults: defaults)
        for name in ["Harbour", "Lantern", "Orchard", "Recipes"] {
            library.add(URL(fileURLWithPath: "/Volumes/None/\(name)", isDirectory: true))
        }
        window = KeyTestWindow(contentRect: NSRect(x: 120, y: 160, width: 480, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: WorkspacesSettingsView(workspaceLibrary: library, uiTheme: .defaultLight, zoomScale: 1))
        window.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 300_000_000)
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        library = nil
    }

    private var names: [String] { library.entries.map(\.displayName) }

    private var timestamp = ProcessInfo.processInfo.systemUptime

    private func send(_ type: NSEvent.EventType, at point: NSPoint) async throws {
        timestamp = max(timestamp + 0.016, ProcessInfo.processInfo.systemUptime)
        window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: timestamp,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: Int(timestamp * 1000) % 100_000,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        )))
        try await Task.sleep(nanoseconds: 20_000_000)
    }

    /// A dragged row takes the place it covers most of, and stays in the list. (A test process is never
    /// the active app, so a press on a row that is no button never reaches SwiftUI's drag here.)
    func testADraggedRowTakesThePlaceItCoversMostOf() {
        for (start, distance, place) in [(0, 25, 0), (0, 27, 1), (0, 104, 2), (3, -131, 0), (3, -129, 1), (1, -900, 0), (1, 900, 3)] as [(Int, CGFloat, Int)] {
            XCTAssertEqual(
                WorkspacesSettingsView.index(from: start, movedBy: distance, rowHeight: 52, count: 4), place,
                "\(start) by \(distance)"
            )
        }
    }

    /// A click on the name edits it there, and an empty name gives the folder's back.
    func testANameIsEditedWhereItStands() async throws {
        for (typed, saved) in [("Pier", "Pier"), ("", "Harbour")] {
            let name = NSPoint(x: 20 + 12 + 28 + 12 + 10, y: 400 - 16 - 19)
            // The field tracks the press in a loop of its own, so the release waits in the queue for it.
            deliverPendingAppKitEvents()
            let release = try XCTUnwrap(mouseEventForChromeTesting(type: .leftMouseUp, location: name, windowNumber: window.windowNumber))
            NSApp.postEvent(release, atStart: false)
            try await send(.leftMouseDown, at: name)
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "The click edits the name")
            editor.selectAll(nil)
            editor.insertText(typed, replacementRange: editor.selectedRange())
            window.makeFirstResponder(nil)
            let renamed = await waitUntil(timeout: 1) { self.names.first == saved }
            XCTAssertTrue(renamed, "\(names)")
        }
    }
}
