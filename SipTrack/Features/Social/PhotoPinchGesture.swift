import SwiftUI
import UIKit

/// Two fingers on a photo, followed as they spread and as they move, which SwiftUI's
/// `MagnifyGesture` doesn't tell. Lift one and the other goes on moving the photo.
struct PhotoPinchGesture: UIGestureRecognizerRepresentable {
    let onBegan: () -> Void
    /// How much further apart the fingers are since the last call, and where their middle was
    /// then and is now, in the view.
    let onMoved: (_ factor: CGFloat, _ from: CGPoint, _ to: CGPoint) -> Void
    /// Let go, or taken by the system.
    let onEnded: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var fingers = 0
        var middle = CGPoint.zero

        /// The photo's holds and taps, and the feed's scroll until it is locked, see the touches
        /// too. Not the swipe back to the last screen: moving the photo right isn't one.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer) || other.view is UIScrollView
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ pinch: UIPinchGestureRecognizer, context: Context) {
        let last = context.coordinator, middle = context.converter.localLocation
        switch pinch.state {
        case .began, .changed:
            if pinch.state == .began { onBegan() }
            // A finger that lands or lifts moves the middle, not the photo.
            if pinch.state == .changed, pinch.numberOfTouches == last.fingers {
                onMoved(pinch.scale, last.middle, middle)
            }
            (last.fingers, last.middle, pinch.scale) = (pinch.numberOfTouches, middle, 1)
        case .ended, .cancelled, .failed: onEnded()
        default: break
        }
    }
}
