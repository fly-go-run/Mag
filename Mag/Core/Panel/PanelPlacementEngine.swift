import CoreGraphics
import Foundation

struct PanelPlacementEngine {
    struct Screen: Equatable {
        let frame: CGRect
        let visibleFrame: CGRect
    }

    enum Anchor: Equatable {
        case point(CGPoint)
        case rect(CGRect)

        fileprivate var rect: CGRect {
            switch self {
            case let .point(point):
                return CGRect(origin: point, size: .zero)
            case let .rect(rect):
                return rect
            }
        }

        fileprivate var referencePoint: CGPoint {
            switch self {
            case let .point(point):
                return point
            case let .rect(rect):
                return CGPoint(x: rect.midX, y: rect.midY)
            }
        }
    }

    enum Quadrant: Int, CaseIterable, Equatable {
        case belowRight
        case belowLeft
        case aboveRight
        case aboveLeft
    }

    enum DetailSide: Equatable {
        case leading
        case trailing
    }

    struct Expansion: Equatable {
        let frame: CGRect
        let detailSide: DetailSide
        /// Distance from the top of `frame` down to the top of the collapsed list,
        /// which keeps its screen position when the window grows vertically.
        var listTopInset: CGFloat = 0
    }

    struct Configuration: Equatable {
        var horizontalGap: CGFloat = 12
        var verticalGap: CGFloat = 12
        var screenPadding: CGFloat = 8
    }

    struct Placement: Equatable {
        let frame: CGRect
        let screenIndex: Int
        let quadrant: Quadrant
    }

    static func place(
        panelSize: CGSize,
        anchor: Anchor,
        screens: [Screen],
        configuration: Configuration = Configuration()
    ) -> Placement? {
        guard isValid(size: panelSize),
              isValid(rect: anchor.rect),
              configuration.horizontalGap.isFinite,
              configuration.verticalGap.isFinite,
              configuration.screenPadding.isFinite,
              configuration.horizontalGap >= 0,
              configuration.verticalGap >= 0,
              configuration.screenPadding >= 0 else {
            return nil
        }

        let validScreens = screens.enumerated().filter {
            isValid(rect: $0.element.frame) &&
                isValid(rect: $0.element.visibleFrame) &&
                $0.element.frame.width > 0 &&
                $0.element.frame.height > 0 &&
                $0.element.visibleFrame.width > 0 &&
                $0.element.visibleFrame.height > 0
        }
        guard let selected = selectScreen(for: anchor, from: validScreens) else {
            return nil
        }

        let usableFrame = insetFrame(
            selected.element.visibleFrame,
            padding: configuration.screenPadding
        )
        let effectiveSize = CGSize(
            width: min(panelSize.width, usableFrame.width),
            height: min(panelSize.height, usableFrame.height)
        )
        guard effectiveSize.width > 0, effectiveSize.height > 0 else {
            return nil
        }

        let anchorRect = anchor.rect
        let avoidanceRect: CGRect
        switch anchor {
        case let .point(point):
            avoidanceRect = CGRect(
                x: point.x - configuration.horizontalGap,
                y: point.y - configuration.verticalGap,
                width: configuration.horizontalGap * 2,
                height: configuration.verticalGap * 2
            )
        case let .rect(rect):
            avoidanceRect = rect.insetBy(
                dx: -configuration.horizontalGap,
                dy: -configuration.verticalGap
            )
        }

        let candidates = Quadrant.allCases.map { quadrant -> Candidate in
            let rawFrame = rawFrame(
                quadrant: quadrant,
                anchorRect: anchorRect,
                panelSize: effectiveSize,
                configuration: configuration
            )
            let clampedFrame = clamp(rawFrame, within: usableFrame)
            let translationX = clampedFrame.minX - rawFrame.minX
            let translationY = clampedFrame.minY - rawFrame.minY

            return Candidate(
                quadrant: quadrant,
                frame: clampedFrame,
                fullyFits: contains(usableFrame, rawFrame),
                avoidanceOverlapArea: intersectionArea(clampedFrame, avoidanceRect),
                visibleArea: intersectionArea(rawFrame, usableFrame),
                translationDistanceSquared: (translationX * translationX) + (translationY * translationY)
            )
        }

        guard let best = candidates.min(by: candidateIsPreferred) else {
            return nil
        }
        return Placement(
            frame: best.frame,
            screenIndex: selected.offset,
            quadrant: best.quadrant
        )
    }

