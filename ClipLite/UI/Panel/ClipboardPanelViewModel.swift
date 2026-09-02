import AppKit
import Combine
import Foundation

enum PanelDetailSide: Equatable {
    case leading
    case trailing
}

@MainActor
final class ClipboardPanelViewModel: ObservableObject {
    enum ItemFilter: String, CaseIterable {
        case all
        case text
        case image
        case pdf

        func matches(_ item: ClipItem) -> Bool {
            switch self {
            case .all:
                return true
            case .text:
                return item.type == .text
            case .image:
                return item.type == .image
            case .pdf:
                return item.type == .pdf
            }
        }
    }

    @Published private(set) var items: [ClipItem] = []
    @Published private(set) var totalItemCount = 0
    @Published private(set) var selectedIndex: Int?
    @Published private(set) var previewedItemID: UUID?
    @Published private(set) var thumbnailCache: [UUID: NSImage] = [:]
    @Published private(set) var previewCache: [UUID: NSImage] = [:]
    @Published private(set) var isSearchMode = false
    @Published private(set) var searchText = ""
    @Published private(set) var searchFocusTick = 0
    @Published private(set) var isSearchFieldFocused = false
    @Published private(set) var keyboardNavigationTick = 0
    @Published private(set) var presentationResetTick = 0
    @Published private(set) var panelDismissalTick = 0
    @Published private(set) var activeFilter: ItemFilter = .all
    @Published private(set) var hotkeyDisplayName = AppSettings.default.hotkeyPreset.displayName
    @Published private(set) var panelStyle: PanelStyle = .glass
    @Published private(set) var panelDetailSide: PanelDetailSide = .trailing

    // Injected by the coordinator; runs a full-history search off the main thread.
    var searchExecutor: ((String, @escaping @Sendable ([ClipItem]) -> Void) -> Void)?

    // Full-resolution previews are heavy; keep only a handful resident.
    private static let maxPreviewCacheEntries = 12
    private static let maxThumbnailCacheEntries = 300
    // The bubble displays at most ~380pt; decode at 2x that so Retina stays crisp
    // without handing the main thread a full-resolution bitmap.
    private nonisolated static let previewMaxPixelSize: CGFloat = 800
    // Matches ThumbnailGenerator's output size; also caps the fallback path where
    // an item without a thumbnail file decodes its full-size source.
    private nonisolated static let thumbnailMaxPixelSize: CGFloat = 280
    // Loaded thumbnails are staged and published together so a burst of disk loads
    // during scrolling causes one view invalidation instead of one per image.
    private static let thumbnailFlushDelayNanoseconds: UInt64 = 80_000_000

    private var allItems: [ClipItem] = []
    private var searchGeneration = 0
    private var loadingThumbnailIDs: Set<UUID> = []
    private var loadingPreviewIDs: Set<UUID> = []
    private var pendingThumbnails: [UUID: NSImage] = [:]
    private var isThumbnailFlushScheduled = false
    private var previewCacheOrder: [UUID] = []
    private var thumbnailCacheOrder: [UUID] = []
    private let thumbnailLoadQueue = DispatchQueue(
        label: "com.cliplite.panel.thumbnail-loader",
        qos: .userInitiated
    )
    private let previewLoadQueue = DispatchQueue(
        label: "com.cliplite.panel.preview-loader",
        qos: .userInteractive
    )

    var selectedItem: ClipItem? {
        guard let selectedIndex, items.indices.contains(selectedIndex) else {
            return nil
        }
        return items[selectedIndex]
    }

    var previewedItem: ClipItem? {
        guard let previewedItemID else {
            return nil
        }
        return items.first(where: { $0.id == previewedItemID })
    }

    func setItems(_ newItems: [ClipItem]) {
        allItems = newItems
        totalItemCount = newItems.count
        trimCachesForCurrentItems()
        applyFilter(keepCurrentSelection: true)
    }

    func upsertItem(_ item: ClipItem, limit: Int? = nil) {
        allItems.removeAll { $0.id == item.id }
        // New and bumped items go to the top of their block; pinned items stay above.
        let insertIndex = item.pinned
            ? 0
            : (allItems.firstIndex { !$0.pinned } ?? allItems.count)
        allItems.insert(item, at: insertIndex)

        if let limit, allItems.count > limit {
            allItems.removeLast(allItems.count - limit)
            trimCachesForCurrentItems()
        }

        totalItemCount = allItems.count
        applyFilter(keepCurrentSelection: true)
    }

