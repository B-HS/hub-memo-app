import SwiftUI

/// Shows actions behind a row when a finger pushes it aside. The same actions are in the menu of the row, for everyone who does not swipe.
struct SwipeRow<Content: View>: View {
    private static var cellWidth: Double { 56 }

    @Binding var isOpen: Bool
    let actions: [MenuAction]
    @ViewBuilder let content: () -> Content
    @State private var dragged: Double?

    private var width: Double { Double(actions.count) * Self.cellWidth }
    private var offset: Double { dragged ?? (isOpen ? -width : 0) }

    var body: some View {
        #if os(iOS)
            content()
                .background(.card)
                .overlay { if isOpen { Color.clear.contentShape(.rect).onTapGesture { move(false) } } }
                .offset(x: offset)
                .background(alignment: .trailing) { if offset < 0 { cells } }
                .clipped()
                .gesture(
                    SidePan(
                        isEnabled: !actions.isEmpty,
                        onChange: { distance in dragged = min(0, max(-width - 24, (isOpen ? -width : 0) + distance)) },
                        onEnd: { speed in
                            let isWide = -offset > width * (isOpen ? 0.7 : 0.3)
                            move(abs(speed) > 400 ? speed < 0 : isWide)
                        }))
        #else
            content().background(.card)
        #endif
    }

    private func move(_ isOpen: Bool) {
        withAnimation(.easeOut(duration: 0.15)) {
            dragged = nil
            self.isOpen = isOpen
        }
    }

    private var cells: some View {
        HStack(spacing: 0) {
            ForEach(actions) { action in
                Button {
                    move(false)
                    action.action()
                } label: {
                    VStack(spacing: 4) {
                        if let icon = action.icon { Icon(icon, size: 14) }
                        Text(verbatim: action.label).text(.xxs, .medium).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(action.isDestructive ? Tone.destructive : .ink)
                    .frame(width: Self.cellWidth)
                    .frame(maxHeight: .infinity)
                    .background(action.isDestructive ? Tone.destructive.faded(0.15) : .clear)
                    .overlay(alignment: .leading) { if !action.isDestructive { Hairline(isVertical: true) } }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(.card)
    }
}

#if os(iOS)
    /// A pan to the side, which leaves the ones up and down to the list.
    private struct SidePan: UIGestureRecognizerRepresentable {
        let isEnabled: Bool
        let onChange: (Double) -> Void
        let onEnd: (Double) -> Void

        final class Coordinator: NSObject, UIGestureRecognizerDelegate {
            func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
                guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
                let speed = pan.velocity(in: pan.view)
                return abs(speed.x) > abs(speed.y) * 1.5
            }
        }

        func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

        func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
            let recognizer = UIPanGestureRecognizer()
            recognizer.delegate = context.coordinator
            return recognizer
        }

        func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { recognizer.isEnabled = isEnabled }

        func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
            switch recognizer.state {
            case .changed: onChange(recognizer.translation(in: recognizer.view).x)
            case .ended: onEnd(recognizer.velocity(in: recognizer.view).x)
            case .cancelled, .failed: onEnd(0)
            default: break
            }
        }
    }
#endif
