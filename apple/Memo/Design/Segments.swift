import SwiftUI

/// What one part of a control shows.
enum SegmentFace {
    case text(String)
    /// Letters of the mono font.
    case code(String)
    case icon(IconName, String)
    /// A line as thick as what it stands for.
    case thickness(Double, String)
}

/// A few choices beside each other, of which one holds.
struct Segments<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, face: SegmentFace)]
    let value: Value
    var isWide = true
    /// Without a frame of its own, as a cell of a bar.
    var isFlush = false
    /// Takes the whole width of what it stands in.
    var fillsWidth = false
    let onChange: (Value) -> Void

    var body: some View {
        if isFlush, fillsWidth {
            choices.accessibilityElement(children: .contain).accessibilityLabel(label)
        } else if isFlush {
            choices.fixedSize(horizontal: true, vertical: false).overlay(alignment: .trailing) { Hairline(isVertical: true) }
                .accessibilityElement(children: .contain).accessibilityLabel(label)
        } else {
            choices
                .frame(height: Platform.isPhone ? 42 : 30)
                .padding(1)
                .background(.card)
                .clipShape(.rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
        }
    }

    private var choices: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.value == value
                Button { onChange(option.value) } label: {
                    Hovering { isHovered in
                        face(option.face)
                            .foregroundStyle(isOn ? Tone.background : isHovered ? .ink : .mutedInk)
                            .padding(.horizontal, isFlush ? 12 : isWide ? 4 : 10)
                            .frame(maxWidth: fillsWidth || isWide && !isFlush ? .infinity : nil, maxHeight: .infinity)
                            .background(isOn ? Tone.ink : isHovered ? .muted.faded(0.6) : .clear, ignoresSafeAreaEdges: [])
                            .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
                if index < options.count - 1 { Hairline(isVertical: true) }
            }
        }
    }

    @ViewBuilder private func face(_ face: SegmentFace) -> some View {
        switch face {
        case .text(let text): Text(verbatim: text).text(.xxs, .medium).lineLimit(1)
        case .code(let text): Text(verbatim: text).text(.xxs, .regular, .mono).lineLimit(1)
        case .icon(let icon, let name): Icon(icon, size: 14).accessibilityLabel(name)
        case .thickness(let height, let name): Rectangle().frame(width: 16, height: height).accessibilityElement().accessibilityLabel(name)
        }
    }
}
