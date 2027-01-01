import MemoKit
import SwiftUI

/// Where something floats with regard to what it belongs to.
enum FloatingPlace {
    case below, above, trailing
    /// At a point, as the menu of a right click.
    case point
}

struct FloatingItem: Identifiable {
    enum Kind {
        /// Closes with a press anywhere else.
        case box(anchor: CGRect, place: FloatingPlace, alignsEnd: Bool)
        /// Stands beside something and leaves every press to what is below it, as choices for what is being typed do.
        case choices(anchor: CGRect)
        /// Stands over everything, in the middle.
        case dialog
        /// Takes the whole screen of a phone.
        case screen
        /// Comes up from the lower edge of a phone.
        case drawer
        /// Only tells something and takes no press.
        case hint(anchor: CGRect, place: FloatingPlace)
    }

    let id: UUID
    let kind: Kind
    let content: AnyView
    let onDismiss: () -> Void
}

/// What stands over a window: menus, boxes and dialogs, the last one on top.
@Observable final class Floating {
    private(set) var items: [FloatingItem] = []

    func show(_ item: FloatingItem) {
        if let index = items.firstIndex(where: { $0.id == item.id }) { items[index] = item } else { items.append(item) }
    }

    /// Takes something away, with everything that was opened from it.
    func hide(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.removeSubrange(index...)
    }

    /// Closes what is on top. Returns whether there was something.
    @discardableResult
    func dismissTop() -> Bool {
        guard let item = items.last else { return false }
        item.onDismiss()
        hide(item.id)
        return true
    }

    /// Closes the boxes and leaves a dialog below them open.
    func dismissBoxes() {
        while let item = items.last, item.isBox {
            item.onDismiss()
            hide(item.id)
        }
    }

    var hasDialog: Bool { items.contains { !$0.isBox } }
}

extension FloatingItem {
    var isBox: Bool {
        switch kind {
        case .box, .hint, .choices: true
        case .dialog, .screen, .drawer: false
        }
    }
}

extension EnvironmentValues {
    /// Closes what the view stands in.
    @Entry var dismissFloating: () -> Void = {}
    /// Whether it comes up from the lower edge of a phone, as what the system shows there does.
    @Entry var isPhoneSheet = false
    /// Whether buttons stand at the end of such a sheet, where they share its width.
    @Entry var isSheetFooter = false
}

/// Draws a window and what floats over it.
struct FloatingHost<Content: View>: View {
    @State private var floating = Floating()
    @State private var toasts = Toasts()
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .environment(floating)
            .environment(toasts)
            .accessibilityHidden(floating.hasDialog)
            .overlay {
                ZStack {
                    ForEach(floating.items) { item in
                        FloatingLayer(item: item) {
                            item.onDismiss()
                            floating.hide(item.id)
                        }
                        .environment(\.dismissFloating) {
                            item.onDismiss()
                            floating.hide(item.id)
                        }
                    }
                    ToastStack()
                }
                .environment(floating)
                .environment(toasts)
            }
            .background {
                Button("") { floating.dismissTop() }.keyboardShortcut(.cancelAction).opacity(0).disabled(floating.items.isEmpty)
                    .accessibilityHidden(true)
            }
    }
}

enum PhoneSheetHeight {
    /// For what takes all the room that a sheet can have.
    static let whole: CGFloat = 4000
}

/// A handle with what belongs to it: as high as that asks for, but never higher than its room. What scrolls in it gives way first.
private struct SheetHeight: Layout {
    let room: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let (width, heights) = (proposal.width ?? 0, heights(of: subviews, width: proposal.width))
        return CGSize(width: width, height: heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var y = bounds.minY
        for (view, height) in zip(subviews, heights(of: subviews, width: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: height))
            y += height
        }
    }

    private func heights(of subviews: Subviews, width: CGFloat?) -> [CGFloat] {
        guard let first = subviews.first else { return [] }
        let handle = first.sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        return [handle] + subviews.dropFirst().map { view in
            min(view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height, max(0, room - handle))
        }
    }
}

