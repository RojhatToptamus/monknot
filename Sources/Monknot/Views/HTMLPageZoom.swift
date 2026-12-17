import AppKit
import MonknotCore
import SwiftUI

/// An HTML page's own zoom, as a browser's: the workspace's zoom scales Monknot, and this scales the
/// page (design.md §10.9a). ⌘+, ⌘− and ⌘0 move the page's layout through `levels`; a pinch magnifies
/// what is shown, as in Safari, and the percentage counts both.
@MainActor
final class HTMLPageZoom: ObservableObject {
    static let levels = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    @Published private(set) var value: Double
    /// Counts the user's changes, so the control can show for each.
    @Published private(set) var changes = 0
    var onChange: (Double) -> Void = { _ in }
    weak var webView: HTMLPreviewWebView? {
        didSet { webView?.pageZoom = value }
    }

    init(_ value: Double?) {
        self.value = min(3, max(0.5, value ?? 1))
    }

    func perform(_ command: MonknotPageZoomCommand.Action) {
        switch command {
        case .zoomIn: set(Self.levels.first { $0 > value + 0.005 } ?? value)
        case .zoomOut: set(Self.levels.last { $0 < value - 0.005 } ?? value)
        case .actualSize: set(1)
        }
    }

    private func set(_ zoom: Double) {
        guard let webView else { return }
        if webView.magnification != 1 { webView.magnification = 1 }
        webView.pageZoom = zoom
        note(zoom)
    }

    /// The user pinched, or tapped twice with two fingers.
    func pageWasMagnified() {
        guard let webView else { return }
        note(webView.pageZoom * webView.magnification)
    }

    private func note(_ zoom: Double) {
        value = zoom
        changes += 1
        onChange(zoom)
    }
}

/// Shows `content`, an HTML page, with its zoom control in the corner.
struct HTMLPageZoomContainer<Content: View>: View {
    let theme: AppTheme
    let zoomScale: Double
    let onChange: (Double) -> Void
    @ViewBuilder let content: (HTMLPageZoom) -> Content
    @StateObject private var zoom: HTMLPageZoom

    init(
        initialZoom: Double?,
        theme: AppTheme,
        zoomScale: Double,
        onChange: @escaping (Double) -> Void,
        @ViewBuilder content: @escaping (HTMLPageZoom) -> Content
    ) {
        self.theme = theme
        self.zoomScale = zoomScale
        self.onChange = onChange
        self.content = content
        _zoom = StateObject(wrappedValue: HTMLPageZoom(initialZoom))
    }

    var body: some View {
        zoom.onChange = onChange
        return content(zoom)
            .overlay(alignment: .bottomTrailing) {
                HTMLPageZoomControl(zoom: zoom, theme: theme, zoomScale: zoomScale)
            }
    }
}

/// The page's zoom as a stepper floating in the corner (design.md §10.9a). Nothing of Monknot's stays
/// over a page, so it shows for a moment as the zoom changes, and while the pointer is in the corner.
private struct HTMLPageZoomControl: View {
    @ObservedObject var zoom: HTMLPageZoom
    let theme: AppTheme
    let zoomScale: Double

    /// How long the control stays after the zoom changed.
    private static let stay: Duration = .seconds(1.6)

    @State private var zoomJustChanged = false
    @State private var isPointerNear = false

    private var isShown: Bool { zoomJustChanged || isPointerNear }

    private func density(_ base: CGFloat) -> CGFloat {
        MonknotMetrics.interfaceDensity(base, theme: theme, zoomScale: zoomScale)
    }

    var body: some View {
        MonknotStepper(
            title: "Page Zoom",
            value: Binding(
                get: { zoom.value },
                set: { zoom.perform($0 > zoom.value ? .zoomIn : .zoomOut) }
            ),
            range: HTMLPageZoom.levels[0]...HTMLPageZoom.levels[HTMLPageZoom.levels.count - 1],
            step: 0.01,
            displayValue: "\(Int((zoom.value * 100).rounded()))%",
            onReset: MonknotStepper.Reset(label: "Actual Size", isDisabled: zoom.value == 1) { zoom.perform(.actualSize) },
            theme: theme,
            zoomScale: zoomScale
        )
        .monknotFloatingSurface(
            .e2,
            cornerRadius: theme.chromeRadius(MonknotMetrics.iconCornerRadiusBase, zoomScale: zoomScale),
            fill: theme.elevatedSurfaceColor,
            theme: theme
        )
        .monknotStateOpacity(isShown ? 1 : 0)
        .allowsHitTesting(isShown)
        .accessibilityHidden(!isShown)
        // Clear of the page's scroll bar.
        .padding(.trailing, density(20))
        .padding(.bottom, density(14))
        .padding(.leading, density(60))
        .padding(.top, density(40))
        .background(PointerZone(isInside: $isPointerNear))
        .task(id: zoom.changes) {
            guard zoom.changes > 0 else { return }
            zoomJustChanged = true
            try? await Task.sleep(for: Self.stay)
            if !Task.isCancelled { zoomJustChanged = false }
        }
    }
}

/// Reports the pointer entering and leaving its bounds and takes no events, so the page under it keeps
/// its clicks.
private struct PointerZone: NSViewRepresentable {
    @Binding var isInside: Bool

    func makeNSView(context: Context) -> ZoneView { ZoneView() }

    func updateNSView(_ view: ZoneView, context: Context) {
        view.onChange = { isInside = $0 }
    }

    final class ZoneView: NSView {
        var onChange: (Bool) -> Void = { _ in }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self
            ))
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { onChange(true) }
        override func mouseExited(with event: NSEvent) { onChange(false) }
    }
}
