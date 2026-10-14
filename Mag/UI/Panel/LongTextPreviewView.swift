import AppKit
import SwiftUI

struct LongTextPreviewView: NSViewRepresentable {
    let itemID: UUID
    let text: String
    let usesMonospacedFont: Bool
    let linkURL: URL?

    final class Coordinator {
        var renderedItemID: UUID?
        var renderedWithMonospacedFont: Bool?
        var renderedLinkURL: URL?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSTextView.scrollableTextView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasHorizontalScroller = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay

        guard let textView = scrollView.documentView as? NSTextView else {
            return scrollView
        }

        textView.drawsBackground = false
        textView.backgroundColor = .clear
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.importsGraphics = false
        textView.allowsUndo = false
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]

        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView else {
            return
        }
        // The text for a given item id never changes, so comparing ids is enough.
        // Comparing the string itself would walk the whole text on every update.
        guard context.coordinator.renderedItemID != itemID
                || context.coordinator.renderedWithMonospacedFont != usesMonospacedFont
                || context.coordinator.renderedLinkURL != linkURL else {
            return
        }

        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineSpacing = 2

        var attributes: [NSAttributedString.Key: Any] = [
            .font: usesMonospacedFont
                ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                : NSFont.systemFont(ofSize: 13),
            .foregroundColor: linkURL == nil ? NSColor.labelColor : NSColor.linkColor,
            .paragraphStyle: paragraphStyle
        ]
        if let linkURL {
            attributes[.link] = linkURL
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }

        textView.textStorage?.setAttributedString(
            NSAttributedString(string: text, attributes: attributes)
        )
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.scrollRangeToVisible(NSRange(location: 0, length: 0))

        context.coordinator.renderedItemID = itemID
        context.coordinator.renderedWithMonospacedFont = usesMonospacedFont
        context.coordinator.renderedLinkURL = linkURL
    }
}
