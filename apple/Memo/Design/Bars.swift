import SwiftUI

/// A line of one point, as the design system draws them between everything.
struct Hairline: View {
    var isVertical = false
    var tone = Tone.border

    var body: some View {
        Rectangle().fill(tone).frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1).accessibilityHidden(true)
    }
}

enum BarHeight {
    static let bar = 40.0
    static let section = 36.0
    static let row = 56.0
}

/// Which side of a cell has a line.
enum CellLine { case none, leading, trailing }

private struct CellFrame: ViewModifier {
    let line: CellLine

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            if line == .leading { Hairline(isVertical: true) }
            content
            if line == .trailing { Hairline(isVertical: true) }
        }
    }
}

private struct CellStyle: ButtonStyle {
    let fill: (Bool) -> Tone
    let ink: (Bool) -> Tone
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Hovering { isHovered in
            let isLit = isHovered || configuration.isPressed
            configuration.label
                .foregroundStyle(ink(isLit))
                .frame(maxHeight: .infinity)
                .background(fill(isLit), ignoresSafeAreaEdges: [])
                .contentShape(.rect)
                .opacity(isEnabled ? 1 : 0.4)
        }
    }
}

/// A cell with words that fills a bar.
struct BarButton: View {
    enum Look { case plain, strong, signal }

    let label: String
    var icon: IconName?
    var trailing: IconName?
    var shortcut: String?
    var look = Look.plain
    var line = CellLine.leading
    var isActive = false
    var hasSelection = false
    var isBusy = false
    /// Says on the icon that there is something new.
    var hasMark = false
    var minWidth: Double = 80
    let action: () -> Void

    init(
        _ label: String, icon: IconName? = nil, trailing: IconName? = nil, shortcut: String? = nil, look: Look = .plain, line: CellLine = .leading,
        isActive: Bool = false, hasSelection: Bool = false, isBusy: Bool = false, hasMark: Bool = false, minWidth: Double = 80,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.icon = icon
        self.trailing = trailing
        self.shortcut = shortcut
        self.look = look
        self.line = line
        self.isActive = isActive
        self.hasSelection = hasSelection
        self.isBusy = isBusy
        self.hasMark = hasMark
        self.minWidth = minWidth
        self.action = action
    }

    private func fill(_ isLit: Bool) -> Tone {
        switch look {
        case .strong: .strong.faded(isLit ? 0.9 : 1)
        case .signal: .signal.faded(isLit ? 0.9 : 1)
        case .plain: isActive ? .strong : isLit || hasSelection ? .muted.faded(hasSelection ? 1 : 0.6) : .clear
        }
    }

    private func ink(_ isLit: Bool) -> Tone {
        switch look {
        case .strong: .onStrong
        case .signal: .onSignal
        case .plain: isActive ? .onStrong : isLit || hasSelection ? .ink : .mutedInk
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isBusy || icon != nil { BarIcon(icon: icon ?? .check, isBusy: isBusy, hasMark: hasMark) }
                Text(verbatim: label).lineLimit(1)
                if let trailing { Icon(trailing, size: 12) }
                if let shortcut, !Platform.isTouched { KeyLabel(shortcut) }
            }
            .text(.xxs, .medium)
            .fixedSize()
            .padding(.horizontal, 10)
            .frame(minWidth: minWidth)
        }
        .buttonStyle(CellStyle(fill: fill, ink: ink))
        .allowsHitTesting(!isBusy)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .modifier(CellFrame(line: line))
    }
}

/// A cell with a picture that fills a bar. Its name shows when the pointer rests on it.
struct BarIconButton: View {
    let label: String
    let icon: IconName
    var line = CellLine.leading
    var isActive = false
    var isBusy = false
    var hasMark = false
    var width: Double = 40
    let action: () -> Void

    init(
        _ label: String, _ icon: IconName, line: CellLine = .leading, isActive: Bool = false, isBusy: Bool = false, hasMark: Bool = false,
        width: Double = 40, action: @escaping () -> Void
    ) {
        self.label = label
        self.icon = icon
        self.line = line
        self.isActive = isActive
        self.isBusy = isBusy
        self.hasMark = hasMark
        self.width = width
        self.action = action
    }

    var body: some View {
        Button(action: action) { BarIcon(icon: icon, isBusy: isBusy, hasMark: hasMark).frame(width: width) }
            .buttonStyle(
                CellStyle(
                    fill: { isActive ? .ink.faded($0 ? 0.9 : 1) : $0 ? .muted.faded(0.6) : .clear }, ink: { isActive ? .background : $0 ? .ink : .mutedInk }))
            .allowsHitTesting(!isBusy)
            .accessibilityLabel(label)
            .accessibilityAddTraits(isActive ? .isSelected : [])
            .help(label)
            .modifier(CellFrame(line: line))
    }
}

/// The face of a cell that opens a menu.
struct BarIconFace: View {
    let icon: IconName
    var line = CellLine.leading
    var isActive = false
    var isOpen = false
    var width = 40.0

