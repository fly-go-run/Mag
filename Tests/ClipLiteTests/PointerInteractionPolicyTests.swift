import CoreGraphics
import XCTest
@testable import ClipLite

final class PointerInteractionPolicyTests: XCTestCase {
    func test_shouldHandlePointer_FirstMovementHandlesAndDuplicatePointDoesNot() {
        let policy = PointerInteractionPolicy()

        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 10, y: 20)))
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 10, y: 20)))
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 11, y: 20)))
    }

    func test_suppressUntilPointerMoves_RequiresThresholdDistance() {
        let policy = PointerInteractionPolicy(resumeDistance: 4)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 10, y: 10)))

        policy.suppressUntilPointerMoves()

        XCTAssertFalse(policy.canPresentPreview)
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 13, y: 10)))
        XCTAssertFalse(policy.canPresentPreview)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 14, y: 10)))
        XCTAssertTrue(policy.canPresentPreview)
    }

    func test_suppressWithoutKnownPointer_UsesFirstPointAsOrigin() {
        let policy = PointerInteractionPolicy(resumeDistance: 4)
        policy.suppressUntilPointerMoves()

        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 100, y: 100)))
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 102, y: 102)))
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 104, y: 100)))
    }

    func test_scroll_IgnoresPointerAndRequiresMovementAfterEnding() {
        let policy = PointerInteractionPolicy(resumeDistance: 4)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 20, y: 20)))

        policy.beginScrolling()
        XCTAssertTrue(policy.isScrolling)
        XCTAssertFalse(policy.canPresentPreview)
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 30, y: 20)))

        policy.endScrolling()
        XCTAssertFalse(policy.isScrolling)
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 30, y: 20)))
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 33, y: 20)))
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 34, y: 20)))
    }

    // Regression: a single decisive move right after scrolling must resume on that
    // same event. If it didn't, a pointer parked on its target row would emit no
    // further hover events and the row could never be selected.
    func test_scroll_SingleLargeMovementAfterEnding_ResumesImmediately() {
        let policy = PointerInteractionPolicy(resumeDistance: 8)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 50, y: 50)))

        policy.beginScrolling()
        policy.endScrolling()

        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 50, y: 80)))
        XCTAssertTrue(policy.canPresentPreview)
    }

    func test_scroll_JitterBelowThresholdAfterEnding_StaysSuppressed() {
        let policy = PointerInteractionPolicy(resumeDistance: 8)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 50, y: 50)))

        policy.beginScrolling()
        policy.endScrolling()

        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 53, y: 50)))
        XCTAssertFalse(policy.shouldHandlePointer(at: CGPoint(x: 50, y: 55)))
        XCTAssertFalse(policy.canPresentPreview)
    }

    func test_reset_ClearsScrollingAndSuppression() {
        let policy = PointerInteractionPolicy()
        policy.beginScrolling()

        policy.reset()

        XCTAssertFalse(policy.isScrolling)
        XCTAssertTrue(policy.canPresentPreview)
        XCTAssertTrue(policy.shouldHandlePointer(at: CGPoint(x: 1, y: 1)))
    }
}
