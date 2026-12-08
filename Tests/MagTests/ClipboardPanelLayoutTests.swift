import AppKit
import SwiftUI
import XCTest
@testable import Mag

// The panel window and the SwiftUI content change width on different run-loop
// turns, so the content is briefly wider or narrower than the hosting view. These
// tests pin the list to its anchor edge in both mismatched states: NSHostingView
// would otherwise centre the content, sliding the list sideways and clipping the
// bubble at the window edge.
@MainActor
final class ClipboardPanelLayoutTests: XCTestCase {
    private static let listWidth: CGFloat = ClipboardPanelMetrics.listWidth
    private static let expandedWidth: CGFloat = ClipboardPanelMetrics.expandedWidth
    private static let height: CGFloat = ClipboardPanelMetrics.maximumHeight

    func test_previewOpenInCollapsedWindow_KeepsListPinnedToLeadingEdge() {
        let (viewModel, items, hosting, window) = makePanel()
        pump(0.2)

        viewModel.showPreview(for: items[2].id)
        pump(0.4)

        let list = listScrollView(in: hosting)
        XCTAssertNotNil(list)
        XCTAssertEqual(list.map { $0.convert($0.bounds, to: nil).minX }, 0)
        XCTAssertEqual(window.frame.width, Self.listWidth)
    }

    func test_previewClosedInExpandedWindow_KeepsListPinnedToLeadingEdge() {
        let (viewModel, items, hosting, window) = makePanel()
        viewModel.showPreview(for: items[2].id)
        window.setFrame(NSRect(x: 0, y: 0, width: Self.expandedWidth, height: Self.height), display: false)
        pump(0.4)

        let list = listScrollView(in: hosting)
        XCTAssertEqual(list.map { $0.convert($0.bounds, to: nil).minX }, 0)
        let bubble = bubbleScrollView(in: hosting)
        XCTAssertEqual(bubble.map { $0.convert($0.bounds, to: nil).minX }, Self.listWidth + 8 + 14)

        viewModel.clearPreview()
        pump(0.4)

        let listAfter = listScrollView(in: hosting)
        XCTAssertEqual(listAfter.map { $0.convert($0.bounds, to: nil).minX }, 0)
        XCTAssertNil(bubbleScrollView(in: hosting))
    }

    func test_leadingDetailSide_KeepsListPinnedToTrailingEdge() {
        let (viewModel, items, hosting, window) = makePanel()
        viewModel.updatePanelDetailSide(.leading)
        pump(0.2)

        viewModel.showPreview(for: items[2].id)
        pump(0.4)

        // Window still collapsed: the list must hug the right edge, bubble overflows left.
        let list = listScrollView(in: hosting)
        XCTAssertEqual(list.map { $0.convert($0.bounds, to: nil).maxX }, Self.listWidth)

        window.setFrame(NSRect(x: 0, y: 0, width: Self.expandedWidth, height: Self.height), display: false)
        pump(0.4)
        let listExpanded = listScrollView(in: hosting)
        XCTAssertEqual(listExpanded.map { $0.convert($0.bounds, to: nil).maxX }, Self.expandedWidth)
    }

    // MARK: - Helpers

    private func makePanel() -> (ClipboardPanelViewModel, [ClipItem], NSHostingView<ClipboardPanelView>, NSWindow) {
        let viewModel = ClipboardPanelViewModel()
        let body = String(
            repeating: "The stale generation is never pruned in _handle_node_failure. ",
            count: 12
        )
        let items = (0..<20).map { index -> ClipItem in
            let text = "Entry \(index): " + body
            return ClipItem(
                type: .text,
                hashValue: Hashing.sha256(text),
                textContent: text,
                textPreview: String(text.prefix(80))
            )
        }
        viewModel.setItems(items)

        let root = ClipboardPanelView(
            viewModel: viewModel,
            actions: ClipboardPanelActions(
                confirmSelection: {},
                deleteItem: { _ in },
                togglePin: { _ in },
                copyPlainText: { _ in },
                beginRename: { _ in },
                commitTitle: { _, _ in },
                movePinned: { _, _ in }
            )
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: Self.listWidth, height: Self.height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = hosting
        return (viewModel, items, hosting, window)
    }

    private func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
    }

    private func scrollViews(in view: NSView) -> [NSScrollView] {
        var result: [NSScrollView] = []
        if let scrollView = view as? NSScrollView {
            result.append(scrollView)
        }
        for subview in view.subviews {
            result += scrollViews(in: subview)
        }
        return result
    }

    private func listScrollView(in hosting: NSView) -> NSScrollView? {
        scrollViews(in: hosting).first { !($0.documentView is NSTextView) }
    }

    private func bubbleScrollView(in hosting: NSView) -> NSScrollView? {
        scrollViews(in: hosting).first { $0.documentView is NSTextView }
    }
}
