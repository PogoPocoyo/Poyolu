import SwiftUI
import UIKit

/// Start only on the selected segment, and only for horizontal movement.
struct SpacePillDrag: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    /// No point means the system cancelled the drag.
    let finished: (CGPoint?) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        // Give the selected pill first refusal on horizontal movement in an
        // overflowing strip. A drag starting on any other segment still scrolls.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            guard let scrollView = other.view as? UIScrollView else { return false }
            return other === scrollView.panGestureRecognizer
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.4
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            changed(recognizer.translation(in: recognizer.view).x)
        case .ended:
            finished(context.converter.location(in: .named("spot")))
        case .cancelled, .failed:
            finished(nil)
        default:
            break
        }
    }
}
