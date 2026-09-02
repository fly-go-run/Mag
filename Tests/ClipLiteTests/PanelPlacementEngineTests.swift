import CoreGraphics
import XCTest
@testable import ClipLite

final class PanelPlacementEngineTests: XCTestCase {
    func test_place_CenterPoint_PrefersBelowRight() {
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 300, height: 200),
            anchor: .point(CGPoint(x: 720, y: 450)),
            screens: [screen(x: 0, y: 0, width: 1_440, height: 900)]
        )

        XCTAssertEqual(placement?.screenIndex, 0)
        XCTAssertEqual(placement?.quadrant, .belowRight)
        XCTAssertEqual(placement?.frame, CGRect(x: 732, y: 238, width: 300, height: 200))
    }

    func test_place_ProductionListSize_DoesNotCoverCenterPointer() {
        let pointer = CGPoint(x: 720, y: 450)
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 360, height: 480),
            anchor: .point(pointer),
            screens: [screen(x: 0, y: 0, width: 1_440, height: 900)]
        )

        XCTAssertEqual(placement?.quadrant, .belowRight)
        XCTAssertEqual(placement?.frame, CGRect(x: 732, y: 8, width: 360, height: 480))
        XCTAssertFalse(placement?.frame.contains(pointer) ?? true)
    }

    func test_place_BottomRightPoint_FlipsAboveLeftWithoutCoveringPointer() {
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 300, height: 200),
            anchor: .point(CGPoint(x: 1_420, y: 20)),
            screens: [screen(x: 0, y: 0, width: 1_440, height: 900)]
        )

        XCTAssertEqual(placement?.quadrant, .aboveLeft)
        XCTAssertEqual(placement?.frame, CGRect(x: 1_108, y: 32, width: 300, height: 200))
    }

    func test_place_TopLeftPoint_UsesBelowRight() {
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 300, height: 200),
            anchor: .point(CGPoint(x: 20, y: 880)),
            screens: [screen(x: 0, y: 0, width: 1_440, height: 900)]
        )

        XCTAssertEqual(placement?.quadrant, .belowRight)
        XCTAssertEqual(placement?.frame, CGRect(x: 32, y: 668, width: 300, height: 200))
    }

    func test_place_NegativeCoordinateDisplay_SelectsMouseDisplay() {
        let screens = [
            screen(x: 0, y: 0, width: 1_440, height: 900),
            PanelPlacementEngine.Screen(
                frame: CGRect(x: -1_920, y: -180, width: 1_920, height: 1_080),
                visibleFrame: CGRect(x: -1_920, y: -180, width: 1_920, height: 1_055)
            )
        ]

        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 500, height: 400),
            anchor: .point(CGPoint(x: -1_850, y: 820)),
            screens: screens
        )

        XCTAssertEqual(placement?.screenIndex, 1)
        XCTAssertEqual(placement?.quadrant, .belowRight)
        XCTAssertEqual(placement?.frame, CGRect(x: -1_838, y: 408, width: 500, height: 400))
    }

    func test_place_PointOnSharedBoundary_UsesRightDisplay() {
        let screens = [
            screen(x: 0, y: 0, width: 1_440, height: 900),
            screen(x: 1_440, y: 0, width: 1_920, height: 1_080)
        ]

        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 300, height: 200),
            anchor: .point(CGPoint(x: 1_440, y: 500)),
            screens: screens
        )

        XCTAssertEqual(placement?.screenIndex, 1)
    }

    func test_place_PanelLargerThanVisibleFrame_ShrinksAndKeepsItVisible() {
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 748, height: 480),
            anchor: .point(CGPoint(x: 160, y: 120)),
            screens: [screen(x: 0, y: 0, width: 320, height: 240)]
        )

        XCTAssertEqual(placement?.frame, CGRect(x: 8, y: 8, width: 304, height: 224))
    }

    func test_place_RectangleSpanningDisplays_UsesLargestIntersection() {
        let screens = [
            screen(x: 0, y: 0, width: 1_000, height: 800),
            screen(x: 1_000, y: 0, width: 1_000, height: 800)
        ]

        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 300, height: 200),
            anchor: .rect(CGRect(x: 900, y: 100, width: 400, height: 100)),
            screens: screens
        )

        XCTAssertEqual(placement?.screenIndex, 1)
    }

    func test_place_RightEdgePointer_KeepsCollapsedPanelFullyVisible() {
        let screen = screen(x: 0, y: 0, width: 1_440, height: 900)
        let placement = PanelPlacementEngine.place(
            panelSize: CGSize(width: 360, height: 480),
            anchor: .point(CGPoint(x: 1_432, y: 450)),
            screens: [screen]
        )

        XCTAssertNotNil(placement)
        XCTAssertTrue(
            contains(screen.visibleFrame.insetBy(dx: 8, dy: 8), placement?.frame ?? .null),
            "collapsed panel must stay fully on-screen when the pointer is on the right edge"
        )
    }

    func test_expand_CollapsedAtRightEdge_FlipsLeadingAndStaysOnScreen() {
        let usable = CGRect(x: 8, y: 8, width: 1_424, height: 884)
        let collapsed = CGRect(x: 1_072, y: 200, width: 360, height: 480)

        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsed,
            preferredSide: .trailing,
            expandedWidth: 748,
            usableFrame: usable
        )

        XCTAssertEqual(expansion?.detailSide, .leading)
        XCTAssertEqual(expansion?.frame, CGRect(x: 684, y: 200, width: 748, height: 480))
        XCTAssertEqual(expansion?.frame.maxX, collapsed.maxX)
        XCTAssertTrue(contains(usable, expansion?.frame ?? .null))
    }

    func test_expand_CollapsedNearRight_NeverPushesListPastScreen() {
        let usable = CGRect(x: 8, y: 8, width: 1_424, height: 884)
        let collapsed = CGRect(x: 900, y: 120, width: 360, height: 480)

        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsed,
            preferredSide: .trailing,
            expandedWidth: 748,
            usableFrame: usable
        )

        XCTAssertNotNil(expansion)
        XCTAssertLessThanOrEqual(expansion?.frame.maxX ?? .greatestFiniteMagnitude, usable.maxX)
        XCTAssertGreaterThanOrEqual(expansion?.frame.minX ?? -.greatestFiniteMagnitude, usable.minX)
        XCTAssertEqual(expansion?.frame.height, 480)
        XCTAssertGreaterThanOrEqual(expansion?.frame.width ?? 0, 360)
    }

    func test_expand_CenterPanel_KeepsTrailingWhenThereIsRoom() {
        let usable = CGRect(x: 8, y: 8, width: 1_424, height: 884)
        let collapsed = CGRect(x: 200, y: 200, width: 360, height: 480)

        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsed,
            preferredSide: .trailing,
            expandedWidth: 748,
            usableFrame: usable
        )

        XCTAssertEqual(expansion?.detailSide, .trailing)
        XCTAssertEqual(expansion?.frame, CGRect(x: 200, y: 200, width: 748, height: 480))
    }

    func test_expand_LeftEdge_FlipsTrailingWhenLeadingDoesNotFit() {
        let usable = CGRect(x: 8, y: 8, width: 1_424, height: 884)
        let collapsed = CGRect(x: 8, y: 200, width: 360, height: 480)

        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsed,
            preferredSide: .leading,
            expandedWidth: 748,
            usableFrame: usable
        )

        XCTAssertEqual(expansion?.detailSide, .trailing)
        XCTAssertEqual(expansion?.frame, CGRect(x: 8, y: 200, width: 748, height: 480))
        XCTAssertTrue(contains(usable, expansion?.frame ?? .null))
    }

    func test_expand_NarrowScreen_ShrinksInsteadOfLeavingUsableFrame() {
        let usable = CGRect(x: 8, y: 8, width: 500, height: 400)
        let collapsed = CGRect(x: 148, y: 8, width: 360, height: 400)

        let expansion = PanelPlacementEngine.expand(
            collapsedFrame: collapsed,
            preferredSide: .trailing,
            expandedWidth: 748,
            usableFrame: usable
        )

        XCTAssertNotNil(expansion)
        XCTAssertTrue(contains(usable, expansion?.frame ?? .null))
        XCTAssertEqual(expansion?.frame.width ?? 0, 500, accuracy: 0.000_001)
    }

    func test_place_InvalidInputs_ReturnNil() {
        XCTAssertNil(
            PanelPlacementEngine.place(
                panelSize: CGSize(width: 300, height: 200),
                anchor: .point(.zero),
                screens: []
            )
        )
        XCTAssertNil(
            PanelPlacementEngine.place(
                panelSize: CGSize(width: 0, height: 200),
                anchor: .point(.zero),
                screens: [screen(x: 0, y: 0, width: 1_000, height: 800)]
            )
        )
    }

    func test_place_NarrowScreens_PreserveContinuousMinimumUsableWidth() {
        for width in [CGFloat(12), 16, 17] {
            let placement = PanelPlacementEngine.place(
                panelSize: CGSize(width: 100, height: 20),
                anchor: .point(CGPoint(x: width / 2, y: 50)),
                screens: [screen(x: 0, y: 0, width: width, height: 100)]
            )

            XCTAssertNotNil(placement)
            XCTAssertEqual(placement?.frame.width ?? 0, 1, accuracy: 0.000_001)
        }
    }

    private func screen(
        x: CGFloat,
        y: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) -> PanelPlacementEngine.Screen {
        let frame = CGRect(x: x, y: y, width: width, height: height)
        return PanelPlacementEngine.Screen(frame: frame, visibleFrame: frame)
    }

    private func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minX >= outer.minX - 0.000_001 &&
            inner.maxX <= outer.maxX + 0.000_001 &&
            inner.minY >= outer.minY - 0.000_001 &&
            inner.maxY <= outer.maxY + 0.000_001
    }
}
