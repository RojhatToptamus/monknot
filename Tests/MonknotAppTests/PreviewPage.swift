import AppKit
import MonknotCore
import SwiftUI
import WebKit
import XCTest
@testable import MonknotApp

/// Tests of an editable Preview page in real WebKit.
@MainActor
class PreviewPageTestCase: WorkspaceStoreTestCase {
    private var pages: [PreviewPage] = []

    override func tearDown() async throws {
        pages.forEach { $0.close() }
        pages.removeAll()
        try await super.tearDown()
    }

    /// A store showing `Note.md`, which holds `markdown`, in a workspace with `notes` and `images`
    /// beside it.
    func openNote(_ markdown: String, notes: [String] = [], images: [String: CGSize] = [:]) async throws -> WorkspaceStore {
        let root = try makeWorkspaceStoreTemporaryDirectory(prefix: "MonknotPreviewPage")
        let file = root.appendingPathComponent("Note.md")
        try markdown.write(to: file, atomically: true, encoding: .utf8)
        for (name, size) in images {
            try solidPNG(size).write(to: root.appendingPathComponent(name))
        }
        for note in notes {
            let url = root.appendingPathComponent(note)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "# \(url.deletingPathExtension().lastPathComponent)\n".write(to: url, atomically: true, encoding: .utf8)
        }
        let store = makeWorkspaceStore()
        store.openWorkspace(root, selecting: file)
        let loaded = await waitUntil(timeout: 10) {
            !store.isBusy && store.selectedDocument?.displayName == "Note.md" && !store.isDocumentLoading
                && store.markdownDocuments.count == notes.count + 1
        }
        XCTAssertTrue(loaded, "Workspace did not load")
        store.testing_stopFileWatcher()
        return store
    }

    /// Shows `page` in its window and waits until its editor is active.
    func show(_ page: PreviewPage, timeout: TimeInterval = 10) async throws {
        pages.append(page)
        _ = try await page.waitForEditor(timeout: timeout)
    }
}

/// The editor pane in Preview in a window of its own, with what a person does to its page.
@MainActor
class PreviewPage {
    let store: WorkspaceStore
    let harness: EditorPaneModel
    let window: NSWindow
    let host: NSView
    private(set) var webView: WKWebView!

    init(_ model: EditorPaneModel, width: CGFloat = 800, environment: (EditorPaneHost) -> some View = { $0 }) {
        store = model.store
        harness = model
        window = KeyTestWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        // AppKit animates a window's ordering on a GCD worker thread. With the screen locked the
        // animation never ends, so every test window would hold a worker for good, and once the
        // pool runs dry WebKit's page loads stall in later tests.
        window.animationBehavior = .none
        window.appearance = NSAppearance(named: model.theme.isDark ? .darkAqua : .aqua)
        host = NSHostingView(rootView: environment(EditorPaneHost(model: model)).frame(width: width, height: 700))
        host.frame = NSRect(x: 0, y: 0, width: width, height: 700)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
    }

    func close() {
        window.contentView = nil
        window.close()
    }

    // MARK: The page

    func waitForEditor(timeout: TimeInterval = 10) async throws -> WKWebView {
        let ready = await waitUntil(timeout: timeout) {
            guard let webView = self.findWebView() else { return false }
            let active = (try? await webView.evaluateJavaScript("Boolean(window.MonknotEditor && window.MonknotEditor.isActive() && window.MonknotEditor.source() !== null)")) as? Bool
            guard active == true else { return false }
            self.webView = webView
            return true
        }
        XCTAssertTrue(ready, "The editor did not become active")
        return try XCTUnwrap(webView)
    }

    func findWebView() -> WKWebView? {
        host.allDescendantsForTesting().lazy.compactMap { $0 as? WKWebView }.first
    }

    func documentTextView() -> NSTextView? {
        host.allDescendantsForTesting().lazy.compactMap { $0 as? NSTextView }.first { $0.identifier == .monknotDocumentFocusTarget }
    }