    func updatePinned(id: UUID, pinned: Bool) {
        guard let index = allItems.firstIndex(where: { $0.id == id }) else {
            return
        }

        let updated = allItems[index].withPinned(pinned)
        allItems.remove(at: index)

        if pinned {
            allItems.insert(updated, at: 0)
        } else {
            let unpinnedStart = allItems.firstIndex { !$0.pinned } ?? allItems.count
            let insertIndex = allItems[unpinnedStart...].firstIndex {
                $0.createdAt < updated.createdAt
            } ?? allItems.count
            allItems.insert(updated, at: insertIndex)
        }

        applyFilter(keepCurrentSelection: true)
    }

    func removeItem(id: UUID) {
        let previousSelectedIndex = selectedIndex
        allItems.removeAll { $0.id == id }
        totalItemCount = allItems.count
        trimCachesForCurrentItems()
        applyFilter(keepCurrentSelection: false)

        if let previousSelectedIndex, !items.isEmpty {
            selectedIndex = min(previousSelectedIndex, items.count - 1)
        }
    }

    func removeAllItems() {
        allItems = []
        items = []
        totalItemCount = 0
        selectedIndex = nil
        previewedItemID = nil
        thumbnailCache = [:]
        previewCache = [:]
        thumbnailCacheOrder = []
        previewCacheOrder = []
        loadingThumbnailIDs = []
        loadingPreviewIDs = []
        pendingThumbnails = [:]
    }

    func selectFirstItem() {
        selectedIndex = items.isEmpty ? nil : 0
    }

    func moveSelectionUp() {
        guard let selectedIndex else {
            self.selectedIndex = items.isEmpty ? nil : 0
            return
        }
        self.selectedIndex = max(0, selectedIndex - 1)
    }

    func moveSelectionDown() {
        guard !items.isEmpty else {
            selectedIndex = nil
            return
        }
        guard let selectedIndex else {
            self.selectedIndex = 0
            return
        }
        self.selectedIndex = min(items.count - 1, selectedIndex + 1)
    }

    func moveSelectionToStart() {
        selectedIndex = items.isEmpty ? nil : 0
    }

    func moveSelectionToEnd() {
        selectedIndex = items.isEmpty ? nil : items.count - 1
    }

    func moveSelection(by delta: Int) {
        guard !items.isEmpty else {
            selectedIndex = nil
            return
        }

        let current = selectedIndex ?? 0
        selectedIndex = min(max(0, current + delta), items.count - 1)
    }

    @discardableResult
    func select(index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        guard selectedIndex != index else { return true }
        selectedIndex = index
        return true
    }

    @discardableResult
    func select(id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        return select(index: index)
    }

    @discardableResult
    func selectAndShowPreview(id: UUID) -> Bool {
        guard select(id: id) else {
            return false
        }
        showPreview(for: id)
        return true
    }

    func showPreview(for itemID: UUID) {
        guard items.contains(where: { $0.id == itemID }) else {
            return
        }
        guard previewedItemID != itemID else {
            return
        }
        previewedItemID = itemID
    }

    func clearPreview() {
        guard previewedItemID != nil else {
            return
        }
        previewedItemID = nil
    }

    @discardableResult
    func togglePreviewForSelectedItem() -> Bool {
        guard let selectedItem else {
            return false
        }

        if previewedItemID == selectedItem.id {
            previewedItemID = nil
        } else {
            previewedItemID = selectedItem.id
        }
        return true
    }

    func setSearchFieldFocused(_ focused: Bool) {
        isSearchFieldFocused = focused
    }

    func notifyKeyboardNavigation() {
        keyboardNavigationTick &+= 1
    }

    func enterSearchMode() {
        guard !isSearchMode else {
            return
        }

        isSearchMode = true
        applyFilter(keepCurrentSelection: true)
    }

    func exitSearchMode() {
        guard isSearchMode || !searchText.isEmpty else {
            return
        }

        isSearchMode = false
        searchText = ""
        applyFilter(keepCurrentSelection: true)
    }

    func updateSearchText(_ rawValue: String) {
        if rawValue == searchText {
            return
        }

        searchText = rawValue
        applyFilter(keepCurrentSelection: false)
    }

    func activateSearch(withInitialText text: String) {
        enterSearchMode()
        updateSearchText(searchText + text)
        searchFocusTick &+= 1
    }

