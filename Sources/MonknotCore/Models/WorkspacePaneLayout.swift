import Foundation

/// A pane beside the document.
public enum WorkspaceSidePane: CaseIterable, Sendable {
    case sidebar
    case terminal

    public var opposite: WorkspaceSidePane {
        self == .sidebar ? .terminal : .sidebar
    }
}

/// The panes of a workspace window: which ones the window wants, how wide the user made them, and
/// where that puts them at a given window width (design.md §10.0). Everything here is arithmetic, so
/// one width always gives one layout, and a window made narrow and wide again ends where it began.
public struct WorkspacePaneLayout: Equatable, Sendable {
    /// Between the sidebar, the document card and the terminal card, and between a card and the
    /// window's edge.
    public static let gap: CGFloat = 6
    public static let documentMinimumWidth: CGFloat = 280

    public struct Limits: Equatable, Sendable {
        public let minimum: CGFloat
        public let standard: CGFloat
        public let maximum: CGFloat
    }

    public static func limits(of pane: WorkspaceSidePane) -> Limits {
        switch pane {
        case .sidebar: Limits(minimum: 196, standard: 240, maximum: 440)
        case .terminal: Limits(minimum: 320, standard: 420, maximum: 640)
        }
    }

    public struct Pane: Equatable, Sendable {
        /// The window asks for this pane. Too narrow a window can still hide it.
        public var isWanted: Bool
        /// The width the user chose, at zoom 1.
        public var width: CGFloat

        public init(isWanted: Bool, width: CGFloat) {
            self.isWanted = isWanted
            self.width = width
        }
    }

    public var sidebar = Pane(isWanted: true, width: limits(of: .sidebar).standard)
    public var terminal = Pane(isWanted: false, width: limits(of: .terminal).standard)
    /// The terminal covers the document.
    public var isTerminalFullWidth = false
    /// When only one side pane fits, the one shown last stays.
    public var favoredPane = WorkspaceSidePane.sidebar
    public var scale: CGFloat = 1

    public init() {}

    public subscript(pane: WorkspaceSidePane) -> Pane {
        get { pane == .sidebar ? sidebar : terminal }
        set {
            switch pane {
            case .sidebar: sidebar = newValue
            case .terminal: terminal = newValue
            }
        }
    }

    public func minimumWidth(of pane: WorkspaceSidePane) -> CGFloat {
        Self.limits(of: pane).minimum * scale
    }

    /// The document's minimum grows with zoom only up to a quarter, so a pane still opens beside it
    /// in a narrow window at a large zoom.
    public var documentMinimumWidth: CGFloat {
        Self.documentMinimumWidth * min(scale, 1.25)
    }

    /// The panes as they rest in a window `width` wide.
    public struct Resting: Equatable, Sendable {
        /// The width each pane has, or opens to when it is hidden.
        public var sidebarWidth: CGFloat
        public var terminalWidth: CGFloat
        public var showsSidebar: Bool
        public var showsTerminal: Bool

        public func shows(_ pane: WorkspaceSidePane) -> Bool {
            pane == .sidebar ? showsSidebar : showsTerminal
        }

        public func width(of pane: WorkspaceSidePane) -> CGFloat {
            pane == .sidebar ? sidebarWidth : terminalWidth
        }
    }

    public func resting(in width: CGFloat) -> Resting {
        let room = max(0, width - 2 * Self.gap - documentMinimumWidth)
        // A terminal that covers the document needs no room for it.
        let covered = isTerminalFullWidth && terminal.isWanted ? documentMinimumWidth : 0
        let sidebarMinimum = minimumWidth(of: .sidebar)
        let terminalMinimum = minimumWidth(of: .terminal)
        var showsSidebar = sidebar.isWanted && sidebarMinimum <= room + covered
        var showsTerminal = terminal.isWanted && terminalMinimum <= room + covered
        if showsSidebar, showsTerminal, sidebarMinimum + terminalMinimum > room + covered {
            showsSidebar = favoredPane == .sidebar
            showsTerminal = !showsSidebar
        }
        // The document gives way first, down to its minimum, then the terminal, then the sidebar.
        let sidebarWidth = fitted(.sidebar, in: room - (showsTerminal ? terminalMinimum : 0))
        let terminalWidth = fitted(.terminal, in: room - (showsSidebar ? sidebarWidth : 0))
        return Resting(
            sidebarWidth: sidebarWidth,
            terminalWidth: terminalWidth,
            showsSidebar: showsSidebar,
            showsTerminal: showsTerminal
        )
    }

    /// The widest `pane` can be dragged in a window `width` wide, beside the document's minimum and
    /// the other pane's.
    public func maximumDraggedWidth(of pane: WorkspaceSidePane, in width: CGFloat) -> CGFloat {
        let other = resting(in: width).shows(pane.opposite) ? minimumWidth(of: pane.opposite) : 0
        let room = width - 2 * Self.gap - documentMinimumWidth - other
        return max(minimumWidth(of: pane), min(Self.limits(of: pane).maximum * scale, room))
    }

