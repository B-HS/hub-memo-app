import MemoKit
import SwiftUI

/// A field that opens a list of names, of which one holds.
struct OptionBox<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, name: String)]
    let value: Value
    /// The value that says that nothing was chosen.
    var none: Value?
    var isMono = false
    var width: Double?
    let onChange: (Value) -> Void

    var body: some View {
        BoxMenu(alignsEnd: false, width: width.map { max($0, 176) }) {
            MenuRows(
                actions: options.enumerated().map { index, option in
                    var action = MenuAction(String(index), option.name, isOn: option.value == value) { onChange(option.value) }
                    action.isOfField = true
                    return action
                })
        } label: { _ in
            HStack(spacing: 8) {
                Text(verbatim: options.first { $0.value == value }?.name ?? "").text(.xs, .regular, isMono ? .mono : .sans).lineLimit(1)
                    .foregroundStyle(value == none ? Tone.mutedInk : .ink)
                Spacer(minLength: 0)
                Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk)
            }
            .padding(.horizontal, 10)
            .frame(width: width.map { CGFloat($0) }, height: Hand.field)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityValue(options.first { $0.value == value }?.name ?? "")
    }
}

/// A field with its name above it.
struct FormField<Content: View>: View {
    let label: String
    var hint: String?
    var error: String?
    @ViewBuilder let content: () -> Content

    init(_ label: String, hint: String? = nil, error: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.label = label
        self.hint = hint
        self.error = error
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: label).text(.xs, .medium).foregroundStyle(.ink)
            content()
            if let error {
                Text(verbatim: error).text(.xxs, lineHeight: 15).foregroundStyle(.destructive)
            } else if let hint {
                Text(verbatim: hint).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A switch with its name, and with more words below it where they are needed.
struct SwitchField: View {
    let label: String
    var hint: String?
    let isOn: Bool
    let onChange: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ label: String, hint: String? = nil, isOn: Bool, onChange: @escaping (Bool) -> Void) {
        self.label = label
        self.hint = hint
        self.isOn = isOn
        self.onChange = onChange
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: label).text(.xs, .medium, lineHeight: 16).foregroundStyle(.ink)
                if let hint { Text(verbatim: hint).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            BoxSwitch(label: label, isOn: isOn, onChange: onChange)
        }
        .opacity(isEnabled ? 1 : 0.4)
    }
}

/// A field that opens a list of colors.
struct ColorBox: View {
    let label: String
    let value: OptionColor?
    /// The choice of no color, with what stands for it then.
    var none: (name: String, tone: Tone)?
    var width: Double?
    let onChange: (OptionColor?) -> Void
    @Environment(\.words) private var words

    private func name(_ color: OptionColor?) -> String { color.map { words("database.color.\($0.rawValue)") } ?? none?.name ?? "" }
    private func swatch(_ color: OptionColor?) -> some View { RoundedRectangle(cornerRadius: 1).fill(color?.paint ?? none?.tone ?? .muted).frame(width: 12, height: 12) }

    var body: some View {
        BoxMenu(alignsEnd: false, width: 176) {
            ColorRows(colors: (none == nil ? [] : [nil]) + OptionColor.allCases.map(Optional.some), value: value, name: name, swatch: { AnyView(swatch($0)) }, onChange: onChange)
        } label: { _ in
            HStack(spacing: 8) {
                swatch(value)
                Text(verbatim: name(value)).text(.xs).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk)
            }
            .padding(.horizontal, 10)
            .frame(width: width.map { CGFloat($0) }, height: Hand.field)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityValue(name(value))
    }

    private struct ColorRows: View {
        let colors: [OptionColor?]
        let value: OptionColor?
        let name: (OptionColor?) -> String
        let swatch: (OptionColor?) -> AnyView
        let onChange: (OptionColor?) -> Void
        @Environment(\.dismissFloating) private var dismiss

        var body: some View {
            BoundedScroll(320) {
                VStack(spacing: 0) {
                    ForEach(colors, id: \.self) { color in
                        PickRow(isChosen: color == value) {
                            dismiss()
                            onChange(color)
                        } label: {
                            swatch(color)
                            Text(verbatim: name(color)).lineLimit(1)
                        }
                    }
                }
            }
        }
    }
}

/// A few choices below each other, of which one holds.
struct RadioChoices<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, name: String)]
    let value: Value
    let onChange: (Value) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(options, id: \.value) { option in
                let isOn = option.value == value
                Button { onChange(option.value) } label: {
                    HStack(spacing: 8) {
                        Circle().strokeBorder(isOn ? Tone.ink : .field).frame(width: 16, height: 16).overlay { if isOn { Circle().fill(.ink).frame(width: 8, height: 8) } }
                        Text(verbatim: option.name).text(.xs).foregroundStyle(.ink).lineLimit(1)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// A field that opens a list of names, each with a color before it.
struct SwatchBox<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, name: String, tone: Tone)]
    let value: Value
    let onChange: (Value) -> Void

    private func swatch(_ tone: Tone) -> some View { RoundedRectangle(cornerRadius: 1).fill(tone).frame(width: 12, height: 12) }

    var body: some View {
        let chosen = options.first { $0.value == value }
        BoxMenu(alignsEnd: false, width: 224) {
            BoundedScroll(320) { SwatchRows(options: options, value: value, onChange: onChange) }
        } label: { _ in
            HStack(spacing: 8) {
                if let chosen { swatch(chosen.tone) }
                Text(verbatim: chosen?.name ?? "").text(.xs).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk)
            }
            .padding(.horizontal, 10)
            .frame(height: Hand.field)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .contentShape(.rect)
        }
        .accessibilityLabel(label)
        .accessibilityValue(chosen?.name ?? "")
    }

    private struct SwatchRows: View {
        let options: [(value: Value, name: String, tone: Tone)]
        let value: Value
        let onChange: (Value) -> Void
        @Environment(\.dismissFloating) private var dismiss

        var body: some View {
            VStack(spacing: 0) {
                ForEach(options, id: \.value) { option in
                    PickRow(isChosen: option.value == value) {
                        dismiss()
                        onChange(option.value)
                    } label: {
                        RoundedRectangle(cornerRadius: 1).fill(option.tone).frame(width: 12, height: 12)
                        Text(verbatim: option.name).lineLimit(1)
                    }
                }
            }
        }
    }
}
