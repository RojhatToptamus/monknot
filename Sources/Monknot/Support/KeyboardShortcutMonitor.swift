import AppKit
import MonknotCore
import PDFKit
import SwiftUI
import WebKit

struct KeyboardShortcutMonitor: FillingViewRepresentable {
    var handler: (NSEvent) -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(handler: handler)
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        context.coordinator.install(from: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.handler = handler
        context.coordinator.install(from: nsView)
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.uninstall()
    }

    final class Coordinator {
        var handler: (NSEvent) -> Bool
        private var monitor: Any?
        private weak var view: NSView?

        init(handler: @escaping (NSEvent) -> Bool) {
            self.handler = handler
        }

        deinit {
            uninstall()
        }

        func install(from view: NSView) {
            self.view = view
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self,
                      event.window === self.view?.window,
                      self.view?.window?.isKeyWindow == true
                else {
                    return event
                }

                if MainActor.assumeIsolated({ MonknotPageZoomCommand.perform(for: event) }) {
                    return nil
                }

                // AppKit calls local event-monitor handlers on the main thread.
                // https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html
                if MainActor.assumeIsolated({
                    MonknotNativeTerminalSearchCommand.performIfFocused(for: event)
                }) {
                    return nil
                }

                guard self.handler(event) else { return event }
                return nil
            }
        }

        func uninstall() {
            guard let monitor else { return }
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }
}

/// ⌘+, ⌘− and ⌘0 over a PDF, an image or an HTML page zoom the page and leave the workspace alone
/// (design.md §9.7). They go to the page that has keyboard focus, or to the one the window shows while
/// focus is in the sidebar or a field; in a text editor or the terminal they zoom the workspace.
@MainActor
enum MonknotPageZoomCommand {
    enum Action: Equatable {
        case zoomIn
        case zoomOut
        case actualSize
    }

    static func action(for event: NSEvent) -> Action? {
        let modifiers = event.modifierFlags.independentFlags
        guard modifiers.contains(.command),
              !modifiers.contains(.option),
              !modifiers.contains(.control)
        else {
            return nil
        }

        switch event.charactersIgnoringModifiers {
        case "=", "+":
            return .zoomIn
        case "-":
            return .zoomOut
        case "0":
            return .actualSize
        default:
            return nil
        }
    }

    @discardableResult
    static func perform(for event: NSEvent) -> Bool {
        guard let action = action(for: event) else { return false }
        return perform(action, in: event.window)
    }

    @discardableResult
    static func perform(_ action: Action, in window: NSWindow? = NSApp.keyWindow) -> Bool {
        switch page(in: window) {
        case let pdfView as PDFView:
            switch action {
            case .zoomIn: applyPDFZoomCommand(.zoomIn, to: pdfView)
            case .zoomOut: applyPDFZoomCommand(.zoomOut, to: pdfView)
            case .actualSize: applyPDFZoomCommand(.actualSize, to: pdfView)
            }
        case let webView as HTMLPreviewWebView:
            webView.zoom?.perform(action)
        default:
            return false
        }
        return true
    }

    static func page(in window: NSWindow?) -> NSView? {
        guard let window else { return nil }
        var view = window.firstResponder as? NSView
        while let current = view {
            if isPage(current) { return current }
            let isEditor = (current as? NSTextView)?.isFieldEditor == false
            if isEditor || current is WKWebView { return nil }
            view = current.superview
        }
        return window.contentView.flatMap(shownPage)
    }

    private static func isPage(_ view: NSView) -> Bool {
        view is PDFView || view is HTMLPreviewWebView
    }

    private static func shownPage(in view: NSView) -> NSView? {
        guard !view.isHidden else { return nil }
        if isPage(view) { return view }
        for subview in view.subviews {
            if let page = shownPage(in: subview) { return page }
        }
        return nil
    }
}

extension NSEvent.ModifierFlags {
    var independentFlags: NSEvent.ModifierFlags {
        intersection(.deviceIndependentFlagsMask)
    }

    var monknotKeyboardShortcutModifiers: MonknotKeyboardShortcutModifiers {
        var modifiers: MonknotKeyboardShortcutModifiers = []

        if contains(.command) {
            modifiers.insert(.command)
        }
        if contains(.shift) {
            modifiers.insert(.shift)
        }
        if contains(.option) {
            modifiers.insert(.option)
        }
        if contains(.control) {
            modifiers.insert(.control)
        }

        return modifiers
    }
}

