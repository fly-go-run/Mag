import AppKit

final class ClipboardPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        // The system shadow follows the drawn shape (list, or list plus bubble) and
        // matches other floating chrome; the controller invalidates it on changes.
        hasShadow = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        let targetScreen = screenContainingMost(of: frameRect) ?? screen ?? self.screen ?? NSScreen.main
        guard let visible = targetScreen?.visibleFrame else {
            return super.constrainFrameRect(frameRect, to: screen)
        }

        let padding: CGFloat = 8
        let horizontalInset = min(padding, max(0, (visible.width - 1) / 2))
        let verticalInset = min(padding, max(0, (visible.height - 1) / 2))
        return PanelPlacementEngine.clamp(
            frameRect,
            within: visible.insetBy(dx: horizontalInset, dy: verticalInset)
        )
    }

    private func screenContainingMost(of rect: CGRect) -> NSScreen? {
        NSScreen.screens.max { lhs, rhs in
            intersectionArea(lhs.frame, rect) < intersectionArea(rhs.frame, rect)
        }
    }

    private func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return 0
        }
        return intersection.width * intersection.height
    }
}
