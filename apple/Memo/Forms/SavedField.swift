import SwiftUI

/// A text that is saved as soon as the user goes on.
struct SavedField: View {
    let label: String
    var hint: String?
    let value: String
    var placeholder = ""
    let maxLength: Int
    var isLong = false
    let onSave: (String) -> Void
    @State private var draft: String?

    init(_ label: String, hint: String? = nil, value: String, placeholder: String = "", maxLength: Int, isLong: Bool = false, onSave: @escaping (String) -> Void) {
        self.label = label
        self.hint = hint
        self.value = value
        self.placeholder = placeholder
        self.maxLength = maxLength
        self.isLong = isLong
        self.onSave = onSave
    }

    var body: some View {
        let text = Binding(get: { draft ?? value }, set: { draft = String($0.prefix(maxLength)) })
        FormField(label, hint: hint) {
            if isLong {
                TextArea(label: label, text: text, placeholder: placeholder, lines: 3, onLeave: save)
            } else {
                TextBox(label: label, text: text, placeholder: placeholder, onSubmit: save, onLeave: save)
            }
        }
        .onDisappear(perform: save)
    }

    private func save() {
        guard let said = draft?.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
        draft = nil
        if said != value { onSave(said) }
    }
}

/// A number that is written as text. Nothing is `nil`.
struct NumberBox: View {
    let label: String
    let value: Double?
    var placeholder = ""
    var hasError = false
    let onChange: (Double?) -> Void
    @State private var written: String?

    var body: some View {
        TextBox(
            label: label,
            text: Binding(
                get: { written ?? value.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...10)).locale(Locale(identifier: "en_US_POSIX"))) } ?? "" },
                set: { text in
                    written = text
                    onChange(Double(text.trimmingCharacters(in: .whitespaces)))
                }), placeholder: placeholder, hasError: hasError, onLeave: { written = nil })
            .monospacedDigit()
    }
}