extension NSEvent {
    var monknotKeyboardShortcutEvent: MonknotKeyboardShortcutEvent? {
        let key = charactersIgnoringModifiers ?? ""
        guard !key.isEmpty || keyCode == MonknotKeyboardShortcutRouter.escapeKeyCode else { return nil }

        return MonknotKeyboardShortcutEvent(
            key: key,
            modifiers: modifierFlags.independentFlags.monknotKeyboardShortcutModifiers,
            keyCode: keyCode
        )
    }

}

/// The window whose keyboard focus the Edit menu's Undo, Redo and clipboard commands read: the key
/// window. A test stands in a window of its own, as a test process cannot always become the active
/// app, and restores this afterwards.
enum MonknotKeyFocus {
    nonisolated(unsafe) static var window: () -> NSWindow? = { NSApp.keyWindow }
}

enum MonknotNativePasteboardCommand {
    static var hasNativeEditingFocus: Bool {
        guard let target = MonknotKeyFocus.window()?.firstResponder else { return false }
        return monknotIsNativeTextTarget(target)
    }

    static func performCopyIfAvailable() -> Bool {
        perform(#selector(NSText.copy(_:)), ifTargetMatches: monknotCanNativeCopyTargetHandleCopy(_:))
    }

    static func performPasteIfAvailable() -> Bool {
        perform(#selector(NSText.paste(_:)), ifTargetMatches: monknotIsNativeTextTarget(_:))
    }

    static func performCutIfAvailable() -> Bool {
        perform(#selector(NSText.cut(_:)), ifTargetMatches: monknotCanNativeCutTargetHandleCut(_:))
    }

    static func performSelectAllIfAvailable() -> Bool {
        perform(#selector(NSText.selectAll(_:)), ifTargetMatches: monknotIsNativeTextTarget(_:))
    }

    private static func perform(
        _ action: Selector,
        ifTargetMatches predicate: (Any) -> Bool
    ) -> Bool {
        guard let target = NSApp.target(forAction: action, to: nil, from: nil),
              predicate(target)
        else {
            return false
        }

        return NSApp.sendAction(action, to: nil, from: nil)
    }

    private static func monknotCanNativeCopyTargetHandleCopy(_ target: Any) -> Bool {
        if let textView = target as? NSTextView {
            if textView.isFieldEditor {
                return true
            }

            return textView.selectedRanges.contains { $0.rangeValue.length > 0 }
        }

        return monknotIsNativeTextTarget(target)
    }

    private static func monknotCanNativeCutTargetHandleCut(_ target: Any) -> Bool {
        if let textView = target as? NSTextView {
            if textView.isFieldEditor {
                return true
            }

            return textView.isEditable && textView.selectedRanges.contains { $0.rangeValue.length > 0 }
        }

        return monknotIsNativeTextTarget(target)
    }

    static func monknotIsNativeTextTarget(_ target: Any) -> Bool {
        if target is NSTextView || target is NSTextField {
            return true
        }

        // A web view (the terminal, a preview) handles the clipboard itself, whichever of its views
        // has focus.
        guard let view = target as? NSView else { return false }
        return sequence(first: view, next: \.superview).contains { $0 is WKWebView }
    }
}

enum MonknotNativeUndoCommand {
    static var canUndo: Bool { currentUndoManager?.canUndo == true }
    static var canRedo: Bool { currentUndoManager?.canRedo == true }

    @MainActor static var terminalHasFocus: Bool {
        TerminalFocusRestorer.firstResponder(in: MonknotKeyFocus.window(), isInside: .monknotTerminalFocusRegion)
    }

    /// A document view (a PDF, an image, a player) has focus, so its own undo takes ⌘Z.
    @MainActor static var documentViewHasFocus: Bool {
        TerminalFocusRestorer.firstResponder(in: MonknotKeyFocus.window(), isInside: .monknotDocumentFocusTarget)
    }

    static func performUndoIfAvailable() -> Bool {
        guard let undoManager = currentUndoManager, undoManager.canUndo else { return false }
        undoManager.undo()
        return true
    }

    static func performRedoIfAvailable() -> Bool {
        guard let undoManager = currentUndoManager, undoManager.canRedo else { return false }
        undoManager.redo()
        return true
    }

    private static var currentUndoManager: UndoManager? {
        let window = MonknotKeyFocus.window()
        return window?.firstResponder?.undoManager ?? window?.undoManager
    }
}