    /// Grows the collapsed list frame to `expandedWidth` without leaving `usableFrame`.
    ///
    /// The list stays pinned to the collapsed origin on the chosen side. If that side
    /// cannot fit the expanded width, the opposite side is used. A final clamp keeps
    /// the window fully on-screen even when the preferred side was wrong.
    ///
    /// A list shorter than `minimumHeight` also grows vertically, so a tall preview
    /// beside a short list is not clipped. It grows downward when `growsDownward`
    /// (the list hangs below its anchor) and upward otherwise, then shifts the other
    /// way if the screen edge is in the way; the list's own screen position never
    /// changes, and `listTopInset` says where it sits inside the taller frame.
    static func expand(
        collapsedFrame: CGRect,
        preferredSide: DetailSide,
        expandedWidth: CGFloat,
        minimumHeight: CGFloat = 0,
        growsDownward: Bool = true,
        usableFrame: CGRect
    ) -> Expansion? {
        guard isValid(rect: collapsedFrame),
              isValid(rect: usableFrame),
              collapsedFrame.width > 0,
              collapsedFrame.height > 0,
              usableFrame.width > 0,
              usableFrame.height > 0,
              expandedWidth.isFinite,
              expandedWidth > 0,
              minimumHeight.isFinite else {
            return nil
        }

        let leadingCapacity = max(0, collapsedFrame.maxX - usableFrame.minX)
        let trailingCapacity = max(0, usableFrame.maxX - collapsedFrame.minX)
        let targetWidth = max(collapsedFrame.width, expandedWidth)

        let side: DetailSide
        let preferredCapacity = preferredSide == .leading ? leadingCapacity : trailingCapacity
        if preferredCapacity + comparisonEpsilon >= targetWidth {
            side = preferredSide
        } else {
            let alternate: DetailSide = preferredSide == .leading ? .trailing : .leading
            let alternateCapacity = alternate == .leading ? leadingCapacity : trailingCapacity
            if alternateCapacity + comparisonEpsilon >= targetWidth {
                side = alternate
            } else {
                side = leadingCapacity > trailingCapacity ? .leading : .trailing
            }
        }

        let capacity = side == .leading ? leadingCapacity : trailingCapacity
        let width = max(collapsedFrame.width, min(targetWidth, capacity))
        let x = side == .leading ? collapsedFrame.maxX - width : collapsedFrame.minX
        // Never taller than the screen allows, never shorter than the list itself.
        let height = max(collapsedFrame.height, min(minimumHeight, usableFrame.height))
        let y = growsDownward ? collapsedFrame.maxY - height : collapsedFrame.minY
        let frame = clamp(
            CGRect(
                x: x,
                y: y,
                width: width,
                height: height
            ),
            within: usableFrame
        )

        return Expansion(
            frame: frame,
            detailSide: side,
            listTopInset: max(0, frame.maxY - collapsedFrame.maxY)
        )
    }

    private struct Candidate {
        let quadrant: Quadrant
        let frame: CGRect
        let fullyFits: Bool
        let avoidanceOverlapArea: CGFloat
        let visibleArea: CGFloat
        let translationDistanceSquared: CGFloat
    }

    private static let comparisonEpsilon: CGFloat = 0.000_001

    private static func selectScreen(
        for anchor: Anchor,
        from screens: [(offset: Int, element: Screen)]
    ) -> (offset: Int, element: Screen)? {
        switch anchor {
        case let .point(point):
            if let containing = screens.first(where: { containsHalfOpen($0.element.frame, point) }) {
                return containing
            }
        case let .rect(rect):
            let intersecting = screens
                .map { screen in
                    (
                        screen: screen,
                        area: intersectionArea(screen.element.frame, rect),
                        containsMidpoint: containsHalfOpen(screen.element.frame, anchor.referencePoint)
                    )
                }
                .filter { $0.area > comparisonEpsilon }

            if let best = intersecting.max(by: { lhs, rhs in
                if abs(lhs.area - rhs.area) > comparisonEpsilon {
                    return lhs.area < rhs.area
                }
                if lhs.containsMidpoint != rhs.containsMidpoint {
                    return !lhs.containsMidpoint && rhs.containsMidpoint
                }
                return lhs.screen.offset > rhs.screen.offset
            }) {
                return best.screen
            }
        }

        let point = anchor.referencePoint
        return screens.min { lhs, rhs in
            let lhsDistance = squaredDistance(from: point, to: lhs.element.frame)
            let rhsDistance = squaredDistance(from: point, to: rhs.element.frame)
            if abs(lhsDistance - rhsDistance) > comparisonEpsilon {
                return lhsDistance < rhsDistance
            }
            return lhs.offset < rhs.offset
        }
    }

