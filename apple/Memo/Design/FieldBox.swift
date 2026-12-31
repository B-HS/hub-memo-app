import MemoKit
import SwiftUI

/// One line to write into, with cancel and apply, for a box beside a button.
struct FieldBox: View {
    let label: String
    var hint: String?
    let applyLabel: String
    var placeholder = ""
    var maxLength = 2000
    /// What is wrong with a text, if anything.
    var getError: (String) -> String? = { _ in nil }
    let onCancel: () -> Void
    let onApply: (String) -> Void

    @State private var text: String
    @State private var isChecked = false
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    init(
        _ label: String, value: String = "", hint: String? = nil, applyLabel: String, placeholder: String = "", maxLength: Int = 2000,
        getError: @escaping (String) -> String? = { _ in nil }, onCancel: @escaping () -> Void, onApply: @escaping (String) -> Void
    ) {
        self.label = label
        self.hint = hint
        self.applyLabel = applyLabel
        self.placeholder = placeholder
        self.maxLength = maxLength
        self.getError = getError
        self.onCancel = onCancel
        self.onApply = onApply
        _text = State(initialValue: value)
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let error = isChecked ? getError(trimmed) : nil
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: label).text(.xs, .medium).foregroundStyle(.ink)
                TextBox(label: label, text: $text, placeholder: placeholder, hasError: error != nil, onSubmit: apply)
                    .focused($isFocused)
                    .onChange(of: text) { if text.count > maxLength { text = String(text.prefix(maxLength)) } }
                if let note = error ?? hint { Text(verbatim: note).text(.xxs, lineHeight: 15).foregroundStyle(error == nil ? .mutedInk : .destructive) }
            }
            .padding(12)
            Hairline()
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                BoxButton(words("cancel"), look: .ghost, size: .sm, action: onCancel)
                BoxButton(applyLabel, size: .sm, action: apply)
            }
            .padding(12)
            .background(.muted.faded(0.35))
        }
        .onAppear { isFocused = true }
    }

    private func apply() {
        guard getError(trimmed) == nil else { return isChecked = true }
        onApply(trimmed)
    }
}

/// One line of colors to choose from. The first takes the color away.
struct ColorRow: View {
    let label: String
    let noneLabel: String
    let value: OptionColor?
    let onChange: (OptionColor?) -> Void
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: label).text(.xs, .medium).foregroundStyle(.ink)
            HStack(spacing: 0) {
                swatch(nil, noneLabel)
                ForEach(OptionColor.allCases, id: \.self) { color in
                    Spacer(minLength: 0).frame(maxWidth: 12)
                    swatch(color, words("database.color.\(color.rawValue)"))
                }
            }
        }
    }

    private func swatch(_ color: OptionColor?, _ name: String) -> some View {
        let isOn = value == color
        return Button { onChange(color) } label: {
            RoundedRectangle(cornerRadius: 2)
                .fill(color?.paint ?? Tone.background)
                .overlay { if color == nil { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) } }
                .overlay { if isOn { Icon(.check, size: 12).foregroundStyle(color == nil ? Tone.ink : Tone(0xFFFFFF, 0xFFFFFF)) } }
                .frame(width: 20, height: 20)
                .padding(2)
                .overlay { if isOn { RoundedRectangle(cornerRadius: 3).strokeBorder(.ink) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
