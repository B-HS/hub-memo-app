import MemoKit
import SwiftUI

/// The title of a memo. It is saved when the typing pauses, when the field loses the focus and when the memo is left.
struct TitleField: View {
    private static let saveDelay = Duration.milliseconds(1000)
    private static let maxLength = 1000

    let title: String
    let isNew: Bool
    let isNarrow: Bool
    /// What stands there while there is no title.
    var prompt: String?
    let onSave: (String) -> Void
    /// Goes on to the text.
    let onEnter: () -> Void

    @State private var draft: String?
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        TextField(
            "", text: Binding(get: { draft ?? title }, set: { write($0) }), prompt: Text(verbatim: prompt ?? words("nameless")).foregroundStyle(.mutedInk), axis: .vertical
        )
        .textFieldStyle(.plain)
        .text(isNarrow ? .xl : .xxl, .semibold)
        .tracking(-0.025 * (isNarrow ? 20 : 24))
        .foregroundStyle(.ink)
        .focused($isFocused)
        .accessibilityLabel(words("titleLabel"))
        .onKeyPress(.downArrow, phases: .down) { _ in
            leave()
            return .handled
        }
        .onChange(of: isFocused) { _, isFocused in
            guard !isFocused else { return }
            save()
            draft = nil
        }
        .task(id: draft) {
            guard draft != nil else { return }
            try? await Task.sleep(for: Self.saveDelay)
            if !Task.isCancelled { save() }
        }
        .onAppear { if isNew { isFocused = true } }
        .onDisappear(perform: save)
    }

    /// The return key goes on to the text. Other line breaks, as in pasted text, become spaces.
    private func write(_ text: String) {
        let old = draft ?? title
        if text.count == old.count + 1, text.contains(where: \.isNewline), text.filter({ !$0.isNewline }) == old { return leave() }
        draft = String(text.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(Self.maxLength))
    }

    private func leave() {
        save()
        isFocused = false
        onEnter()
    }

    private func save() { if let draft, draft != title { onSave(draft) } }
}
