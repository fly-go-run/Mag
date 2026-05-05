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
        panel.hasShadow = false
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

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.on.clipboard.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.blue)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
                .foregroundStyle(primaryTextColor)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.blue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.blue.opacity(colorScheme == .dark ? 0.18 : 0.12))
                    )
            }
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(backgroundColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(borderColor, lineWidth: 1)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.32 : 0.16), radius: 12, x: 0, y: 6)
        .padding(2)
    }

    private var backgroundColor: Color {
        colorScheme == .dark
            ? Color(red: 0.12, green: 0.13, blue: 0.15).opacity(0.96)
            : Color.white.opacity(0.97)
    }

    private var borderColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.14)
            : Color.black.opacity(0.12)
    }

    private var primaryTextColor: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.92)
            : Color.black.opacity(0.82)
    }
}