/// What is asked or shown over a screen of a phone. It goes away when it is pulled down.
private struct PhoneSheet: View {
    let content: AnyView
    let room: Double
    let isShown: Bool
    let onDismiss: () -> Void
    @State private var pulled = 0.0
    /// The system darkens the screen and draws the question by itself.
    @State private var isSystemQuestion = false
    @Environment(\.accessibilityReduceMotion) private var isStill

    private var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34, style: .continuous) }

    var body: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(.shade).ignoresSafeArea().opacity(isShown && !isSystemQuestion ? 1 : 0).onTapGesture(perform: onDismiss).accessibilityHidden(true)
            SheetHeight(room: max(0, room - 8)) {
                Capsule().fill(.mutedInk.faded(0.5)).frame(width: 36, height: 5).padding(.top, 8).padding(.bottom, 2).frame(maxWidth: .infinity).contentShape(.rect).gesture(pull)
                    .accessibilityHidden(true)
                content.environment(\.isPhoneSheet, true).environment(\.isPhoneScreen, false).environment(\.shellWidth, .phone)
            }
            .background { shape.fill(.popover).ignoresSafeArea(edges: .bottom) }
            // What is measured while the sheet comes up moves with it.
            .geometryGroup()
            .onPreferenceChange(IsSystemQuestion.self) { isSystemQuestion = $0 }
            .opacity(isSystemQuestion ? 0 : 1)
            .offset(y: isShown ? pulled : isStill ? 0 : room + 60)
            .opacity(isShown || !isStill ? 1 : 0)
            .accessibilityAddTraits(.isModal)
            .accessibilityAction(.escape, onDismiss)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pull: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { pulled = max(0, $0.translation.height) }
            .onEnded { drag in if drag.predictedEndTranslation.height > 180 { onDismiss() } else { withAnimation(.snappy) { pulled = 0 } } }
    }
}

private struct FloatingLayer: View {
    let item: FloatingItem
    let onDismiss: () -> Void
    @State private var size = CGSize.zero
    @State private var isShown = false

