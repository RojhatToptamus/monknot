import AppKit
import MonknotCore
import QuartzCore
import SwiftUI

/// Monknot's sidebar, document area and terminal (design.md §10.0, §11).
///
/// `WorkspacePanes` holds which panes the window wants and how wide they are; the container view
/// places them. Both work outside SwiftUI: a pane opens, closes or is dragged without the window's
/// views being evaluated again, so every frame only lays out what changes size.
struct WorkspaceSplitView<Sidebar: View, Detail: View, Terminal: View>: NSViewControllerRepresentable {
    let panes: WorkspacePanes
    /// The panes a new window starts with.
    let initiallyShowsSidebar: Bool
    let initiallyShowsTerminal: Bool
    let layoutScale: CGFloat
    let handleInkColor: NSColor
    var cardStyle: WorkspaceCardStyle = .none
    @ViewBuilder let sidebar: () -> Sidebar
    @ViewBuilder let detail: () -> Detail
    @ViewBuilder let terminal: () -> Terminal

    func makeNSViewController(context: Context) -> WorkspaceSplitViewController<Sidebar, Detail, Terminal> {
        panes.begin(showsSidebar: initiallyShowsSidebar, showsTerminal: initiallyShowsTerminal, scale: layoutScale)
        let controller = WorkspaceSplitViewController(
            panes: panes,
            sidebar: sidebar(),
            detail: detail(),
            terminal: terminal()
        )
        controller.container.handleInkColor = handleInkColor
        controller.container.cardStyle = cardStyle
        return controller
    }

    func updateNSViewController(
        _ controller: WorkspaceSplitViewController<Sidebar, Detail, Terminal>,
        context: Context
    ) {
        controller.sidebarHostingController.rootView = sidebar()
        controller.detailHostingController.rootView = detail()
        controller.terminalHostingController.rootView = terminal()
        controller.container.handleInkColor = handleInkColor
        controller.container.cardStyle = cardStyle
        panes.setScale(layoutScale)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsViewController _: WorkspaceSplitViewController<Sidebar, Detail, Terminal>,
        context _: Context
    ) -> CGSize? {
        // The panes take the room they are given; their content never asks for more.
        guard let width = proposal.width, let height = proposal.height,
              width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return CGSize(width: width, height: height)
    }
}

enum WorkspaceSplitMetrics {
    /// The gap between the sidebar, the document card and the terminal card, and the margin between a
    /// card and the window's edge.
    static let dividerThickness = WorkspacePaneLayout.gap
    /// How wide a divider is to the pointer: its gap and a little of the card after it.
    static let dividerHitWidth: CGFloat = 10
    /// Under the pointer a divider shows a hairline in the middle of its gap, the theme's ink at
    /// `handleHoverOpacity`, stronger while dragged (design.md §10.0). Never accent.
    static let handleLineWidth: CGFloat = 1
    static let handleHoverOpacity: CGFloat = 0.28
    static let handleDragOpacity: CGFloat = 0.42
    /// Dragged under this share of its minimum, a pane closes; dragged back over it, it opens again.
    static let closingShare: CGFloat = 0.5
    /// The smallest window: the sidebar at its minimum beside the document at its own.
    static let minimumWindowWidth = WorkspacePaneLayout.limits(of: .sidebar).minimum
        + WorkspacePaneLayout.documentMinimumWidth + 2 * WorkspacePaneLayout.gap
    static let minimumWindowHeight: CGFloat = 360
}

// MARK: - Panes

/// The panes of one window: opens, closes and sizes them, and publishes what shows once it has
/// come to rest.
@MainActor
final class WorkspacePanes: ObservableObject {
    struct Presentation: Equatable {
        var showsSidebar = true
        var showsTerminal = false
        var isTerminalFullWidth = false
    }

