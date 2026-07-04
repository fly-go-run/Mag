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
    @State private var pendingPreviewDismissTask: Task<Void, Never>?
    @State private var pendingHoverSuppressionTask: Task<Void, Never>?
    @State private var isHoverSelectionSuppressed = false
    @State private var isHoveringDetail = false
    @State private var scrollEventMonitor: Any?

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            panelSurface

            if let item = viewModel.previewedItem {
                detailPane(for: item)
                    .frame(width: Self.detailWidth, alignment: .leading)
                    .padding(.top, 22)
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
                    .onHover { hovering in
                        isHoveringDetail = hovering
                        if hovering {
                            cancelPendingPreviewDismiss()
                        } else if hoveredItemID == nil {
                            schedulePreviewDismiss(for: item.id)
                        }
                    }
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
        .onReceive(NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification)) { _ in
            clearPreviewState()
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
                    .overlay(adaptive(Color.white.opacity(0.08), Color.black.opacity(0.08)))

                footer

                hintBar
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

        HStack(spacing: 8) {
            // Number label
            shortcutLabel(index: index, selected: selected)
                .frame(width: 26)

            // Icon/Thumbnail
            leadingView(for: item, selected: selected)

            // Content
            VStack(alignment: .leading, spacing: 2) {
                Text(highlightedPreview(for: item))
                    .font(.system(size: 12, weight: .regular))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white : adaptive(Color.white.opacity(0.9), Color.primary.opacity(0.88)))
                    .multilineTextAlignment(.leading)

                Text(rowMetadataLine(for: item))
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
                    .foregroundStyle(selected ? Color.white.opacity(0.72) : adaptive(Color.white.opacity(0.44), Color.black.opacity(0.48)))
            }

            Spacer()

            if item.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(selected ? Color.white.opacity(0.9) : Color.orange.opacity(0.85))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(selected ? Color.blue.opacity(0.85) : Color.clear)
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

    @ViewBuilder
    private func leadingView(for item: ClipItem, selected: Bool) -> some View {
        if item.type.supportsVisualPreview {
            let image = viewModel.thumbnail(for: item)
            let fallbackSymbol = item.type == .pdf ? "doc.fill" : "photo"

            Group {
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                } else {
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(selected ? Color.white.opacity(0.9) : adaptive(Color.white.opacity(0.6), Color.black.opacity(0.55)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 30, height: 30)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? adaptive(Color.white.opacity(0.15), Color.black.opacity(0.12)) : adaptive(Color.white.opacity(0.05), Color.black.opacity(0.06)))
            )
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        } else {
            Image(systemName: item.type == .file ? "doc.on.doc.fill" : "doc.text.fill")
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(selected ? Color.white.opacity(0.95) : adaptive(Color.white.opacity(0.7), Color.black.opacity(0.65)))
                .frame(width: 30, height: 30)
        }
    }

    @ViewBuilder
    private func shortcutLabel(index: Int, selected: Bool) -> some View {
        if index < 9 {
            Text("⌘\(index + 1)")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(selected ? Color.white.opacity(0.95) : adaptive(Color.white.opacity(0.4), Color.black.opacity(0.4)))
        } else {
            Color.clear
                .frame(width: 1, height: 1)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                filterButton(title: "All", filter: .all)
                filterButton(title: "Text", filter: .text)
                filterButton(title: "Image", filter: .image)
                filterButton(title: "PDF", filter: .pdf)
                filterButton(title: "File", filter: .file)
            }

            Spacer()

            searchBar
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(adaptive(Color.black.opacity(0.3), Color.black.opacity(0.04)))
    }

    private var hintBar: some View {
        Text(hintText)
            .font(.system(size: 9.5, weight: .medium))
            .foregroundStyle(adaptive(Color.white.opacity(0.38), Color.black.opacity(0.4)))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 3)
            .background(adaptive(Color.black.opacity(0.3), Color.black.opacity(0.04)))
    }

    private var hintText: String {
        if viewModel.isSearchFieldFocused {
            return "↩ Paste    ⇧↩ Plain Text    ⌘1–9 Quick Paste    ⎋ Exit Search"
        }
        if viewModel.previewedItemID != nil {
            return "Space Close Preview    ↩ Paste    ⌫ Delete    ⎋ Close"
        }
        return "↩ Paste    ⇧↩ Plain    ⌘↩ Copy    Space Preview    ⌘P Pin    ⌫ Delete    ⇥ Filter"
    }

    @ViewBuilder
    private func filterButton(title: String, filter: ClipboardPanelViewModel.ItemFilter) -> some View {
        let isActive = viewModel.activeFilter == filter

        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(isActive ? adaptive(Color.white, Color.blue.opacity(0.9)) : adaptive(Color.white.opacity(0.62), Color.black.opacity(0.63)))
            .padding(.horizontal, 5)
            .padding(.vertical, 3.5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? adaptive(Color.white.opacity(0.08), Color.blue.opacity(0.14)) : Color.clear)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                viewModel.setFilter(filter)
            }
    }

    private var emptyState: some View {
        let searching = !viewModel.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let filtering = viewModel.activeFilter != .all

        return VStack(spacing: 12) {
            Image(systemName: searching ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(adaptive(Color.white.opacity(0.5), Color.black.opacity(0.45)))
            Text(searching ? "No Results" : (filtering ? "No Items of This Type" : "No Clipboard History"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(adaptive(Color.white.opacity(0.85), Color.black.opacity(0.86)))
            Text(
                searching
                    ? "Nothing in history matches \"\(viewModel.searchText)\""
                    : (filtering
                        ? "Try another filter or copy something new"
                        : "Copy text, PDF, file, or image, then press \(viewModel.hotkeyDisplayName)")
            )
            .font(.system(size: 12.5))
            .foregroundStyle(adaptive(Color.white.opacity(0.55), Color.black.opacity(0.56)))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var backgroundLayer: some View {
        ZStack {
            VisualEffectView(material: colorScheme == .dark ? .hudWindow : .popover, blendingMode: .withinWindow)
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color.black.opacity(0.26), Color.black.opacity(0.45)]
                    : [Color.white.opacity(0.78), Color(red: 0.90, green: 0.93, blue: 0.98).opacity(0.8)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isSearchFieldFocused ? Color.blue : adaptive(Color.white.opacity(0.5), Color.black.opacity(0.5)))

            TextField("Search", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($isSearchFieldFocused)
                .onSubmit {
                    onConfirmSelection()
                }
                .frame(width: 92)

            if !viewModel.searchText.isEmpty {
                Button {
                    viewModel.updateSearchText("")
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(adaptive(Color.white.opacity(0.4), Color.black.opacity(0.35)))
                }
                .buttonStyle(.plain)
                .help("Clear search")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(adaptive(Color.black.opacity(0.4), Color.black.opacity(0.06)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(isSearchFieldFocused ? Color.blue.opacity(0.6) : adaptive(Color.white.opacity(0.15), Color.black.opacity(0.14)), lineWidth: 1.5)
        )
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onTapGesture {
            DispatchQueue.main.async {
                isSearchFieldFocused = true
            }
        }
        .animation(.easeInOut(duration: 0.2), value: isSearchFieldFocused)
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

                ScrollView {
                    Group {
                        if let linkURL {
                            Link(destination: linkURL) {
                                Text(content)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .underline()
                                    .foregroundStyle(Color.blue)
                                    .multilineTextAlignment(.leading)
                            }
                        } else {
                            Text(content)
                                .font(looksLikeCode(content)
                                    ? .system(size: 12.5, weight: .regular, design: .monospaced)
                                    : .system(size: 14, weight: .semibold))
                                .foregroundStyle(adaptive(Color.white, Color.black.opacity(0.88)))
                                .multilineTextAlignment(.leading)
                                .textSelection(.enabled)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 242, alignment: .top)

                Text(detailSubtitle(for: item))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(adaptive(Color.white.opacity(0.72), Color.black.opacity(0.58)))
            }
        }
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
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(adaptive(Color.black.opacity(0.28), Color.black.opacity(0.08)))

                    if let image = previewImage {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFit()
                            .padding(6)
                    } else {
                        ProgressView()
                            .controlSize(.small)
                            .tint(adaptive(.white.opacity(0.8), .black.opacity(0.45)))
                    }
                }
                .frame(width: previewSize.width, height: previewSize.height)
            }
        }
    }

    private func bubbleContainer<Content: View>(
        contentWidth: CGFloat? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        let bubbleTint = adaptive(
            Color(red: 0.18, green: 0.22, blue: 0.30).opacity(0.42),
            Color(red: 0.90, green: 0.94, blue: 0.99).opacity(0.84)
        )
        let bubbleStroke = adaptive(Color.white.opacity(0.16), Color.black.opacity(0.12))

        return HStack(spacing: 0) {
            ZStack {
                VisualEffectView(material: .popover, blendingMode: .withinWindow)
                BubblePointer().fill(bubbleTint)
            }
            .clipShape(BubblePointer())
            .frame(width: 12, height: 18)
            .overlay(
                BubblePointer()
                    .stroke(bubbleStroke, lineWidth: 1)
            )

            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .frame(width: contentWidth.map { $0 + 28 }, alignment: .leading)
                .frame(maxWidth: contentWidth == nil ? Self.detailWidth - 12 : nil, alignment: .leading)
                .background(
                    ZStack {
                        VisualEffectView(material: .popover, blendingMode: .withinWindow)
                        bubbleTint
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(bubbleStroke, lineWidth: 1)
                )
        }
        .shadow(color: adaptive(.black.opacity(0.18), .black.opacity(0.1)), radius: 6, x: 0, y: 2)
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
        "\(typeLabel(for: item.type)) • \(item.createdAt.formatted(date: .omitted, time: .shortened))"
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
            cancelPendingPreviewDismiss()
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

        cancelPendingPreviewTask()

        // Dismiss with a grace period so the pointer can travel into the
        // detail bubble, which is interactive (scroll/select/click links).
        if viewModel.previewedItemID == itemID {
            schedulePreviewDismiss(for: itemID)
        }
    }

    private func schedulePreviewDismiss(for itemID: UUID) {
        cancelPendingPreviewDismiss()
        pendingPreviewDismissTask = Task { @MainActor in
            do {
                try await Task.sleep(nanoseconds: 280_000_000)
            } catch {
                return
            }
            guard !Task.isCancelled else {
                return
            }
            if isHoveringDetail || hoveredItemID != nil {
                return
            }
            if viewModel.previewedItemID == itemID {
                viewModel.clearPreview()
            }
        }
    }

    private func cancelPendingPreviewDismiss() {
        pendingPreviewDismissTask?.cancel()
        pendingPreviewDismissTask = nil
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
        isHoveringDetail = false
        cancelPendingPreviewTask()
        cancelPendingPreviewDismiss()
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
