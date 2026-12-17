import XCTest
@testable import MonknotCore

final class WorkspacePaneLayoutTests: XCTestCase {
    private func layout(
        sidebar: Bool = true, terminal: Bool = false, favoring favored: WorkspaceSidePane = .sidebar, scale: CGFloat = 1
    ) -> WorkspacePaneLayout {
        var layout = WorkspacePaneLayout()
        layout.sidebar.isWanted = sidebar
        layout.terminal.isWanted = terminal
        layout.favoredPane = favored
        layout.scale = scale
        return layout
    }

    /// Over every window width: the document keeps its minimum, panes keep theirs, and a wider window
    /// never takes a pane away, nor makes one narrower unless the other pane joins it.
    func testEveryWindowWidthLeavesEachPaneItsMinimum() {
        for scale in [0.8, 1, 2] as [CGFloat] {
            for favored in WorkspaceSidePane.allCases {
                let layout = layout(terminal: true, favoring: favored, scale: scale)
                var previous = layout.resting(in: 0)
                for width in stride(from: CGFloat(0), through: 3_000, by: 7) {
                    let resting = layout.resting(in: width)
                    let shown = WorkspaceSidePane.allCases.filter(resting.shows)
                    let used = shown.reduce(2 * WorkspacePaneLayout.gap) { $0 + resting.width(of: $1) }
                    let context = "width \(width), scale \(scale), favoring \(favored)"
                    for pane in shown {
                        XCTAssertGreaterThanOrEqual(resting.width(of: pane), layout.minimumWidth(of: pane), context)
                    }
                    if !shown.isEmpty {
                        XCTAssertGreaterThanOrEqual(width - used, layout.documentMinimumWidth - 1, context)
                    }
                    if previous.shows(favored) {
                        XCTAssertTrue(resting.shows(favored), context)
                    }
                    if previous.shows(favored), previous.shows(favored.opposite) == resting.shows(favored.opposite) {
                        XCTAssertGreaterThanOrEqual(resting.width(of: favored), previous.width(of: favored) - 1, context)
                    }
                    previous = resting
                }
                XCTAssertTrue(previous.showsSidebar && previous.showsTerminal, "Both fit in a wide window")
            }
        }
    }

    func testOnlyThePaneShownLastStaysWhenBothDoNotFit() {
        let width: CGFloat = 780
        XCTAssertEqual(layout(terminal: true, favoring: .terminal).resting(in: width).showsSidebar, false)
        XCTAssertEqual(layout(terminal: true, favoring: .sidebar).resting(in: width).showsTerminal, false)
    }

    func testADragStopsAtThePanesLimitsAndTheRoomLeft() {
        let both = layout(terminal: true)
        XCTAssertEqual(both.maximumDraggedWidth(of: .sidebar, in: 2_000), WorkspacePaneLayout.limits(of: .sidebar).maximum)
        let tight = both.maximumDraggedWidth(of: .sidebar, in: 900)
        XCTAssertEqual(tight, 900 - 2 * WorkspacePaneLayout.gap - both.documentMinimumWidth - both.minimumWidth(of: .terminal))
    }

    /// The cards' edges at rest and half way through each movement.
    func testFramesKeepTheGapsAndTheContentWidths() {
        let gap = WorkspacePaneLayout.gap
        let width: CGFloat = 1_300
        let contentWidths: (sidebar: CGFloat, terminal: CGFloat) = (240, 420)

        let closing = WorkspacePaneFrames(shown: .init(sidebar: 100, terminal: 0, fullWidth: 0), contentWidths: contentWidths, in: width)
        XCTAssertEqual(closing.sidebarMinX, -140, "The sidebar slides under the window's edge at its open width")
        XCTAssertEqual(closing.sidebarWidth, 240 + gap, "and runs to the document's card")
        XCTAssertEqual(closing.documentMinX, 100 + gap)
        XCTAssertEqual(closing.documentMaxX, width - gap)

        let docked = WorkspacePaneFrames(shown: .init(sidebar: 240, terminal: 420, fullWidth: 0), contentWidths: contentWidths, in: width)
        XCTAssertEqual(docked.terminalMinX - docked.documentMaxX, gap)
        XCTAssertEqual(docked.terminalMaxX, width - gap)

        let covering = WorkspacePaneFrames(shown: .init(sidebar: 240, terminal: 420, fullWidth: 0.5), contentWidths: contentWidths, in: width)
        XCTAssertEqual(covering.terminalMinX - covering.documentMaxX, gap)
        XCTAssertEqual(covering.documentContentWidth, docked.documentContentWidth, "The document keeps its width under the terminal")
        XCTAssertEqual(covering.terminalContentWidth, width - covering.documentMinX - gap, "The terminal wraps its lines once")

        let covered = WorkspacePaneFrames(shown: .init(sidebar: 240, terminal: 420, fullWidth: 1), contentWidths: contentWidths, in: width)
        XCTAssertEqual(covered.terminalMinX, covered.documentMinX)
        XCTAssertEqual(covered.documentMaxX, covered.documentMinX)
    }

    func testAReversedMovementContinuesFromWhereItIs() {
        let curve = MotionCurve(0.3, 0.1, 0.1, 1)
        var edge = MovingValue(0)
        edge.move(to: 240, at: 10)
        edge.advance(to: 10.1, duration: 0.24, curve: curve)
        let midway = edge.value
        XCTAssertTrue((1..<240).contains(midway))
        edge.move(to: 0, at: 10.1)
        XCTAssertEqual(edge.value, midway)
        edge.advance(to: 10.34, duration: 0.24, curve: curve)
        XCTAssertEqual(edge.value, 0)
        XCTAssertFalse(edge.isMoving)
    }

    func testTheCurveMatchesCSS() {
        // `ease` is cubic-bezier(0.25, 0.1, 0.25, 1); these are its values in a browser.
        let ease = MotionCurve(0.25, 0.1, 0.25, 1)
        for (time, progress) in [(0.0, 0.0), (0.25, 0.4085), (0.5, 0.8024), (0.75, 0.9604), (1.0, 1.0)] {
            XCTAssertEqual(ease.progress(at: time), progress, accuracy: 0.001)
        }
    }
}