    /// What shows, published when a movement ends and never during one, so the window's views are
    /// evaluated once and while nothing moves.
    @Published private(set) var presentation = Presentation()
    private(set) var layout = WorkspacePaneLayout()
    /// Reduce Motion: every change is instant.
    var reducesMotion = false
    /// The document card's leading edge in window coordinates, on every frame it moves.
    var onDocumentLeadingEdgeChange: ((CGFloat) -> Void)?
    /// The panes came to rest, whether or not what shows has changed.
    var onSettle: (() -> Void)?
    weak var container: WorkspacePaneContainerView?

    private let widths: WorkspacePaneWidthStore
    private var hasBegun = false
    /// The pane's width before the drag under way, which a pane dragged closed opens to again.
    private var widthBeforeDrag: CGFloat?

    init(defaults: UserDefaults = .standard) {
        widths = WorkspacePaneWidthStore(defaults: defaults)
        for pane in WorkspaceSidePane.allCases {
            layout[pane].width = widths.width(of: pane)
        }
    }

    func begin(showsSidebar: Bool, showsTerminal: Bool, scale: CGFloat) {
        guard !hasBegun else { return }
        hasBegun = true
        layout.sidebar.isWanted = showsSidebar
        layout.terminal.isWanted = showsTerminal
        layout.scale = Self.normalized(scale)
        presentation = Presentation(showsSidebar: showsSidebar, showsTerminal: showsTerminal)
    }

    func isWanted(_ pane: WorkspaceSidePane) -> Bool {
        layout[pane].isWanted
    }

    var isMoving: Bool { container?.isMoving == true }

    /// Opens or closes `pane`. Returns false, with a beep, when the window has no room to open it.
    @discardableResult
    func setShown(_ pane: WorkspaceSidePane, _ isShown: Bool, animated: Bool) -> Bool {
        layout[pane].isWanted = isShown
        if isShown {
            layout.favoredPane = pane
        } else if pane == .terminal {
            layout.isTerminalFullWidth = false
        }
        container?.panesDidChange(animated: animated && !reducesMotion)
        guard isShown, let width = container?.bounds.width, width > 0 else { return true }
        let fits = layout.resting(in: width).shows(pane)
        if !fits { NSSound.beep() }
        return fits
    }

    func setTerminalFullWidth(_ isFullWidth: Bool, animated: Bool) {
        guard layout.isTerminalFullWidth != isFullWidth, layout.terminal.isWanted || !isFullWidth else { return }
        layout.isTerminalFullWidth = isFullWidth
        container?.panesDidChange(animated: animated && !reducesMotion)
    }

    func setScale(_ scale: CGFloat) {
        let scale = Self.normalized(scale)
        guard layout.scale != scale else { return }
        layout.scale = scale
        container?.panesDidChange(animated: false)
    }

    private static func normalized(_ scale: CGFloat) -> CGFloat {
        CGFloat(WorkspaceZoomPolicy.clamp(Double(scale)))
    }

    // MARK: Dragging a divider

    /// Moves `pane`'s divider so the pane is `width` wide: within its limits, or closed once it is
    /// dragged under half its minimum.
    func drag(_ pane: WorkspaceSidePane, toWidth width: CGFloat) {
        guard let container else { return }
        if widthBeforeDrag == nil { widthBeforeDrag = layout[pane].width }
        let minimum = layout.minimumWidth(of: pane)
        let wasWanted = layout[pane].isWanted
        layout[pane].isWanted = width >= minimum * WorkspaceSplitMetrics.closingShare
        if layout[pane].isWanted {
            let maximum = layout.maximumDraggedWidth(of: pane, in: container.bounds.width)
            layout[pane].width = min(maximum, max(minimum, width)) / layout.scale
        }
        container.panesDidChange(animated: wasWanted != layout[pane].isWanted && !reducesMotion)
    }

    func finishDragging(_ pane: WorkspaceSidePane) {
        if layout[pane].isWanted {
            widths.save(layout[pane].width, of: pane)
        } else if let widthBeforeDrag {
            layout[pane].width = widthBeforeDrag
        }
        widthBeforeDrag = nil
        container?.dragDidEnd()
    }

