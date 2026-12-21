import SwiftUI
import UIKit

/// Hold a tab card, then drag it (Safari-style reorder). A UIKit long press
/// rather than SwiftUI's LongPress-then-Drag: inside the grid's scroll view
/// the SwiftUI pair holds on to touches, so a scroll that starts on a card
/// sometimes didn't scroll. This one fails as soon as the finger moves
/// before the hold, and the scroll view takes over.
struct CardLiftGesture: UIGestureRecognizerRepresentable {
    var minimumDuration: TimeInterval = 0.32
    /// The hold was recognized, at this point in the "spot" space.
    let began: (CGPoint) -> Void
    let moved: (CGPoint) -> Void
    let ended: (CGPoint) -> Void
    let cancelled: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            recognizer.state == .possible && recognizer.numberOfTouches == 0
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.delegate = context.coordinator
        recognizer.minimumPressDuration = minimumDuration
        recognizer.numberOfTouchesRequired = 1
        recognizer.allowableMovement = 10
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        let point = context.converter.location(in: .named("spot"))
        switch recognizer.state {
        case .began: began(point)
        case .changed: moved(point)
        case .ended: ended(point)
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}

/// Swipe a tab card sideways to close it. Only begins for a mostly
/// sideways movement, so up and down always scrolls the grid.
struct CardSwipeGesture: UIGestureRecognizerRepresentable {
    let changed: (CGFloat) -> Void
    /// Distance moved and the speed at the end (points per second).
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y) * 1.4
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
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
        let dx = recognizer.translation(in: recognizer.view).x
        switch recognizer.state {
        case .began, .changed: changed(dx)
        case .ended: ended(dx, recognizer.velocity(in: recognizer.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}

/// Mounted only after the hold. UIKit keeps the original touch with its
/// recognizer. Subsequent taps hit this surface instead of opening a card,
/// pressing its close button, or switching Spaces underneath the first finger.
struct LiftTapSurface: UIViewRepresentable {
    let tapped: (CGPoint) -> Void

    final class Surface: UIView {
        var tapped: ((CGPoint) -> Void)?

        @objc func tap(_ gesture: UITapGestureRecognizer) {
            tapped?(gesture.location(in: self))
        }
    }

    func makeUIView(context: Context) -> Surface {
        let surface = Surface()
        surface.addGestureRecognizer(UITapGestureRecognizer(target: surface, action: #selector(Surface.tap(_:))))
        return surface
    }

    func updateUIView(_ view: Surface, context: Context) { view.tapped = tapped }
}
