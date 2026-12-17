import AppKit
import MonknotCore
import SwiftUI

enum MonknotScrollbarStyle {
    /// The lane a thumb sits in, flush with a scroll view's trailing or bottom edge (design.md §5.7).
    /// With "Show scroll bars: Always" a document reserves this lane, so text never runs under the
    /// thumb.
    /// The geometry is `ScrollThumbGeometry`'s (MonknotCore), which Preview's page draws from too.
    static let trackWidth = CGFloat(ScrollThumbGeometry.trackWidth)
    /// The thumb is a slim capsule with no track. It rests quiet and widens and darkens under the
    /// pointer, so it is easy to grab with a mouse.
    static let restingThumbWidth = CGFloat(ScrollThumbGeometry.restingThumbWidth)
    static let hoveredThumbWidth = CGFloat(ScrollThumbGeometry.hoveredThumbWidth)
    /// Where the thumb's centre sits, measured from the container's edge: the middle of the lane, so
    /// a resting thumb is 2.5 from the edge, close to the divider beside it, and grows from there.
    static let thumbCenterInset: CGFloat = trackWidth / 2
    static let restingOpacity = CGFloat(ScrollThumbGeometry.restingOpacity)
    static let hoveredOpacity = CGFloat(ScrollThumbGeometry.hoveredOpacity)
    /// The thumb's ends stay this far from the ends of a list or card, clear of its rounded corners.
    static let endInset = CGFloat(ScrollThumbGeometry.endInset)

    /// Documents (editor, plain text, PDF) take the same thumb as the chrome. They follow System
    /// Settings › Appearance › Show scroll bars: an overlay thumb fades and takes no width; with
    /// "Always" the thumb stays visible in a reserved lane, so text never rewraps when the document
    /// grows past one screen. Re-apply when `NSScroller.preferredScrollerStyleDidChangeNotification`
    /// posts.
    static func applyDocument(to scrollView: NSScrollView, thumbColor: NSColor? = nil) {
        let style = NSScroller.preferredScrollerStyle
        install(on: scrollView, thumbColor: thumbColor)
        if scrollView.scrollerStyle != style {
            scrollView.scrollerStyle = style
        }
        let autohides = style == .overlay
        if scrollView.autohidesScrollers != autohides {
            scrollView.autohidesScrollers = autohides
        }
        applyEndInsets(to: scrollView)
    }

