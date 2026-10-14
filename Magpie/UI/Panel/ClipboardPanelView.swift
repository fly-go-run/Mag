import AppKit
import SwiftUI

struct ClipboardPanelView: View {
    private static let listWidth: CGFloat = 360
    private static let panelHeight: CGFloat = 480
    private static let detailWidth: CGFloat = 380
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
    @State private var pendingPreviewTask: Task<Void, Never>?
    @State private var pendingPreviewItemID: UUID?
    @State private var previewGeneration: UInt64 = 0
    @State private var pointerInteractionPolicy = PointerInteractionPolicy()
    @State private var scrollEventMonitor: Any?
    @State private var isListScrolling = false
    @State private var detailContentCache = TextDetailContentCache()

    private var theme: PanelTheme {
        PanelTheme.resolve(style: viewModel.panelStyle, colorScheme: colorScheme)
    }

    private var detailTransitionEdge: Edge {
        viewModel.panelDetailSide == .leading ? .leading : .trailing
    }

    // The edge the list column is anchored to. The window and the SwiftUI content
    // change width on different turns of the run loop, so for a frame or two the
    // content can be wider or narrower than the hosting view. It must stay pinned
    // to this edge throughout — otherwise NSHostingView centres it and the list
    // slides sideways while the bubble is clipped at the window edge.
    private var anchorAlignment: Alignment {
        viewModel.panelDetailSide == .leading ? .topTrailing : .topLeading
    }

    var body: some View {
        // A clear base that always adopts the hosting view's size, with the real
        // content overlaid: an overlay never changes its base's size, so the root
        // can't outgrow the window and trigger centring, whatever width the content
        // currently has.
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: anchorAlignment) {
                HStack(alignment: .top, spacing: 8) {
                    if viewModel.panelDetailSide == .leading {
                        detailColumn
                    }

                    panelSurface

                    if viewModel.panelDetailSide == .trailing {
                        detailColumn
                    }
                }
                .frame(height: Self.panelHeight, alignment: .top)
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

    @ViewBuilder
    private var detailColumn: some View {
        if let item = viewModel.previewedItem {
            detailPane(for: item)
                .frame(
                    width: Self.detailWidth,
                    alignment: viewModel.panelDetailSide == .leading ? .trailing : .leading
                )
                .padding(.top, 22)
                .transition(.opacity.combined(with: .move(edge: detailTransitionEdge)))
        }
    }

    private var panelSurface: some View {
        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                searchHeader

                filterRow

                Divider()
                    .overlay(theme.divider)

                if viewModel.items.isEmpty {
                    emptyState
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 1) {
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
                        .padding(.horizontal, 5)
                        .padding(.top, 5)
                        .padding(.bottom, 10)
                    }
                    .frame(maxWidth: .infinity)
                    // Rows fade into the hint bar instead of being sliced by it.
                    .mask(
                        VStack(spacing: 0) {
                            Color.black
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 14)
                        }
                    )
                }

                Divider()
                    .overlay(theme.divider)

