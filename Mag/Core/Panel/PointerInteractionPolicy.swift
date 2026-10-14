import CoreGraphics
import Foundation

final class PointerInteractionPolicy {
    private(set) var isScrolling = false
    private(set) var lastPoint: CGPoint?

    private let resumeDistance: CGFloat
    private var resumeOrigin: CGPoint?
    private var requiresMovementToResume = false

    // Distance-only gate: 8pt filters scroll-hand jitter, and any deliberate
    // repositioning crosses it mid-movement so selection resumes on that very
    // event. A time cooldown is deliberately avoided — hover events stop when
    // the pointer stops, so anything time-based can strand a parked pointer
    // with no event left to re-enable it.
    init(resumeDistance: CGFloat = 8) {
        self.resumeDistance = max(0, resumeDistance)
    }

    var canPresentPreview: Bool {
        !isScrolling && !requiresMovementToResume
    }

    func beginScrolling() {
        isScrolling = true
        requiresMovementToResume = true
        resumeOrigin = lastPoint
    }

    func endScrolling() {
        isScrolling = false
        requiresMovementToResume = true
        resumeOrigin = lastPoint
    }

    func suppressUntilPointerMoves() {
        requiresMovementToResume = true
        resumeOrigin = lastPoint
    }

    func reset() {
        isScrolling = false
        lastPoint = nil
        resumeOrigin = nil
        requiresMovementToResume = false
    }

    func shouldHandlePointer(at point: CGPoint) -> Bool {
        guard point.x.isFinite, point.y.isFinite else {
            return false
        }

        let previousPoint = lastPoint
        lastPoint = point

        guard !isScrolling else {
            return false
        }

        if requiresMovementToResume {
            guard let resumeOrigin else {
                self.resumeOrigin = point
                return false
            }
            guard squaredDistance(from: resumeOrigin, to: point) >= resumeDistance * resumeDistance else {
                return false
            }

            requiresMovementToResume = false
            self.resumeOrigin = nil
        }

        guard let previousPoint else {
            return true
        }
        return squaredDistance(from: previousPoint, to: point) > 0.000_001
    }

    private func squaredDistance(from lhs: CGPoint, to rhs: CGPoint) -> CGFloat {
        let dx = lhs.x - rhs.x
        let dy = lhs.y - rhs.y
        return (dx * dx) + (dy * dy)
    }
}
