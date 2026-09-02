import AppKit
import Foundation

enum ScrollEventPolicy {
    static func isHistoryListScrollView(
        scrollFrame: CGRect,
        contentFrame: CGRect,
        isPanelExpanded: Bool,
        detailOnLeadingSide: Bool
    ) -> Bool {
        guard isPanelExpanded else {
            return true
        }

        if detailOnLeadingSide {
            return scrollFrame.midX >= contentFrame.midX
        }
        return scrollFrame.midX <= contentFrame.midX
    }

    static func shouldAllowScroll(
        scrollingDeltaX: CGFloat,
        scrollingDeltaY: CGFloat,
        phase: NSEvent.Phase,
        momentumPhase: NSEvent.Phase
    ) -> Bool {
        if scrollingDeltaX != 0 || scrollingDeltaY != 0 {
            return true
        }

        if phase != [] || momentumPhase != [] {
            return true
        }

        return false
    }
}
