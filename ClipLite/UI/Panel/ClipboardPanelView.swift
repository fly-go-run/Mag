import AppKit
import SwiftUI

struct ClipboardPanelView: View {
    private static let listWidth: CGFloat = 360
    private static let panelHeight: CGFloat = 372
    private static let detailWidth: CGFloat = 380
    private static let totalWidth: CGFloat = listWidth + detailWidth + 8
    private static let previewHoverDelayNanoseconds: UInt64 = 400_000_000
    private static let keyboardScrollAnimationDuration = 0.12
    private static let hoverSuppressionAfterKeyboardNanoseconds: UInt64 = 220_000_000

    @ObservedObject var viewModel: ClipboardPanelViewModel
    let onConfirmSelection: () -> Void
    let onDeleteItem: (ClipItem) -> Void
    let onTogglePin: (ClipItem) -> Void
    let onCopyItemPlainText: (ClipItem) -> Void
    @FocusState private var isSearchFieldFocused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredItemID: UUID?
    @State private var pendingPreviewTask: Task<Void, Never>?
    @State private var pendingHoverSuppressionTask: Task<Void, Never>?
    @State private var isHoverSelectionSuppressed = false
    @State private var scrollEventMonitor: Any?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            panelSurface

            if let item = viewModel.previewedItem {
                detailPane(for: item)
                    .frame(width: Self.detailWidth, alignment: .leading)
                    .padding(.top, 22)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                Spacer()
                    .frame(width: Self.detailWidth)
            }
        }
        .frame(width: Self.totalWidth, height: Self.panelHeight, alignment: .leading)
        .animation(.easeInOut(duration: 0.14), value: viewModel.previewedItemID)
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
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { notification in
            // Only scrolling the history list invalidates hover state; scrolling
            // inside the detail bubble (right side) must not dismiss it.
            guard let scrollView = notification.object as? NSScrollView,
                  scrollView.window is ClipboardPanel else {
                return
            }

            let originXInWindow = scrollView.convert(scrollView.bounds.origin, to: nil).x
            if originXInWindow < Self.listWidth {
                clearPreviewState()
            }
        }
        .onAppear {
            installScrollEventMonitorIfNeeded()
        }
        .onDisappear {
            clearPreviewState()
            cancelHoverSuppressionTask()
            removeScrollEventMonitor()
            viewModel.setSearchFieldFocused(false)
        }
    }

    private var panelSurface: some View {
        ScrollViewReader { scrollProxy in
            VStack(spacing: 0) {
                if viewModel.items.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                                row(item: item, index: index)
                                    .id(item.id)
                            }
                        }
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                        .padding(.bottom, 2)
                    }
                }

                Divider()
                    .overlay(Color.primary.opacity(0.06))

                footer
            }
            .onChange(of: viewModel.keyboardNavigationTick) { _ in
                handleKeyboardNavigationSelectionChange(scrollProxy: scrollProxy)
            }
            .onChange(of: viewModel.presentationResetTick) { _ in
                handlePresentationReset(scrollProxy: scrollProxy)
            }
        }
        .frame(width: Self.listWidth, height: Self.panelHeight)
        .background(backgroundLayer)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(adaptive(Color.white.opacity(0.1), Color.black.opacity(0.14)), lineWidth: 1)
        )
        .shadow(color: adaptive(.black.opacity(0.22), .black.opacity(0.12)), radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private func row(item: ClipItem, index: Int) -> some View {
        let selected = viewModel.selectedIndex == index

        HStack(spacing: 9) {
            leadingView(for: item, selected: selected)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(highlightedPreview(for: item))
                    .font(.system(size: 12.5))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .multilineTextAlignment(.leading)

                Text(rowMetadataLine(for: item))
                    .font(.system(size: 10.5))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.75) : Color.secondary)
            }

            Spacer(minLength: 4)

            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.orange.opacity(0.8))
            }

            shortcutLabel(index: index, selected: selected)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(rowBackground(selected: selected, hovered: hoveredItemID == item.id))
        )
        .contentShape(Rectangle())
        .onTapGesture {
            _ = viewModel.select(index: index)
        }
        .onHover { isHovering in
            handleHover(isHovering: isHovering, itemID: item.id, index: index)
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            viewModel.select(index: index)
            onConfirmSelection()
        })
        .contextMenu {
            Button("Paste") {
                if viewModel.select(index: index) {
                    onConfirmSelection()
                }
            }
            Button("Copy as Plain Text") {
                onCopyItemPlainText(item)
            }

            Divider()

            Button(item.pinned ? "Unpin" : "Pin") {
                onTogglePin(item)
            }
            if let revealURL = revealTargetURL(for: item) {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([revealURL])
                }
            }

            Divider()

            Button("Delete", role: .destructive) {
                onDeleteItem(item)
            }
        }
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

        var attributed = AttributedString(source)
        var searchStart = attributed.startIndex
        while searchStart < attributed.endIndex,
              let range = attributed[searchStart...].range(of: keyword, options: [.caseInsensitive]) {
            attributed[range].backgroundColor = Color.yellow.opacity(0.4)
            attributed[range].font = .system(size: 12, weight: .bold)
            searchStart = range.upperBound
        }

        return attributed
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

    private func rowMetadataLine(for item: ClipItem) -> String {
        var parts: [String] = []

        if let sourceName = item.sourceApp?.displayName {
            parts.append(sourceName)
        }

        parts.append(item.createdAt.formatted(date: .omitted, time: .shortened))
        parts.append(typeLabel(for: item.type))

        if let fileSize = item.fileSize, fileSize > 0 {
            parts.append(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))
        } else if item.type == .file {
            let fileCount = item.fileURLs.count
            if fileCount > 1 {
                parts.append("\(fileCount) files")
            }
        }

        return parts.joined(separator: " · ")
    }

    private func rowBackground(selected: Bool, hovered: Bool) -> Color {
        if selected {
            return Color.accentColor
        }
        if hovered {
            return Color.primary.opacity(0.05)
        }
        return .clear
    }

    @ViewBuilder
    private func leadingView(for item: ClipItem, selected: Bool) -> some View {
        if item.type.supportsVisualPreview, let image = viewModel.thumbnail(for: item) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: 28, height: 28)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                )
        } else {
            Image(systemName: symbolName(for: item.type))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? Color.white.opacity(0.14) : Color.primary.opacity(0.05))
                )
        }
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
                .font(.system(size: 10, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary.opacity(0.65))
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    filterButton(title: "All", filter: .all)
                    filterButton(title: "Text", filter: .text)
                    filterButton(title: "Image", filter: .image)
                    filterButton(title: "PDF", filter: .pdf)
                    filterButton(title: "File", filter: .file)
                }

                Spacer(minLength: 8)

                searchBar
            }
            .padding(.horizontal, 9)
            .padding(.top, 7)
            .padding(.bottom, 5)

            hintBar
                .padding(.bottom, 5)
        }
        .background(Color.primary.opacity(0.035))
    }

    private var hintBar: some View {
        Text(hintText)
            .font(.system(size: 9.5))
            .foregroundStyle(Color.secondary.opacity(0.8))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var hintText: String {
        if viewModel.isSearchFieldFocused {
            return "↩ Paste  ·  ⌘1–9 Quick Paste  ·  ⎋ Exit"
        }
        if viewModel.previewedItemID != nil {
            return "Space Close Preview  ·  ↩ Paste  ·  ⎋ Close"
        }
        return "↩ Paste  ·  ⇧↩ Plain  ·  Space Preview  ·  ⌘P Pin  ·  ⌫ Delete"
    }

    @ViewBuilder
    private func filterButton(title: String, filter: ClipboardPanelViewModel.ItemFilter) -> some View {
        let isActive = viewModel.activeFilter == filter

        Text(title)
            .font(.system(size: 11, weight: isActive ? .semibold : .regular))
            .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(
                Capsule(style: .continuous)
                    .fill(isActive ? Color.accentColor.opacity(0.14) : Color.clear)
            )
            .contentShape(Capsule(style: .continuous))
            .onTapGesture {
                viewModel.setFilter(filter)
            }
    }

    private var emptyState: some View {
        let searching = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let filtering = viewModel.activeFilter != .all

        return VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(Color.secondary.opacity(0.7))
            Text(searching ? "No Results" : (filtering ? "No Items of This Type" : "No Clipboard History"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.primary)
            Text(
                searching
                    ? "Nothing in history matches \"\(viewModel.searchText)\""
                    : (filtering
                        ? "Try another filter or copy something new"
                        : "Copy text, PDF, file, or image, then press \(viewModel.hotkeyDisplayName)")
            )
            .font(.system(size: 12))
            .foregroundStyle(Color.secondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var backgroundLayer: some View {
        ZStack {
            VisualEffectView(material: colorScheme == .dark ? .hudWindow : .popover, blendingMode: .behindWindow)
            (colorScheme == .dark ? Color.black.opacity(0.18) : Color.white.opacity(0.35))
        }
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? Color.accentColor : Color.secondary)

            TextField("Search", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    onConfirmSelection()
                }
                .frame(width: 88)

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.updateSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(isSearchFieldFocused ? Color.accentColor.opacity(0.55) : Color.clear, lineWidth: 1)
        )
        .contentShape(Capsule(style: .continuous))
        .onTapGesture {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .animation(.easeInOut(duration: 0.15), value: isSearchFieldFocused)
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
        let content = detailTitle(for: item)
        let swatchColor = parsedSwatchColor(from: content)
        let linkURL = parsedLink(from: content)

        return bubbleContainer {
            VStack(alignment: .leading, spacing: 7) {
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

                if isLongContent(content) {
                    ScrollView {
                        detailTextView(content: content, linkURL: linkURL)
                    }
                    .frame(height: 250)
                } else {
                    detailTextView(content: content, linkURL: linkURL)
                }

                HStack(spacing: 4) {
                    Image(systemName: symbolName(for: item.type))
                        .font(.system(size: 9.5, weight: .medium))
                    Text(detailSubtitle(for: item))
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(Color.secondary)
            }
        }
    }

    private func isLongContent(_ content: String) -> Bool {
        content.count > 280 || content.filter { $0 == "\n" }.count > 9
    }

    @ViewBuilder
    private func detailTextView(content: String, linkURL: URL?) -> some View {
        Group {
            if let linkURL {
                Link(destination: linkURL) {
                    Text(content)
                        .font(.system(size: 13))
                        .underline()
                        .foregroundStyle(Color.accentColor)
                        .multilineTextAlignment(.leading)
                }
            } else {
                Text(content)
                    .font(looksLikeCode(content)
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

    private func parsedLink(from content: String) -> URL? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace),
              trimmed.lowercased().hasPrefix("http://") || trimmed.lowercased().hasPrefix("https://"),
              let url = URL(string: trimmed) else {
            return nil
        }
        return url
    }

    private func parsedSwatchColor(from content: String) -> Color? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("#") else {
            return nil
        }

        let hex = String(trimmed.dropFirst())
        guard hex.count == 6 || hex.count == 3 || hex.count == 8,
              hex.allSatisfy(\.isHexDigit) else {
            return nil
        }

        var normalized = hex
        if normalized.count == 3 {
            normalized = normalized.map { "\($0)\($0)" }.joined()
        }
        if normalized.count == 8 {
            normalized = String(normalized.prefix(6))
        }

        var value: UInt64 = 0
        guard Scanner(string: normalized).scanHexInt64(&value) else {
            return nil
        }

        return Color(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private func looksLikeCode(_ content: String) -> Bool {
        guard content.contains("\n") else {
            return false
        }

        let markers = ["{", "};", "()", "=>", "</", "#!/", "func ", "def ", "import ", "class ", "let ", "var ", "const ", "$ ", "if ", "return "]
        return markers.contains { content.contains($0) }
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

                HStack(spacing: 4) {
                    Image(systemName: symbolName(for: item.type))
                        .font(.system(size: 9.5, weight: .medium))
                    Text(imageSubtitle(for: item))
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(Color.secondary)
            }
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
            .background(
                ZStack {
                    VisualEffectView(material: .popover, blendingMode: .behindWindow)
                    (colorScheme == .dark ? Color.black.opacity(0.14) : Color.white.opacity(0.4))
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 1)
            )
            .shadow(color: .black.opacity(colorScheme == .dark ? 0.3 : 0.14), radius: 14, x: 0, y: 5)
    }

    private func detailTitle(for item: ClipItem) -> String {
        if item.type == .file {
            let filePaths = item.fileURLs.map(\.path)
            if !filePaths.isEmpty {
                return filePaths.joined(separator: "\n")
            }
        }

        if let textContent = item.textContent?.trimmingCharacters(in: .whitespacesAndNewlines),
           !textContent.isEmpty {
            return textContent
        }
        return item.textPreview
    }

    private func detailSubtitle(for item: ClipItem) -> String {
        var parts = [typeLabel(for: item.type)]
        if let content = item.textContent, item.type == .text {
            parts.append("\(content.count) chars")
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
        268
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

    private func handleHover(isHovering: Bool, itemID: UUID, index: Int) {
        if isHovering {
            guard !isHoverSelectionSuppressed else {
                return
            }
            hoveredItemID = itemID
            _ = viewModel.select(index: index)
            schedulePreview(for: itemID, requireHoverMatch: true)
            return
        }

        if hoveredItemID == itemID {
            hoveredItemID = nil
        }

        // Once shown, the preview stays (so the pointer can move into it to
        // scroll or select text). Hovering another row replaces it; Esc,
        // Space, or closing the panel dismisses it.
        cancelPendingPreviewTask()
    }

    private func schedulePreview(for itemID: UUID, requireHoverMatch: Bool) {
        cancelPendingPreviewTask()
        pendingPreviewTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: Self.previewHoverDelayNanoseconds)
            } catch {
                return
            }

            guard !Task.isCancelled else {
                return
            }
            if requireHoverMatch, hoveredItemID != itemID {
                return
            }
            viewModel.showPreview(for: itemID)
        }
    }

    private func clearPreviewState() {
        hoveredItemID = nil
        cancelPendingPreviewTask()
        viewModel.clearPreview()
    }

    private func cancelPendingPreviewTask() {
        pendingPreviewTask?.cancel()
        pendingPreviewTask = nil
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

    private func cancelHoverSuppressionTask() {
        pendingHoverSuppressionTask?.cancel()
        pendingHoverSuppressionTask = nil
        isHoverSelectionSuppressed = false
    }

    private func suppressHoverSelectionAfterKeyboardNavigation() {
        pendingHoverSuppressionTask?.cancel()
        pendingHoverSuppressionTask = nil
        isHoverSelectionSuppressed = true

        pendingHoverSuppressionTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: Self.hoverSuppressionAfterKeyboardNanoseconds)
            } catch {
                return
            }

            guard !Task.isCancelled else {
                return
            }
            isHoverSelectionSuppressed = false
            pendingHoverSuppressionTask = nil
        }
    }

    private func handleKeyboardNavigationSelectionChange(scrollProxy: ScrollViewProxy) {
        suppressHoverSelectionAfterKeyboardNavigation()
        hoveredItemID = nil
        cancelPendingPreviewTask()
        viewModel.clearPreview()

        guard let selectedItemID = viewModel.selectedItem?.id else {
            return
        }

        withAnimation(.easeInOut(duration: Self.keyboardScrollAnimationDuration)) {
            scrollProxy.scrollTo(selectedItemID, anchor: .center)
        }

        guard !viewModel.isSearchFieldFocused else {
            return
        }
        schedulePreview(for: selectedItemID, requireHoverMatch: false)
    }

    private func handlePresentationReset(scrollProxy: ScrollViewProxy) {
        cancelHoverSuppressionTask()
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

private struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}
