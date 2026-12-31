import MemoKit
import SwiftUI

/// A formula in a line of its own. A press opens the field for its LaTeX, and so does a new one by itself.
struct MathBlock: View {
    let model: BlockModel
    @State private var draft: String?
    @Environment(\.slotWidth) private var room
    @Environment(\.words) private var words

    var body: some View {
        let latex = model.attributes["latex"].string ?? ""
        let shown = (draft ?? latex).trimmingCharacters(in: .whitespacesAndNewlines)
        Group {
            if model.isEditable {
                Button { draft = latex } label: {
                    Hovering { isHovered in
                        formula(shown).background(isHovered || draft != nil ? Tone.muted.faded(0.6) : .clear).contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(shown.isEmpty ? words("math.empty") : words("math.edit", ["latex": .text(shown)]))
            } else {
                formula(shown)
            }
        }
        .background {
            Color.clear.frame(width: min(MathField.width, room))
                .box(isPresented: Binding(get: { draft != nil }, set: { if !$0 { close() } })) {
                    MathField(text: Binding(get: { draft ?? latex }, set: { draft = $0 }), rows: 3) {
                        close()
                        model.leave()
                    }
                }
        }
        .onChange(of: model.isNew, initial: true) { if model.takeNew() { draft = latex } }
    }

    private func formula(_ latex: String) -> some View {
        WideContent(room: room) {
            Group { if latex.isEmpty { EmptyFormula() } else { FormulaView(latex: latex, isBlock: true) } }.padding(.horizontal, 12).padding(.vertical, 8)
        }
    }

    private func close() {
        guard let draft else { return }
        self.draft = nil
        let next = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.isEmpty { model.remove() } else if next != model.attributes["latex"].string { model.set(["latex": .string(next)]) }
    }
}

private struct EmptyFormula: View {
    @Environment(\.words) private var words

    var body: some View {
        HStack(spacing: 6) {
            Icon(.squareFunction, size: 14)
            Text(verbatim: words("math.empty")).text(.xs)
        }
        .foregroundStyle(.mutedInk)
    }
}

/// The field for the LaTeX of a formula. The return key finishes it, and with the shift key makes a new line.
struct MathField: View {
    static let width = 384.0
    private static let maxLength = 5000

    @Binding var text: String
    let rows: Int
    let onDone: () -> Void
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            TextField(
                "", text: Binding(get: { text }, set: { write($0) }), prompt: Text(verbatim: "E = mc^2").foregroundStyle(.mutedInk), axis: .vertical
            )
            .lineLimit(rows...8)
            .textFieldStyle(.plain)
            .text(.xs, .regular, .mono, lineHeight: 18)
            .foregroundStyle(.ink)
            .autocorrectionDisabled()
            #if os(iOS)
                .textInputAutocapitalization(.never)
            #endif
            .focused($isFocused)
            .accessibilityLabel(words("math.latex"))
            .onKeyPress(.return, phases: .down) { press in
                if press.modifiers.contains(.shift) { text += "\n" } else { onDone() }
                return .handled
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .overlay { if isFocused { Rectangle().strokeBorder(.ring) } }
            Hairline()
            HStack(spacing: 8) {
                Text(verbatim: words("math.hint")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
                BoxButton(words("math.done"), size: .sm, action: onDone)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.muted.faded(0.35))
        }
        .frame(maxWidth: Self.width)
        .onAppear { isFocused = true }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("math.title"))
    }

    /// The return key of a keyboard on the screen comes as a letter.
    private func write(_ next: String) {
        let isReturn = Platform.isTouched && next.count == text.count + 1 && next.filter(\.isNewline).count == text.filter(\.isNewline).count + 1
        if isReturn { onDone() } else { text = String(next.prefix(Self.maxLength)) }
    }
}

/// The formula between letters that was pressed, for its box.
struct InlineMathBox: View {
    let editor: BodyEditor
    let pressed: PressedInline
    @State private var text: String
    @State private var isDone = false
    @Environment(\.dismissFloating) private var dismiss

    init(editor: BodyEditor, pressed: PressedInline, latex: String) {
        (self.editor, self.pressed) = (editor, pressed)
        _text = State(initialValue: latex)
    }

    var body: some View {
        VStack(spacing: 0) {
            let shown = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !shown.isEmpty {
                WideContent(room: 0) { FormulaView(latex: shown).padding(8) }
                Hairline()
            }
            MathField(text: $text, rows: 1) {
                finish()
                dismiss()
                editor.leaveAtom(pressed)
            }
        }
        .frame(maxWidth: MathField.width)
        .onDisappear(perform: finish)
    }

    private func finish() {
        guard !isDone else { return }
        isDone = true
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let atom = editor.atom(pressed.key, pressed.range.lowerBound), atom["type"].string == "inlineMath" else { return }
        if next.isEmpty { editor.setLetters(pressed, "") } else if next != atom["attrs"]["latex"].string {
            editor.setAtom(pressed, atom.merging(["attrs": atom["attrs"].merging(["latex": .string(next)])]))
        }
    }
}