    @discardableResult
    func setFilter(_ filter: ItemFilter) -> Bool {
        guard filter != activeFilter else {
            return false
        }

        activeFilter = filter
        applyFilter(keepCurrentSelection: false)
        notifyPresentationReset()
        return true
    }

    func cycleFilter(forward: Bool) {
        let filters = ItemFilter.allCases
        guard let currentIndex = filters.firstIndex(of: activeFilter) else {
            _ = setFilter(.all)
            return
        }

        let offset = forward ? 1 : -1
        let nextIndex = (currentIndex + offset + filters.count) % filters.count
        _ = setFilter(filters[nextIndex])
    }

    func activateSearchFromShortcut() {
        enterSearchMode()
        searchFocusTick &+= 1
    }

    func prepareForPresentation() {
        exitSearchMode()
        clearPreview()
        selectFirstItem()
    }

    func notifyPresentationReset() {
        presentationResetTick &+= 1
    }

    func notifyPanelDismissed() {
        panelDismissalTick &+= 1
    }

    func updateHotkeyDisplayName(_ displayName: String) {
        hotkeyDisplayName = displayName
    }

    func updatePanelStyle(_ style: PanelStyle) {
        guard style != panelStyle else {
            return
        }
        panelStyle = style
    }

    func updatePanelDetailSide(_ side: PanelDetailSide) {
        guard side != panelDetailSide else {
            return
        }
        panelDetailSide = side
    }

    func thumbnail(for item: ClipItem) -> NSImage? {
        guard item.type.supportsVisualPreview else {
            return nil
        }

        if let cached = thumbnailCache[item.id] {
            touchCacheEntry(id: item.id, order: &thumbnailCacheOrder)
            return cached
        }

        loadThumbnailIfNeeded(for: item)
        return nil
    }

    func previewImage(for item: ClipItem) -> NSImage? {
        guard item.type.supportsVisualPreview else {
            return nil
        }

        if let cached = previewCache[item.id] {
            touchCacheEntry(id: item.id, order: &previewCacheOrder)
            return cached
        }

        loadPreviewIfNeeded(for: item)
        return thumbnailCache[item.id]
    }

    private func touchCacheEntry(id: UUID, order: inout [UUID]) {
        if let index = order.firstIndex(of: id) {
            order.remove(at: index)
        }
        order.append(id)
    }

    private func storeThumbnail(_ image: NSImage, for id: UUID) {
        thumbnailCache[id] = image
        touchCacheEntry(id: id, order: &thumbnailCacheOrder)
        while thumbnailCacheOrder.count > Self.maxThumbnailCacheEntries {
            let evicted = thumbnailCacheOrder.removeFirst()
            thumbnailCache.removeValue(forKey: evicted)
        }
    }

    private func storePreview(_ image: NSImage, for id: UUID) {
        previewCache[id] = image
        touchCacheEntry(id: id, order: &previewCacheOrder)
        while previewCacheOrder.count > Self.maxPreviewCacheEntries {
            let evicted = previewCacheOrder.removeFirst()
            previewCache.removeValue(forKey: evicted)
        }
    }

    private func applyFilter(keepCurrentSelection: Bool) {
        let keyword = searchText.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !keyword.isEmpty else {
            searchGeneration += 1
            presentItems(allItems.filter { activeFilter.matches($0) }, keepCurrentSelection: keepCurrentSelection)
            return
        }

        // Instant feedback from the in-memory window; the full-history DB search replaces it.
        presentItems(inMemoryMatches(keyword: keyword), keepCurrentSelection: keepCurrentSelection)

        guard let searchExecutor else {
            return
        }

        searchGeneration += 1
        let generation = searchGeneration
        searchExecutor(keyword) { [weak self] results in
            Task { @MainActor [weak self] in
                guard let self, self.searchGeneration == generation else { return }
                self.presentItems(
                    results.filter { self.activeFilter.matches($0) },
                    keepCurrentSelection: true
                )
            }
        }
    }

    private func inMemoryMatches(keyword: String) -> [ClipItem] {
        allItems.filter { item in
            guard activeFilter.matches(item) else {
                return false
            }

            if let textContent = item.textContent,
               textContent.localizedCaseInsensitiveContains(keyword) {
                return true
            }

            return item.textPreview.localizedCaseInsensitiveContains(keyword)
        }
    }

