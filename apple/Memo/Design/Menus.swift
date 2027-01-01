import SwiftUI

/// Something that can be done, as a row of a menu.
struct MenuAction: Identifiable {
    let id: String
    let label: String
    var icon: IconName?
    var shortcut: String?
    var isDestructive = false
    var isDisabled = false
    /// Draws a line before it. The first destructive one has one anyway.
    var isApart = false
    /// Shows whether something is on. A menu with one of them leaves room for the mark in all rows.
    var isOn: Bool?
    /// Leaves open what the menu was opened from, such as a form.
    var isOfField = false
    let action: () -> Void

    init(
        _ id: String, _ label: String, _ icon: IconName? = nil, shortcut: String? = nil, isDestructive: Bool = false, isDisabled: Bool = false,
        isApart: Bool = false, isOn: Bool? = nil, action: @escaping () -> Void
    ) {
        self.id = id
        self.label = label
        self.icon = icon
        self.shortcut = shortcut
        self.isDestructive = isDestructive
        self.isDisabled = isDisabled
        self.isApart = isApart
        self.isOn = isOn
        self.action = action
    }
}

struct MenuRow: View {
    let action: MenuAction
    @Environment(\.isSystemMenu) private var isSystemMenu

    var body: some View { if isSystemMenu { systemRow } else { MenuCell(action: action) } }

    @ViewBuilder private var systemRow: some View {
        if let isOn = action.isOn {
            Toggle(isOn: Binding(get: { isOn }, set: { _ in action.action() })) { Text(verbatim: action.label) }.disabled(action.isDisabled)
        } else {
            Button(role: action.isDestructive ? .destructive : nil, action: action.action) {
                if let icon = action.icon { Label { Text(verbatim: action.label) } icon: { Image(icon.rawValue).renderingMode(.template) } } else { Text(verbatim: action.label) }
            }
            .disabled(action.isDisabled)
        }
    }

    #if os(macOS)
        static let height = 28.0
    #else
        static let height = Platform.isPhone ? 46.0 : 40.0
    #endif
}

private struct MenuCell: View {
    let action: MenuAction
    @Environment(Floating.self) private var floating
    @Environment(\.dismissFloating) private var dismiss

    var body: some View {
        Button {
            if action.isOfField { dismiss() } else { floating.dismissBoxes() }
            action.action()
        } label: {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    if let isOn = action.isOn { Icon(.check, size: 12).opacity(isOn ? 1 : 0).frame(width: 14) }
                    if let icon = action.icon { Icon(icon, size: 14) }
                    Text(verbatim: action.label).lineLimit(1)
                    Spacer(minLength: 0)
                    if let shortcut = action.shortcut, !Platform.isTouched { Text(verbatim: shortcut).text(.xxxs, .regular, .mono).foregroundStyle(.mutedInk) }
                }
                .text(.xs)
                .foregroundStyle(action.isDestructive ? Tone.destructive : .ink)
                .padding(.horizontal, 8)
                .frame(height: MenuRow.height)
                .background(isHovered ? (action.isDestructive ? .destructive.faded(0.1) : .muted) : Tone.clear, in: .rect(cornerRadius: 2))
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .disabled(action.isDisabled)
        .opacity(action.isDisabled ? 0.4 : 1)
        .accessibilityAddTraits(action.isOn == true ? .isSelected : [])
    }
}

struct MenuDivider: View {
    @Environment(\.isSystemMenu) private var isSystemMenu

    var body: some View { if isSystemMenu { Divider() } else { line } }
    private var line: some View { Hairline().padding(.horizontal, -4).padding(.vertical, 4) }
}