    /// The panes came to rest in a window `width` wide.
    func didSettle(in width: CGFloat) {
        let resting = layout.resting(in: width)
        let settled = Presentation(
            showsSidebar: resting.showsSidebar,
            showsTerminal: resting.showsTerminal,
            isTerminalFullWidth: layout.isTerminalFullWidth && resting.showsTerminal
        )
        if presentation != settled { presentation = settled }
        onSettle?()
    }
}

/// The side panes' widths between launches, at zoom 1.
struct WorkspacePaneWidthStore {
    static let sidebarKey = "Monknot.sidebarWidth"
    static let terminalKey = "Monknot.terminalWidth"
    /// Where AppKit kept the widths of the split view Monknot used before, in points at the zoom then.
    static let splitViewFramesKey = "NSSplitView Subview Frames Monknot.WorkspaceSplit.Cards"

    let defaults: UserDefaults

    func width(of pane: WorkspaceSidePane) -> CGFloat {
        let limits = WorkspacePaneLayout.limits(of: pane)
        guard let width = savedWidth(of: pane), width.isFinite, width > 0 else { return limits.standard }
        return min(limits.maximum, max(limits.minimum, width))
    }

    func save(_ width: CGFloat, of pane: WorkspaceSidePane) {
        defaults.set(Double(width), forKey: Self.key(for: pane))
    }

    private static func key(for pane: WorkspaceSidePane) -> String {
        pane == .sidebar ? sidebarKey : terminalKey
    }

    private func savedWidth(of pane: WorkspaceSidePane) -> CGFloat? {
        if let width = defaults.object(forKey: Self.key(for: pane)) as? NSNumber {
            return CGFloat(width.doubleValue)
        }
        // "x, y, width, height, …" for the sidebar, the document and the terminal.
        guard let frames = defaults.stringArray(forKey: Self.splitViewFramesKey), frames.count == 3 else { return nil }
        let fields = frames[pane == .sidebar ? 0 : 2].split(separator: ",")
        guard fields.count > 2, let width = Double(fields[2].trimmingCharacters(in: .whitespaces)) else { return nil }
        let zoom = defaults.object(forKey: "Monknot.zoomScale") as? Double ?? WorkspaceZoomPolicy.defaultValue
        return CGFloat(width / WorkspaceZoomPolicy.clamp(zoom))
    }
}

// MARK: - Cards

/// How the document and terminal cards look: a rounded surface with a hairline ring, set into the
/// chrome (design.md §10.0). `.none` draws no card.
struct WorkspaceCardStyle: Equatable {
    var documentBackground: NSColor
    var terminalBackground: NSColor
    var border: NSColor
    var cornerRadius: CGFloat

    static let none = WorkspaceCardStyle(
        documentBackground: .clear,
        terminalBackground: .clear,
        border: .clear,
        cornerRadius: 0
    )
}

/// A rounded, clipping surface. The ring is the layer's border, which draws over the content, so a
/// web view or terminal reaching the edge never covers it.
final class WorkspaceCardView: NSView {
    var fillColor: NSColor = .clear {
        didSet { if fillColor != oldValue { applyColors() } }
    }
    var ringColor: NSColor = .clear {
        didSet { if ringColor != oldValue { applyColors() } }
    }
    var cornerRadius: CGFloat = 0 {
        didSet { layer?.cornerRadius = cornerRadius }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        autoresizesSubviews = false
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = fillColor.cgColor
            layer?.borderColor = ringColor.cgColor
        }
        layer?.borderWidth = ringColor.alphaComponent > 0 ? 1 : 0
    }
}

// MARK: - Container