    init(_ icon: IconName, line: CellLine = .leading, isActive: Bool = false, isOpen: Bool = false, width: Double = 40) {
        self.icon = icon
        self.line = line
        self.isActive = isActive
        self.isOpen = isOpen
        self.width = width
    }

    var body: some View {
        Hovering { isHovered in
            BarIcon(icon: icon)
                .foregroundStyle(isActive ? Tone.background : isOpen || isHovered ? .ink : .mutedInk)
                .frame(width: width)
                .frame(maxHeight: .infinity)
                .background(isActive ? Tone.ink.faded(isHovered ? 0.9 : 1) : isOpen ? .muted : isHovered ? .muted.faded(0.6) : .clear, ignoresSafeAreaEdges: [])
                .contentShape(.rect)
        }
        .modifier(CellFrame(line: line))
    }
}

private struct BarIcon: View {
    let icon: IconName
    var isBusy = false
    var hasMark = false

    var body: some View {
        if isBusy {
            Spinner()
        } else {
            Icon(icon, size: 14).overlay(alignment: .topTrailing) {
                if hasMark { Rectangle().fill(.signal).frame(width: 6, height: 6).offset(x: 2, y: -2) }
            }
        }
    }
}

/// A cell of a bar that opens a menu.
struct BarMenu<Items: View>: View {
    let label: String
    let icon: IconName
    var line = CellLine.leading
    @ViewBuilder let items: () -> Items

    init(_ label: String, _ icon: IconName, line: CellLine = .leading, @ViewBuilder items: @escaping () -> Items) {
        self.label = label
        self.icon = icon
        self.line = line
        self.items = items
    }

    var body: some View {
        BoxMenu(content: items) { BarIconFace(icon, line: line, isOpen: $0) }
        .accessibilityLabel(label)
        .help(label)
    }
}

/// The bar over a screen or a column.
struct PageBar<Lead: View, Content: View, End: View>: View {
    var title: String?
    var isRail = false
    @ViewBuilder var lead: () -> Lead
    @ViewBuilder var content: () -> Content
    @ViewBuilder var end: () -> End

    init(
        _ title: String? = nil, isRail: Bool = false, @ViewBuilder lead: @escaping () -> Lead = { EmptyView() },
        @ViewBuilder content: @escaping () -> Content = { EmptyView() }, @ViewBuilder end: @escaping () -> End = { EmptyView() }
    ) {
        self.title = title
        self.isRail = isRail
        self.lead = lead
        self.content = content
        self.end = end
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                lead()
                HStack(spacing: 12) {
                    if let title {
                        Text(verbatim: title).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    }
                    content()
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                end()
            }
            .frame(height: BarHeight.bar - 1)
            Hairline()
        }
        .background(isRail ? Tone.sidebar : .card)
    }
}

/// The heading of a part of a screen.
struct SectionBar<End: View>: View {
    let title: String
    var eyebrow: String?
    var count: Int?
    @ViewBuilder var end: () -> End

    init(_ title: String, eyebrow: String? = nil, count: Int? = nil, @ViewBuilder end: @escaping () -> End = { EmptyView() }) {
        self.title = title
        self.eyebrow = eyebrow
        self.count = count
        self.end = end
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 10) {
                    if let eyebrow { Eyebrow(eyebrow) }
                    Text(verbatim: title).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    if let count { CountText(count) }
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                end()
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.card)
    }
}

struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text.uppercased()).text(.xxs, .medium, .mono).tracking(1.76).foregroundStyle(.mutedInk).lineLimit(1)
    }
}

struct CountText: View {
    let count: Int
    init(_ count: Int) { self.count = count }

    var body: some View {
        Text(count, format: .number).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk)
    }
}

/// The name of a key.
struct KeyLabel: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .text(.xxxs, .medium, .mono)
            .foregroundStyle(.mutedInk)
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(.muted, in: .rect(cornerRadius: 2))
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
    }
}

struct Badge: View {
    enum Look { case plain, outline, strong, signal, destructive, success, warning }

    let text: String
    var icon: IconName?
    var look = Look.plain

    private var ink: Tone {
        switch look {
        case .plain: .onSecondaryFill
        case .outline: .ink
        case .strong: .onStrong
        case .signal: .onSignal
        case .destructive: .destructive
        case .success: .success
        case .warning: .warning
        }
    }

    private var fill: Tone {
        switch look {
        case .plain: .secondaryFill
        case .outline: .clear
        case .strong: .strong
        case .signal: .signal
        case .destructive, .success, .warning: ink.faded(0.15)
        }
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Icon(icon, size: 12) }
            Text(verbatim: text).monospacedDigit()
        }
        .text(.xxs, .medium)
        .foregroundStyle(ink)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(fill, in: .rect(cornerRadius: 2))
        .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(look == .outline ? Tone.border : ink.faded(look == .plain ? 0 : 0.3)) }
        .fixedSize()
    }
}
