import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Fixed slots for a tab lift. Hit testing never depends on the animated cards.
public struct TabDragSlots: Sendable {
    private let origin: CGRect
    private let columns: Int
    private let count: Int
    private let strideX: CGFloat
    private let strideY: CGFloat

    public init(anchor: CGRect, anchorIndex: Int, columns: Int, count: Int, gapX: CGFloat, gapY: CGFloat) {
        let columns = max(1, columns)
        self.columns = columns
        self.count = count
        let dx = anchor.width + gapX
        let dy = anchor.height + gapY
        strideX = dx
        strideY = dy
        origin = anchor.offsetBy(dx: -CGFloat(anchorIndex % columns) * dx,
                                 dy: -CGFloat(anchorIndex / columns) * dy)
    }

    public func frame(for index: Int) -> CGRect {
        origin.offsetBy(dx: CGFloat(index % columns) * strideX,
                        dy: CGFloat(index / columns) * strideY)
    }

    /// Gaps keep the previous target. A slightly inset target avoids jitter at an edge.
    public func index(at point: CGPoint) -> Int? {
        guard count > 0, strideX > 0, strideY > 0 else { return nil }
        let x = (point.x - origin.minX) / strideX
        let y = (point.y - origin.minY) / strideY
        guard x >= 0, y >= 0, x < CGFloat(columns), y < CGFloat(count) else { return nil }
        let index = Int(y) * columns + Int(x)
        guard index < count, frame(for: index).insetBy(dx: 4, dy: 4).contains(point) else { return nil }
        return index
    }

    /// A reorder shifts only siblings between the origin and the target.
    public static func previewIndex(of index: Int, lifting source: Int, targeting target: Int) -> Int {
        if index == source { return target }
        if source < index && index <= target { return index - 1 }
        if target <= index && index < source { return index + 1 }
        return index
    }

    /// Insert before this original index, or append within the current section.
    public static func insertionAnchor(lifting source: Int, targeting target: Int, count: Int) -> Int? {
        let next = target > source ? target + 1 : target
        return next < count ? next : nil
    }
}