/// Places the sidebar, the document's card and the terminal's card, and moves them on one clock: on
/// each display frame the panes' edges advance together, the titlebar learns the card's edge, and
/// everything is laid out once.
final class WorkspacePaneContainerView: NSView {
    let sidebarView = NSView()
    let documentCard = WorkspaceCardView()
    let terminalCard = WorkspaceCardView()
    let sidebarDivider: WorkspacePaneDividerView
    let terminalDivider: WorkspacePaneDividerView
    private let panes: WorkspacePanes

    var handleInkColor: NSColor = .labelColor {
        didSet {
            guard handleInkColor != oldValue else { return }
            sidebarDivider.needsDisplay = true
            terminalDivider.needsDisplay = true
        }
    }

    var cardStyle: WorkspaceCardStyle = .none {
        didSet {
            guard cardStyle != oldValue else { return }
            documentCard.fillColor = cardStyle.documentBackground
            terminalCard.fillColor = cardStyle.terminalBackground
            for card in [documentCard, terminalCard] {
                card.ringColor = cardStyle.border
                card.cornerRadius = cardStyle.cornerRadius
            }
        }
    }

    private var sidebarShown = MovingValue(0)
    private var terminalShown = MovingValue(0)
    private var fullWidth = MovingValue(0)
    /// The side panes' widths when open, which their content keeps while they move.
    private var contentWidths: (sidebar: CGFloat, terminal: CGFloat) = (0, 0)
    private var hasLaidOut = false
    private var lastWidth: CGFloat = 0
    private var clock: CADisplayLink?
    private var transition: WorkspacePaneTransition?
    private var transitionSerial: UInt = 0
    private var movementSerial: UInt = 0
    /// Where the panes go once the views that prepare for it are ready.
    private var awaited: WorkspacePaneFrames.Shown?
    private var reportedLeadingEdge: CGFloat?