    /// Chrome lists (sidebar, search results, palettes, panels, Settings) always use the overlay
    /// thumb, which fades: a list never reserves a lane. Keep the style with
    /// `MonknotChromeScrollerBehavior`, because AppKit resets it whenever the system setting or the
    /// attached mouse changes.
    static func applyChrome(to scrollView: NSScrollView, thumbColor: NSColor) {
        scrollView.autohidesScrollers = true
        install(on: scrollView, thumbColor: thumbColor)
        applyEndInsets(to: scrollView)
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
            // Give the list back the width the legacy bar took.
            scrollView.tile()
        }
    }

    /// A chrome list in a `MonknotChromeScrollView`. Its thumb lies in the list's gutter and takes no
    /// width, so the list follows "Show scroll bars" like a document: always visible, or fading.
    static func applyGutter(to scrollView: MonknotChromeScrollView, thumbColor: NSColor) {
        scrollView.autohidesScrollers = true
        install(on: scrollView, thumbColor: thumbColor)
        applyEndInsets(to: scrollView)
        let style = NSScroller.preferredScrollerStyle
        if scrollView.scrollerStyle != style {
            scrollView.scrollerStyle = style
        }
    }

    /// The thumb takes the theme's ink, like every other mark in the chrome (design.md §5.7).
    static func thumbColor(for theme: AppTheme) -> NSColor {
        NSColor(hex: theme.foreground)
    }

    /// The vertical scroller is replaced even while hidden, so a view that turns it on later
    /// (PDFThumbnailView does) shows the Monknot thumb.
    private static func install(on scrollView: NSScrollView, thumbColor: NSColor?) {
        let vertical = scroller(of: scrollView, vertical: true)
        if let thumbColor { vertical.thumbColor = thumbColor }
        if scrollView.hasHorizontalScroller {
            let horizontal = scroller(of: scrollView, vertical: false)
            if let thumbColor { horizontal.thumbColor = thumbColor }
        }
    }

    /// Clears a thumb's ends of a card's rounded corners. A scroller is inset only along its length:
    /// an inset across it (the right one for a vertical scroller) moves the whole lane off the edge,
    /// leaving an unpainted strip between the thumb and the card's edge. With both scrollers, each
    /// ends where the other's lane begins, so only their far ends are inset.
    static func endInsets(hasVertical: Bool, hasHorizontal: Bool) -> NSEdgeInsets {
        NSEdgeInsets(
            top: hasVertical ? endInset : 0,
            left: hasHorizontal ? endInset : 0,
            bottom: hasVertical && !hasHorizontal ? endInset : 0,
            right: hasHorizontal && !hasVertical ? endInset : 0
        )
    }

    private static func applyEndInsets(to scrollView: NSScrollView) {
        let insets = endInsets(hasVertical: scrollView.hasVerticalScroller, hasHorizontal: scrollView.hasHorizontalScroller)
        if !NSEdgeInsetsEqual(scrollView.scrollerInsets, insets) {
            scrollView.scrollerInsets = insets
        }
    }

    private static func scroller(of scrollView: NSScrollView, vertical: Bool) -> MonknotScroller {
        let current = vertical ? scrollView.verticalScroller : scrollView.horizontalScroller
        if let scroller = current as? MonknotScroller {
            return scroller
        }
        let scroller = MonknotScroller(frame: .zero)
        if vertical {
            scrollView.verticalScroller = scroller
        } else {
            scrollView.horizontalScroller = scroller
        }
        return scroller
    }
}

/// The Monknot thumb: a slim capsule with no track, in overlay and legacy styles alike. In the legacy
/// style its lane stays transparent, so the document's own background shows behind the thumb.
final class MonknotScroller: NSScroller {
    /// AppKit treats scroller subclasses as legacy-only unless they opt in (see NSScroller.h).
    override class var isCompatibleWithOverlayScrollers: Bool {
        self == MonknotScroller.self
    }

    override class func scrollerWidth(for controlSize: NSControl.ControlSize, scrollerStyle: NSScroller.Style) -> CGFloat {
        MonknotScrollbarStyle.trackWidth
    }

    override var isOpaque: Bool { false }

    var thumbColor: NSColor = .labelColor {
        didSet {
            if thumbColor != oldValue {
                needsDisplay = true
            }
        }
    }

    private var isHovered = false {
        didSet {
            if isHovered != oldValue {
                needsDisplay = true
            }
        }
    }
    private var hoverTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()

        if let hoverTrackingArea {
            removeTrackingArea(hoverTrackingArea)
        }

