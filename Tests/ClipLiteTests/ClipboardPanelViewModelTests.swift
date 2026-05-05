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

    private func makeTextItem(text: String) -> ClipItem {
        ClipItem(
            type: .text,
            hashValue: Hashing.sha256(text),
            textContent: text,
            textPreview: text
        )
    }
}
