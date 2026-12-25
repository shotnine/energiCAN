import SwiftUI
import UIKit

/// Sideways page swipes on the ride screen that leave vertical scrolling alone.
///
/// On iOS 18 and later this is a UIKit pan that refuses to start unless the finger moves
/// mostly sideways, so an up or down drag never reaches it and the scroll view gets every
/// vertical drag. The SwiftUI DragGesture used before (iOS 17 still uses it) started on any
/// direction, raced the scroll view for the touch and won often enough to make the dashboard
/// scroll only sometimes.
struct PageSwipe: ViewModifier {
    var enabled: Bool
    /// The finger's sideways travel so far, points.
    var changed: (CGFloat) -> Void
    /// Travel and predicted end travel when the finger lifts.
    var ended: (CGFloat, CGFloat) -> Void

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(SidewaysPan(enabled: enabled, changed: changed, ended: ended))
        } else {
            content.simultaneousGesture(legacyDrag)
        }
    }

    /// iOS 17: decides once per drag, only after 20 pt so the scroll view usually wins up and down.
    private var legacyDrag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { v in
                let dx = v.translation.width, dy = v.translation.height
                guard enabled, Date() > BikeTouch.until, abs(dx) > abs(dy) * 1.2 else { return }
                changed(dx)
            }
            .onEnded { v in
                let dx = v.translation.width, dy = v.translation.height
                guard enabled, abs(dx) > abs(dy) * 1.2 else { ended(0, 0); return }
                ended(dx, v.predictedEndTranslation.width)
            }
    }
}

@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    var enabled: Bool
    var changed: (CGFloat) -> Void
    var ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var enabled = true

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard enabled, Date() > BikeTouch.until, let pan = g as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }

        // The scroll view keeps its own pan; this one only ever starts on sideways drags.
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        context.coordinator.enabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        context.coordinator.enabled = enabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let dx = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed:
            changed(dx)
        case .ended:
            // About where a flick would carry the page, like DragGesture's predicted end.
            ended(dx, dx + pan.velocity(in: pan.view).x * 0.25)
        case .cancelled, .failed:
            ended(0, 0)
        default:
            break
        }
    }
}