    var body: some View {
        GeometryReader { window in
            // Anchors count from the corner of the screen or window, since what they belong to may stand in a view of the system.
            let corner = window.frame(in: .global).origin
            switch item.kind {
            case .box(let anchor, let place, let alignsEnd):
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(.rect).onTapGesture(perform: onDismiss).accessibilityHidden(true)
                    box(self.place(size, by: anchor.offsetBy(dx: -corner.x, dy: -corner.y), place, alignsEnd, in: window.size))
                }
            case .choices(let anchor):
                box(self.place(size, by: anchor.offsetBy(dx: -corner.x, dy: -corner.y), .below, false, in: window.size))
            case .hint(let anchor, let place):
                box(self.place(size, by: anchor.offsetBy(dx: -corner.x, dy: -corner.y), place, false, in: window.size)).allowsHitTesting(false)
            case .dialog where Platform.isPhone, .drawer where Platform.isPhone:
                PhoneSheet(content: item.content, room: window.size.height, isShown: isShown, onDismiss: onDismiss)
            case .dialog:
                ZStack {
                    Rectangle().fill(.shade).ignoresSafeArea().onTapGesture(perform: onDismiss).accessibilityHidden(true)
                    item.content
                        .accessibilityAddTraits(.isModal)
                        .frame(maxWidth: window.size.width - 32, maxHeight: window.size.height - 32)
                        .opacity(isShown ? 1 : 0)
                        .offset(y: isShown ? 0 : 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .screen:
                item.content.accessibilityAddTraits(.isModal).frame(maxWidth: .infinity, maxHeight: .infinity).opacity(isShown ? 1 : 0)
            case .drawer:
                ZStack(alignment: .bottom) {
                    Rectangle().fill(.shade).ignoresSafeArea().onTapGesture(perform: onDismiss).accessibilityHidden(true)
                    item.content
                        .accessibilityAddTraits(.isModal)
                        .frame(maxHeight: window.size.height * 0.85)
                        .background { Rectangle().fill(.popover).ignoresSafeArea(edges: .bottom) }
                        .offset(y: isShown ? 0 : window.size.height)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear { withAnimation(item.isBox ? .easeOut(duration: 0.12) : Platform.isPhone ? .smooth(duration: 0.32) : .easeOut(duration: 0.18)) { isShown = true } }
    }

    private func box(_ origin: CGPoint) -> some View {
        item.content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .opacity(isShown && size != .zero ? 1 : 0)
            .offset(x: origin.x, y: origin.y)
    }

    /// Puts the box beside its anchor, on the other side where it has no room, and within the window.
    private func place(_ size: CGSize, by anchor: CGRect, _ place: FloatingPlace, _ alignsEnd: Bool, in window: CGSize) -> CGPoint {
        let (gap, margin) = (4.0, 8.0)
        var origin = CGPoint(x: alignsEnd ? anchor.maxX - size.width : anchor.minX, y: anchor.maxY + gap)
        switch place {
        case .below: if origin.y + size.height > window.height - margin, anchor.minY - gap - size.height > margin { origin.y = anchor.minY - gap - size.height }
        case .above:
            origin.y = anchor.minY - gap - size.height
            if origin.y < margin { origin.y = anchor.maxY + gap }
        case .trailing: origin = CGPoint(x: anchor.maxX + gap, y: anchor.midY - size.height / 2)
        case .point: origin = CGPoint(x: anchor.minX, y: anchor.minY)
        }
        origin.x = min(max(origin.x, margin), max(margin, window.width - size.width - margin))
        origin.y = min(max(origin.y, margin), max(margin, window.height - size.height - margin))
        return origin
    }
}

/// Shows a box beside a view while `isPresented` holds.
private struct FloatingBox<Box: View>: ViewModifier {
    @Binding var isPresented: Bool
    let place: FloatingPlace
    let alignsEnd: Bool
    @ViewBuilder let box: () -> Box

    @State private var id = UUID()
    @State private var anchor = CGRect.zero
    @Environment(Floating.self) private var floating
    @Environment(\.people) private var people

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                anchor = frame
                if isPresented { show() }
            }
            .onChange(of: isPresented) { if isPresented { show() } else { floating.hide(id) } }
            .onDisappear { floating.hide(id) }
    }

    private func show() {
        let item = FloatingItem(
            id: id, kind: .box(anchor: anchor, place: place, alignsEnd: alignsEnd),
            content: AnyView(BoxFrame(content: box).environment(\.people, people)), onDismiss: { isPresented = false })
        floating.show(item)
    }
}

struct BoxFrame<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Platform.isPhone ? 20 : 0, style: .continuous)
        content().clipShape(shape).overlay { shape.strokeBorder(.border) }.background { shape.fill(.popover).shadow(color: .black.opacity(0.18), radius: 8, y: 4) }
    }
}

/// Shows a dialog over the window, or a drawer on a phone, while `item` is there.
private struct FloatingDialog<Item, Box: View>: ViewModifier {
    @Binding var item: Item?
    let isDrawer: Bool
    @ViewBuilder let box: (Item) -> Box

    @State private var id = UUID()
    @Environment(Floating.self) private var floating
    @Environment(\.people) private var people

    func body(content: Content) -> some View {
        content
            .onChange(of: item == nil, initial: true) { _, isMissing in
                guard !isMissing, let item else { return floating.hide(id) }
                floating.show(
                    FloatingItem(
                        id: id, kind: isDrawer ? .drawer : .dialog, content: AnyView(box(item).environment(\.people, people)),
                        onDismiss: { self.item = nil }))
            }
            .onDisappear { floating.hide(id) }
    }
}

extension View {
    func box(
        isPresented: Binding<Bool>, place: FloatingPlace = .below, alignsEnd: Bool = false, @ViewBuilder content: @escaping () -> some View
    ) -> some View {
        modifier(FloatingBox(isPresented: isPresented, place: place, alignsEnd: alignsEnd, box: content))
    }

    func dialog<Item>(item: Binding<Item?>, isDrawer: Bool = false, @ViewBuilder content: @escaping (Item) -> some View) -> some View {
        modifier(FloatingDialog(item: item, isDrawer: isDrawer, box: content))
    }

    func dialog(isPresented: Binding<Bool>, isDrawer: Bool = false, @ViewBuilder content: @escaping () -> some View) -> some View {
        let item = Binding<Bool?>(get: { isPresented.wrappedValue ? true : nil }, set: { isPresented.wrappedValue = $0 != nil })
        return dialog(item: item, isDrawer: isDrawer) { _ in content() }
    }
}