    init(panes: WorkspacePanes) {
        self.panes = panes
        sidebarDivider = WorkspacePaneDividerView(pane: .sidebar, panes: panes)
        terminalDivider = WorkspacePaneDividerView(pane: .terminal, panes: panes)
        super.init(frame: .zero)
        autoresizesSubviews = false
        clipsToBounds = true
        sidebarView.autoresizesSubviews = false
        // The sidebar lies under the document's card, and the dividers over everything.
        for view in [sidebarView, documentCard, terminalCard, sidebarDivider, terminalDivider] {
            addSubview(view)
        }
        sidebarDivider.yieldsToScrollThumbsIn = sidebarView
        panes.container = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    var isMoving: Bool {
        awaited != nil || isAdvancing
    }

    private var isAdvancing: Bool {
        sidebarShown.isMoving || terminalShown.isMoving || fullWidth.isMoving
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { finishMoving() }
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        placePanes()
    }

    override func layout() {
        super.layout()
        placePanes()
    }

    // MARK: Movement

    /// The window wants other panes or other widths.
    func panesDidChange(animated: Bool) {
        guard hasLaidOut, bounds.width > 0 else { return }
        let width = bounds.width
        let resting = panes.layout.resting(in: width)
        let end = WorkspacePaneFrames.Shown(resting, isTerminalFullWidth: panes.layout.isTerminalFullWidth)
        if animated, window != nil {
            begin(end, resting: resting)
        } else {
            // A drag goes on past the point that closes the pane; the closing it started goes on too.
            if awaited == end { return }
            if awaited != nil { finishMoving() }
            follow(end, resting: resting)
            publishLeadingEdge()
            placePanes()
            if !isMoving { settle() }
        }
    }

    private func begin(_ end: WorkspacePaneFrames.Shown, resting: WorkspacePaneLayout.Resting) {
        let targets = WorkspacePaneFrames.Shown(
            sidebar: sidebarShown.target, terminal: terminalShown.target, fullWidth: fullWidth.target
        )
        guard end != awaited ?? targets else { return }
        // A pane that closes keeps the width it has; one that opens has its final width from the start.
        if resting.showsSidebar { contentWidths.sidebar = resting.sidebarWidth }
        if resting.showsTerminal { contentWidths.terminal = resting.terminalWidth }
        let wasAdvancing = isAdvancing
        announce(end)
        guard let preparation = transition?.preparation, !wasAdvancing else {
            // A pane reversed while it moves turns round at once.
            move(to: end)
            return
        }
        awaited = end
        preparation.start(within: Self.longestPreparation) { [weak self] in self?.move(to: end) }
    }

    /// About six frames: a page that takes longer catches up while the panes move.
    private static let longestPreparation: TimeInterval = 0.1

    private func move(to end: WorkspacePaneFrames.Shown) {
        awaited = nil
        guard window != nil else { return }
        // A page hears about the start one frame before it draws its first step.
        let delay = transition?.preparation.isFollowed == true ? 1 / 60.0 : 0
        let start = CACurrentMediaTime() + delay
        sidebarShown.move(to: end.sidebar, at: start)
        terminalShown.move(to: end.terminal, at: start)
        fullWidth.move(to: end.fullWidth, at: start)
        if var transition {
            transition.startedAt = Date().addingTimeInterval(delay)
            self.transition = transition
            post(.workspacePaneTransitionDidStart, transition)
        }
        guard isAdvancing else {
            finishMoving()
            return
        }
        if clock == nil {
            let clock = displayLink(target: self, selector: #selector(advance(_:)))
            clock.add(to: .main, forMode: .common)
            self.clock = clock
        }
        // A window off screen, or a sleeping display, shows no frames, and the movement still ends.
        movementSerial &+= 1
        let serial = movementSerial
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + MonknotMotion.paneTransitionDuration + 0.25) { [weak self] in
            guard let self, self.movementSerial == serial, self.isAdvancing else { return }
            self.finishMoving()
        }
    }

    @objc private func advance(_ clock: CADisplayLink) {
        advance(to: clock.targetTimestamp)
    }

    func advance(to time: TimeInterval) {
        let duration = MonknotMotion.paneTransitionDuration
        let curve = MonknotMotion.paneCurve
        sidebarShown.advance(to: time, duration: duration, curve: curve)
        terminalShown.advance(to: time, duration: duration, curve: curve)
        fullWidth.advance(to: time, duration: duration, curve: curve)
        // The titlebar follows the card through SwiftUI, which lays out before this frame is shown.
        publishLeadingEdge()
        placePanes()
        if !isAdvancing { finishMoving() }
    }

    private func finishMoving() {
        clock?.invalidate()
        clock = nil
        guard transition != nil || isMoving else { return }
        transition?.preparation.cancel()
        if let awaited {
            self.awaited = nil
            sidebarShown.jump(to: awaited.sidebar)
            terminalShown.jump(to: awaited.terminal)
            fullWidth.jump(to: awaited.fullWidth)
        }
        sidebarShown.jump(to: sidebarShown.target)
        terminalShown.jump(to: terminalShown.target)
        fullWidth.jump(to: fullWidth.target)
        placePanes()
        if let transition {
            self.transition = nil
            post(.workspacePaneTransitionDidEnd, transition)
        }
        settle()
    }

    func dragDidEnd() {
        needsLayout = true
        if !isMoving { settle() }
    }

    private func settle() {
        guard sidebarDivider.isDragging == false, terminalDivider.isDragging == false else { return }
        // The window's views are evaluated after this, so not inside a layout pass or an event.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isMoving, self.bounds.width > 0 else { return }
            self.panes.didSettle(in: self.bounds.width)
        }
    }