                hintBar
                    .padding(.vertical, 6)
            }
            .onChange(of: viewModel.keyboardNavigationTick) { _ in
                handleKeyboardNavigationSelectionChange(scrollProxy: scrollProxy)
            }
            .onChange(of: viewModel.presentationResetTick) { _ in
                handlePresentationReset(scrollProxy: scrollProxy)
            }
        }
        .frame(width: Self.listWidth, height: Self.panelHeight)
        .background(PanelSurfaceView(surface: theme.panelSurface))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(theme.panelBorder, lineWidth: 1)
        )
        .shadow(color: theme.panelShadow, radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private func row(item: ClipItem, index: Int) -> some View {
        let selected = viewModel.selectedItem?.id == item.id

        HStack(spacing: 9) {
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
                rowText(for: item, selected: selected)
            }

            Spacer(minLength: 4)

            // Inside the Pinned tab every row is pinned; the marker would be noise.
            if item.pinned, viewModel.activeFilter != .pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.pinAccent)
            }

            shortcutLabel(index: index, selected: selected)
        }
        // Constrain every row to the list viewport. This is intentionally before
        // padding so the outer row, including its insets, remains exactly as wide
        // as the ScrollView instead of adopting a long clip's ideal text width.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(rowBackground(selected: selected, hovered: hoveredItemID == item.id))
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

    private func rowText(for item: ClipItem, selected: Bool) -> some View {
        let textColor = selected ? theme.rowSelectedText : Color.primary

        return HStack(spacing: 7) {
            if let title = item.displayTitle {
                Text(highlighted(title, weight: .semibold))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(textColor)
                    .lineLimit(1)
                    .fixedSize()
            }

            Text(highlightedPreview(for: item))
                .font(.system(size: 13))
                .foregroundStyle(item.displayTitle == nil ? textColor : textColor.opacity(0.55))
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }

    private func highlighted(_ source: String, weight: Font.Weight = .semibold) -> AttributedString {
        var attributed = AttributedString(source)
        let keyword = viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty else {
            return attributed
        }

        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart...].range(of: keyword, options: [.caseInsensitive]) {
            attributed[range].backgroundColor = theme.searchHighlight
            attributed[range].font = .system(size: 13, weight: weight)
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

    private func rowBackground(selected: Bool, hovered: Bool) -> Color {
        if selected {
            return theme.rowSelectedFill
        }
        if hovered {
            return theme.rowHoverFill
        }
        return .clear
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
                    .frame(width: 24, height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                    )
            } else if item.type == .text, let swatch = TextDetailContent.parsedSwatch(from: item.textPreview) {
                Circle()
                    .fill(Color(red: swatch.red, green: swatch.green, blue: swatch.blue))
                    .frame(width: 11, height: 11)
                    .overlay(
                        Circle()
                            .stroke(Color.primary.opacity(0.18), lineWidth: 0.5)
                    )
            } else if viewModel.showSourceAppIcons,
                      let icon = AppIconCache.icon(forBundleIdentifier: item.sourceApp?.bundleIdentifier) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 16, height: 16)
            } else {
                Image(systemName: symbolName(for: item))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(selected ? theme.rowSelectedText.opacity(0.7) : Color.secondary)
            }
        }
        .frame(width: 24, height: 24)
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
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(selected ? theme.rowSelectedText.opacity(0.7) : Color.secondary.opacity(0.6))
        }
    }

    private var searchHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? theme.accent : Color.secondary)

            TextField("Search clipboard history", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    actions.confirmSelection()
                }

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.updateSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .contentShape(Rectangle())
        .onTapGesture {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
    }

    private var filterRow: some View {
        HStack(spacing: 2) {
            ForEach(ClipboardPanelViewModel.ItemFilter.allCases, id: \.self) { filter in
                filterButton(filter)
            }

            Spacer()
        }
        .padding(.horizontal, 9)
        .padding(.bottom, 8)
    }

    private struct Hint: Hashable {
        let key: String
        let label: String
    }

    private var hintBar: some View {
        HStack(spacing: 14) {
            ForEach(hints, id: \.self) { hint in
                HStack(spacing: 4) {
                    Text(hint.key)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.primary.opacity(0.65))
                    Text(hint.label)
                        .font(.system(size: 10))
                        .foregroundStyle(Color.secondary)
                }
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .center)
        .transaction { $0.animation = nil }
    }

    // Three or four hints for the current context, never a full manual.
    private var hints: [Hint] {
        if viewModel.isEditingTitle {
            return [Hint(key: "↩", label: "Save"), Hint(key: "esc", label: "Cancel")]
        }
        if viewModel.isSearchFieldFocused {
            return [Hint(key: "↩", label: "Paste"), Hint(key: "⌘1–9", label: "Quick paste"), Hint(key: "esc", label: "Clear")]
        }
        if viewModel.previewedItemID != nil {
            return [Hint(key: "space", label: "Close preview"), Hint(key: "↩", label: "Paste"), Hint(key: "esc", label: "Close")]
        }
        if viewModel.activeFilter == .pinned {
            return [Hint(key: "↩", label: "Paste"), Hint(key: "⌘R", label: "Rename"), Hint(key: "⌥⌘↑↓", label: "Reorder")]
        }
        return [
            Hint(key: "↩", label: "Paste"),
            Hint(key: "⇧↩", label: "Plain text"),
            Hint(key: "⌘P", label: "Pin"),
            Hint(key: "tab", label: "Filter"),
        ]
    }

    @ViewBuilder
    private func filterButton(_ filter: ClipboardPanelViewModel.ItemFilter) -> some View {
        let isActive = viewModel.activeFilter == filter

        HStack(spacing: 4) {
            Text(filter.title)
                .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? theme.accent : Color.secondary)

            if filter == .pinned, viewModel.pinnedItemCount > 0 {
                Text("\(viewModel.pinnedItemCount)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(theme.pinAccent)
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(isActive ? theme.accent.opacity(0.13) : Color.clear)
        )
        .contentShape(Capsule(style: .continuous))
        .onTapGesture {
            viewModel.setFilter(filter)
        }
    }

    private var emptyState: some View {
        let searching = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let message = emptyStateMessage(searching: searching)

        return VStack(spacing: 8) {
            Image(systemName: message.symbol)
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(message.symbol == "pin" ? theme.pinAccent : Color.secondary.opacity(0.7))
                .padding(.bottom, 2)
            Text(message.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.primary)
            Text(message.body)
            .font(.system(size: 11))
            .foregroundStyle(Color.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyStateMessage(searching: Bool) -> (symbol: String, title: String, body: String) {
        if searching {
            return ("magnifyingglass", "No results", "Nothing in history matches \"\(viewModel.searchText)\".")
        }
        switch viewModel.activeFilter {
        case .all:
            return ("doc.on.clipboard", "Nothing copied yet", "Copy some text or an image, then press \(viewModel.hotkeyDisplayName).")
        case .pinned:
            return ("pin", "Nothing pinned yet", "Press ⌘P on a clip you reuse. Pinned clips stay here and never expire.")
        case .text, .image:
            return ("line.3.horizontal.decrease", "Nothing of this type", "Try another filter or copy something new.")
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
            VStack(alignment: .leading, spacing: 7) {
                if let title = item.displayTitle {
                    Label(title, systemImage: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(theme.pinAccent)
                        .labelStyle(.titleAndIcon)
                }

                if let swatchColor {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(swatchColor)
                            .frame(width: 44, height: 26)
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(adaptive(Color.white.opacity(0.25), Color.black.opacity(0.18)), lineWidth: 1)
                            )
                        Text("Color")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(adaptive(Color.white.opacity(0.6), Color.black.opacity(0.5)))
                    }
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

                HStack(spacing: 5) {
                    metaLeadingIcon(for: item)
                    Text(detailSubtitle(for: item, content: content))
                        .font(.system(size: 11))
                }
                .foregroundStyle(Color.secondary)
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
                        .underline()
                        .foregroundStyle(theme.accent)
                        .multilineTextAlignment(.leading)
                }
            } else {
                Text(content)
                    .font(usesMonospacedFont
                        ? .system(size: 12, design: .monospaced)
                        : .system(size: 13))
                    .foregroundStyle(Color.primary)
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
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))

                    if let image = previewImage {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(5)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                    }
                }
                .frame(width: previewSize.width, height: previewSize.height)

                HStack(spacing: 5) {
                    metaLeadingIcon(for: item)
                    Text(imageSubtitle(for: item))
                        .font(.system(size: 11))
                }
                .foregroundStyle(Color.secondary)
            }
        }
    }

    // The bubble is where the source app is shown in colour, next to its name.
    @ViewBuilder
    private func metaLeadingIcon(for item: ClipItem) -> some View {
        if let icon = AppIconCache.icon(forBundleIdentifier: item.sourceApp?.bundleIdentifier) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 14, height: 14)
        } else {
            Image(systemName: symbolName(for: item.type))
                .font(.system(size: 10, weight: .medium))
        }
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
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(width: contentWidth.map { $0 + 28 }, alignment: .leading)
            .frame(maxWidth: contentWidth == nil ? Self.detailWidth - 12 : nil, alignment: .leading)
            .background(PanelSurfaceView(surface: theme.bubbleSurface))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(theme.bubbleBorder, lineWidth: 1)
            )
            .shadow(color: theme.bubbleShadow, radius: 14, x: 0, y: 5)
    }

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
        Self.detailWidth - 12 - 28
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

    private func adaptive(_ dark: Color, _ light: Color) -> Color {
        colorScheme == .dark ? dark : light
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

private struct BubblePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
