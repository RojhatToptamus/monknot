import AppKit
import MonknotCore
import SwiftUI
import XCTest
@testable import MonknotApp

extension XCTestCase {
    /// The whole window (`ContentView`) over `store`, with preferences of its own, closed when the test
    /// ends. It stands in for the key window: its key handling runs and the Edit menu reads its focus,
    /// without taking the active app away from whatever is in front.
    @MainActor
    func showWorkspaceWindow(
        _ store: WorkspaceStore,
        root: URL,
        size: NSSize = NSSize(width: 1_200, height: 760)
    ) throws -> (window: KeyTestWindow, host: NSView) {
        let defaultsName = "MonknotTests.window.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let host = NSHostingView(rootView: ContentView(
            store: store,
            themeStore: ThemeSettingsStore(defaults: defaults),
            workspaceLibrary: WorkspaceLibraryStore(userDefaults: defaults),
            terminationCoordinator: ApplicationTerminationCoordinator(),
            initialLayout: .init(showsSidebar: true, showsTerminal: false)
        ))
        let window = KeyTestWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        let keyWindow = MonknotKeyFocus.window
        MonknotKeyFocus.window = { [weak window] in window }
        window.orderFrontRegardless()
        addTeardownBlock { @MainActor in
            MonknotKeyFocus.window = keyWindow
            window.orderOut(nil)
            window.contentView = nil
            UserDefaults.standard.removeObject(forKey: WorkspaceTreeExpansionPersistence().key(for: root))
            WorkspaceTabStatePersistence().remove(for: root)
            defaults.removePersistentDomain(forName: defaultsName)
        }
        return (window, host)
    }

    /// A key pressed and let go in the app, as its event loop delivers it.
    @MainActor
    func press(_ characters: String, _ modifiers: NSEvent.ModifierFlags, keyCode: UInt16, in window: NSWindow) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber,
                context: nil,
                characters: characters,
                charactersIgnoringModifiers: characters,
                isARepeat: false,
                keyCode: keyCode
            ) else { continue }
            NSApp.sendEvent(event)
        }
    }
}
