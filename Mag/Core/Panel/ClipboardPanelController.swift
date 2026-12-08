import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ClipboardPanelController: NSObject {
    private static let listWidth = ClipboardPanelMetrics.listWidth
    private static let expandedPanelWidth = ClipboardPanelMetrics.expandedWidth
    private static let screenPadding: CGFloat = 8
    // The bubble's fade/slide runs 0.1s; the shadow is re-taken once it settles.
    private static let shadowSettleDelay: TimeInterval = 0.16

    var onDidHide: (() -> Void)?

    private let viewModel: ClipboardPanelViewModel
    private let actions: ClipboardPanelActions
    private var panel: ClipboardPanel?
    private var collapsedFrame: CGRect?
    private var expandedFrame: CGRect?
    private var previewObservation: AnyCancellable?
    private var isHiding = false

    var isVisible: Bool {
        panel?.isVisible ?? false
    }

    init(
        viewModel: ClipboardPanelViewModel,
        actions: ClipboardPanelActions
    ) {
        self.viewModel = viewModel
        self.actions = actions
        super.init()

        // `$previewedItemID` emits from `willSet`, before the view model holds the new
        // value. Resizing the window right there forces the hosting view to lay out
        // against the *old* state, and SwiftUI then drops the pending update: the
        // panel ends up with 748pt of content centred in a 360pt window (list shifted
        // left, bubble clipped at the edge) or an expanded window that never draws
        // the bubble. Hop to the next main-queue turn so the state has landed first.
        previewObservation = viewModel.$previewedItemID
            .map { $0 != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isExpanded in
                MainActor.assumeIsolated {
                    self?.updatePanelExpansion(isExpanded: isExpanded)
                }
            }
    }

    func show(anchorPoint: CGPoint, makeKey: Bool = true) {
        let panel = ensurePanel()
        let screens = NSScreen.screens.map {
            PanelPlacementEngine.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame)
        }
        // Sized once per presentation from the whole history, not the current
        // filter or search, so typing and switching tabs never make it jump.
        let panelHeight = ClipboardPanelMetrics.fittedHeight(itemCount: viewModel.totalItemCount)
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: Self.listWidth, height: panelHeight),
            anchor: .point(anchorPoint),
            screens: screens
        )
        let collapsedFrame = placement?.frame ?? topCenteredFrame(
            width: Self.listWidth,
            height: panelHeight
        )
        let preferredDetailSide: PanelPlacementEngine.DetailSide
        switch placement?.quadrant {
        case .belowLeft, .aboveLeft:
            preferredDetailSide = .leading
        default:
            preferredDetailSide = .trailing
        }
        // A list hanging below the pointer makes room for a tall preview further
        // down; one sitting above it grows upward, away from what the user is doing.
        let growsDownward: Bool
        switch placement?.quadrant {
        case .aboveLeft, .aboveRight:
            growsDownward = false
        default:
            growsDownward = true
        }

        let visibleFrame = placement.flatMap { placement in
            screens.indices.contains(placement.screenIndex) ? screens[placement.screenIndex].visibleFrame : nil
        } ?? NSScreen.main?.visibleFrame ?? collapsedFrame
        let usableFrame = insetVisibleFrame(visibleFrame)
        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsedFrame,
            preferredSide: preferredDetailSide,
            expandedWidth: Self.expandedPanelWidth,
            minimumHeight: ClipboardPanelMetrics.expandedMinimumHeight,
            growsDownward: growsDownward,
            usableFrame: usableFrame
        )
        let expandedFrame = expansion?.frame ?? collapsedFrame
        let detailSide: PanelDetailSide = expansion?.detailSide == .leading ? .leading : .trailing

        self.collapsedFrame = PanelPlacementEngine.clamp(collapsedFrame, within: usableFrame)
        self.expandedFrame = expandedFrame
        viewModel.updatePanelDetailSide(detailSide)
        viewModel.updatePanelGeometry(
            listHeight: self.collapsedFrame?.height ?? panelHeight,
            expandedListTopInset: expansion?.listTopInset ?? 0
        )

        applyPanelFrame(
            viewModel.previewedItemID == nil ? self.collapsedFrame : self.expandedFrame,
            display: true
        )
        panel.orderFrontRegardless()
        if makeKey {
            panel.makeKeyAndOrderFront(nil)
        }
        scheduleShadowInvalidation()
    }

    func hide() {
        guard let panel, panel.isVisible, !isHiding else { return }
        isHiding = true
        panel.orderOut(nil)
        viewModel.clearPreview()
        viewModel.notifyPanelDismissed()
        isHiding = false
        onDidHide?()
    }

    private func ensurePanel() -> ClipboardPanel {
        if let panel {
            return panel
        }

        let panel = ClipboardPanel(
            contentRect: topCenteredFrame(width: Self.listWidth, height: ClipboardPanelMetrics.maximumHeight)
        )
        panel.delegate = self

        let rootView = ClipboardPanelView(
            viewModel: viewModel,
            actions: actions
        )
        let hostingView = NSHostingView(rootView: rootView)
        // The controller owns the window frame. If the hosting view is allowed
        // to adopt the SwiftUI ideal size, expansion grows from the collapsed
        // origin to the right and pushes the list off-screen.
        hostingView.sizingOptions = []
        panel.contentView = hostingView

        self.panel = panel
        return panel
    }

    private func insetVisibleFrame(_ frame: CGRect) -> CGRect {
        let horizontalInset = min(Self.screenPadding, max(0, (frame.width - 1) / 2))
        let verticalInset = min(Self.screenPadding, max(0, (frame.height - 1) / 2))
        return frame.insetBy(dx: horizontalInset, dy: verticalInset)
    }

    private func updatePanelExpansion(isExpanded: Bool) {
        guard panel?.isVisible == true else {
            return
        }
        applyPanelFrame(
            isExpanded ? expandedFrame : collapsedFrame,
            display: false
        )
        // The bubble appears or disappears with a short transition, after the
        // frame change; the shadow must follow the final shape, not the first frame.
        scheduleShadowInvalidation()
    }

    private func applyPanelFrame(_ frame: CGRect?, display: Bool) {
        guard let panel, let frame else {
            return
        }
        guard panel.frame != frame else {
            return
        }
        // Resize synchronously so the SwiftUI layout has room before the next
        // draw. Do not animate: AppKit's frame animation keeps the origin and
        // grows to the right, which is exactly the off-screen failure mode.
        panel.setFrame(frame, display: display, animate: false)
        panel.invalidateShadow()
    }

    /// The system shadow is computed from the window's drawn alpha, so it goes stale
    /// whenever SwiftUI changes the shape (the bubble coming and going). Re-take it
    /// on the next turn, once the content has drawn, and again after the transition.
    private func scheduleShadowInvalidation() {
        DispatchQueue.main.async { [weak self] in
            self?.panel?.invalidateShadow()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.shadowSettleDelay) { [weak self] in
            self?.panel?.invalidateShadow()
        }
    }

    private func topCenteredFrame(width: CGFloat, height: CGFloat) -> NSRect {
        guard let screen = NSScreen.main else {
            return NSRect(x: 240, y: 360, width: width, height: height)
        }

        let visibleFrame = screen.visibleFrame
        let padding: CGFloat = 8
        let usableWidth = max(1, visibleFrame.width - (padding * 2))
        let usableHeight = max(1, visibleFrame.height - (padding * 2))
        let fittedWidth = min(width, usableWidth)
        let fittedHeight = min(height, usableHeight)
        let x = visibleFrame.midX - (fittedWidth / 2)
        let preferredY = visibleFrame.maxY - fittedHeight - 120
        let y = min(
            max(preferredY, visibleFrame.minY + padding),
            visibleFrame.maxY - fittedHeight - padding
        )
        return NSRect(x: x, y: y, width: fittedWidth, height: fittedHeight)
    }
}

extension ClipboardPanelController: NSWindowDelegate {
    func windowDidResignKey(_ notification: Notification) {
        hide()
    }
}
