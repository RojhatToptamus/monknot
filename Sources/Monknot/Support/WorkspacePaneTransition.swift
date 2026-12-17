import AppKit
import QuartzCore
import WebKit

extension Notification.Name {
    /// Posted on a window as one of its side panes is about to open or close (design.md §11). The user
    /// info's `WorkspacePaneTransition.userInfoKey` holds the transition. A view that has to prepare
    /// for it says so with `WorkspacePaneTransition.preparation`.
    static let workspacePaneTransitionWillBegin = Notification.Name("Monknot.workspacePaneTransitionWillBegin")
    /// Posted on the window right as the pane starts to move; the transition's `startedAt` is that
    /// moment.
    static let workspacePaneTransitionDidStart = Notification.Name("Monknot.workspacePaneTransitionDidStart")
    /// Posted on the window when that transition has finished.
    static let workspacePaneTransitionDidEnd = Notification.Name("Monknot.workspacePaneTransitionDidEnd")
}

/// A side pane's transition as the document card sees it: where the card is and where it ends, in
/// window coordinates, and the animation's clock. The document is laid out live on every frame; a
/// view that cannot follow a moving edge frame by frame (a web view) uses this to keep still and
/// reflow its page inside instead.
struct WorkspacePaneTransition {
    static let userInfoKey = "transition"

    let id: UInt
    let cardStart: NSRect
    let cardEnd: NSRect
    let duration: TimeInterval
    let preparation: WorkspacePanePreparation
    /// Wall-clock start, so a page animating in another process keeps time with the panes.
    var startedAt: Date

    /// Where a view occupying `rect` of the card (window coordinates) ends: it keeps its share of the
    /// card's width, which is exact for a view that fills the card and close for a split pane.
    func endRect(for rect: NSRect) -> NSRect {
        guard cardStart.width > 0 else { return rect }
        let scale = cardEnd.width / cardStart.width
        let minX = cardEnd.minX + (rect.minX - cardStart.minX) * scale
        let maxX = cardEnd.minX + (rect.maxX - cardStart.minX) * scale
        return NSRect(x: minX, y: rect.minY, width: max(0, maxX - minX), height: rect.height)
    }

    /// The panes' curve, for the page.
    static let cssEasing = MonknotMotion.paneCurve.css
}

/// Holds a movement back, for a few frames at most, until the views that prepare for it are ready.
@MainActor
final class WorkspacePanePreparation {
    private var waiting = 0
    private var start: (() -> Void)?
    /// A web page follows this movement.
    private(set) var isFollowed = false

    /// Call in answer to `workspacePaneTransitionWillBegin`; the result reports that the view is ready.
    func wait() -> () -> Void {
        waiting += 1
        isFollowed = true
        var isReady = false
        return { [weak self] in
            guard let self, !isReady else { return }
            isReady = true
            self.waiting -= 1
            if self.waiting == 0 { self.run() }
        }
    }

    /// Runs `start` at once when nothing waits, and otherwise once everything is ready or `limit` has
    /// passed.
    func start(within limit: TimeInterval, _ start: @escaping () -> Void) {
        self.start = start
        guard waiting > 0 else {
            run()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + limit) { [weak self] in self?.run() }
    }

    func cancel() {
        start = nil
    }

    private func run() {
        let start = start
        self.start = nil
        start?()
    }
}

/// Keeps a web view at one size while a side pane opens or closes. A web view cannot follow an edge
/// that moves on every frame: it lays out in another process and shows its last frame at the new size
/// first, so the text would lag and jump. A `.reflow` page (Preview, through renderer.js) is held still
/// over the card's old and new areas, lays out in the part the card shows and reflows with its edges on
/// the same clock. A `.ride` page (an HTML file's own page, which nothing can reflow in step) takes the
/// wider of the card's two widths and rides the card's leading edge, so the card never shows a gap.
/// Where the size changes, before the start or at the end, a picture of what is on screen covers the
/// web view until its page has drawn at the new size. Nothing moves while a cover is up.
@MainActor
final class WebViewPaneTransitionHold {
    enum Mode {
        case reflow
        case ride
    }