    private static func rawFrame(
        quadrant: Quadrant,
        anchorRect: CGRect,
        panelSize: CGSize,
        configuration: Configuration
    ) -> CGRect {
        let x: CGFloat
        let y: CGFloat

        switch quadrant {
        case .belowRight:
            x = anchorRect.maxX + configuration.horizontalGap
            y = anchorRect.minY - configuration.verticalGap - panelSize.height
        case .belowLeft:
            x = anchorRect.minX - configuration.horizontalGap - panelSize.width
            y = anchorRect.minY - configuration.verticalGap - panelSize.height
        case .aboveRight:
            x = anchorRect.maxX + configuration.horizontalGap
            y = anchorRect.maxY + configuration.verticalGap
        case .aboveLeft:
            x = anchorRect.minX - configuration.horizontalGap - panelSize.width
            y = anchorRect.maxY + configuration.verticalGap
        }

        return CGRect(origin: CGPoint(x: x, y: y), size: panelSize)
    }

    private static func insetFrame(_ frame: CGRect, padding: CGFloat) -> CGRect {
        let horizontalInset = min(padding, max(0, (frame.width - 1) / 2))
        let verticalInset = min(padding, max(0, (frame.height - 1) / 2))
        return frame.insetBy(dx: horizontalInset, dy: verticalInset)
    }

    static func clamp(_ frame: CGRect, within bounds: CGRect) -> CGRect {
        let width = min(frame.width, max(0, bounds.width))
        let height = min(frame.height, max(0, bounds.height))
        let maxX = bounds.maxX - width
        let maxY = bounds.maxY - height
        return CGRect(
            x: min(max(frame.minX, bounds.minX), max(maxX, bounds.minX)),
            y: min(max(frame.minY, bounds.minY), max(maxY, bounds.minY)),
            width: width,
            height: height
        )
    }

    private static func candidateIsPreferred(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.fullyFits != rhs.fullyFits {
            return lhs.fullyFits && !rhs.fullyFits
        }
        if abs(lhs.avoidanceOverlapArea - rhs.avoidanceOverlapArea) > comparisonEpsilon {
            return lhs.avoidanceOverlapArea < rhs.avoidanceOverlapArea
        }
        if abs(lhs.visibleArea - rhs.visibleArea) > comparisonEpsilon {
            return lhs.visibleArea > rhs.visibleArea
        }
        if abs(lhs.translationDistanceSquared - rhs.translationDistanceSquared) > comparisonEpsilon {
            return lhs.translationDistanceSquared < rhs.translationDistanceSquared
        }
        return lhs.quadrant.rawValue < rhs.quadrant.rawValue
    }

    private static func containsHalfOpen(_ rect: CGRect, _ point: CGPoint) -> Bool {
        point.x >= rect.minX && point.x < rect.maxX &&
            point.y >= rect.minY && point.y < rect.maxY
    }

    private static func contains(_ outer: CGRect, _ inner: CGRect) -> Bool {
        inner.minX >= outer.minX - comparisonEpsilon &&
            inner.maxX <= outer.maxX + comparisonEpsilon &&
            inner.minY >= outer.minY - comparisonEpsilon &&
            inner.maxY <= outer.maxY + comparisonEpsilon
    }

    private static func intersectionArea(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let intersection = lhs.intersection(rhs)
        guard !intersection.isNull, intersection.width > 0, intersection.height > 0 else {
            return 0
        }
        return intersection.width * intersection.height
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(0, max(rect.minX - point.x, point.x - rect.maxX))
        let dy = max(0, max(rect.minY - point.y, point.y - rect.maxY))
        return (dx * dx) + (dy * dy)
    }

    private static func isValid(size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width > 0 && size.height > 0
    }

    private static func isValid(rect: CGRect) -> Bool {
        rect.origin.x.isFinite &&
            rect.origin.y.isFinite &&
            rect.size.width.isFinite &&
            rect.size.height.isFinite &&
            rect.size.width >= 0 &&
            rect.size.height >= 0
    }
}
