import SwiftUI

enum PanelContentRole: LayoutValueKey {
    enum Role {
        case list
        case detail
    }

    static let defaultValue = Role.list
}

/// Places the list and the optional preview bubble inside the panel window.
///
/// The window and the SwiftUI content change size on different turns of the run
/// loop, so for a frame or two the content can be larger or smaller than the window.
/// The list must stay pinned to its anchor throughout — otherwise it slides while
/// the bubble is clipped at the window edge. So everything is derived from the
/// window's current bounds: a window no wider than the list is the collapsed panel
/// and the list fills it; a wider one is the expanded panel and the list keeps the
/// size and offset the controller computed when it placed the window.
struct PanelContentLayout: Layout {
    let detailSide: PanelDetailSide
    let expandedListHeight: CGFloat
    let expandedListTopInset: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(
            by: CGSize(width: ClipboardPanelMetrics.listWidth, height: expandedListHeight)
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let listWidth = ClipboardPanelMetrics.listWidth
        let isExpandedWindow = bounds.width > listWidth + 0.5
        let listHeight = isExpandedWindow ? min(expandedListHeight, bounds.height) : bounds.height
        let listTop = isExpandedWindow
            ? bounds.minY + min(expandedListTopInset, bounds.height - listHeight)
            : bounds.minY
        let listX = detailSide == .leading ? bounds.maxX - listWidth : bounds.minX

        for subview in subviews where subview[PanelContentRole.self] == .list {
            subview.place(
                at: CGPoint(x: listX, y: listTop),
                proposal: ProposedViewSize(width: listWidth, height: listHeight)
            )
        }

        let spacing = ClipboardPanelMetrics.detailSpacing
        let detailWidth = ClipboardPanelMetrics.detailWidth
        for subview in subviews where subview[PanelContentRole.self] == .detail {
            let size = subview.sizeThatFits(ProposedViewSize(width: detailWidth, height: nil))
            let x = detailSide == .leading
                ? listX - spacing - detailWidth
                : listX + listWidth + spacing
            // Top-aligned with the list, moved up only as far as needed to keep a
            // tall bubble inside the window.
            let y = max(bounds.minY, min(listTop, bounds.maxY - size.height))
            subview.place(
                at: CGPoint(x: x, y: y),
                proposal: ProposedViewSize(width: detailWidth, height: size.height)
            )
        }
    }
}
