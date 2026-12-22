import Foundation

/// Decide ownership once. A page pinch that starts zoomed in stays with WebKit.
public enum OverviewPinch {
    public static func accepts(scale: CGFloat, velocity: CGFloat, zoom: CGFloat, minimum: CGFloat) -> Bool {
        zoom <= minimum + 0.01 && (scale < 1 || (scale == 1 && velocity < 0))
    }

    public static func progress(scale: CGFloat) -> CGFloat {
        guard scale.isFinite else { return 0 }
        return min(1, max(0, (1 - scale) / 0.52))
    }

    public static func commit(scale: CGFloat, cancelled: Bool) -> Bool {
        !cancelled && scale.isFinite && scale < 0.82
    }
}
