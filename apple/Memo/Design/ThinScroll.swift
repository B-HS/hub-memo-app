import SwiftUI

/// How the thumb of a scrolled view stands, by the rules of `VirtualScroll` in Sharpening.
nonisolated struct ThumbMetrics: Equatable {
    static let minLength = 28.0
    static let margin = 4.0

    var length = 0.0
    var offset = 0.0
    var range = 0.0
    var travel = 0.0
    /// Where what is written ends, for what stands in the middle.
    var end = 0.0
    var visible = 0.0

    var canScroll: Bool { range > 0.5 && length > 0 }

    init() {}

    init(offset: Double, visible: Double, content: Double, end: Double = 0) {
        (self.end, self.visible) = (end, visible)
        range = max(0, content - visible)
        let track = max(0, visible - 2 * Self.margin)
        guard range > 0.5, track > 0 else { return }
        length = min(track, max(Self.minLength, visible / content * track))
        travel = track - length
        self.offset = min(max(offset / range, 0), 1) * travel
    }
}

/// As high as its content, and scrolled when that is more than `maxHeight`.
struct BoundedScroll<Content: View>: View {
    let maxHeight: Double
    @ViewBuilder let content: () -> Content
    @State private var height = 0.0

    init(_ maxHeight: Double, @ViewBuilder content: @escaping () -> Content) {
        self.maxHeight = maxHeight
        self.content = content
    }

    @Environment(\.isPhoneSheet) private var isPhoneSheet

    var body: some View {
        let shown = min(height, isPhoneSheet ? maxHeight * 1.25 : maxHeight)
        // A sheet can have less room than that, as over the keyboard.
        ThinScroll { content().onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 } }
            .frame(minHeight: isPhoneSheet ? min(shown, 120) : shown, idealHeight: shown, maxHeight: shown)
            // Only what fills a screen has something floating over its end.
            .environment(\.floatingRoom, 0)
    }
}

/// The thumb of a scroll view, in place of the one of the system. It hides by itself after a while.
struct ScrollThumb: View {
    private static let hideDelay = Duration.milliseconds(1200)

    let metrics: ThumbMetrics
    var axis = Axis.vertical
    let onScroll: (Double) -> Void

    @State private var isVisible = false
    @State private var isHeld = false
    @State private var isHovered = false
    @State private var dragStart: Double?
    @State private var hiding: Task<Void, Never>?

    var body: some View {
        thumb.onChange(of: metrics) { old, new in
            if old.offset != new.offset, old.range == new.range { reveal() }
        }
    }

    @ViewBuilder private var thumb: some View {
        let isWide = isHovered || isHeld
        if metrics.canScroll {
            RoundedRectangle(cornerRadius: 1)
                .fill(.ink.faded(isWide ? 0.55 : 0.35))
                .frame(width: axis == .vertical ? (isWide ? 6 : 4) : metrics.length, height: axis == .vertical ? metrics.length : (isWide ? 6 : 4))
                .padding(axis == .vertical ? .leading : .top, 6)
                .padding(axis == .vertical ? .trailing : .bottom, 2)
                .contentShape(.rect)
                .onHover { isOver in
                    isHovered = isOver
                    reveal()
                }
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = dragStart ?? metrics.offset
                            (dragStart, isHeld) = (start, true)
                            let moved = start + (axis == .vertical ? drag.translation.height : drag.translation.width)
                            onScroll(metrics.travel > 0 ? min(max(moved / metrics.travel, 0), 1) * metrics.range : 0)
                        }
                        .onEnded { _ in
                            (dragStart, isHeld) = (nil, false)
                            reveal()
                        }
                )
                .offset(x: axis == .vertical ? 0 : ThumbMetrics.margin + metrics.offset, y: axis == .vertical ? ThumbMetrics.margin + metrics.offset : 0)
                .opacity(isVisible || isWide ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: isVisible)
                .accessibilityHidden(true)
        }
    }

    private func reveal() {
        isVisible = true
        hiding?.cancel()
        hiding = Task {
            try? await Task.sleep(for: Self.hideDelay)
            if !Task.isCancelled { isVisible = false }
        }
    }
}

/// A scroll view with a thin thumb.
extension EnvironmentValues {
    /// How much of the lower end of a screen something floats over. What scrolls up and down leaves as much after its end.
    @Entry var floatingRoom = 0.0
}

struct ThinScroll<Content: View>: View {
    let axis: Axis
    @ViewBuilder let content: () -> Content
    @State private var metrics = ThumbMetrics()
    @State private var position = ScrollPosition()
    @Environment(\.floatingRoom) private var floatingRoom

    init(_ axis: Axis = .vertical, @ViewBuilder content: @escaping () -> Content) {
        self.axis = axis
        self.content = content
    }

    var body: some View {
        ScrollView(axis == .vertical ? .vertical : .horizontal) { content().environment(\.floatingRoom, 0) }
            .contentMargins(.bottom, axis == .vertical ? floatingRoom : 0, for: .scrollContent)
            .scrollIndicators(.never)
            .scrollPosition($position)
            .onScrollGeometryChange(for: ThumbMetrics.self) { geometry in
                axis == .vertical
                    ? ThumbMetrics(
                        offset: geometry.contentOffset.y + geometry.contentInsets.top, visible: geometry.containerSize.height,
                        content: geometry.contentSize.height + geometry.contentInsets.top + geometry.contentInsets.bottom)
                    : ThumbMetrics(
                        offset: geometry.contentOffset.x + geometry.contentInsets.leading, visible: geometry.containerSize.width,
                        content: geometry.contentSize.width)
            } action: { _, new in
                metrics = new
            }
            .overlay(alignment: axis == .vertical ? .topTrailing : .bottomLeading) {
                ScrollThumb(metrics: metrics, axis: axis) { place in
                    if axis == .vertical { position.scrollTo(y: place) } else { position.scrollTo(x: place) }
                }
            }
    }
}