    @discardableResult
    func evaluate(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    func setSelection(_ anchor: Int, _ head: Int? = nil) async throws {
        window.makeFirstResponder(webView)
        let ok = try await evaluate("window.MonknotEditor.setSelection(\(anchor), \(head ?? anchor))") as? Bool
        XCTAssertEqual(ok, true)
        try await settle()
    }

    /// Returns once the page has run the timers it had set, and the app has their messages: it reports
    /// a selection from a 16 ms timer, which a busy machine runs late.
    func settle(milliseconds: Int = 32) async throws {
        _ = try await webView.callAsyncJavaScript("await new Promise((resolve) => setTimeout(resolve, \(milliseconds))); return true", contentWorld: .page)
    }

    // MARK: Keys

    enum Key {
        case `return`, backspace, forwardDelete, escape, tab, shiftTab, down, right
        case character(String)

        var characters: String {
            switch self {
            case .return: return "\r"
            case .backspace: return "\u{7F}"
            case .forwardDelete: return String(UnicodeScalar(NSDeleteFunctionKey)!)
            case .escape: return "\u{1B}"
            case .tab, .shiftTab: return "\t"
            case .down: return String(UnicodeScalar(NSDownArrowFunctionKey)!)
            case .right: return String(UnicodeScalar(NSRightArrowFunctionKey)!)
            case .character(let value): return value
            }
        }

        var keyCode: UInt16 {
            switch self {
            case .return: return 36
            case .backspace: return 51
            case .forwardDelete: return 117
            case .escape: return 53
            case .tab, .shiftTab: return 48
            case .down: return 125
            case .right: return 124
            case .character(let value): return ["k": 40, "d": 2, "e": 14, "l": 37, "r": 15, "/": 44][value] ?? 0
            }
        }

        var modifiers: NSEvent.ModifierFlags {
            if case .shiftTab = self { return .shift }
            return []
        }
    }

    /// Types through AppKit's key handling, as a keyboard would.
    func type(_ text: String) {
        for character in text {
            keyboard.send(characters: String(character), keyCode: 0)
        }
    }

    func press(_ key: Key, modifiers: NSEvent.ModifierFlags = []) {
        keyboard.send(characters: key.characters, keyCode: key.keyCode, modifiers: key.modifiers.union(modifiers))
    }

    var keyboard: PageKeyboard {
        PageKeyboard(window: window, webView: { self.webView })
    }

    // MARK: Handles

    /// Moves the pointer over the block holding `text`, as a hover would, until its handles show.
    func hoverBlock(containing text: String) async throws {
        _ = try await evaluate("""
        (() => {
          const block = [...document.querySelectorAll('#content > *')].find(e => e.textContent.trim() === \(Self.literal(text)));
          const box = block.getBoundingClientRect();
          document.dispatchEvent(new MouseEvent('mousemove', { bubbles: true, clientX: box.left + 10, clientY: box.top + box.height / 2 }));
          return true;
        })()
        """)
        let shown = await waitUntil {
            ((try? await self.evaluate("Boolean(document.querySelector('.mk-handles.mk-visible'))")) as? Bool) == true
        }
        XCTAssertTrue(shown, "Hovering \(text) shows its handles")
    }

    /// A click on the grip of the block the pointer is over.
    func clickGrip() async throws {
        _ = try await evaluate("""
        (() => {
          const grip = document.querySelector('.mk-handle-drag');
          const box = grip.getBoundingClientRect();
          const point = { bubbles: true, cancelable: true, clientX: box.left + 4, clientY: box.top + 4, button: 0 };
          grip.dispatchEvent(new MouseEvent('mousedown', point));
          document.dispatchEvent(new MouseEvent('mouseup', point));
          return true;
        })()
        """)
    }

    static func literal(_ text: String) -> String {
        String(data: try! JSONSerialization.data(withJSONObject: text, options: .fragmentsAllowed), encoding: .utf8)!
    }
}

/// A PNG of one colour, `size` pixels at one pixel per point.
func solidPNG(_ size: CGSize) throws -> Data {
    let bitmap = try XCTUnwrap(NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width),
        pixelsHigh: Int(size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ))
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    NSColor.systemTeal.setFill()
    NSRect(origin: .zero, size: size).fill()
    NSGraphicsContext.restoreGraphicsState()
    return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
}
