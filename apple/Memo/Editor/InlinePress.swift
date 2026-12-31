import MemoCore
import MemoKit
import SwiftUI

/// Something between the letters that was pressed.
struct PressedInline: Equatable {
    enum Kind: Equatable {
        case atom
        case detected(Detected.Kind)
    }

    let kind: Kind
    /// The line, and where in it the pressed letters are.
    let key: String
    let range: Range<Int>
    let frame: CGRect
}

extension BodyEditor {
    /// What stands at a place of a line, if it is no letter.
    func atom(_ key: String, _ at: Int) -> JSON? {
        guard let line = text.index(of: key).map({ text.lines[$0] }) else { return nil }
        var place = 0
        for run in line.runs {
            if place == at, let atom = run.atom { return JSON(stored: atom) }
            place += run.length
        }
        return nil
    }

    func setAtom(_ pressed: PressedInline, _ atom: JSON) {
        performInPlace { try $0.insertAtom(point: BodyPoint(key: pressed.key, at: UInt32(pressed.range.lowerBound)), removed: UInt32(pressed.range.count), atom: atom.text) }
    }

    /// Writes letters in the place of what was pressed.
    func setLetters(_ pressed: PressedInline, _ letters: String) {
        performInPlace { $0.replace(point: BodyPoint(key: pressed.key, at: UInt32(pressed.range.lowerBound)), removed: UInt32(pressed.range.count), text: letters, marks: []) }
    }

    /// Presses the button at a letter, if there is one.
    func pressButton(at place: Int) -> Bool {
        guard !text.lines.isEmpty, place < text.end else { return false }
        let index = text.index(at: place)
        guard place - text.start(of: index) < text.lines[index].length,
            let id = BodyLink.buttonId(text.marks(at: place + 1).first { $0.kind == "link" }?.values["href"].string)
        else { return false }
        // The hub knows the blocks of the memo itself, so a button in a part of one stands where that one does.
        var outer: (editor: BodyEditor, index: Int) = (self, index)
        while let block = outer.editor.block, let editor = block.editor, let found = editor.text.index(of: block.key) { outer = (editor, found) }
        let lines = outer.editor.text.lines
        let own = lines[outer.index].blockId
        root.pressedButton = ButtonPlace(automationId: id, blockId: own, formerId: lines[..<outer.index].last { $0.blockId != own }?.blockId)
        return true
    }

    /// Whether a press on a letter does something else than to move the caret.
    func isPressed(_ place: Int) -> Bool {
        guard !text.lines.isEmpty, place < text.end else { return false }
        let index = text.index(at: place)
        let (line, at) = (text.lines[index], place - text.start(of: index))
        guard !line.isObject, at < line.length else { return false }
        if let atom = atom(line.key, at) { return atom["type"].string != "hardBreak" }
        let marks = text.marks(at: place + 1)
        if let link = marks.first(where: { $0.kind == "link" }) { return !isEditable || BodyLink.buttonId(link.values["href"].string) != nil }
        return !line.isCode && !isFocused && Detected.find(in: line.shown, today: Day.today).contains { $0.range.contains(at) }
    }

    /// What a press on a letter does. `isStrong` says that the command key is held. Returns whether the caret stays where it is.
    func press(at place: Int, isStrong: Bool) -> Bool {
        guard !text.lines.isEmpty, place < text.end else { return false }
        let index = text.index(at: place)
        let (line, at) = (text.lines[index], place - text.start(of: index))
        openThread(at: place)
        guard !line.isObject, at < line.length else { return false }
        func tell(_ kind: PressedInline.Kind, _ range: Range<Int>) {
            let start = text.start(of: index)
            guard let frame = view?.frame(of: (start + range.lowerBound)..<(start + range.upperBound)) else { return }
            root.pressed = (editor: self, place: PressedInline(kind: kind, key: line.key, range: range, frame: frame))
        }
        if let atom = atom(line.key, at) {
            switch atom["type"].string {
            case "pageMention":
                guard let id = atom["attrs"]["pageId"].string else { return true }
                root.openedAddress = MemoRoute.page(PagePlace(pageId: id, blockId: atom["attrs"]["blockId"].string)).address
            case "hardBreak": return false
            case "inlineMath" where !isEditable: return true
            default: tell(.atom, at..<(at + 1))
            }
            return true
        }
        if pressButton(at: place) { return true }
        let marks = text.marks(at: place + 1)
        if let href = marks.first(where: { $0.kind == "link" })?.values["href"].string {
            guard !isEditable || isStrong else { return false }
            root.openedAddress = href
            return true
        }
        if !line.isCode, !marks.contains(where: { $0.kind == "code" }), let found = Detected.find(in: line.shown, today: Day.today).first(where: { $0.range.contains(at) }) {
            tell(.detected(found.kind), found.range)
        }
        return false
    }
}

