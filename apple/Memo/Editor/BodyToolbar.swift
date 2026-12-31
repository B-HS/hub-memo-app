import MemoKit
import SwiftUI

/// What the line of the caret can become.
enum BlockStyle: String, CaseIterable {
    case paragraph, heading1, heading2, heading3, heading4, codeBlock

    init(_ state: BodyEditor.State) {
        switch (state.kind, state.level) {
        case ("codeBlock", _): self = .codeBlock
        case ("heading", 1): self = .heading1
        case ("heading", 2): self = .heading2
        case ("heading", 4): self = .heading4
        case ("heading", _): self = .heading3
        default: self = .paragraph
        }
    }

    func apply(to editor: BodyEditor) {
        switch self {
        case .paragraph: editor.setKind("paragraph")
        case .codeBlock: editor.setKind("codeBlock")
        case .heading1: editor.setKind("heading", level: 1)
        case .heading2: editor.setKind("heading", level: 2)
        case .heading3: editor.setKind("heading", level: 3)
        case .heading4: editor.setKind("heading", level: 4)
        }
    }
}

private struct BlockStyleRows: View {
    let editor: BodyEditor
    @Environment(\.words) private var words

    var body: some View {
        let style = BlockStyle(editor.state)
        MenuRows(
            actions: BlockStyle.allCases.map { value in
                MenuAction(value.rawValue, words("blockName.\(value.rawValue)"), isOn: value == style) { value.apply(to: editor) }
            })
    }
}

/// One of the buttons that turn a look of the text on and off.
private struct FormatToggle: Identifiable {
    let id: String
    let icon: IconName
    var shortcut = ""
    let isOn: (BodyEditor.State) -> Bool
    let run: (BodyEditor) -> Void

    static let all: [FormatToggle] = [
        mark("bold", .bold, "⌘B"), mark("italic", .italic, "⌘I"), mark("underline", .underline, "⌘U"), mark("strike", .strikethrough, "⇧⌘S"),
        FormatToggle(id: "highlight", icon: .highlighter, isOn: { $0.marks.contains("highlight") }) {
            $0.toggleMark("highlight", ["color": .string(MarkerColor.current.rawValue)])
        },
        mark("code", .code, "⌘E"), list("bulletList", .list, "⇧⌘8"), list("orderedList", .listOrdered, "⇧⌘7"), list("taskList", .listChecks, "⇧⌘L"),
        FormatToggle(id: "blockquote", icon: .quote, isOn: \.isQuoted) { $0.toggleQuote() },
    ]

    private static func mark(_ kind: String, _ icon: IconName, _ shortcut: String) -> FormatToggle {
        FormatToggle(id: kind, icon: icon, shortcut: shortcut, isOn: { $0.marks.contains(kind) }) { $0.toggleMark(kind) }
    }

    private static func list(_ list: String, _ icon: IconName, _ shortcut: String) -> FormatToggle {
        FormatToggle(id: list, icon: icon, shortcut: shortcut, isOn: { $0.list == list }) { $0.toggleList(list) }
    }
}

/// The bar over the text, from 768 points.
struct BodyToolbar: View {
    let editor: BodyEditor
    @Environment(\.words) private var words

    var body: some View {
        let state = editor.state
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BoxMenu(alignsEnd: false) {
                    BlockStyleRows(editor: editor)
                } label: { isOpen in
                    Hovering { isHovered in
                        HStack(spacing: 6) {
                            Text(verbatim: words("blockName.\(BlockStyle(state).rawValue)")).text(.xs, .medium).lineLimit(1)
                            Icon(.chevronDown, size: 14)
                        }
                        .foregroundStyle(.ink)
                        .padding(.horizontal, 12)
                        .frame(minWidth: 80, maxHeight: .infinity)
                        .background(isOpen ? .muted : isHovered ? .muted.faded(0.6) : Tone.clear)
                        .contentShape(.rect)
                    }
                }
                .accessibilityLabel(words("blockStyle"))
                Hairline(isVertical: true)
                ForEach(FormatToggle.all) { toggle in
                    BarIconButton(label(toggle), toggle.icon, line: .none, isActive: toggle.isOn(state), width: 36) { toggle.run(editor) }
                        .disabled(state.kind == "codeBlock" && ["bold", "italic", "underline", "strike", "highlight", "code"].contains(toggle.id))
                }
                Spacer(minLength: 0)
                BarIconButton(words("outdent"), .indentDecrease, line: .none, width: 36) { editor.indent(isDeeper: false) }.disabled(!state.canOutdent)
                BarIconButton(words("indent"), .indentIncrease, line: .none, width: 36) { editor.indent(isDeeper: true) }.disabled(!state.canIndent)
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("toolbar"))
    }

    private func label(_ toggle: FormatToggle) -> String {
        let name = words("format.\(toggle.id)")
        return toggle.shortcut.isEmpty ? name : "\(name) \(toggle.shortcut)"
    }
}

/// The bar above the keyboard of a phone. It takes the place of the bottom bar while the text has the focus, and keeps the focus there.
struct BodyKeyboardBar: View {
    let editor: BodyEditor
    @Environment(\.words) private var words

    var body: some View {
        let state = editor.state
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                ThinScroll(.horizontal) {
                    HStack(spacing: 0) {
                        BoxMenu(place: .above, alignsEnd: false) {
                            BlockStyleRows(editor: editor)
                        } label: { _ in
                            Icon(.type, size: 14).foregroundStyle(.ink).frame(width: 48).frame(maxHeight: .infinity).contentShape(.rect)
                        }
                        .accessibilityLabel(words("blockStyle"))
                        cell("format.taskList", .listChecks, isActive: state.list == "taskList") { editor.toggleList("taskList") }
                        ForEach(FormatToggle.all.filter { $0.id != "taskList" }) { toggle in
                            cell("format.\(toggle.id)", toggle.icon, isActive: toggle.isOn(state)) { toggle.run(editor) }
                        }
                        cell("outdent", .indentDecrease) { editor.indent(isDeeper: false) }.disabled(!state.canOutdent)
                        cell("indent", .indentIncrease) { editor.indent(isDeeper: true) }.disabled(!state.canIndent)
                    }
                }
                BarIconButton(words("keyboardClose"), .keyboard, width: 56) { editor.view?.leaveFocus() }
            }
            .frame(height: BarHeight.bar - 1)
        }
        .background(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("toolbar"))
    }

    private func cell(_ key: String, _ icon: IconName, isActive: Bool = false, action: @escaping () -> Void) -> some View {
        BarIconButton(words(key), icon, isActive: isActive, width: 48, action: action)
    }
}
