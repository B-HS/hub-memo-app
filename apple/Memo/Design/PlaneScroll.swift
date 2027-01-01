import SwiftUI

/// Moves what scrolls in both directions.
@Observable final class PlaneControl {
    fileprivate var position = ScrollPosition(point: .zero)
    @ObservationIgnored fileprivate var offset = CGPoint.zero

    func move(x: Double = 0, y: Double = 0) {
        guard x != 0 || y != 0 else { return }
        position.scrollTo(point: CGPoint(x: max(0, offset.x + x), y: max(0, offset.y + y)))
    }

    func move(toX x: Double) { position.scrollTo(point: CGPoint(x: max(0, x), y: offset.y)) }
}

extension EnvironmentValues {
    /// How much of what scrolls in both directions can be seen at once.
    @Entry var planeSize = CGSize.zero
}

/// Scrolls in both directions, with a thin thumb for each. What stands in it can stay at the upper or the left edge.
struct PlaneScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var control = PlaneControl()
    @State private var size = CGSize.zero
    @State private var vertical = ThumbMetrics()
    @State private var horizontal = ThumbMetrics()

    @Environment(\.floatingRoom) private var floatingRoom

    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }

    private struct Metrics: Equatable {
        var offset: CGPoint
        var vertical, horizontal: ThumbMetrics
    }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            if size.width > 0 { content().frame(minWidth: size.width, minHeight: size.height, alignment: .topLeading).environment(\.planeSize, size).environment(\.floatingRoom, 0) }
        }
        .contentMargins(.bottom, floatingRoom, for: .scrollContent)
        .scrollIndicators(.never)
        .defaultScrollAnchor(.topLeading)
        .scrollPosition(Bindable(control).position)
        .scrollBounceBehavior(.basedOnSize, axes: [.horizontal, .vertical])
        .onScrollGeometryChange(for: Metrics.self) { geometry in
            Metrics(
                offset: geometry.contentOffset,
                vertical: ThumbMetrics(offset: geometry.contentOffset.y, visible: geometry.containerSize.height, content: geometry.contentSize.height),
                horizontal: ThumbMetrics(offset: geometry.contentOffset.x, visible: geometry.containerSize.width, content: geometry.contentSize.width))
        } action: { _, new in
            control.offset = new.offset
            (vertical, horizontal) = (new.vertical, new.horizontal)
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .overlay(alignment: .topTrailing) { ScrollThumb(metrics: vertical) { control.position.scrollTo(y: $0) } }
        .overlay(alignment: .bottomLeading) { ScrollThumb(metrics: horizontal, axis: .horizontal) { control.position.scrollTo(x: $0) } }
        .environment(control)
    }
}

extension View {
    /// Keeps a view at the left edge of the plane that it scrolls in.
    @ViewBuilder func sticksToSide(_ isOn: Bool = true) -> some View {
        visualEffect { content, geometry in content.offset(x: isOn ? max(0, geometry.bounds(of: .scrollView)?.minX ?? 0) : 0) }
    }

    /// Keeps a view at the upper edge of the plane as long as there is something of what it belongs to below it. The view has to be as high as all of that,
    /// with its own part at the top.
    func sticksToTop(height: Double) -> some View {
        visualEffect { content, geometry in
            content.offset(y: min(max(0, geometry.bounds(of: .scrollView)?.minY ?? 0), max(0, geometry.size.height - height)))
        }
    }
}
