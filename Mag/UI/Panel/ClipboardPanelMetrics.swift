import CoreGraphics

/// Geometry shared by the panel view and its window controller. The controller
/// sizes the window before SwiftUI has laid anything out, so the fitted height is
/// computed from these constants rather than measured.
enum ClipboardPanelMetrics {
    static let listWidth: CGFloat = 388
    static let detailWidth: CGFloat = 380
    static let detailSpacing: CGFloat = 8
    static let expandedWidth: CGFloat = listWidth + detailSpacing + detailWidth

    /// The single leading edge that the search glyph, filter control and row icons
    /// line up on, measured from the panel edge.
    static let contentInset: CGFloat = 14
    /// Gap between the panel edge and a row's selection fill. Rows add the rest of
    /// `contentInset` as their own padding, so their icons land on the same edge.
    static let listInset: CGFloat = 6
    static let rowPadding: CGFloat = contentInset - listInset
    /// Width of the icon column in the search row and in every list row, so glyph
    /// centres and the text after them align down the whole panel.
    static let iconColumnWidth: CGFloat = 20
    static let iconTextSpacing: CGFloat = 10

    static let searchRowHeight: CGFloat = 46
    static let filterRowHeight: CGFloat = 36
    static let headerHeight: CGFloat = searchRowHeight + filterRowHeight
    static let listTopPadding: CGFloat = 6
    static let listBottomPadding: CGFloat = 6
    static let rowHeight: CGFloat = 32

    /// Enough room for the empty state to sit comfortably, so an empty history or
    /// a filter with no matches still looks deliberate.
    static let minimumHeight: CGFloat = 200
    static let maximumHeight: CGFloat = 480
    /// The preview bubble can be taller than a short list; while it is open the
    /// window grows to at least this height so the bubble is never clipped.
    static let expandedMinimumHeight: CGFloat = 480

    static var rowCornerRadius: CGFloat {
        PanelTheme.cornerRadius - listInset
    }

    /// Height of the list panel for `itemCount` unfiltered clips: header and rows,
    /// clamped so one clip doesn't leave a mostly empty panel and a long history
    /// scrolls instead of growing past the maximum height.
    static func fittedHeight(itemCount: Int) -> CGFloat {
        guard itemCount > 0 else {
            return minimumHeight
        }
        let rows = CGFloat(itemCount) * rowHeight
        let natural = headerHeight + listTopPadding + rows + listBottomPadding
        return min(max(natural, minimumHeight), maximumHeight)
    }
}