struct MenuHeading: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.isSystemMenu) private var isSystemMenu

    var body: some View { if isSystemMenu { Text(verbatim: text) } else { heading } }

    private var heading: some View {
        Text(verbatim: text).text(.xxs, .medium).tracking(0.3).foregroundStyle(.mutedInk).padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The rows of a menu, with lines where they belong.
struct MenuRows: View {
    let actions: [MenuAction]

    var body: some View {
        let firstDestructive = actions.firstIndex(where: \.isDestructive)
        ForEach(Array(actions.enumerated()), id: \.element.id) { index, action in
            if index > 0, action.isApart || index == firstDestructive { MenuDivider() }
            MenuRow(action: action)
        }
    }
}

/// What a menu stands in. A long one scrolls.
struct MenuFrame<Items: View>: View {
    var width: CGFloat?
    @ViewBuilder let items: () -> Items
    @State private var height = 0.0

    var body: some View {
        ThinScroll {
            VStack(alignment: .leading, spacing: 0, content: items)
                .padding(4)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
        }
        .frame(height: min(height, 480))
        .frame(minWidth: 176, idealWidth: width, maxWidth: width ?? 320)
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// A view that opens a menu below it.
struct BoxMenu<Items: View, Label: View>: View {
    var place = FloatingPlace.below
    var alignsEnd = true
    var width: CGFloat?
    @ViewBuilder let items: () -> Items
    @ViewBuilder let label: (Bool) -> Label
    @State private var isOpen = false

    init(
        place: FloatingPlace = .below, alignsEnd: Bool = true, width: CGFloat? = nil, @ViewBuilder content: @escaping () -> Items,
        @ViewBuilder label: @escaping (Bool) -> Label
    ) {
        self.place = place
        self.alignsEnd = alignsEnd
        self.width = width
        items = content
        self.label = label
    }

    var body: some View {
        Button { isOpen.toggle() } label: { label(isOpen) }
            .buttonStyle(.plain)
            .box(isPresented: $isOpen, place: place, alignsEnd: alignsEnd) { MenuFrame(width: width, items: items) }
    }
}

/// Opens actions with a right click or a long press.
private struct ActionMenu: ViewModifier {
    let actions: () -> [MenuAction]
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    @Environment(Floating.self) private var floating

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            #if os(macOS)
                .overlay { RightClickArea(onClick: open) }
            #else
                .gesture(LongPress(onPress: open))
            #endif
            .accessibilityActions {
                ForEach(actions()) { action in Button(action.label, action: action.action) }
            }
    }

    private func open(at point: CGPoint) {
        let actions = actions()
        guard !actions.isEmpty else { return }
        let anchor = CGRect(x: frame.minX + point.x, y: frame.minY + point.y, width: 0, height: 0)
        let rows = BoxFrame { MenuFrame { MenuRows(actions: actions) } }
        floating.show(FloatingItem(id: id, kind: .box(anchor: anchor, place: .point, alignsEnd: false), content: AnyView(rows), onDismiss: {}))
    }
}

extension View {
    func actionMenu(_ actions: @escaping () -> [MenuAction]) -> some View { modifier(ActionMenu(actions: actions)) }
}

#if os(macOS)
    private struct RightClickArea: NSViewRepresentable {
        let onClick: (CGPoint) -> Void

        final class Area: NSView {
            var onClick: (CGPoint) -> Void = { _ in }
            override var isFlipped: Bool { true }

            /// Lets every other event through to the view below.
            override func hitTest(_ point: NSPoint) -> NSView? {
                guard let event = NSApp.currentEvent else { return nil }
                let isSecondary = event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
                return isSecondary ? super.hitTest(point) : nil
            }

            override func rightMouseDown(with event: NSEvent) { onClick(convert(event.locationInWindow, from: nil)) }
            override func mouseDown(with event: NSEvent) { onClick(convert(event.locationInWindow, from: nil)) }
        }

        func makeNSView(context: Context) -> Area { Area() }
        func updateNSView(_ area: Area, context: Context) { area.onClick = onClick }
    }
#else
    private struct LongPress: UIGestureRecognizerRepresentable {
        let onPress: (CGPoint) -> Void

        func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
            let recognizer = UILongPressGestureRecognizer()
            recognizer.minimumPressDuration = 0.45
            return recognizer
        }

        func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
            guard recognizer.state == .began else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onPress(context.converter.localLocation)
        }
    }
#endif