    /// Tells a web view, which cannot follow a moving edge, where the card ends up.
    private func announce(_ end: WorkspacePaneFrames.Shown) {
        guard let window else { return }
        let frames = WorkspacePaneFrames(shown: end, contentWidths: contentWidths, in: bounds.width)
        let final = NSRect(
            x: frames.documentMinX,
            y: documentCard.frame.minY,
            width: frames.documentMaxX - frames.documentMinX,
            height: documentCard.frame.height
        )
        // A view that follows the movement under way takes the next one up from where it is.
        let interrupted = transition
        interrupted?.preparation.cancel()
        transition = nil
        guard !documentCard.isHidden, documentCard.frame.width > 0, final.width > 0, window.isVisible else {
            if let interrupted { post(.workspacePaneTransitionDidEnd, interrupted) }
            return
        }
        transitionSerial &+= 1
        let transition = WorkspacePaneTransition(
            id: transitionSerial,
            cardStart: convert(documentCard.frame, to: nil),
            cardEnd: convert(final, to: nil),
            duration: MonknotMotion.paneTransitionDuration,
            preparation: WorkspacePanePreparation(),
            startedAt: Date()
        )
        self.transition = transition
        post(.workspacePaneTransitionWillBegin, transition)
    }

    private func post(_ name: Notification.Name, _ transition: WorkspacePaneTransition) {
        guard let window else { return }
        NotificationCenter.default.post(
            name: name,
            object: window,
            userInfo: [WorkspacePaneTransition.userInfoKey: transition]
        )
    }

    // MARK: Layout

    /// Takes the resting layout of a new size at once. A pane that is opening keeps its time and ends
    /// where the new size puts it.
    private func follow(_ end: WorkspacePaneFrames.Shown, resting: WorkspacePaneLayout.Resting) {
        func follow(_ value: inout MovingValue, _ target: CGFloat) {
            if (value.target > 0) == (target > 0) {
                value.adjust(to: target)
            } else {
                value.jump(to: target)
            }
        }
        follow(&sidebarShown, end.sidebar)
        follow(&terminalShown, end.terminal)
        follow(&fullWidth, end.fullWidth)
        if resting.showsSidebar || !sidebarShown.isMoving { contentWidths.sidebar = resting.sidebarWidth }
        if resting.showsTerminal || !terminalShown.isMoving { contentWidths.terminal = resting.terminalWidth }
    }

    private func placePanes() {
        let width = bounds.width
        guard width > 0, bounds.height > 0 else { return }
        if width != lastWidth {
            lastWidth = width
            let resting = panes.layout.resting(in: width)
            let end = WorkspacePaneFrames.Shown(resting, isTerminalFullWidth: panes.layout.isTerminalFullWidth)
            let showsOther = (end.sidebar > 0) != (sidebarShown.target > 0) || (end.terminal > 0) != (terminalShown.target > 0)
            if hasLaidOut, showsOther, !panes.reducesMotion, window?.isVisible == true {
                // The window became too narrow for a pane, or wide enough again.
                begin(end, resting: resting)
            } else {
                follow(end, resting: resting)
                if hasLaidOut, showsOther { settle() }
            }
        }
        if !hasLaidOut {
            hasLaidOut = true
            settle()
        }

        let frames = WorkspacePaneFrames(
            shown: .init(sidebar: sidebarShown.value, terminal: terminalShown.value, fullWidth: fullWidth.value),
            contentWidths: contentWidths,
            in: width
        )
        let margin = WorkspacePaneLayout.gap
        let cardHeight = max(0, bounds.height - margin)
        place(sidebarView, x: frames.sidebarMinX, y: 0, width: frames.sidebarWidth, height: bounds.height, shows: sidebarShown.value > 0)
        place(
            documentCard,
            x: frames.documentMinX, y: margin,
            width: frames.documentMaxX - frames.documentMinX, height: cardHeight,
            contentWidth: frames.documentContentWidth,
            shows: frames.documentMaxX > frames.documentMinX
        )
        place(
            terminalCard,
            x: frames.terminalMinX, y: margin,
            width: frames.terminalMaxX - frames.terminalMinX, height: cardHeight,
            contentWidth: frames.terminalContentWidth,
            shows: terminalShown.value > 0
        )

        let hitWidth = WorkspaceSplitMetrics.dividerHitWidth
        sidebarDivider.place(
            in: NSRect(x: frames.documentMinX - margin, y: 0, width: hitWidth, height: bounds.height),
            isAvailable: sidebarDivider.isDragging || (sidebarShown.target > 0 && !sidebarShown.isMoving)
        )
        terminalDivider.place(
            in: NSRect(x: frames.terminalMinX - margin, y: 0, width: hitWidth, height: bounds.height),
            isAvailable: terminalDivider.isDragging
                || (terminalShown.target > 0 && fullWidth.target == 0 && !terminalShown.isMoving && !fullWidth.isMoving)
        )
        publishLeadingEdgeAfterLayout()
    }

