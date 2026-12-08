import AppKit
import SwiftUI

/// Forces the enclosing `NSScrollView` to overlay scrollers. With a mouse attached
/// macOS falls back to legacy scrollers, which paint an opaque track down the side
/// of the list — a solid strip that breaks the glass surface. Overlay scrollers are
/// what system popovers and Spotlight use regardless of the input device.
struct OverlayScrollerStyle: NSViewRepresentable {
    func makeNSView(context: Context) -> OverlayScrollerProbeView {
        OverlayScrollerProbeView()
    }

    func updateNSView(_ nsView: OverlayScrollerProbeView, context: Context) {
        nsView.applyOverlayStyle()
    }
}

final class OverlayScrollerProbeView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // AppKit resets the style when the system preference or input device
        // changes. Selector-based observers are removed automatically on dealloc.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(preferredScrollerStyleDidChange),
            name: NSScroller.preferredScrollerStyleDidChangeNotification,
            object: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // SwiftUI may insert the scroll view after the probe; look again next turn.
        DispatchQueue.main.async { [weak self] in
            self?.applyOverlayStyle()
        }
    }

    override func layout() {
        super.layout()
        applyOverlayStyle()
    }

    @objc private func preferredScrollerStyleDidChange(_ notification: Notification) {
        // Let AppKit apply its own style first, then override it.
        DispatchQueue.main.async { [weak self] in
            self?.applyOverlayStyle()
        }
    }

    func applyOverlayStyle() {
        guard let scrollView = targetScrollView, scrollView.scrollerStyle != .overlay else {
            return
        }
        scrollView.scrollerStyle = .overlay
    }

    // The probe sits behind the SwiftUI ScrollView, so it is a sibling, not a
    // descendant: search the nearest ancestor's subtree for the list's scroll view.
    private var targetScrollView: NSScrollView? {
        if let enclosing = enclosingScrollView {
            return enclosing
        }
        var ancestor = superview
        while let view = ancestor {
            if let scrollView = Self.firstScrollView(in: view) {
                return scrollView
            }
            ancestor = view.superview
        }
        return nil
    }

    private static func firstScrollView(in view: NSView) -> NSScrollView? {
        for subview in view.subviews {
            if let scrollView = subview as? NSScrollView, !(scrollView.documentView is NSTextView) {
                return scrollView
            }
            if let found = firstScrollView(in: subview) {
                return found
            }
        }
        return nil
    }
}
