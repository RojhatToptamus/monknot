import SwiftUI

/// An AppKit view that takes the room SwiftUI gives it, such as an editor, a web view or a view that
/// only watches its window.
///
/// Without an answer of its own, SwiftUI asks AppKit for the view's fitting size, which solves every
/// constraint under it, in each layout pass: on every frame of a pane that moves and on every key
/// that changes the layout.
protocol FillingViewRepresentable: NSViewRepresentable {}

extension FillingViewRepresentable {
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSViewType, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
