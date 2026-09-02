import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ClipboardPanelController: NSObject {
    private static let listWidth: CGFloat = 360
    private static let expandedPanelWidth: CGFloat = 748
    private static let panelHeight: CGFloat = 480
    private static let screenPadding: CGFloat = 8

    var onDidHide: (() -> Void)?

    private let viewModel: ClipboardPanelViewModel
    private let onConfirmSelection: () -> Void
    private let onDeleteItem: (ClipItem) -> Void
    private let onTogglePin: (ClipItem) -> Void
    private let onCopyItemPlainText: (ClipItem) -> Void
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
        onConfirmSelection: @escaping () -> Void,
        onDeleteItem: @escaping (ClipItem) -> Void,
        onTogglePin: @escaping (ClipItem) -> Void,
        onCopyItemPlainText: @escaping (ClipItem) -> Void
    ) {
        self.viewModel = viewModel
        self.onConfirmSelection = onConfirmSelection
        self.onDeleteItem = onDeleteItem
        self.onTogglePin = onTogglePin
        self.onCopyItemPlainText = onCopyItemPlainText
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
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: Self.listWidth, height: Self.panelHeight),
            anchor: .point(anchorPoint),
            screens: screens
        )
        let collapsedFrame = placement?.frame ?? topCenteredFrame(
            width: Self.listWidth,
            height: Self.panelHeight
        )
        let preferredDetailSide: PanelPlacementEngine.DetailSide
        switch placement?.quadrant {
        case .belowLeft, .aboveLeft:
            preferredDetailSide = .leading
        default:
            preferredDetailSide = .trailing
        }

        let visibleFrame = placement.flatMap { placement in
            screens.indices.contains(placement.screenIndex) ? screens[placement.screenIndex].visibleFrame : nil
        } ?? NSScreen.main?.visibleFrame ?? collapsedFrame
        let usableFrame = insetVisibleFrame(visibleFrame)
        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsedFrame,
            preferredSide: preferredDetailSide,
            expandedWidth: Self.expandedPanelWidth,
            usableFrame: usableFrame
        )
        let expandedFrame = expansion?.frame ?? collapsedFrame
        let detailSide: PanelDetailSide = expansion?.detailSide == .leading ? .leading : .trailing

        self.collapsedFrame = PanelPlacementEngine.clamp(collapsedFrame, within: usableFrame)
        self.expandedFrame = expandedFrame
        viewModel.updatePanelDetailSide(detailSide)

        applyPanelFrame(
            viewModel.previewedItemID == nil ? self.collapsedFrame : self.expandedFrame,
            display: true
        )
        panel.orderFrontRegardless()
        if makeKey {
            panel.makeKeyAndOrderFront(nil)
        }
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
            contentRect: topCenteredFrame(width: Self.listWidth, height: Self.panelHeight)
        )
        panel.delegate = self

        let rootView = ClipboardPanelView(
            viewModel: viewModel,
            onConfirmSelection: onConfirmSelection,
            onDeleteItem: onDeleteItem,
            onTogglePin: onTogglePin,
            onCopyItemPlainText: onCopyItemPlainText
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
