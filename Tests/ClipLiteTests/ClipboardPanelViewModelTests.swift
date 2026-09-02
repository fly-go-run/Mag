import Foundation
import XCTest
@testable import ClipLite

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

    func test_setFilter_ForPDFAndImage_FiltersItemsAndResetsPresentation() {
        let viewModel = ClipboardPanelViewModel()
        let text = makeTextItem(text: "plain")
        let pdf = makeItem(type: .pdf, preview: "PDF 120x60")
        let image = makeItem(type: .image, preview: "Image 2x2")

        viewModel.setItems([text, pdf, image])

        XCTAssertTrue(viewModel.setFilter(.pdf))
        XCTAssertEqual(viewModel.items.map(\.id), [pdf.id])
        XCTAssertEqual(viewModel.presentationResetTick, 1)

        XCTAssertTrue(viewModel.setFilter(.image))
        XCTAssertEqual(viewModel.items.map(\.id), [image.id])
        XCTAssertEqual(viewModel.presentationResetTick, 2)
    }

    func test_cycleFilter_WrapsThroughFilters() {
        let viewModel = ClipboardPanelViewModel()

        viewModel.cycleFilter(forward: true)
        XCTAssertEqual(viewModel.activeFilter, .text)

        viewModel.cycleFilter(forward: false)
        XCTAssertEqual(viewModel.activeFilter, .all)

        viewModel.cycleFilter(forward: false)
        XCTAssertEqual(viewModel.activeFilter, .pdf)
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

    func test_removeAllItems_ClearsPanelState() {
        let viewModel = ClipboardPanelViewModel()
        let items = [makeTextItem(text: "first")]

        viewModel.setItems(items)
        viewModel.showPreview(for: items[0].id)

        viewModel.removeAllItems()

        XCTAssertEqual(viewModel.totalItemCount, 0)
        XCTAssertTrue(viewModel.items.isEmpty)
        XCTAssertNil(viewModel.selectedItem)
        XCTAssertNil(viewModel.previewedItemID)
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
