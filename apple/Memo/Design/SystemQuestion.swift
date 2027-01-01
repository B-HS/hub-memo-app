import SwiftUI

/// Something that answers a question.
struct Answer: Identifiable {
    let label: String
    var isDestructive = false
    let action: () -> Void

    var id: String { label }
}

/// Whether a dialog of a phone is drawn by the system, which needs no sheet around it.
struct IsSystemQuestion: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// A decision on a phone, in the middle of the screen as the system asks for one. It has only words and answers, so whatever has to be written or looked at stands in a sheet.
struct SystemQuestion: View {
    let title: String
    let description: String
    var cancelLabel: String?
    /// Whether everything that the question says is known. It is not asked before.
    var isReady = true
    let answers: [Answer]
    @State private var isAsking = false
    @State private var isAnswered = false
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        Color.clear
            .frame(height: 0)
            .preference(key: IsSystemQuestion.self, value: true)
            .alert(Text(verbatim: title), isPresented: $isAsking) {
                ForEach(answers) { answer in
                    Button(answer.label, role: answer.isDestructive ? .destructive : nil) { leave(with: answer.action) }
                        .keyboardShortcut(answers.count == 1 && !answer.isDestructive ? .defaultAction : nil)
                }
                Button(cancelLabel ?? words("cancel"), role: .cancel) { leave {} }
            } message: {
                Text(verbatim: description)
            }
            .onChange(of: isReady, initial: true) { if isReady, !isAnswered { isAsking = true } }
    }

    private func leave(with action: () -> Void) {
        isAnswered = true
        dismiss()
        action()
    }
}