    private unowned let webView: WKWebView
    private let mode: Mode
    private weak var observedWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var transitionID: UInt?
    /// What a `.reflow` page is held over, in window coordinates, while a transition runs.
    private(set) var heldRect: NSRect?
    /// The width a `.ride` page keeps while a transition runs.
    private(set) var heldWidth: CGFloat?
    var isHolding: Bool { heldRect != nil || heldWidth != nil }
    /// The frame SwiftUI asks for, in the superview's coordinates.
    private(set) var requestedFrame: NSRect = .zero

    /// The area the web view fills when not held, in window coordinates: its superview's bounds,
    /// which follow the card on every frame.
    private var areaInWindow: NSRect? {
        guard let superview = webView.superview, superview.window != nil else { return nil }
        return superview.convert(superview.bounds, to: nil)
    }
    private var cover: NSView?
    private var coverGeneration = 0

    init(webView: WKWebView, mode: Mode) {
        self.webView = webView
        self.mode = mode
        requestedFrame = webView.frame
    }

    func tearDown() {
        removeObservers()
        removeCover()
        heldRect = nil
        heldWidth = nil
        transitionID = nil
    }

    /// The web view moved to `window` (or left it).
    func attach(to window: NSWindow?) {
        guard window !== observedWindow else { return }
        removeObservers()
        if isHolding {
            release(animatedCover: false)
        }
        observedWindow = window
        guard let window else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .workspacePaneTransitionWillBegin, object: window, queue: nil) { [weak self] note in
                guard let transition = note.userInfo?[WorkspacePaneTransition.userInfoKey] as? WorkspacePaneTransition else { return }
                MainActor.assumeIsolated { self?.begin(transition) }
            },
            center.addObserver(forName: .workspacePaneTransitionDidStart, object: window, queue: nil) { [weak self] note in
                guard let transition = note.userInfo?[WorkspacePaneTransition.userInfoKey] as? WorkspacePaneTransition else { return }
                MainActor.assumeIsolated { self?.start(transition) }
            },
            center.addObserver(forName: .workspacePaneTransitionDidEnd, object: window, queue: nil) { [weak self] note in
                guard let transition = note.userInfo?[WorkspacePaneTransition.userInfoKey] as? WorkspacePaneTransition else { return }
                MainActor.assumeIsolated { self?.end(transition) }
            },
        ]
    }

    /// The frame the web view takes when SwiftUI asks for `frame`: the held one while a transition
    /// runs. A `.reflow` page stays where it is in the window as the card around it moves; a `.ride`
    /// page moves with the card at its own width.
    func frame(forRequested frame: NSRect) -> NSRect {
        requestedFrame = frame
        if let heldWidth {
            return NSRect(x: frame.minX, y: frame.minY, width: heldWidth, height: frame.height)
        }
        guard let heldRect, let superview = webView.superview else { return frame }
        return superview.convert(heldRect, from: nil)
    }

    private func begin(_ transition: WorkspacePaneTransition) {
        guard let superview = webView.superview, webView.window != nil,
              !webView.isHiddenOrHasHiddenAncestor, webView.bounds.width >= 1 else { return }
        // Where the web view is now, and the part of it the card shows: the same at rest, but a
        // pane reversed partway through finds the web view still held wider than the card.
        let onScreen = webView.convert(webView.bounds, to: nil)
        let visible = heldRect == nil ? onScreen : (areaInWindow ?? onScreen)
        let wanted = areaInWindow ?? superview.convert(requestedFrame, to: nil)
        let end = transition.endRect(for: wanted)
        guard mode == .reflow else {
            ride(transition, width: max(onScreen.width, end.width).rounded(.up), from: onScreen)
            return
        }
        var held = visible.union(end)
        if let current = heldRect {
            held = held.union(current)
        }
        held.origin.y = onScreen.minY
        held.size.height = onScreen.height
        held = held.integral

        transitionID = transition.id
        let changesFrame = !Self.roughlyEqual(held, onScreen)
        let snapshot = changesFrame ? Self.snapshot(of: webView, in: webView.bounds) : nil
        heldRect = held
        applyFrame()
        if let snapshot {
            // Over the whole held frame: the strip the card uncovers beside the old area would
            // otherwise show the stale frame too.
            showCover(snapshot, imageRect: webView.convert(onScreen, from: nil))
        }
        // The page takes its place in the part the card shows, measured in the held frame, and the
        // panes wait until it has drawn there.
        let spec: [String: Any] = [
            "fromLeft": max(0, visible.minX - held.minX),
            "fromRight": max(0, held.maxX - visible.maxX),
            "toLeft": max(0, end.minX - held.minX),
            "toRight": max(0, held.maxX - end.maxX),
            "duration": transition.duration * 1_000,
            "easing": WorkspacePaneTransition.cssEasing,
            "thumb": abs(end.maxX - visible.maxX) > 0.5,
        ]
        let ready = transition.preparation.wait()
        let generation = coverGeneration
        webView.callAsyncJavaScript(
            "return window.monknotPaneTransition ? await window.monknotPaneTransition.prepare(spec) : false;",
            arguments: ["spec": spec],
            in: nil,
            in: .page
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.coverGeneration == generation { self.removeCover() }
                ready()
            }
        }
    }

    /// Where the card grows, the page reflows at its final width first, under a picture of what it shows,
    /// and the panes wait until it has drawn; what does not fit yet lies past the card's trailing edge.
    private func ride(_ transition: WorkspacePaneTransition, width: CGFloat, from onScreen: NSRect) {
        transitionID = transition.id
        let grows = width > onScreen.width + 0.5
        let snapshot = grows ? Self.snapshot(of: webView, in: webView.bounds) : nil
        heldWidth = width
        applyFrame()
        guard let snapshot else { return }
        showCover(snapshot, imageRect: webView.convert(onScreen, from: nil))
        removeCoverOnceDrawn(then: transition.preparation.wait())
    }

    private func start(_ transition: WorkspacePaneTransition) {
        guard transitionID == transition.id, mode == .reflow else { return }
        let startedAt = transition.startedAt.timeIntervalSince1970 * 1_000
        run(script: "window.monknotPaneTransition && window.monknotPaneTransition.play(\(startedAt))")
    }

    private func end(_ transition: WorkspacePaneTransition) {
        guard transitionID == transition.id, isHolding else { return }
        release(animatedCover: true)
    }

    private func release(animatedCover: Bool) {
        guard isHolding else { return }
        transitionID = nil
        let held = webView.convert(webView.bounds, to: nil)
        let wanted = areaInWindow ?? held
        let changesFrame = !Self.roughlyEqual(wanted, held)
        // What is on screen of the area the web view is released into, kept where it is in the window.
        let shownRect = webView.convert(wanted, from: nil).intersection(webView.bounds)
        let shownInWindow = webView.convert(shownRect, to: nil)
        let snapshot = changesFrame && animatedCover && !shownRect.isEmpty
            ? Self.snapshot(of: webView, in: shownRect)
            : nil
        heldRect = nil
        heldWidth = nil
        applyFrame()
        if mode == .reflow {
            run(script: "window.monknotPaneTransition && window.monknotPaneTransition.end()")
        }
        if let snapshot {
            showCover(snapshot, imageRect: webView.convert(shownInWindow, from: nil))
            removeCoverOnceDrawn()
        }
    }

    /// Held, the held frame; released, the area the web view fills.
    private func applyFrame() {
        if !isHolding, let superview = webView.superview {
            requestedFrame = superview.bounds
        }
        webView.frame = requestedFrame
    }

    private func run(script: String) {
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: Cover

    /// Covers the whole web view: `image` at `imageRect`, and around it the image's own background
    /// (its left edge halfway down, stretched), so no seam shows.
    private func showCover(_ image: CGImage, imageRect: NSRect) {
        removeCover()
        let view = CoverView(frame: webView.bounds)
        view.wantsLayer = true
        if let layer = view.layer {
            let fill = CALayer()
            fill.frame = layer.bounds
            fill.contents = image
            fill.contentsRect = CGRect(x: 0, y: 0.5, width: 1 / CGFloat(max(1, image.width)), height: 1 / CGFloat(max(1, image.height)))
            fill.magnificationFilter = .nearest
            let picture = CALayer()
            picture.frame = imageRect
            picture.contents = image
            picture.contentsGravity = .resize
            layer.addSublayer(fill)
            layer.addSublayer(picture)
        }
        webView.addSubview(view, positioned: .above, relativeTo: nil)
        cover = view
        coverGeneration &+= 1
        // A page that never answers is uncovered all the same.
        let generation = coverGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.coverGeneration == generation else { return }
            self.removeCover()
        }
    }

    /// Once the page has drawn twice more it has drawn at the new size.
    private func removeCoverOnceDrawn(then drawn: (() -> Void)? = nil) {
        let generation = coverGeneration
        webView.callAsyncJavaScript(
            "await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r))); return true;",
            arguments: [:],
            in: nil,
            in: .page
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.coverGeneration == generation { self.removeCover() }
                drawn?()
            }
        }
    }

    private func removeCover() {
        coverGeneration &+= 1
        cover?.removeFromSuperview()
        cover = nil
    }

    private final class CoverView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func isAccessibilityElement() -> Bool { false }
    }

    // MARK: Helpers

    private func removeObservers() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        observedWindow = nil
    }

    private static func snapshot(of view: NSView, in rect: NSRect) -> CGImage? {
        guard rect.width >= 1, rect.height >= 1,
              let representation = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: representation)
        return representation.cgImage
    }

    private static func roughlyEqual(_ a: NSRect, _ b: NSRect) -> Bool {
        abs(a.minX - b.minX) < 0.5 && abs(a.maxX - b.maxX) < 0.5
            && abs(a.minY - b.minY) < 0.5 && abs(a.maxY - b.maxY) < 0.5
    }
}