    /// Sets a pane's frame and its content's, on whole device pixels.
    private func place(
        _ view: NSView,
        x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat,
        contentWidth: CGFloat? = nil,
        shows: Bool
    ) {
        if view.isHidden == shows { view.isHidden = !shows }
        guard shows else { return }
        let frame = backingAlignedRect(NSRect(x: x, y: y, width: max(0, width), height: height), options: .alignAllEdgesNearest)
        if view.frame != frame { view.frame = frame }
        guard let content = view.subviews.first else { return }
        let contentFrame = NSRect(x: 0, y: 0, width: contentWidth.map { max(frame.width, $0.rounded()) } ?? frame.width, height: frame.height)
        if content.frame != contentFrame { content.frame = contentFrame }
    }

    // MARK: The card's edge

    private var leadingEdge: CGFloat {
        convert(NSPoint(x: sidebarShown.value + WorkspacePaneLayout.gap, y: 0), to: nil).x
    }

    private func publishLeadingEdge() {
        guard window != nil else { return }
        let edge = leadingEdge
        guard edge != reportedLeadingEdge else { return }
        reportedLeadingEdge = edge
        panes.onDocumentLeadingEdgeChange?(edge)
    }

    /// A layout pass that moved the edge reports it once the pass is over, because the report changes
    /// what SwiftUI shows.
    private func publishLeadingEdgeAfterLayout() {
        guard window != nil, leadingEdge != reportedLeadingEdge else { return }
        DispatchQueue.main.async { [weak self] in self?.publishLeadingEdge() }
    }
}

