import AppKit
import SwiftUI

struct ClipboardPanelView: View {
    private typealias Metrics = ClipboardPanelMetrics

    private static let previewHoverDelayNanoseconds: UInt64 = 120_000_000
    private static let previewKeyboardDelayNanoseconds: UInt64 = 60_000_000
    private static let keyboardScrollAnimationDuration = 0.12

    @ObservedObject var viewModel: ClipboardPanelViewModel
    let actions: ClipboardPanelActions
    @FocusState private var isSearchFieldFocused: Bool
    @FocusState private var isTitleFieldFocused: Bool
    @State private var titleDraft = ""
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredItemID: UUID?
    @State private var hoveredFilter: ClipboardPanelViewModel.ItemFilter?
    @State private var pendingPreviewTask: Task<Void, Never>?
    @State private var pendingPreviewItemID: UUID?
    @State private var previewGeneration: UInt64 = 0
    @State private var pointerInteractionPolicy = PointerInteractionPolicy()
    @State private var scrollEventMonitor: Any?
    @State private var isListScrolling = false
    @State private var detailContentCache = TextDetailContentCache()
    @State private var isContentUnderHeader = false

    private var detailTransitionEdge: Edge {
        viewModel.panelDetailSide == .leading ? .leading : .trailing
    }

    var body: some View {
        // A clear base that always adopts the hosting view's size, with the real
        // content overlaid: an overlay never changes its base's size, so the root
        // can't outgrow the window and trigger centring, whatever size the content
        // currently has. The layout inside pins the list to its anchor edge.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                PanelContentLayout(
                    detailSide: viewModel.panelDetailSide,
                    expandedListHeight: viewModel.panelListHeight,
                    expandedListTopInset: viewModel.expandedListTopInset
                ) {
                    panelSurface
                        .layoutValue(key: PanelContentRole.self, value: .list)

                    if let item = viewModel.previewedItem {
                        detailPane(for: item)
                            .frame(
                                width: Metrics.detailWidth,
                                alignment: viewModel.panelDetailSide == .leading ? .trailing : .leading
                            )
                            .transition(.opacity.combined(with: .move(edge: detailTransitionEdge)))
                            .layoutValue(key: PanelContentRole.self, value: .detail)
                    }
                }
            }
        // While the list is live-scrolling, collapse instantly: an animated
        // transition would re-layout the whole panel per frame right as the scroll starts.
        .animation(
            isListScrolling ? nil : .easeInOut(duration: 0.10),
            value: viewModel.previewedItemID != nil
        )
        .onChange(of: viewModel.searchFocusTick) { _ in
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .onChange(of: isSearchFieldFocused) { focused in
            viewModel.setSearchFieldFocused(focused)
            if focused {
                viewModel.enterSearchMode()
            } else if viewModel.searchText.isEmpty {
                viewModel.exitSearchMode()
            }
        }
        .onChange(of: viewModel.isSearchMode) { isSearchMode in
            if !isSearchMode {
                isSearchFieldFocused = false
            }
            clearPreviewState()
        }
        .onChange(of: viewModel.searchText) { _ in
            hoveredItemID = nil
            cancelPendingPreviewTask()
        }
        .onChange(of: viewModel.activeFilter) { _ in
            hoveredItemID = nil
            cancelPendingPreviewTask()
        }
        .onChange(of: viewModel.previewedItemID) { previewedItemID in
            if previewedItemID == nil {
                cancelPendingPreviewTask()
            }
        }
        .onChange(of: viewModel.editingTitleItemID) { itemID in
            guard let itemID, let item = viewModel.items.first(where: { $0.id == itemID }) else {
                isTitleFieldFocused = false
                return
            }
            titleDraft = item.displayTitle ?? ""
            DispatchQueue.main.async {
                isTitleFieldFocused = true
            }
        }
        .onChange(of: isTitleFieldFocused) { focused in
            // Clicking away saves, like renaming in Finder. Return and Escape end
            // editing first, so this only fires for a genuine focus loss.
            guard !focused,
                  let itemID = viewModel.editingTitleItemID,
                  let item = viewModel.items.first(where: { $0.id == itemID }) else {
                return
            }
            actions.commitTitle(item, titleDraft)
        }
        .onChange(of: viewModel.panelDismissalTick) { _ in
            clearPreviewState()
            pointerInteractionPolicy.reset()
            isListScrolling = false
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.willStartLiveScrollNotification)) { notification in
            guard isHistoryListScrollNotification(notification) else {
                return
            }
            isListScrolling = true
            pointerInteractionPolicy.beginScrolling()
            clearPreviewState()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didEndLiveScrollNotification)) { notification in
            guard isHistoryListScrollNotification(notification) else {
                return
            }
            isListScrolling = false
            pointerInteractionPolicy.endScrolling()
        }
        .onAppear {
            installScrollEventMonitorIfNeeded()
        }
        .onDisappear {
            clearPreviewState()
            pointerInteractionPolicy.reset()
            isListScrolling = false
            removeScrollEventMonitor()
            viewModel.setSearchFieldFocused(false)
        }
    }

    private var panelSurface: some View {
        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                searchHeader

                filterRow

                if viewModel.items.isEmpty {
                    emptyState
                } else {
                    historyList
                }
            }
            .onChange(of: viewModel.keyboardNavigationTick) { _ in
                handleKeyboardNavigationSelectionChange(scrollProxy: scrollProxy)
            }
            .onChange(of: viewModel.presentationResetTick) { _ in
                handlePresentationReset(scrollProxy: scrollProxy)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .panelSurface()
    }

    private var historyList: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                    row(item: item, index: index)
                        .id(item.id)
                }
            }
            // A vertical ScrollView does not guarantee that lazily-created
            // rows keep the viewport width. A long single-line clip can
            // otherwise grow the LazyVStack after it scrolls on-screen,
            // shifting the entire list under the panel's clipping mask.
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Metrics.listInset)
            .padding(.top, Metrics.listTopPadding)
            .padding(.bottom, Metrics.listBottomPadding)
            .background(
                GeometryReader { proxy in
                    let minY = proxy.frame(in: .named(Self.listCoordinateSpace)).minY
                    Color.clear
                        .onAppear { updateHeaderScrollEdge(minY: minY) }
                        .onChange(of: minY) { updateHeaderScrollEdge(minY: $0) }
                }
            )
        }
        .coordinateSpace(name: Self.listCoordinateSpace)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OverlayScrollerStyle())
    }

    // The header hairline deepens while rows are scrolled under it, the way system
    // sidebars and sheets behave. Only the boolean is stored so scrolling doesn't
    // invalidate the panel on every frame.
    private func updateHeaderScrollEdge(minY: CGFloat) {
        let underHeader = minY < -0.5
        if underHeader != isContentUnderHeader {
            isContentUnderHeader = underHeader
        }
    }

    private static let listCoordinateSpace = "historyList"

    @ViewBuilder
    private func row(item: ClipItem, index: Int) -> some View {
        let selected = viewModel.selectedItem?.id == item.id

        HStack(spacing: Metrics.iconTextSpacing) {
            leadingView(for: item, selected: selected)

            if viewModel.editingTitleItemID == item.id {
                TextField("Name this clip", text: $titleDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .medium))
                    .focused($isTitleFieldFocused)
                    .onSubmit {
                        actions.commitTitle(item, titleDraft)
                    }
            } else {
                rowText(for: item)
            }

            Spacer(minLength: 6)

            // Inside the Pinned tab every row is pinned; the marker would be noise.
            if item.pinned, viewModel.activeFilter != .pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(selected ? Color.primary.opacity(0.75) : Color.primary.opacity(0.48))
                    .accessibilityLabel("Pinned")
            }

            shortcutLabel(index: index, selected: selected)
        }
        // Constrain every row to the list viewport. This is intentionally before
        // padding so the outer row, including its insets, remains exactly as wide
        // as the ScrollView instead of adopting a long clip's ideal text width.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.rowPadding)
        .frame(height: Metrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: Metrics.rowCornerRadius, style: .continuous)
                .fill(selected ? PanelTheme.selectionFill(for: colorScheme) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Metrics.rowCornerRadius, style: .continuous)
                .strokeBorder(
                    selected ? PanelTheme.selectionStroke(for: colorScheme) : .clear,
                    lineWidth: 0.5
                )
        )
        .contentShape(Rectangle())
        .onTapGesture {
            showPreviewImmediately(for: item.id)
        }
        .onContinuousHover(coordinateSpace: .global) { phase in
            switch phase {
            case .active:
                handlePointerActive(at: NSEvent.mouseLocation, itemID: item.id)
            case .ended:
                handlePointerExit(itemID: item.id)
            }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            viewModel.select(id: item.id)
            actions.confirmSelection()
        })
        .contextMenu {
            Button("Paste") {
                if viewModel.select(id: item.id) {
                    actions.confirmSelection()
                }
            }
            Button("Copy as Plain Text") {
                actions.copyPlainText(item)
            }

            Divider()

            Button(item.pinned ? "Unpin" : "Pin") {
                actions.togglePin(item)
            }
            Button(item.displayTitle == nil ? "Name…" : "Rename…") {
                actions.beginRename(item)
            }
            if item.pinned, viewModel.canReorderPinned {
                Button("Move Up") {
                    actions.movePinned(item, -1)
                }
                Button("Move Down") {
                    actions.movePinned(item, 1)
                }
            }
            if let revealURL = revealTargetURL(for: item) {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                }
            }

            Divider()

            Button("Delete", role: .destructive) {
                actions.deleteItem(item)
            }
        }
    }

    private func rowText(for item: ClipItem) -> some View {
        HStack(spacing: 6) {
            if let title = item.displayTitle {
                Text(highlighted(title))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(1)
            }

            Text(highlightedPreview(for: item))
                .font(.system(size: 13))
                .foregroundStyle(item.displayTitle == nil ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            if item.displayTitle == nil, let detail = compactRowMetadata(for: item) {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private func compactRowMetadata(for item: ClipItem) -> String? {
        guard item.type.supportsVisualPreview else {
            return nil
        }
        var parts: [String] = []
        if let fileSize = item.fileSize, fileSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
        }
        if let source = item.sourceApp?.displayName {
            parts.append(source)
        }
        guard !parts.isEmpty else {
            return nil
        }
        return "· " + parts.joined(separator: " · ")
    }

    private func highlighted(_ source: String) -> AttributedString {
        var attributed = AttributedString(source)
        let keyword = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            return attributed
        }

        let highlight = PanelTheme.searchHighlight(for: colorScheme)
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart...].range(of: keyword, options: [.caseInsensitive]) {
            attributed[range].backgroundColor = highlight
            searchStart = range.upperBound
        }
        return attributed
    }

    private func highlightedPreview(for item: ClipItem) -> AttributedString {
        let keyword = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            return AttributedString(item.textPreview)
        }

        // If the truncated preview misses the match, show a snippet around the first hit.
        var source = item.textPreview
        if source.range(of: keyword, options: [.caseInsensitive]) == nil,
           let content = item.textContent,
           let matchRange = content.range(of: keyword, options: [.caseInsensitive]) {
            source = matchSnippet(around: matchRange, in: content)
        }

        return highlighted(source)
    }

    private func matchSnippet(around range: Range<String.Index>, in content: String) -> String {
        let contextStart = content.index(range.lowerBound, offsetBy: -20, limitedBy: content.startIndex)
            ?? content.startIndex
        var snippet = String(content[contextStart...].prefix(140))
            .replacingOccurrences(of: "\n", with: " ⏎ ")
        if contextStart > content.startIndex {
            snippet = "…" + snippet
        }
        return snippet
    }

    private func revealTargetURL(for item: ClipItem) -> URL? {
        switch item.type {
        case .file:
            return item.fileURLs.first
        case .image:
            return item.imagePath.flatMap { try? AppPaths.resolveRelativePath($0) }
        case .pdf:
            return item.binaryPath.flatMap { try? AppPaths.resolveRelativePath($0) }
        case .text:
            return nil
        }
    }

    // The leading glyph describes the content, not where it came from: the image
    // itself, a colour value's swatch, or a monochrome kind symbol. Source app
    // icons are opt-in (shown in full colour, like Maccy) and otherwise live in
    // the preview bubble.
    @ViewBuilder
    private func leadingView(for item: ClipItem, selected: Bool) -> some View {
        Group {
            if item.type.supportsVisualPreview, let image = viewModel.thumbnail(for: item) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFill()
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark
                                    ? Color.white.opacity(0.20)
                                    : Color.black.opacity(0.12),
                                lineWidth: 0.5
                            )
                    )
            } else if item.type == .text, let swatch = TextDetailContent.parsedSwatch(from: item.textPreview) {
                Circle()
                    .fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
                    .frame(width: 12, height: 12)
                    .overlay(
                        Circle()
                            .strokeBorder(Color.primary.opacity(0.22), lineWidth: 0.5)
                    )
            } else if viewModel.showSourceAppIcons,
                      let icon = AppIconCache.icon(forBundleIdentifier: item.sourceApp?.bundleIdentifier) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
            } else {
                Image(systemName: symbolName(for: item))
                    .font(.system(size: 13.5))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(selected ? Color.primary.opacity(0.88) : Color.secondary)
            }
        }
        .frame(width: Metrics.iconColumnWidth, height: Metrics.iconColumnWidth)
    }

    private func symbolName(for item: ClipItem) -> String {
        guard item.type == .text else {
            return symbolName(for: item.type)
        }
        if TextDetailContent.parsedLink(from: item.textPreview) != nil {
            return "link"
        }
        if TextDetailContent.looksLikeEmail(item.textPreview) {
            return "envelope"
        }
        // The preview flattens newlines, so sniff the head of the real content.
        if let content = item.textContent, TextDetailContent.looksLikeCode(String(content.prefix(400))) {
            return "chevron.left.forwardslash.chevron.right"
        }
        return "text.alignleft"
    }

    private func symbolName(for type: ClipType) -> String {
        switch type {
        case .text:
            return "text.alignleft"
        case .image:
            return "photo"
        case .pdf:
            return "doc.richtext"
        case .file:
            return "folder"
        }
    }

    @ViewBuilder
    private func shortcutLabel(index: Int, selected: Bool) -> some View {
        if index < 9 {
            Text("⌘\(index + 1)")
                .font(.system(size: 11, weight: selected ? .medium : .regular))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.primary.opacity(0.82) : Color.primary.opacity(0.45))
        }
    }

    private var searchHeader: some View {
        HStack(spacing: Metrics.iconTextSpacing) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: Metrics.iconColumnWidth)

            TextField("Search Clipboard", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    actions.confirmSelection()
                }

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.updateSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, Metrics.contentInset)
        .frame(height: Metrics.searchRowHeight)
        .contentShape(Rectangle())
        .onTapGesture {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
    }

    // Full-width glass pill tabs aligned with the panel's content inset, so the
    // header stays balanced left-to-right and matches the soft glass geometry.
    private var filterRow: some View {
        HStack(spacing: 2) {
            ForEach(ClipboardPanelViewModel.ItemFilter.allCases, id: \.self) { filter in
                let isSelected = viewModel.activeFilter == filter
                let isHovered = hoveredFilter == filter

                Button {
                    _ = viewModel.setFilter(filter)
                } label: {
                    Text(filter.title)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(
                                    isSelected
                                        ? PanelTheme.filterSelectionFill(for: colorScheme)
                                        : (isHovered ? PanelTheme.filterHoverFill(for: colorScheme) : .clear)
                                )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(
                                    isSelected ? PanelTheme.filterSelectionStroke(for: colorScheme) : .clear,
                                    lineWidth: 0.5
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hovering in
                    hoveredFilter = hovering ? filter : (hoveredFilter == filter ? nil : hoveredFilter)
                }
                .accessibilityLabel(filter.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(PanelTheme.filterTrackFill(for: colorScheme))
        )
        .padding(.horizontal, Metrics.contentInset)
        .padding(.bottom, 8)
        .frame(height: Metrics.filterRowHeight, alignment: .top)
        .overlay(alignment: .bottom) {
            hairline(elevated: isContentUnderHeader && !viewModel.items.isEmpty)
        }
    }

    private func hairline(elevated: Bool) -> some View {
        Rectangle()
            .fill(elevated ? Color(nsColor: .separatorColor) : PanelTheme.restingHairline(for: colorScheme))
            .frame(height: 0.5)
            .allowsHitTesting(false)
    }

    private var emptyState: some View {
        let searching = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let message = emptyStateMessage(searching: searching)

        return VStack(spacing: 6) {
            Image(systemName: message.symbol)
                .font(.system(size: 26))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tertiary)
                .padding(.bottom, 4)
            Text(message.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(message.body)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, Metrics.contentInset)
        // Centred in the space below the header; nudged up slightly so it sits at
        // the optical centre rather than looking like it is sliding off the bottom.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 12)
    }

    private func emptyStateMessage(searching: Bool) -> (symbol: String, title: String, body: String) {
        if searching {
            return ("magnifyingglass", "No Results", "Nothing matches “\(viewModel.searchText)”.")
        }
        switch viewModel.activeFilter {
        case .all:
            return ("doc.on.clipboard", "No Clips Yet", "Copy text or an image, then press \(viewModel.hotkeyDisplayName).")
        case .pinned:
            return ("pin", "No Pinned Clips", "Press ⌘P on a clip to keep it here.")
        case .text:
            return ("text.alignleft", "No Text Clips", "Try another filter.")
        case .image:
            return ("photo", "No Images", "Try another filter.")
        }
    }

    @ViewBuilder
    private func detailPane(for item: ClipItem) -> some View {
        if item.type.supportsVisualPreview {
            imagePreviewBubble(for: item)
        } else {
            textDetailBubble(for: item)
        }
    }

    private func textDetailBubble(for item: ClipItem) -> some View {
        // Derived once per item and memoized: trimming, code detection, and link
        // parsing over large clips are too heavy to redo on every body evaluation.
        let content = detailContentCache.content(for: item)
        let swatchColor = content.swatch.map {
            Color(red: $0.red, green: $0.green, blue: $0.blue)
        }

        return bubbleContainer {
            VStack(alignment: .leading, spacing: 8) {
                if let title = item.displayTitle {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                if let swatchColor {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(swatchColor)
                        .frame(width: 44, height: 26)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5)
                        )
                }

                if content.isLong {
                    LongTextPreviewView(
                        itemID: item.id,
                        text: content.title,
                        usesMonospacedFont: content.usesMonospacedFont,
                        linkURL: content.linkURL
                    )
                    .frame(maxWidth: .infinity)
                    .frame(height: 360)
                } else {
                    detailTextView(
                        content: content.title,
                        usesMonospacedFont: content.usesMonospacedFont,
                        linkURL: content.linkURL
                    )
                }

                metadataLine(for: item, text: detailSubtitle(for: item, content: content))
            }
        }
    }

    @ViewBuilder
    private func detailTextView(content: String, usesMonospacedFont: Bool, linkURL: URL?) -> some View {
        Group {
            if let linkURL {
                Link(destination: linkURL) {
                    Text(content)
                        .font(.system(size: 13))
                        .foregroundStyle(Color(nsColor: .linkColor))
                        .multilineTextAlignment(.leading)
                }
            } else {
                Text(content)
                    .font(usesMonospacedFont
                        ? .system(size: 12, design: .monospaced)
                        : .system(size: 13))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .textSelection(.enabled)
                    .lineSpacing(2)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func imagePreviewBubble(for item: ClipItem) -> some View {
        let previewImage = viewModel.previewImage(for: item)
        let previewSize = imagePreviewSize(for: item, image: previewImage)

        return bubbleContainer(contentWidth: previewSize.width) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if let image = previewImage {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .frame(width: previewSize.width, height: previewSize.height)

                metadataLine(for: item, text: imageSubtitle(for: item))
            }
        }
    }

    // The bubble is where the source app is shown in colour, next to its name.
    private func metadataLine(for item: ClipItem, text: String) -> some View {
        HStack(spacing: 5) {
            if let icon = AppIconCache.icon(forBundleIdentifier: item.sourceApp?.bundleIdentifier) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 14, height: 14)
            } else {
                Image(systemName: symbolName(for: item.type))
                    .font(.system(size: 10))
            }
            Text(text)
                .font(.system(size: 11))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(.secondary)
    }

    private func imageSubtitle(for item: ClipItem) -> String {
        var parts: [String] = []
        if let width = item.imageWidth, let height = item.imageHeight {
            parts.append("\(width)×\(height)")
        }
        if let fileSize = item.fileSize, fileSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
        }
        if let source = item.sourceApp?.displayName {
            parts.append(source)
        }
        parts.append(item.createdAt.formatted(date: .omitted, time: .shortened))
        return parts.joined(separator: " · ")
    }

    private func bubbleContainer<Content: View>(
        contentWidth: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(.horizontal, Self.bubblePadding)
            .padding(.vertical, 12)
            .frame(width: contentWidth.map { $0 + Self.bubblePadding * 2 }, alignment: .leading)
            .frame(maxWidth: contentWidth == nil ? Metrics.detailWidth - 12 : nil, alignment: .leading)
            .panelSurface()
    }

    private static let bubblePadding: CGFloat = 14

    private func detailSubtitle(for item: ClipItem, content: TextDetailContent) -> String {
        var parts = [typeLabel(for: item.type)]
        if let charCount = content.charCount {
            parts.append("\(charCount) chars")
        }
        if content.isTruncated {
            parts.append("preview truncated")
        }
        if let source = item.sourceApp?.displayName {
            parts.append(source)
        }
        parts.append(item.createdAt.formatted(date: .omitted, time: .shortened))
        return parts.joined(separator: " · ")
    }

    private func typeLabel(for type: ClipType) -> String {
        switch type {
        case .text:
            return "Text"
        case .image:
            return "Image"
        case .pdf:
            return "PDF"
        case .file:
            return "File"
        }
    }

    private func imagePreviewSize(for item: ClipItem, image: NSImage?) -> CGSize {
        let sourceSize: CGSize
        if let image {
            sourceSize = image.size
        } else if let w = item.imageWidth, let h = item.imageHeight, w > 0, h > 0 {
            sourceSize = CGSize(width: w, height: h)
        } else {
            return CGSize(width: maxImagePreviewWidth, height: 220)
        }

        let fitted = fittedSize(
            source: sourceSize,
            maxSize: CGSize(width: maxImagePreviewWidth, height: maxImagePreviewHeight)
        )

        return CGSize(
            width: max(110, fitted.width),
            height: max(120, fitted.height)
        )
    }

    private func fittedSize(source: CGSize, maxSize: CGSize) -> CGSize {
        guard source.width > 0, source.height > 0 else {
            return maxSize
        }

        let widthScale = maxSize.width / source.width
        let heightScale = maxSize.height / source.height
        let scale = min(widthScale, heightScale, 1)

        return CGSize(
            width: floor(source.width * scale),
            height: floor(source.height * scale)
        )
    }

    private var maxImagePreviewWidth: CGFloat {
        Metrics.detailWidth - 12 - Self.bubblePadding * 2
    }

    private var maxImagePreviewHeight: CGFloat {
        380
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { viewModel.searchText },
            set: { value in
                if !viewModel.isSearchMode {
                    viewModel.enterSearchMode()
                }
                viewModel.updateSearchText(value)
            }
        )
    }

    private func handlePointerActive(at point: CGPoint, itemID: UUID) {
        guard pointerInteractionPolicy.shouldHandlePointer(at: point) else {
            return
        }
        guard hoveredItemID != itemID else {
            return
        }
        guard viewModel.select(id: itemID) else {
            return
        }

        hoveredItemID = itemID
        schedulePreview(for: itemID, requireHoverMatch: true)
    }

    private func showPreviewImmediately(for itemID: UUID) {
        cancelPendingPreviewTask()
        _ = viewModel.selectAndShowPreview(id: itemID)
    }

    private func handlePointerExit(itemID: UUID) {
        guard hoveredItemID == itemID else {
            return
        }

        hoveredItemID = nil
        // Once shown, the preview stays so the pointer can move into it.
        // Only cancel a delayed preview that belongs to the exiting row.
        cancelPendingPreviewTask(for: itemID)
    }

    private func schedulePreview(
        for itemID: UUID,
        requireHoverMatch: Bool,
        requireExistingPreview: Bool = false,
        delayNanoseconds: UInt64 = Self.previewHoverDelayNanoseconds
    ) {
        cancelPendingPreviewTask()
        previewGeneration &+= 1
        let generation = previewGeneration
        pendingPreviewItemID = itemID

        pendingPreviewTask = Task { @MainActor in
            defer {
                if previewGeneration == generation {
                    pendingPreviewTask = nil
                    pendingPreviewItemID = nil
                }
            }

            do {
                try await Task.sleep(nanoseconds: delayNanoseconds)
            } catch {
                return
            }

            guard !Task.isCancelled,
                  previewGeneration == generation,
                  pendingPreviewItemID == itemID else {
                return
            }
            if requireExistingPreview, viewModel.previewedItemID == nil {
                return
            }
            if requireHoverMatch {
                guard hoveredItemID == itemID,
                      pointerInteractionPolicy.canPresentPreview else {
                    return
                }
            } else {
                guard viewModel.selectedItem?.id == itemID else {
                    return
                }
            }

            viewModel.showPreview(for: itemID)
        }
    }

    private func clearPreviewState() {
        hoveredItemID = nil
        cancelPendingPreviewTask()
        viewModel.clearPreview()
    }

    private func cancelPendingPreviewTask(for itemID: UUID? = nil) {
        if let itemID, pendingPreviewItemID != itemID {
            return
        }

        previewGeneration &+= 1
        pendingPreviewTask?.cancel()
        pendingPreviewTask = nil
        pendingPreviewItemID = nil
    }

    private func isHistoryListScrollNotification(_ notification: Notification) -> Bool {
        guard let scrollView = notification.object as? NSScrollView,
              let panel = scrollView.window as? ClipboardPanel,
              let contentView = panel.contentView else {
            return false
        }

        return ScrollEventPolicy.isHistoryListScrollView(
            scrollFrame: scrollView.convert(scrollView.bounds, to: nil),
            contentFrame: contentView.convert(contentView.bounds, to: nil),
            isPanelExpanded: viewModel.previewedItemID != nil,
            detailOnLeadingSide: viewModel.panelDetailSide == .leading
        )
    }

    private func installScrollEventMonitorIfNeeded() {
        guard scrollEventMonitor == nil else {
            return
        }

        scrollEventMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            guard event.window is ClipboardPanel else {
                return event
            }
            guard shouldAllowScroll(event) else {
                return nil
            }
            return event
        }
    }

    private func removeScrollEventMonitor() {
        guard let scrollEventMonitor else {
            return
        }
        NSEvent.removeMonitor(scrollEventMonitor)
        self.scrollEventMonitor = nil
    }

    private func shouldAllowScroll(_ event: NSEvent) -> Bool {
        ScrollEventPolicy.shouldAllowScroll(
            scrollingDeltaX: event.scrollingDeltaX,
            scrollingDeltaY: event.scrollingDeltaY,
            phase: event.phase,
            momentumPhase: event.momentumPhase
        )
    }

    private func handleKeyboardNavigationSelectionChange(scrollProxy: ScrollViewProxy) {
        let shouldKeepPreviewOpen = viewModel.previewedItemID != nil
        pointerInteractionPolicy.suppressUntilPointerMoves()
        hoveredItemID = nil
        cancelPendingPreviewTask()

        guard let selectedItem = viewModel.selectedItem else {
            viewModel.clearPreview()
            return
        }
        let selectedItemID = selectedItem.id

        withAnimation(.easeInOut(duration: Self.keyboardScrollAnimationDuration)) {
            scrollProxy.scrollTo(selectedItemID, anchor: .center)
        }

        guard !viewModel.isSearchFieldFocused else {
            viewModel.clearPreview()
            return
        }
        if shouldKeepPreviewOpen && !selectedItem.type.supportsVisualPreview {
            viewModel.showPreview(for: selectedItemID)
        } else {
            schedulePreview(
                for: selectedItemID,
                requireHoverMatch: false,
                requireExistingPreview: shouldKeepPreviewOpen,
                delayNanoseconds: Self.previewKeyboardDelayNanoseconds
            )
        }
    }

    private func handlePresentationReset(scrollProxy: ScrollViewProxy) {
        pointerInteractionPolicy.reset()
        pointerInteractionPolicy.suppressUntilPointerMoves()
        hoveredItemID = nil
        cancelPendingPreviewTask()

        guard let firstItemID = viewModel.items.first?.id else {
            return
        }

        DispatchQueue.main.async {
            scrollProxy.scrollTo(firstItemID, anchor: .top)
        }
    }
}