/// A web view that keeps its size while a side pane opens or closes (`WebViewPaneTransitionHold`).
class PaneTransitionWebView: WKWebView {
    /// How the page behaves while the web view is held: Preview reflows; another page rides the card.
    class var paneTransitionMode: WebViewPaneTransitionHold.Mode { .ride }

    private var paneTransitionHold: WebViewPaneTransitionHold?

    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        paneTransitionHold = WebViewPaneTransitionHold(webView: self, mode: Self.paneTransitionMode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func setFrameOrigin(_ newOrigin: NSPoint) {
        guard let hold = paneTransitionHold else {
            super.setFrameOrigin(newOrigin)
            return
        }
        let frame = hold.frame(forRequested: NSRect(origin: newOrigin, size: hold.requestedFrame.size))
        super.setFrameOrigin(frame.origin)
    }

    override func setFrameSize(_ newSize: NSSize) {
        guard let hold = paneTransitionHold else {
            super.setFrameSize(newSize)
            return
        }
        let frame = hold.frame(forRequested: NSRect(origin: hold.requestedFrame.origin, size: newSize))
        super.setFrameSize(frame.size)
        if hold.isHolding, self.frame.origin != frame.origin {
            super.setFrameOrigin(frame.origin)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        paneTransitionHold?.attach(to: window)
    }

    /// Stops following transitions; call when the view is dismantled.
    func tearDownPaneTransitions() {
        paneTransitionHold?.tearDown()
    }
}