/// The gap before the document's card or the terminal's, which a drag moves. It draws nothing at
/// rest; under the pointer and while dragged, a hairline in the middle of the gap shows what moves.
/// It belongs to an open pane: a closed one leaves the window's own edge free for resizing the window.
final class WorkspacePaneDividerView: NSView {
    let pane: WorkspaceSidePane
    private let panes: WorkspacePanes
    /// A scroll thumb under the divider takes the clicks on it while it shows.
    weak var yieldsToScrollThumbsIn: NSView?
    private(set) var isDragging = false {
        didSet { needsDisplay = true }
    }
    private var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }
    private var grab: (pointer: CGFloat, width: CGFloat)?

    init(pane: WorkspaceSidePane, panes: WorkspacePanes) {
        self.pane = pane
        self.panes = panes
        super.init(frame: .zero)
        isHidden = true
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityOrientation(.vertical)
        setAccessibilityLabel(pane == .sidebar ? "Sidebar width" : "Terminal width")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    func place(in frame: NSRect, isAvailable: Bool) {
        if isHidden == isAvailable {
            isHidden = !isAvailable
            if !isAvailable { isHovered = false }
        }
        let frame = superview?.backingAlignedRect(frame, options: .alignAllEdgesNearest) ?? frame
        if self.frame != frame { self.frame = frame }
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point), let superview else { return super.hitTest(point) }
        if !isDragging, let pane = yieldsToScrollThumbsIn, let paneSuperview = pane.superview,
           let scroller = pane.hitTest(superview.convert(point, to: paneSuperview)) as? MonknotScroller,
           scroller.thumbContains(superview.convert(point, to: scroller)) {
            return nil
        }
        return hit
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isHovered || isDragging, let container = superview as? WorkspacePaneContainerView else { return }
        let middle = WorkspacePaneLayout.gap / 2
        let line = backingAlignedRect(
            NSRect(x: middle - WorkspaceSplitMetrics.handleLineWidth / 2, y: 0, width: WorkspaceSplitMetrics.handleLineWidth, height: bounds.height),
            options: .alignAllEdgesNearest
        )
        let opacity = isDragging ? WorkspaceSplitMetrics.handleDragOpacity : WorkspaceSplitMetrics.handleHoverOpacity
        container.handleInkColor.withAlphaComponent(opacity).setFill()
        line.fill()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: .zero,
            options: [.activeInActiveApp, .inVisibleRect, .mouseEnteredAndExited],
            owner: self
        ))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }

    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func resetCursorRects() {
        if #available(macOS 15.0, *) {
            addCursorRect(bounds, cursor: .columnResize)
        } else {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }
    }

    // MARK: Dragging

    private var openWidth: CGFloat {
        guard let container = superview else { return 0 }
        return panes.layout.resting(in: container.bounds.width).width(of: pane)
    }

    override func mouseDown(with event: NSEvent) {
        grab = (event.locationInWindow.x, openWidth)
        isDragging = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grab else { return }
        let moved = event.locationInWindow.x - grab.pointer
        panes.drag(pane, toWidth: grab.width + (pane == .sidebar ? moved : -moved))
    }

    override func mouseUp(with event: NSEvent) {
        guard grab != nil else { return }
        grab = nil
        isDragging = false
        panes.finishDragging(pane)
    }

    // MARK: Accessibility

    private static let accessibilityStep: CGFloat = 20

    override func accessibilityValue() -> Any? { Int(openWidth) }

    override func accessibilityMinValue() -> Any? { Int(panes.layout.minimumWidth(of: pane)) }

    override func accessibilityMaxValue() -> Any? {
        Int(panes.layout.maximumDraggedWidth(of: pane, in: superview?.bounds.width ?? 0))
    }

    override func accessibilityPerformIncrement() -> Bool { step(by: Self.accessibilityStep) }

    override func accessibilityPerformDecrement() -> Bool { step(by: -Self.accessibilityStep) }

    private func step(by change: CGFloat) -> Bool {
        panes.drag(pane, toWidth: max(panes.layout.minimumWidth(of: pane), openWidth + change))
        panes.finishDragging(pane)
        return true
    }
}

// MARK: - Controller

/// Hosts the three SwiftUI roots in the container.
final class WorkspaceSplitViewController<Sidebar: View, Detail: View, Terminal: View>: NSViewController {
    let sidebarHostingController: NSHostingController<Sidebar>
    let detailHostingController: NSHostingController<Detail>
    let terminalHostingController: NSHostingController<Terminal>
    let container: WorkspacePaneContainerView

    init(panes: WorkspacePanes, sidebar: Sidebar, detail: Detail, terminal: Terminal) {
        sidebarHostingController = NSHostingController(rootView: sidebar)
        detailHostingController = NSHostingController(rootView: detail)
        terminalHostingController = NSHostingController(rootView: terminal)
        container = WorkspacePaneContainerView(panes: panes)
        super.init(nibName: nil, bundle: nil)

        // The container owns every frame; the roots publish no size of their own.
        sidebarHostingController.sizingOptions = []
        detailHostingController.sizingOptions = []
        terminalHostingController.sizingOptions = []
        sidebarHostingController.view.identifier = .monknotSidebarFocusRegion
        terminalHostingController.view.identifier = .monknotTerminalFocusRegion
        host(sidebarHostingController, in: container.sidebarView)
        host(detailHostingController, in: container.documentCard)
        host(terminalHostingController, in: container.terminalCard)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        view = container
    }

    private func host(_ child: NSViewController, in view: NSView) {
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = true
        child.view.autoresizingMask = []
        view.addSubview(child.view)
    }
}