        // Active in every window so the exit still arrives after the window resigns key; a key-only
        // area would leave the thumb wide until the pointer next crossed it.
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        hoverTrackingArea = trackingArea
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        isHovered = false
    }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func mouseEntered(with event: NSEvent) {
        isHovered = true
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
    }

    override func drawKnob() {
        let knobRect = rect(for: .knob)
        guard knobRect.width > 0, knobRect.height > 0 else { return }
        let rect = Self.thumbRect(
            knob: knobRect,
            bounds: bounds,
            isVertical: bounds.height >= bounds.width,
            isHovered: isHovered
        )
        let opacity = isHovered
            ? MonknotScrollbarStyle.hoveredOpacity
            : MonknotScrollbarStyle.restingOpacity
        thumbColor.withAlphaComponent(opacity).setFill()
        let radius = min(rect.width, rect.height) / 2
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
    }

    /// The visible capsule inside AppKit's knob rect: centred `thumbCenterInset` from the container's
    /// edge, so it rests 2.5 from the edge and grows from its centre under the pointer.
    static func thumbRect(knob: NSRect, bounds: NSRect, isVertical: Bool, isHovered: Bool) -> NSRect {
        let thickness = isHovered
            ? MonknotScrollbarStyle.hoveredThumbWidth
            : MonknotScrollbarStyle.restingThumbWidth
        let center = MonknotScrollbarStyle.thumbCenterInset
        if isVertical {
            return NSRect(
                x: bounds.maxX - center - thickness / 2,
                y: knob.minY + 1,
                width: thickness,
                height: max(thickness, knob.height - 2)
            )
        }
        return NSRect(
            x: knob.minX + 1,
            y: bounds.maxY - center - thickness / 2,
            width: max(thickness, knob.width - 2),
            height: thickness
        )
    }

    /// Whether the visible thumb, with a point around it to grab, is at `point` in the scroller.
    func thumbContains(_ point: NSPoint) -> Bool {
        guard !isHidden, alphaValue > 0, knobProportion < 1 else { return false }
        let thumb = Self.thumbRect(
            knob: rect(for: .knob), bounds: bounds, isVertical: bounds.height >= bounds.width, isHovered: isHovered
        )
        return thumb.insetBy(dx: -1, dy: -1).contains(point)
    }

    /// No slot in any style: the lane shows what is behind it.
    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}
}

/// A chrome list's scroll view whose content always has the full width (design.md §5.7). The thumb
/// lies over the list's gutter, so a list that grows past its height shows it without narrowing:
/// a row keeps its width, and its name the letters it shows.
class MonknotChromeScrollView: NSScrollView {
    /// The surface the list fades into where it runs on past an edge, and over what length.
    struct EdgeFade: Equatable {
        var surface: NSColor
        var length: CGFloat
    }

    /// Set to let rows fade at the edges of the list instead of being cut there (design.md §5.7).
    var edgeFade: EdgeFade? {
        didSet {
            guard edgeFade != oldValue else { return }
            for fade in [topFade, bottomFade] {
                fade.surface = edgeFade?.surface
                if edgeFade == nil { fade.removeFromSuperview() }
                // Below the scroll bars, so the thumb keeps its strength to its ends.
                else if fade.superview !== self { addSubview(fade, positioned: .above, relativeTo: contentView) }
            }
            needsLayout = true
            tile()
        }
    }
    private let topFade = EdgeFadeView(isTop: true)
    private let bottomFade = EdgeFadeView(isTop: false)

    override func tile() {
        super.tile()
        if contentView.frame != bounds { contentView.frame = bounds }
        guard let edgeFade else { return }
        topFade.frame = NSRect(x: 0, y: 0, width: bounds.width, height: edgeFade.length)
        bottomFade.frame = NSRect(x: 0, y: bounds.height - edgeFade.length, width: bounds.width, height: edgeFade.length)
        updateEdgeFades()
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        updateEdgeFades()
    }

    /// A fade comes in over the first points that run past its edge, so it never appears at once.
    private func updateEdgeFades() {
        guard let edgeFade, let documentView else { return }
        let visible = contentView.bounds
        topFade.alphaValue = min(1, max(0, visible.minY / edgeFade.length))
        bottomFade.alphaValue = min(1, max(0, (documentView.frame.maxY - visible.maxY) / edgeFade.length))
    }

    private final class EdgeFadeView: NSView {
        private let gradient = CAGradientLayer()
        /// The tab strip's stops: nearly solid at the edge, so a cut row is gone before its edge.
        var surface: NSColor? {
            didSet { gradient.colors = surface.map { surface in [1, 0.92, 0].map { surface.withAlphaComponent($0).cgColor } } }
        }