    private func presentItems(_ newItems: [ClipItem], keepCurrentSelection: Bool) {
        let selectedID: UUID? = keepCurrentSelection ? selectedItem?.id : nil
        items = newItems

        if let selectedID,
           let matchedIndex = items.firstIndex(where: { $0.id == selectedID }) {
            selectedIndex = matchedIndex
        } else {
            selectedIndex = items.isEmpty ? nil : 0
        }

        if let previewedItemID,
           !items.contains(where: { $0.id == previewedItemID }) {
            self.previewedItemID = nil
        }

        prefetchTopImageThumbnails()
    }

    private func prefetchTopImageThumbnails(maxCount: Int = 40) {
        var scheduled = 0
        for item in items where item.type.supportsVisualPreview {
            if thumbnailCache[item.id] != nil || loadingThumbnailIDs.contains(item.id) {
                continue
            }
            loadThumbnailIfNeeded(for: item)
            scheduled += 1
            if scheduled >= maxCount {
                break
            }
        }
    }

    private func trimCachesForCurrentItems() {
        let validIDs = Set(allItems.map(\.id))
        thumbnailCache = thumbnailCache.filter { validIDs.contains($0.key) }
        previewCache = previewCache.filter { validIDs.contains($0.key) }
        thumbnailCacheOrder = thumbnailCacheOrder.filter { validIDs.contains($0) }
        previewCacheOrder = previewCacheOrder.filter { validIDs.contains($0) }
        loadingThumbnailIDs = Set(loadingThumbnailIDs.filter { validIDs.contains($0) })
        loadingPreviewIDs = Set(loadingPreviewIDs.filter { validIDs.contains($0) })
        pendingThumbnails = pendingThumbnails.filter { validIDs.contains($0.key) }
    }

    private func loadThumbnailIfNeeded(for item: ClipItem) {
        guard item.type.supportsVisualPreview else { return }
        guard thumbnailCache[item.id] == nil else { return }
        guard !loadingThumbnailIDs.contains(item.id) else { return }
        guard let relativePath = item.thumbnailPath ?? item.previewSourcePath else { return }

        loadingThumbnailIDs.insert(item.id)

        let itemID = item.id
        thumbnailLoadQueue.async { [relativePath] in
            let image: NSImage?
            if let absoluteURL = try? AppPaths.resolveRelativePath(relativePath) {
                image = PreviewImageLoader.decodedImage(
                    contentsOf: absoluteURL,
                    maxPixelSize: Self.thumbnailMaxPixelSize
                )
            } else {
                image = nil
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let image else {
                    self.loadingThumbnailIDs.remove(itemID)
                    return
                }
                // Stays in loadingThumbnailIDs until the flush publishes it, so
                // interim body evaluations don't schedule a duplicate disk load.
                self.pendingThumbnails[itemID] = image
                self.scheduleThumbnailFlush()
            }
        }
    }

    private func scheduleThumbnailFlush() {
        guard !isThumbnailFlushScheduled else { return }
        isThumbnailFlushScheduled = true

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.thumbnailFlushDelayNanoseconds)
            self?.flushPendingThumbnails()
        }
    }

    private func flushPendingThumbnails() {
        isThumbnailFlushScheduled = false
        guard !pendingThumbnails.isEmpty else { return }

        let staged = pendingThumbnails
        pendingThumbnails = [:]
        for (itemID, image) in staged {
            loadingThumbnailIDs.remove(itemID)
            guard allItems.contains(where: { $0.id == itemID }) else { continue }
            storeThumbnail(image, for: itemID)
        }
    }

    private func loadPreviewIfNeeded(for item: ClipItem) {
        guard item.type.supportsVisualPreview else { return }
        guard previewCache[item.id] == nil else { return }
        guard !loadingPreviewIDs.contains(item.id) else { return }
        guard let relativePath = item.previewSourcePath ?? item.thumbnailPath else { return }

        loadingPreviewIDs.insert(item.id)

        let itemID = item.id
        previewLoadQueue.async { [relativePath] in
            let image: NSImage?
            if let absoluteURL = try? AppPaths.resolveRelativePath(relativePath) {
                image = PreviewImageLoader.decodedImage(
                    contentsOf: absoluteURL,
                    maxPixelSize: Self.previewMaxPixelSize
                )
            } else {
                image = nil
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                self.loadingPreviewIDs.remove(itemID)
                guard self.allItems.contains(where: { $0.id == itemID }) else { return }
                if let image {
                    self.storePreview(image, for: itemID)
                }
            }
        }
    }
}
