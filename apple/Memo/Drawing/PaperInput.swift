import MemoKit
import SwiftUI

/// What a mouse, a finger or a pen does on paper. Places are in points of the view.
struct PaperInput {
    var canBegin: (Place) -> Bool = { _ in true }
    var begin: ([InkPoint]) -> Void
    var move: ([InkPoint]) -> Void
    var end: (InkPoint?) -> Void

    static let mousePressure = 0.5
}

#if os(macOS)
    struct PaperInputView: NSViewRepresentable {
        let input: PaperInput

        final class InputView: NSView {
            var input: PaperInput?

            override var isFlipped: Bool { true }
            override var acceptsFirstResponder: Bool { true }
            override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

            private func point(_ event: NSEvent) -> InkPoint {
                let place = convert(event.locationInWindow, from: nil)
                let isPen = event.subtype == .tabletPoint
                return InkPoint(place.x, place.y, isPen ? Double(event.pressure) : PaperInput.mousePressure)
            }

            override func mouseDown(with event: NSEvent) {
                window?.makeFirstResponder(self)
                input?.begin([point(event)])
            }
            override func mouseDragged(with event: NSEvent) { input?.move([point(event)]) }
            override func mouseUp(with event: NSEvent) { input?.end(point(event)) }
        }

        func makeNSView(context: Context) -> InputView { InputView() }
        func updateNSView(_ view: InputView, context: Context) { view.input = input }
    }
#else
    /// Once a pen has touched the paper, fingers no longer draw, so that the hand can lie on it. Two fingers always scroll.
    struct PaperInputView: UIViewRepresentable {
        let input: PaperInput

        final class InputView: UIView {
            var input: PaperInput?
            private var current: UITouch?
            private var hasPen = false

            private var scrollView: UIScrollView? {
                var view = superview
                while let found = view {
                    if let scroll = found as? UIScrollView { return scroll }
                    view = found.superview
                }
                return nil
            }

            override func didMoveToWindow() {
                super.didMoveToWindow()
                scrollView?.panGestureRecognizer.minimumNumberOfTouches = hasPen ? 1 : 2
                scrollView?.delaysContentTouches = false
            }

            private func points(_ touch: UITouch, _ event: UIEvent?) -> [InkPoint] {
                (event?.coalescedTouches(for: touch) ?? [touch]).map { touch in
                    let place = touch.preciseLocation(in: self)
                    let isPen = touch.type == .pencil
                    let pressure = isPen && touch.maximumPossibleForce > 0 ? touch.force / touch.maximumPossibleForce : PaperInput.mousePressure
                    return InkPoint(place.x, place.y, pressure)
                }
            }

            override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
                guard current == nil, let touch = touches.first(where: { $0.type == .pencil }) ?? touches.first else { return }
                if touch.type == .pencil, !hasPen {
                    hasPen = true
                    scrollView?.panGestureRecognizer.minimumNumberOfTouches = 1
                    scrollView?.panGestureRecognizer.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
                }
                guard touch.type == .pencil || !hasPen else { return }
                current = touch
                input?.begin(points(touch, event))
            }

            override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
                if let current, touches.contains(current) { input?.move(points(current, event)) }
            }

            override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }
            override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { finish(touches) }

            private func finish(_ touches: Set<UITouch>) {
                guard let touch = current, touches.contains(touch) else { return }
                current = nil
                let place = touch.preciseLocation(in: self)
                input?.end(InkPoint(place.x, place.y, 0))
            }
        }

        func makeUIView(context: Context) -> InputView {
            let view = InputView()
            view.backgroundColor = .clear
            return view
        }
        func updateUIView(_ view: InputView, context: Context) { view.input = input }
    }
#endif
