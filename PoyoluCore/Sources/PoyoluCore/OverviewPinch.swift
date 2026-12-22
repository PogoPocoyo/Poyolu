import Foundation

/// Decide ownership once. A page pinch that starts zoomed in stays with WebKit.
public enum OverviewPinch {
    public struct Pose: Equatable {
        public let scale: CGFloat
        public let offset: CGSize

        public init(scale: CGFloat, anchor: CGPoint, midpoint: CGPoint) {
            let factor = scale.isFinite ? min(1, max(0.35, scale)) : 1
            self.scale = factor
            offset = CGSize(width: midpoint.x - factor * anchor.x,
                            height: midpoint.y - factor * anchor.y)
        }
    }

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