        init(isTop: Bool) {
            super.init(frame: .zero)
            gradient.locations = [0, 0.38, 1]
            gradient.startPoint = CGPoint(x: 0.5, y: isTop ? 0 : 1)
            gradient.endPoint = CGPoint(x: 0.5, y: isTop ? 1 : 0)
            layer = gradient
            wantsLayer = true
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
}

/// Keeps a chrome list on Monknot's thumb (design.md §5.7). AppKit resets a scroll view's style when the
/// system setting or the attached mouse changes, and a legacy bar would take width from the rows. A
/// SwiftUI scroll view cannot give its thumb a gutter, so it stays on the fading overlay thumb.
final class MonknotChromeScrollerBehavior: NSResponder {
    private weak var scrollView: NSScrollView?
    private var styleObserver: NSObjectProtocol?
    private var styleObservation: NSKeyValueObservation?

    var thumbColor: NSColor = .labelColor {
        didSet {
            guard thumbColor != oldValue else { return }
            apply()
        }
    }

    private func apply() {
        guard let scrollView else { return }
        if let list = scrollView as? MonknotChromeScrollView {
            MonknotScrollbarStyle.applyGutter(to: list, thumbColor: thumbColor)
        } else {
            MonknotScrollbarStyle.applyChrome(to: scrollView, thumbColor: thumbColor)
        }
    }

    /// Styles `scrollView` immediately, so it lays out with the overlay thumb from its first pass.
    func attach(to scrollView: NSScrollView) {
        guard self.scrollView !== scrollView else { return }
        detach()
        self.scrollView = scrollView
        // AppKit puts every scroll view back on the system style after posting this.
        styleObserver = NotificationCenter.default.addObserver(
            forName: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.apply() }
        }
        // AppKit sets the style as a scroll view joins a window, after this, and SwiftUI does in some
        // updates of the content.
        styleObservation = scrollView.observe(\.scrollerStyle) { [weak self] scrollView, _ in
            guard !(scrollView is MonknotChromeScrollView), scrollView.scrollerStyle != .overlay else { return }
            MainActor.assumeIsolated { self?.apply() }
        }
        apply()
    }

    func detach() {
        if let styleObserver {
            NotificationCenter.default.removeObserver(styleObserver)
        }
        styleObserver = nil
        styleObservation = nil
        scrollView = nil
    }

    deinit {
        if let styleObserver {
            NotificationCenter.default.removeObserver(styleObserver)
        }
    }
}

/// A SwiftUI scroll view for chrome lists. Its backing `NSScrollView` takes the overlay thumb as the
/// content enters the view hierarchy, before the first layout pass, so a legacy bar never flashes
/// and the content never shifts sideways.
struct MonknotScrollView<Content: View>: View {
    private let axes: Axis.Set
    private let thumbColor: NSColor
    private let content: Content

    init(_ axes: Axis.Set = .vertical, theme: AppTheme, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.thumbColor = MonknotScrollbarStyle.thumbColor(for: theme)
        self.content = content()
    }

    var body: some View {
        ScrollView(axes) {
            content.background(MonknotScrollbarConfigurator(thumbColor: thumbColor))
        }
    }
}

private struct MonknotScrollbarConfigurator: FillingViewRepresentable {
    let thumbColor: NSColor

    func makeNSView(context: Context) -> ConfigurationView {
        let view = ConfigurationView()
        view.behavior.thumbColor = thumbColor
        return view
    }

    func updateNSView(_ nsView: ConfigurationView, context: Context) {
        nsView.behavior.thumbColor = thumbColor
    }

    final class ConfigurationView: NSView {
        let behavior = MonknotChromeScrollerBehavior()

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            attachToEnclosingScrollView()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachToEnclosingScrollView()
        }

        private func attachToEnclosingScrollView() {
            if let scrollView = enclosingScrollView {
                behavior.attach(to: scrollView)
            } else {
                behavior.detach()
            }
        }
    }
}