/// Shows what a pressed tag, date or phone number offers, and follows the links of a text.
struct InlineHost: View {
    let editor: BodyEditor
    @State private var id = UUID()
    @AutomationTools private var automations
    @Environment(Floating.self) private var floating
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: editor.pressed?.place) { _, pressed in
                guard let pressed, let writer = editor.pressed?.editor else { return }
                floating.show(
                    FloatingItem(
                        id: id, kind: .box(anchor: pressed.frame, place: .below, alignsEnd: false),
                        content: AnyView(BoxFrame { InlineBox(editor: writer, pressed: pressed) }), onDismiss: { editor.pressed = nil }))
            }
            .onChange(of: editor.openedAddress) { _, address in
                guard let address else { return }
                editor.openedAddress = nil
                if let route = MemoRoute(address: address) { navigator.open(route) } else if let url = URL(string: address) { openURL(url) }
            }
            .onChange(of: editor.askedEventDay) { _, day in
                guard let day else { return }
                editor.askedEventDay = nil
                let page = session.store.pages[editor.body.pageId]
                navigator.dialog = .newEvent(day: day, for: page?.isLocked == true ? nil : page)
            }
            .onChange(of: editor.pressedButton) { _, place in
                guard let place else { return }
                editor.pressedButton = nil
                automations.press(place.automationId, of: editor.body.pageId, at: place)
            }
            .onChange(of: automations.room.runningButtons, initial: true) { _, ids in editor.showRunning(ids) }
            .onDisappear { floating.hide(id) }
    }
}

private struct InlineBox: View {
    let editor: BodyEditor
    let pressed: PressedInline
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        switch pressed.kind {
        case .atom: atom(editor.atom(pressed.key, pressed.range.lowerBound) ?? .null)
        case .detected(let kind): HStack(spacing: 0) { detected(kind) }
        }
    }

    @ViewBuilder private func atom(_ atom: JSON) -> some View {
        switch atom["type"].string {
        case "tag":
            let name = atom["attrs"]["name"].string ?? ""
            MenuFrame {
                MenuRow(action: MenuAction("show", words("tagShow"), .hash) { navigator.open(.list(.pages(.tags(TagsView(names: [name]))))) })
                if editor.isEditable {
                    MenuRow(action: MenuAction("text", words("tagToText"), .type) { editor.setLetters(pressed, "#\(name)") })
                }
            }
        case "dateMention":
            ThinScroll {
                DateForm(value: MemoDate(atom["attrs"])) { date in
                    guard let date else {
                        editor.setLetters(pressed, "")
                        return dismiss()
                    }
                    let reminderId = date.reminder == nil ? nil : atom["attrs"]["reminderId"].string ?? UUID().uuidString.lowercased()
                    editor.setAtom(pressed, atom.merging(["attrs": atom["attrs"].merging(date.json.object ?? [:]).merging(["reminderId": .optional(reminderId)])]))
                }
                .disabled(!editor.isEditable)
            }
            .frame(width: 256)
            .frame(maxHeight: 560)
            .fixedSize(horizontal: false, vertical: true)
        case "inlineMath": InlineMathBox(editor: editor, pressed: pressed, latex: atom["attrs"]["latex"].string ?? "")
        default: EmptyView()
        }
    }

    @ViewBuilder private func detected(_ kind: Detected.Kind) -> some View {
        switch kind {
        case .phone(let number):
            BoxButton(words("detected.call"), icon: .phone, look: .ghost, size: .sm) {
                dismiss()
                if let url = URL(string: "tel:\(number)") { openURL(url) }
            }
            BoxButton(words("detected.copy"), icon: .copy, look: .ghost, size: .sm) {
                dismiss()
                Clipboard.copy(number)
                toasts.show(Toast(text: words("detected.copied"), kind: .success))
            }
        case .date(let day, let hour, let minute):
            if editor.isEditable {
                BoxButton(words("detected.date"), icon: .calendarDays, look: .ghost, size: .sm) {
                    dismiss()
                    let moment = MemoDate.make(day, hour.map { "\($0):\(minute)" })
                    var attributes: JSON = ["from": .string(moment)]
                    if hour != nil { attributes["timeZone"] = .string(TimeZone.current.identifier) }
                    editor.setAtom(pressed, ["type": "dateMention", "attrs": attributes])
                }
                if session.calendar.isOn {
                    BoxButton(words("detected.event"), icon: .calendarPlus, look: .ghost, size: .sm) {
                        dismiss()
                        editor.root.askedEventDay = day
                    }
                }
            }
        }
    }
}
