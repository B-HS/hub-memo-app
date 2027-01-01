import SwiftUI

/// One row of the sidebar, 36 points high. The narrow sidebar cuts off everything behind its picture, which stays where it is.
struct SidebarRow<Leading: View>: View {
    let label: String
    var count: Int?
    var shortcut: String?
    var isActive = false
    var isCollapsed = false
    var isLight = false
    var indent: Double = 16
    @ViewBuilder let icon: () -> Leading
    let action: () -> Void

    init(
        _ label: String, count: Int? = nil, shortcut: String? = nil, isActive: Bool = false, isCollapsed: Bool = false, isLight: Bool = false,
        indent: Double = 16, @ViewBuilder icon: @escaping () -> Leading, action: @escaping () -> Void
    ) {
        self.label = label
        self.count = count
        self.shortcut = shortcut
        self.isActive = isActive
        self.isCollapsed = isCollapsed
        self.isLight = isLight
        self.indent = indent
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: Platform.isPhone ? 14 : 10) {
                    icon()
                    Text(verbatim: label).text(.xs, isLight && !isActive ? .regular : .medium).lineLimit(1)
                        .opacity(isCollapsed ? 0 : 1)
                    Spacer(minLength: 0)
                    Group {
                        if let count { CountText(count) }
                        if let shortcut, !Platform.isTouched { KeyLabel(shortcut) }
                    }
                    .opacity(isCollapsed ? 0 : 1)
                }
                .foregroundStyle(isActive || isHovered ? Tone.onSidebarAccent : .sidebarInk)
                .padding(.leading, Platform.isPhone ? indent + 4 : indent)
                .padding(.trailing, Platform.isPhone ? 20 : 16)
                .frame(maxWidth: .infinity, minHeight: BarHeight.side, maxHeight: BarHeight.side, alignment: .leading)
                .background(isActive ? .sidebarAccent : isHovered ? .sidebarAccent.faded(0.7) : Tone.clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .help(isCollapsed ? label : "")
        .accessibilityLabel(label)
        .accessibilityValue(count.map(String.init) ?? "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

extension SidebarRow where Leading == Icon {
    init(
        _ label: String, _ icon: IconName, count: Int? = nil, shortcut: String? = nil, isActive: Bool = false, isCollapsed: Bool = false,
        action: @escaping () -> Void
    ) {
        self.init(label, count: count, shortcut: shortcut, isActive: isActive, isCollapsed: isCollapsed, icon: { Icon(icon) }, action: action)
    }
}

/// Rows of the sidebar that belong together.
struct SidebarGroup<Rows: View, End: View>: View {
    var label: String?
    /// The line of the name stays empty, so that the rows below do not move.
    var isLabelHidden = false
    @ViewBuilder let rows: () -> Rows
    @ViewBuilder let end: () -> End

    init(
        _ label: String? = nil, isLabelHidden: Bool = false, @ViewBuilder rows: @escaping () -> Rows, @ViewBuilder end: @escaping () -> End = { EmptyView() }
    ) {
        self.label = label
        self.isLabelHidden = isLabelHidden
        self.rows = rows
        self.end = end
    }

    var body: some View {
        VStack(spacing: 0) {
            if let label {
                HStack(spacing: 0) {
                    Text(verbatim: label).text(.xxs, .medium).foregroundStyle(.mutedInk).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    end()
                }
                .padding(.leading, Platform.isPhone ? 20 : 16)
                .frame(height: Platform.isPhone ? 44 : 28)
                .opacity(isLabelHidden ? 0 : 1)
                .disabled(isLabelHidden)
                .accessibilityHidden(isLabelHidden)
            }
            rows()
            Hairline()
        }
    }
}
