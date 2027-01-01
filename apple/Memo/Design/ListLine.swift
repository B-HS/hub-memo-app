import MemoKit
import SwiftUI

/// A row of a list with a name, and with more words below it where there are any.
struct ListLine<Leading: View, Trailing: View, Side: View>: View {
    let title: String
    var description: String?
    var isCurrent = false
    var background = Tone.clear
    var action: (() -> Void)?
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing
    /// A button of its own at the end.
    @ViewBuilder let side: () -> Side

    init(
        _ title: String, description: String? = nil, isCurrent: Bool = false, background: Tone = .clear, action: (() -> Void)? = nil,
        @ViewBuilder leading: @escaping () -> Leading, @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder side: @escaping () -> Side = { EmptyView() }
    ) {
        self.title = title
        self.description = description
        self.isCurrent = isCurrent
        self.background = background
        self.action = action
        self.leading = leading
        self.trailing = trailing
        self.side = side
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if let action {
                    Button(action: action) { Hovering { isHovered in line.background(isHovered || isCurrent ? .muted.faded(0.45) : Tone.clear).contentShape(.rect) } }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isCurrent ? .isSelected : [])
                } else {
                    line
                }
                side()
            }
            .frame(height: (description == nil ? BarHeight.section : BarHeight.row) - 1)
            Hairline()
        }
        .background(background)
    }

    private var line: some View {
        HStack(spacing: 10) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                if let description { Text(verbatim: description).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, Hand.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// A badge that is pressed to choose what it names.
struct ChoiceBadge: View {
    let text: String
    let isChosen: Bool
    /// For a choice that is on without being chosen, as a tag that is shut out.
    var isExcluded = false
    var label: String?
    var color: OptionColor?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let color { Rectangle().fill(color.paint).frame(width: 8, height: 8) }
                Text(verbatim: text)
            }
                .text(.xxs, .medium)
                .strikethrough(isExcluded)
                .lineLimit(1)
                .foregroundStyle(isChosen ? Tone.onStrong : isExcluded ? .mutedInk : .ink)
                .padding(.horizontal, Platform.isPhone ? 12 : 6)
                .frame(height: Platform.isPhone ? 34 : 20)
                .background(isChosen ? Tone.strong : .clear, in: .rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isChosen ? Tone.clear : .border) }
                .contentShape(.rect.inset(by: Platform.isPhone ? -3 : Platform.isTouched ? -5 : 0))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? text)
        .accessibilityAddTraits(isChosen || isExcluded ? .isSelected : [])
    }
}

/// The kinds that a list can be narrowed to, one at a time, in a row above it.
struct FilterChips<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, name: String)]
    let value: Value
    let onChange: (Value) -> Void

    var body: some View {
        VStack(spacing: 0) {
            FlowLayout(spacing: Platform.isPhone ? 8 : 6, lineSpacing: Platform.isPhone ? 8 : Platform.isTouched ? 12 : 6) {
                ForEach(options, id: \.value) { option in
                    ChoiceBadge(text: option.name, isChosen: option.value == value) { onChange(option.value) }
                }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.muted.faded(0.2))
            Hairline()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Reads on when it comes into view, and after a failure only when the user says so.
struct ListEnd: View {
    let hasFailed: Bool
    let onLoad: () async -> Void
    @Environment(\.words) private var words

    var body: some View {
        if hasFailed {
            EmptyBox(words("listEnd.failed"), description: words("listEnd.failedDescription")) {
                BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await onLoad() } }
            }
        } else {
            HStack(spacing: 8) {
                Spinner()
                Text(verbatim: words("listEnd.loading")).text(.xxs).foregroundStyle(.mutedInk)
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .task { await onLoad() }
        }
    }
}
