import MemoKit
import SwiftUI

/// The bar over a code, with its language and what can be done with it.
struct CodeHead: View {
    let model: BlockModel
    @Environment(Toasts.self) private var toasts
    @Environment(\.isOnPaper) private var isOnPaper
    @Environment(\.words) private var words

    var body: some View {
        let written = model.attributes["language"].string ?? ""
        let language = CodeLanguage.find(written)
        let isDrawn = language?.id == CodeLanguage.mermaid || language?.id == CodeLanguage.graph
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                let name = language?.label ?? (written.isEmpty ? words("code.plain") : written)
                if model.isEditable {
                    BoxMenu(alignsEnd: false, width: 192) {
                        MenuRows(
                            actions: [MenuAction("plain", words("code.plain"), isOn: written.isEmpty) { model.set(["language": .null]) }]
                                + CodeLanguage.all.map { item in
                                    MenuAction(item.id, item.label, isOn: item == language) { model.set(["language": .string(item.id)]) }
                                })
                    } label: { isOpen in
                        Hovering { isHovered in
                            HStack(spacing: 6) {
                                Text(verbatim: name).text(.xxs).lineLimit(1)
                                Spacer(minLength: 0)
                                Icon(.chevronDown, size: 12).foregroundStyle(.mutedInk)
                            }
                            .foregroundStyle(.ink)
                            .padding(.horizontal, 12)
                            .frame(minWidth: 112, maxWidth: 176, maxHeight: .infinity)
                            .fixedSize(horizontal: true, vertical: false)
                            .background(isOpen || isHovered ? Tone.muted.faded(0.6) : .clear)
                            .contentShape(.rect)
                        }
                    }
                    .accessibilityLabel(words("code.language"))
                } else {
                    Text(verbatim: name).text(.xxs).foregroundStyle(.mutedInk).padding(.horizontal, 12)
                }
                Spacer(minLength: 0)
                if isDrawn, !isOnPaper {
                    let isHidden = model.isCodeHidden
                    BarButton(words(isHidden ? "code.show" : "code.hide"), line: .none, minWidth: 0) { model.editor?.toggleCode(model.key) }
                }
                if model.isEditable {
                    let isWrapped = model.attributes["isWrapped"].bool == true
                    BarIconButton(words("code.wrap"), .textWrap, line: .none, hasMark: isWrapped, width: 28) { model.set(["isWrapped": isWrapped ? .null : true]) }
                    BarIconButton(words("fileCaptionWrite"), .captions, line: .none, width: 28) { model.isCaptionOpen = true }
                }
                if !isOnPaper {
                    BarIconButton(words("code.copy"), .copy, line: .none, width: 28) {
                        Clipboard.copy(model.text)
                        toasts.show(words("code.copied"))
                    }
                }
            }
            .frame(height: 27)
            Hairline()
        }
    }
}

/// What stands below the letters of a code: the picture that it describes, and a caption.
struct CodeFoot: View {
    let model: BlockModel

    var body: some View {
        let language = CodeLanguage.find(model.attributes["language"].string)?.id
        VStack(spacing: 0) {
            if language == CodeLanguage.mermaid || language == CodeLanguage.graph {
                Hairline()
                if language == CodeLanguage.graph { GraphView(code: model.text) } else { DiagramView(code: model.text) }
            }
            CaptionField(model: model, isApart: true)
        }
    }
}

/// The words below a picture or a code.
struct CaptionField: View {
    let model: BlockModel
    var isApart = false
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        let caption = model.attributes["caption"].string ?? ""
        if !caption.isEmpty || model.isCaptionOpen && model.isEditable {
            VStack(spacing: 0) {
                if isApart { Hairline() }
                field(caption).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, isApart ? 12 : 0).padding(.vertical, isApart ? 6 : 0)
            }
        }
    }

    @ViewBuilder private func field(_ caption: String) -> some View {
        if model.isCaptionOpen, model.isEditable {
            TextField("", text: $text, prompt: Text(verbatim: words("fileCaption")).foregroundStyle(.mutedInk))
                .textFieldStyle(.plain)
                .text(.xxs, lineHeight: 16)
                .foregroundStyle(.ink)
                .focused($isFocused)
                .accessibilityLabel(words("fileCaption"))
                .onAppear { (text, isFocused) = (caption, true) }
                .onSubmit {
                    finish()
                    model.leave()
                }
                .onChange(of: isFocused) { if !isFocused { finish() } }
        } else if model.isEditable {
            Button { model.isCaptionOpen = true } label: { label(caption) }.buttonStyle(.plain)
                .accessibilityLabel(words("fileCaptionNamed", ["caption": .text(caption)]))
        } else {
            label(caption)
        }
    }

    private func label(_ caption: String) -> some View {
        Text(verbatim: caption).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).multilineTextAlignment(.leading)
    }

    private func finish() {
        guard model.isCaptionOpen else { return }
        model.isCaptionOpen = false
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if next != model.attributes["caption"].string ?? "" { model.set(["caption": next.isEmpty ? .null : .string(next)]) }
    }
}
