import Foundation
import XCTest
@testable import Magpie

@MainActor
final class ClipboardPanelViewModelTests: XCTestCase {
    func test_prepareForPresentation_ResetsSearchPreviewAndSelection() {
        let viewModel = ClipboardPanelViewModel()
        let items = [
            makeTextItem(text: "first"),
            makeTextItem(text: "second"),
            makeTextItem(text: "third")
        ]

        viewModel.setItems(items)
        XCTAssertTrue(viewModel.select(index: 2))
        viewModel.showPreview(for: items[2].id)
        viewModel.activateSearchFromShortcut()
        viewModel.updateSearchText("third")

        XCTAssertEqual(viewModel.selectedItem?.id, items[2].id)
        XCTAssertEqual(viewModel.previewedItemID, items[2].id)
        XCTAssertTrue(viewModel.isSearchMode)

        viewModel.prepareForPresentation()

        XCTAssertFalse(viewModel.isSearchMode)
        XCTAssertEqual(viewModel.searchText, "")
        XCTAssertNil(viewModel.previewedItemID)
        XCTAssertEqual(viewModel.selectedItem?.id, items[0].id)
    }

    func test_notifyPresentationReset_IncrementsTick() {
        let viewModel = ClipboardPanelViewModel()

        XCTAssertEqual(viewModel.presentationResetTick, 0)

        viewModel.notifyPresentationReset()
        XCTAssertEqual(viewModel.presentationResetTick, 1)

        viewModel.notifyPresentationReset()
        XCTAssertEqual(viewModel.presentationResetTick, 2)
    }

    func test_notifyPanelDismissed_IncrementsTick() {
        let viewModel = ClipboardPanelViewModel()

        XCTAssertEqual(viewModel.panelDismissalTick, 0)
        viewModel.notifyPanelDismissed()
        XCTAssertEqual(viewModel.panelDismissalTick, 1)
    }

    func test_selectAndShowPreview_UpdatesSelectionAndPreviewTogether() {
        let viewModel = ClipboardPanelViewModel()
        let items = [
            makeTextItem(text: "first"),
            makeTextItem(text: "second")
        ]
        viewModel.setItems(items)

        XCTAssertTrue(viewModel.selectAndShowPreview(id: items[1].id))
        XCTAssertEqual(viewModel.selectedItem?.id, items[1].id)
        XCTAssertEqual(viewModel.previewedItemID, items[1].id)
    }

    func test_activateSearchWithInitialText_EntersSearchAndFocusesField() {
        let viewModel = ClipboardPanelViewModel()
        let items = [
            makeTextItem(text: "alpha"),
            makeTextItem(text: "bravo")
        ]

        viewModel.setItems(items)
        viewModel.activateSearch(withInitialText: "b")

        XCTAssertTrue(viewModel.isSearchMode)
        XCTAssertEqual(viewModel.searchText, "b")
        XCTAssertEqual(viewModel.searchFocusTick, 1)
        XCTAssertEqual(viewModel.items.map(\.textPreview), ["bravo"])
    }

    func test_setFilter_ImagesIncludesPDFAndResetsPresentation() {
        let viewModel = ClipboardPanelViewModel()
        let text = makeTextItem(text: "plain")
        let pdf = makeItem(type: .pdf, preview: "PDF 120x60")
        let image = makeItem(type: .image, preview: "Image 2x2")

        viewModel.setItems([text, pdf, image])

        XCTAssertTrue(viewModel.setFilter(.image))
        XCTAssertEqual(viewModel.items.map(\.id), [pdf.id, image.id])
        XCTAssertEqual(viewModel.presentationResetTick, 1)

        XCTAssertTrue(viewModel.setFilter(.text))
        XCTAssertEqual(viewModel.items.map(\.id), [text.id])
        XCTAssertEqual(viewModel.presentationResetTick, 2)
    }

    func test_pinnedFilter_ShowsPinnedInUserOrderAndAllStaysChronological() {
        let viewModel = ClipboardPanelViewModel()
        let newest = makeTextItem(text: "newest")
        let older = makeTextItem(text: "older").withPinned(true, order: 1)
        let oldest = makeTextItem(text: "oldest").withPinned(true, order: 0)

        viewModel.setItems([newest, older, oldest])
        XCTAssertEqual(viewModel.items.map(\.id), [newest.id, older.id, oldest.id])

        viewModel.setFilter(.pinned)
        XCTAssertEqual(viewModel.items.map(\.id), [oldest.id, older.id])
    }

    func test_updatePinned_NewPinGoesToTopOfPinnedList() {
        let viewModel = ClipboardPanelViewModel()
        let existing = makeTextItem(text: "existing").withPinned(true, order: 0)
        let fresh = makeTextItem(text: "fresh")

        viewModel.setItems([fresh, existing])
        viewModel.updatePinned(id: fresh.id, pinned: true)
        viewModel.setFilter(.pinned)

        XCTAssertEqual(viewModel.items.map(\.id), [fresh.id, existing.id])
    }