    private func fitted(_ pane: WorkspaceSidePane, in room: CGFloat) -> CGFloat {
        let limits = Self.limits(of: pane)
        let chosen = min(limits.maximum, max(limits.minimum, self[pane].width)) * scale
        return max(limits.minimum * scale, min(chosen, room)).rounded()
    }
}

/// Where the panes are at one moment, in points from the window's leading edge. During a movement a
/// pane's content keeps the width it has when open and slides under the window's edge, so nothing in
/// it squeezes; only the document lays out again as its card changes width.
public struct WorkspacePaneFrames: Equatable, Sendable {
    /// How much of each pane shows, and how far the terminal covers the document (0…1).
    public struct Shown: Equatable, Sendable {
        public var sidebar: CGFloat
        public var terminal: CGFloat
        public var fullWidth: CGFloat

        public init(sidebar: CGFloat, terminal: CGFloat, fullWidth: CGFloat) {
            self.sidebar = sidebar
            self.terminal = terminal
            self.fullWidth = fullWidth
        }

        public init(_ resting: WorkspacePaneLayout.Resting, isTerminalFullWidth: Bool) {
            sidebar = resting.showsSidebar ? resting.sidebarWidth : 0
            terminal = resting.showsTerminal ? resting.terminalWidth : 0
            fullWidth = isTerminalFullWidth && resting.showsTerminal ? 1 : 0
        }
    }

    /// The sidebar's content runs on through the gap to the document card's edge.
    public let sidebarMinX: CGFloat
    public let sidebarWidth: CGFloat
    public let documentMinX: CGFloat
    public let documentMaxX: CGFloat
    /// The document's own width: its card's, or the width it keeps while the terminal covers it.
    public let documentContentWidth: CGFloat
    public let terminalMinX: CGFloat
    public let terminalMaxX: CGFloat
    public let terminalContentWidth: CGFloat

    /// `contentWidths` are the widths of the side panes when open.
    public init(shown: Shown, contentWidths: (sidebar: CGFloat, terminal: CGFloat), in width: CGFloat) {
        let gap = WorkspacePaneLayout.gap
        let openSidebar = max(shown.sidebar, contentWidths.sidebar)
        sidebarMinX = shown.sidebar - openSidebar
        sidebarWidth = openSidebar + gap

        documentMinX = shown.sidebar + gap
        let docked = width - shown.terminal
        terminalMinX = docked + (documentMinX - docked) * shown.fullWidth
        documentMaxX = max(documentMinX, terminalMinX - gap)
        documentContentWidth = shown.fullWidth > 0
            ? max(0, docked - gap - documentMinX)
            : documentMaxX - documentMinX

        // Covering the document, the terminal takes its full width at once and is uncovered by the
        // movement, so its lines wrap once and not on every frame.
        let openTerminal = max(shown.terminal, contentWidths.terminal)
        terminalContentWidth = shown.fullWidth > 0 ? width - documentMinX - gap : max(0, openTerminal - gap)
        terminalMaxX = shown.fullWidth > 0 ? width - gap : terminalMinX + terminalContentWidth
    }
}

/// A CSS `cubic-bezier()` timing curve, so a movement in the window and a page that follows it in
/// WebKit keep the same time.
public struct MotionCurve: Equatable, Sendable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }

    public var css: String {
        "cubic-bezier(\(x1), \(y1), \(x2), \(y2))"
    }

    /// The progress made when the share `time` (0…1) of the duration has passed.
    public func progress(at time: Double) -> Double {
        guard time > 0 else { return 0 }
        guard time < 1 else { return 1 }
        // x(t) rises steadily, so halving the range finds the t that `time` falls on.
        var low = 0.0
        var high = 1.0
        for _ in 0..<24 {
            let middle = (low + high) / 2
            if Self.bezier(middle, x1, x2) < time { low = middle } else { high = middle }
        }
        return Self.bezier((low + high) / 2, y1, y2)
    }

    private static func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
        let u = 1 - t
        return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
    }
}

/// One value that moves to its target on a curve. A new target mid-way starts from where the value
/// is, so a pane reversed while it moves never jumps.
public struct MovingValue: Equatable, Sendable {
    public private(set) var value: CGFloat
    public private(set) var target: CGFloat
    private var origin: CGFloat
    private var startedAt: TimeInterval?

    public init(_ value: CGFloat) {
        self.value = value
        target = value
        origin = value
    }

    public var isMoving: Bool { startedAt != nil }

    public mutating func move(to target: CGFloat, at time: TimeInterval) {
        guard target != self.target else { return }
        origin = value
        self.target = target
        startedAt = value == target ? nil : time
    }

    /// Puts a resting value at `target` at once. A moving one keeps its time and ends there instead,
    /// as when the window changes size during the movement.
    public mutating func adjust(to target: CGFloat) {
        self.target = target
        if startedAt == nil {
            value = target
            origin = target
        }
    }

    public mutating func jump(to target: CGFloat) {
        self = MovingValue(target)
    }

    public mutating func advance(to time: TimeInterval, duration: TimeInterval, curve: MotionCurve) {
        guard let startedAt else { return }
        let share = duration > 0 ? (time - startedAt) / duration : 1
        guard share < 1 else {
            jump(to: target)
            return
        }
        value = origin + (target - origin) * CGFloat(curve.progress(at: share))
    }
}
