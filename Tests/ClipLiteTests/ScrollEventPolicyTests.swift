import AppKit
import XCTest
@testable import ClipLite

final class ScrollEventPolicyTests: XCTestCase {
    func test_isHistoryListScrollView_WhenCollapsed_AcceptsOnlyScrollView() {
        XCTAssertTrue(
            ScrollEventPolicy.isHistoryListScrollView(
                scrollFrame: CGRect(x: 0, y: 0, width: 360, height: 400),
                contentFrame: CGRect(x: 0, y: 0, width: 360, height: 480),
                isPanelExpanded: false,
                detailOnLeadingSide: false
            )
        )
    }

    func test_isHistoryListScrollView_WhenDetailTrails_UsesLeadingScrollView() {
        let contentFrame = CGRect(x: 0, y: 0, width: 748, height: 480)

        XCTAssertTrue(
            ScrollEventPolicy.isHistoryListScrollView(
                scrollFrame: CGRect(x: 0, y: 70, width: 360, height: 360),
                contentFrame: contentFrame,
                isPanelExpanded: true,
                detailOnLeadingSide: false
            )
        )
        XCTAssertFalse(
            ScrollEventPolicy.isHistoryListScrollView(
                scrollFrame: CGRect(x: 388, y: 22, width: 360, height: 360),
                contentFrame: contentFrame,
                isPanelExpanded: true,
                detailOnLeadingSide: false
            )
        )
    }

    func test_isHistoryListScrollView_WhenDetailLeads_UsesTrailingScrollView() {
        let contentFrame = CGRect(x: 0, y: 0, width: 748, height: 480)

        XCTAssertFalse(
            ScrollEventPolicy.isHistoryListScrollView(
                scrollFrame: CGRect(x: 0, y: 22, width: 360, height: 360),
                contentFrame: contentFrame,
                isPanelExpanded: true,
                detailOnLeadingSide: true
            )
        )
        XCTAssertTrue(
            ScrollEventPolicy.isHistoryListScrollView(
                scrollFrame: CGRect(x: 388, y: 70, width: 360, height: 360),
                contentFrame: contentFrame,
                isPanelExpanded: true,
                detailOnLeadingSide: true
            )
        )
    }

    func test_shouldAllowScroll_MouseWheelDeltaOnly_ReturnsTrue() {
        let allowed = ScrollEventPolicy.shouldAllowScroll(
            scrollingDeltaX: 0,
            scrollingDeltaY: 1,
            phase: [],
            momentumPhase: []
        )

        XCTAssertTrue(allowed)
    }

    func test_shouldAllowScroll_TrackpadPhaseOnly_ReturnsTrue() {
        let allowed = ScrollEventPolicy.shouldAllowScroll(
            scrollingDeltaX: 0,
            scrollingDeltaY: 0,
            phase: .began,
            momentumPhase: []
        )

        XCTAssertTrue(allowed)
    }

    func test_shouldAllowScroll_NoDeltaNoPhase_ReturnsFalse() {
        let allowed = ScrollEventPolicy.shouldAllowScroll(
            scrollingDeltaX: 0,
            scrollingDeltaY: 0,
            phase: [],
            momentumPhase: []
        )

        XCTAssertFalse(allowed)
    }
}