    func test_movePinnedItem_SwapsAndReturnsPersistedOrder() {
        let viewModel = ClipboardPanelViewModel()
        let first = makeTextItem(text: "first").withPinned(true, order: 0)
        let second = makeTextItem(text: "second").withPinned(true, order: 1)

        viewModel.setItems([first, second])
        viewModel.setFilter(.pinned)

        XCTAssertNil(viewModel.movePinnedItem(id: first.id, by: -1))
        XCTAssertEqual(viewModel.movePinnedItem(id: first.id, by: 1), [second.id, first.id])
        XCTAssertEqual(viewModel.items.map(\.id), [second.id, first.id])
    }

    func test_upsertItem_LimitCountsOnlyUnpinnedItems() {
        let viewModel = ClipboardPanelViewModel()
        let pinned = makeTextItem(text: "pinned").withPinned(true, order: 0)
        let older = makeTextItem(text: "older")

        viewModel.setItems([older, pinned])
        viewModel.upsertItem(makeTextItem(text: "new"), limit: 1)

        XCTAssertEqual(viewModel.items.map(\.textPreview), ["new", "pinned"])
    }

    func test_search_MatchesTitle() {
        let viewModel = ClipboardPanelViewModel()
        let titled = makeTextItem(text: "上海市徐汇区漕溪北路 88 号").withPinned(true, order: 0).withTitle("Office address")

        viewModel.setItems([makeTextItem(text: "other"), titled])
        viewModel.updateSearchText("office")

        XCTAssertEqual(viewModel.items.map(\.id), [titled.id])
    }

    func test_cycleFilter_WrapsThroughFilters() {
        let viewModel = ClipboardPanelViewModel()

        viewModel.cycleFilter(forward: true)
        XCTAssertEqual(viewModel.activeFilter, .pinned)

        viewModel.cycleFilter(forward: false)
        XCTAssertEqual(viewModel.activeFilter, .all)

        viewModel.cycleFilter(forward: false)
        XCTAssertEqual(viewModel.activeFilter, .image)
    }

    func test_removeItem_RemovesFromCurrentFilterAndKeepsNearbySelection() {
        let viewModel = ClipboardPanelViewModel()
        let items = [
            makeTextItem(text: "first"),
            makeTextItem(text: "second"),
            makeTextItem(text: "third")
        ]

        viewModel.setItems(items)
        XCTAssertTrue(viewModel.select(index: 1))

        viewModel.removeItem(id: items[1].id)

        XCTAssertEqual(viewModel.totalItemCount, 2)
        XCTAssertEqual(viewModel.items.map(\.id), [items[0].id, items[2].id])
        XCTAssertEqual(viewModel.selectedItem?.id, items[2].id)
    }

    func test_removeUnpinnedItems_ClearsPanelState() {
        let viewModel = ClipboardPanelViewModel()
        let items = [makeTextItem(text: "first")]

        viewModel.setItems(items)
        viewModel.showPreview(for: items[0].id)

        viewModel.removeUnpinnedItems()

        XCTAssertEqual(viewModel.totalItemCount, 0)
        XCTAssertTrue(viewModel.items.isEmpty)
        XCTAssertNil(viewModel.selectedItem)
        XCTAssertNil(viewModel.previewedItemID)
    }

    func test_removeUnpinnedItems_KeepsPinnedItems() {
        let viewModel = ClipboardPanelViewModel()
        let pinned = makeTextItem(text: "pinned").withPinned(true)
        let items = [pinned, makeTextItem(text: "recent")]

        viewModel.setItems(items)
        XCTAssertEqual(viewModel.unpinnedItemCount, 1)

        viewModel.removeUnpinnedItems()

        XCTAssertEqual(viewModel.totalItemCount, 1)
        XCTAssertEqual(viewModel.items.map(\.id), [pinned.id])
        XCTAssertEqual(viewModel.unpinnedItemCount, 0)
    }

    func test_updateHotkeyDisplayName_StoresDisplayNameForEmptyState() {
        let viewModel = ClipboardPanelViewModel()

        viewModel.updateHotkeyDisplayName("Command + Shift + V")

        XCTAssertEqual(viewModel.hotkeyDisplayName, "Command + Shift + V")
    }

    private func makeTextItem(text: String) -> ClipItem {
        makeItem(type: .text, preview: text, textContent: text)
    }

    private func makeItem(
        type: ClipType,
        preview: String,
        textContent: String? = nil
    ) -> ClipItem {
        ClipItem(
            type: type,
            hashValue: Hashing.sha256("\(type.rawValue)-\(preview)"),
            textContent: textContent,
            textPreview: preview
        )
    }
}
