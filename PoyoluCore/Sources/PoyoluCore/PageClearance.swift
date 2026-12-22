import Foundation

/// Screen-space distances to the first and last usable points on a page.
/// A toolbar frame already includes its distance from the screen edge.
public struct PageClearance: Equatable {
    public let top: CGFloat
    public let bottom: CGFloat

    public init(height: CGFloat, safeTop: CGFloat, safeBottom: CGFloat,
                toolbar: CGRect, onTop: Bool, keyboard: CGFloat) {
        // Keep a positive viewport even with stale keyboard geometry on rotation.
        let budget = max(0, height - 1)
        let upper = max(0, safeTop, onTop ? toolbar.maxY : 0)
        let lower = max(0, safeBottom, onTop ? 0 : height - toolbar.minY)
        top = min(upper, budget)
        bottom = min(max(lower, keyboard), budget - top)
    }
}
