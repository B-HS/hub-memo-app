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

    var isMark: Bool { !["bulletList", "orderedList", "taskList", "blockquote"].contains(id) }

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
                ThinScroll(.horizontal) {
                    HStack(spacing: 0) {
                        StyleButton(editor: editor)
                        ForEach(FormatToggle.all) { toggle in
                            BarIconButton(label(toggle), toggle.icon, line: .trailing, isActive: toggle.isOn(state), width: 36) { toggle.run(editor) }
                                .disabled(state.kind == "codeBlock" && toggle.isMark)
                        }
                        TableButton(editor: editor)
                        TextToolsButton(editor: editor)
                    }
                }
                if editor.root.marks.canTalk {
                    BarIconButton("\(words("comment.add")) ⇧⌘M", .messageSquarePlus, line: .leading, width: 40) { editor.root.marks.startTalk() }
                }
                LinkButton(editor: editor, line: .leading, width: 40)
                ForEach([InsertKind.ai, .file, .drawing], id: \.self) { kind in
                    BarIconButton(words("blockName.\(kind.rawValue)"), kind.icon, line: .leading, width: 40) { editor.root.insertRequest = kind }
                        .disabled(!editor.isEditable)
                }
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.muted.faded(0.3))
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
                        StyleButton(editor: editor, line: .leading, width: 48, place: .above)
                        TableButton(editor: editor, line: .leading, width: 48, place: .above)
                        LinkButton(editor: editor, line: .leading, width: 48, place: .above)
                        InsertButton(editor: editor)
                        if editor.root.marks.canTalk { cell("comment.add", .messageSquarePlus) { editor.root.marks.startTalk() } }
                        TextToolsButton(editor: editor, line: .leading, width: 48, place: .above)
                        cell("outdent", .indentDecrease) { editor.indent(isDeeper: false) }.disabled(!state.canOutdent)
                        cell("indent", .indentIncrease) { editor.indent(isDeeper: true) }.disabled(!state.canIndent)
                        cell("blockMoveUp", .arrowUp) { editor.moveGroup(isDown: false) }.disabled(!state.canMoveUp)
                        cell("blockMoveDown", .arrowDown) { editor.moveGroup(isDown: true) }.disabled(!state.canMoveDown)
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

/// Makes, changes, opens or removes the link of the caret.
private struct LinkButton: View {
    let editor: BodyEditor
    let line: CellLine
    let width: Double
    var place = FloatingPlace.below
    @Environment(\.words) private var words

    var body: some View {
        @Bindable var editor = editor
        BarIconButton("\(words("link")) ⌘K", .link2, line: line, isActive: editor.state.link != nil, width: width) { editor.isLinking.toggle() }
            .disabled(editor.state.kind == "codeBlock" || !editor.isEditable)
            .box(isPresented: $editor.isLinking, place: place, alignsEnd: true) { LinkBox(editor: editor) }
    }
}

private struct LinkBox: View {
    let editor: BodyEditor
    @State private var address: String
    @State private var isChecked = false
    @FocusState private var isFocused: Bool
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    init(editor: BodyEditor) {
        self.editor = editor
        _address = State(initialValue: editor.state.link ?? "")
    }

    var body: some View {
        let hasError = isChecked && BodyLink.read(trimmed) == nil
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: words("linkAddress")).text(.xs, .medium).foregroundStyle(.ink)
                TextBox(label: words("linkAddress"), text: $address, placeholder: "https://", hasError: hasError, onSubmit: apply).focused($isFocused)
                Text(verbatim: words(hasError ? "linkInvalid" : "linkHint")).text(.xxs, lineHeight: 15).foregroundStyle(hasError ? .destructive : .mutedInk)
            }
            .padding(12)
            Hairline()
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                BoxButton(words("cancel"), look: .ghost, size: .sm) { close() }
                BoxButton(words("linkApply"), size: .sm, action: apply)
            }
            .padding(12)
            .background(.muted.faded(0.35))
            if let link = editor.state.link {
                Hairline()
                HStack(spacing: 8) {
                    BoxButton(words("linkOpen"), icon: .externalLink, look: .ghost, size: .sm) {
                        close()
                        if let route = MemoRoute(address: link) { navigator.open(route) } else if let url = URL(string: link) { openURL(url) }
                    }
                    Spacer(minLength: 0)
                    BoxButton(words("linkRemove"), icon: .unlink, look: .ghost, size: .sm) {
                        editor.removeLink()
                        close()
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 320)
        .onAppear { isFocused = true }
    }

    private var trimmed: String { address.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func apply() {
        guard BodyLink.read(trimmed) != nil else { return isChecked = true }
        editor.setLink(trimmed)
        close()
    }

    private func close() {
        editor.isLinking = false
        editor.view?.takeFocus()
    }
}
