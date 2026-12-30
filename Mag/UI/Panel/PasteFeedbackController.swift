import AppKit
import SwiftUI

@MainActor
final class PasteFeedbackController {
    private var panel: PasteFeedbackPanel?
    private var dismissTask: Task<Void, Never>?

    func show(
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) {
        dismissTask?.cancel()

        let width: CGFloat = actionTitle == nil ? 330 : 430
        let height: CGFloat = 54
        let frame = feedbackFrame(width: width, height: height)

        let panel = PasteFeedbackPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = actionTitle == nil
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]

        let rootView = PasteFeedbackView(
            message: message,
            actionTitle: actionTitle,
            action: { [weak self] in
                action?()
                self?.hide()
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(x: 0, y: 0, width: width, height: height)
        panel.contentView = hostingView

        self.panel?.orderOut(nil)
        self.panel = panel
        panel.orderFrontRegardless()
        // The shadow is taken from the drawn shape, which SwiftUI paints a turn later.
        DispatchQueue.main.async { [weak panel] in
            panel?.invalidateShadow()
        }

        dismissTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 3_200_000_000)
            } catch {
                return
            }

            guard !Task.isCancelled else {
                return
            }
            self?.hide()
        }
    }

    func hide() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel = nil
    }

    private func feedbackFrame(width: CGFloat, height: CGFloat) -> NSRect {
        guard let screen = NSScreen.main else {
            return NSRect(x: 240, y: 560, width: width, height: height)
        }

        let visibleFrame = screen.visibleFrame
        let x = visibleFrame.midX - (width / 2)
        let y = visibleFrame.maxY - height - 72
        return NSRect(x: x, y: y, width: width, height: height)
    }
}

private final class PasteFeedbackPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

private struct PasteFeedbackView: View {
    let message: String
    let actionTitle: String?
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 15))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.secondary)

            Text(message)
                .font(.system(size: 13))
                .lineLimit(2)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let actionTitle {
                Button(actionTitle, action: action)
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Same surface as the clipboard panel; the window draws the shadow.
        .panelSurface()
    }
}
