import MemoCore
import MemoKit
import SwiftUI

/// Colors, fonts, sizes and the place of letters, as the user has chosen them. `nil` is what a memo has by itself.
struct TextStyle: Equatable {
    var ink: OptionColor?
    var marker: OptionColor?
    var font: String?
    var size: String?
    var align: String?
    var direction: String?
    /// Behind the block, or behind the cell of a table.
    var paint: OptionColor?
    /// The kind of the list that the caret is in, without checklists, and the look of its signs.
    var list: String?
    var listStyle: String?

    static let fonts = ["serif", "mono"]
    static let sizes = ["11px", "12px", "16px", "18px", "24px", "32px"]
    static let aligns = ["center", "right", "justify"]
    static let bulletStyles = ["disc", "dash"]
    static let numberStyles = ["alpha", "roman"]

    /// How the letters look that the user has copied the look of.
    struct Copied {
        var marks: [BodyMark]
        var kind: (name: String, level: Int)?
        var align: String?
        var direction: String?
        var paint: OptionColor?
    }

    @MainActor static var copied: Copied?
    /// A link and what the text says stay when its looks go or come.
    static let lookMarks: Set = ["bold", "italic", "underline", "strike", "code", "highlight", "textStyle"]
}

extension BodyEditor {
    /// Several changes that are undone at once.
    func step(_ work: () -> Void) {
        core.beginStep()
        work()
        core.endStep()
    }

    private func firstMarks(in range: Range<Int>) -> [BodyMark] {
        range.isEmpty ? typingMarks ?? text.marks(at: range.lowerBound) : text.marks(at: range.lowerBound + 1)
    }

    func readStyle(at range: Range<Int>) -> TextStyle {
        guard !text.lines.isEmpty else { return TextStyle() }
        let index = text.index(at: range.lowerBound)
        let (line, marks) = (text.lines[index], firstMarks(in: range))
        let letters = marks.first { $0.kind == "textStyle" }?.values
        let list = line.path.last { $0.list == "bulletList" || $0.list == "orderedList" }
        return TextStyle(
            ink: letters.flatMap { OptionColor($0["color"]) },
            marker: marks.first { $0.kind == "highlight" }.map { OptionColor($0.values["color"]) ?? .yellow },
            font: letters?["fontFamily"].string, size: letters?["fontSize"].string, align: line.values["textAlign"].string,
            direction: line.values["dir"].string, paint: paint(of: line), list: list?.list, listStyle: list?.listValues["style"].string)
    }

    private var cell: TableShape.Cell? {
        guard let block, block.kind == "table", let part = block.parts.first(where: block.isActive) else { return nil }
        return block.table.cell(path: part.path.map(Int.init))
    }

    private func paint(of line: BodyLine) -> OptionColor? {
        if let cell { return OptionColor(cell.node["attrs"]["background"]) }
        return OptionColor(line.item?.values["background"] ?? line.values["background"])
    }

    // MARK: - Changing

    private var chosen: Range<Int> { view.flatMap { Range($0.chosen) } ?? 0..<0 }

    /// Changes the lines that the selection touches, and leaves the selection as it is.
    private func changeLines(_ work: (BodyLine) -> Void) {
        let range = chosen
        for line in text.lines(in: range).map({ text.lines[$0] }) { work(line) }
        choose(min(range.lowerBound, text.end)..<min(range.upperBound, text.end))
        updateState()
    }

    /// Changes the chosen letters, or those that are typed next. `name` is one of `color`, `fontFamily` and `fontSize`.
    func setLetters(_ name: String, _ value: String?) {
        let range = chosen
        guard range.isEmpty else { return setMark("textStyle", [name: .optional(value)].json, in: range) }
        var marks = typingMarks ?? text.marks(at: range.lowerBound)
        let known = marks.first { $0.kind == "textStyle" }?.values ?? [:]
        marks.removeAll { $0.kind == "textStyle" }
        let next = known.merging([name: .optional(value)])
        if next.object?.isEmpty == false { marks.append(BodyMark("textStyle", next)) }
        typingMarks = marks
        updateState()
        updateTyping()
    }

    func setMarker(_ color: OptionColor?) {
        if let color { MarkerColor.current = color }
        let range = chosen
        guard range.isEmpty else { return setMark("highlight", color.map { ["color": .string($0.rawValue)] }, in: range) }
        var marks = (typingMarks ?? text.marks(at: range.lowerBound)).filter { $0.kind != "highlight" }
        if let color { marks.append(BodyMark("highlight", ["color": .string(color.rawValue)])) }
        typingMarks = marks
        updateState()
        updateTyping()
    }

    /// `name` is `textAlign` or `dir`.
    func setLine(_ name: String, _ value: String?) {
        step { changeLines { line in if ["paragraph", "heading"].contains(line.kind) { setAttributes(line.key, [name: .optional(value)]) } } }
    }

    func setPaint(_ color: OptionColor?) {
        if let cell, let block {
            let choice = block.tableChoice ?? TableChoice(rows: cell.row...cell.row, columns: cell.column...cell.column)
            block.exchange(TableShape(block.content).painting("background", color, rows: choice.rows, columns: choice.columns))
            return updateState()
        }
        step { changeLines { line in if line.kind != "codeBlock" { setAttributes(line.key, ["background": .optional(color?.rawValue)]) } } }
    }

    func setListStyle(_ style: String?) {
        guard let item = text.lines[text.index(at: chosen.lowerBound)].path.last(where: { $0.list == "bulletList" || $0.list == "orderedList" }) else { return }
        performInPlace { $0.setListAttributes(item: item.key, attributes: [String: JSON](uniqueKeysWithValues: [("style", .optional(style))]).json.text) }
        updateState()
    }

    /// The letters that a change of all looks is about: the chosen ones, or else the whole line.
    private var lookedAt: Range<Int> { chosen.isEmpty ? text.range(of: text.index(at: chosen.lowerBound)) : chosen }

    /// Leaves the words and their links, and takes away how they look.
    func clearStyle() {
        let (range, before) = (lookedAt, chosen)
        step {
            for kind in TextStyle.lookMarks { setMark(kind, nil, in: range) }
            choose(before)
            changeLines { line in
                if ["paragraph", "heading"].contains(line.kind) { setAttributes(line.key, ["textAlign": .null, "dir": .null]) }
                setAttributes(line.key, ["background": .null])
            }
        }
        typingMarks = nil
        updateState()
    }

    /// Keeps how the first chosen letter and its line look, for other places of this and other memos.
    func copyStyle() {
        let line = text.lines[text.index(at: chosen.lowerBound)]
        let style = readStyle(at: chosen)
        TextStyle.copied = TextStyle.Copied(
            marks: firstMarks(in: chosen).filter { TextStyle.lookMarks.contains($0.kind) },
            kind: ["paragraph", "heading"].contains(line.kind) ? (line.kind, line.level) : nil, align: style.align, direction: style.direction,
            paint: style.paint)
    }

    func pasteStyle() {
        guard isEditable, let style = TextStyle.copied else { return }
        let (range, before) = (lookedAt, chosen)
        step {
            for kind in TextStyle.lookMarks { setMark(kind, style.marks.first { $0.kind == kind }?.values, in: range) }
            choose(before)
            if let kind = style.kind { setKind(kind.name, level: kind.level) }
            changeLines { line in
                if style.kind != nil, ["paragraph", "heading"].contains(line.kind) {
                    setAttributes(line.key, ["textAlign": .optional(style.align), "dir": .optional(style.direction)])
                }
                setAttributes(line.key, ["background": .optional(style.paint?.rawValue)])
            }
        }
    }
}

extension [String: JSON] {
    /// An object that keeps its `null`, which takes something away.
    var json: JSON { .object(self) }
}

/// Colors, fonts, sizes and the place of the letters, for what is chosen or typed next.
struct StyleButton: View {
    let editor: BodyEditor
    var line = CellLine.trailing
    var width = 36.0
    var place = FloatingPlace.below
    @State private var isOpen = false
    @Environment(\.words) private var words

    var body: some View {
        let style = editor.state.style
        BarIconButton(
            words("style.open"), .palette, line: line, isActive: style.ink != nil || style.font != nil || style.size != nil || style.paint != nil, width: width
        ) { isOpen.toggle() }
        .disabled(!editor.isEditable || editor.state.kind == "codeBlock")
        .box(isPresented: $isOpen, place: place) { StyleBox(editor: editor) }
    }
}

private struct StyleBox: View {
    let editor: BodyEditor
    @State private var height = 0.0
    @Environment(\.words) private var words
    @Environment(\.dismissFloating) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ThinScroll { fields.onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 } }.frame(height: min(height, 460))
            Hairline()
            HStack(spacing: 4) {
                BoxButton(words("style.copy"), look: .ghost, size: .sm) { run { editor.copyStyle() } }
                Spacer(minLength: 0)
                BoxButton(words("style.paste"), look: .ghost, size: .sm) { run { editor.pasteStyle() } }.disabled(TextStyle.copied == nil)
                Spacer(minLength: 0)
                BoxButton(words("style.clear"), look: .ghost, size: .sm) { run { editor.clearStyle() } }
            }
            .padding(8)
            .background(.muted.faded(0.35))
        }
        .frame(width: 320)
    }

    private func run(_ work: () -> Void) {
        work()
        dismiss()
        editor.view?.takeFocus()
    }

    private typealias Choice = (value: String?, face: SegmentFace)

    private var fonts: [Choice] {
        var choices: [Choice] = [(nil, .text(words("style.default")))]
        for font in TextStyle.fonts { choices.append((font, .text(words("style.fonts.\(font)")))) }
        return choices
    }

    private var sizes: [Choice] {
        let sizes: [String?] = TextStyle.sizes.prefix(2) + [nil] + TextStyle.sizes.dropFirst(2)
        return sizes.map { size in (size, .code(size.map { String($0.dropLast(2)) } ?? "14")) }
    }

    private var aligns: [Choice] {
        let icons: [IconName] = [.alignLeft, .alignCenter, .alignRight, .alignJustify]
        let names: [String?] = [nil] + TextStyle.aligns
        return zip(names, icons).map { name, icon in (name, .icon(icon, words("style.aligns.\(name ?? "none")"))) }
    }

    private var directions: [Choice] {
        [
            (nil, .text(words("style.directions.none"))), ("ltr", .icon(.pilcrowRight, words("style.directions.ltr"))),
            ("rtl", .icon(.pilcrowLeft, words("style.directions.rtl"))),
        ]
    }

    private func signs(of list: String) -> [Choice] {
        let isNumbered = list == "orderedList"
        var choices: [Choice] = [(nil, .text(words(isNumbered ? "style.lists.number" : "style.lists.square")))]
        for style in isNumbered ? TextStyle.numberStyles : TextStyle.bulletStyles { choices.append((style, .text(words("style.lists.\(style)")))) }
        return choices
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: 16) {
            colors
            letters
            lines
        }
        .padding(12)
    }

    @ViewBuilder private var colors: some View {
        let style = editor.state.style
        ColorRow(label: words("style.ink"), noneLabel: words("style.default"), value: style.ink) { (color: OptionColor?) in
            editor.setLetters("color", color?.rawValue)
        }
        ColorRow(label: words("format.highlight"), noneLabel: words("style.none"), value: style.marker) { (color: OptionColor?) in editor.setMarker(color) }
        ColorRow(label: words("style.paint"), noneLabel: words("style.none"), value: style.paint) { (color: OptionColor?) in editor.setPaint(color) }
    }

    @ViewBuilder private var letters: some View {
        let style = editor.state.style
        field("style.font", style.font, fonts) { (font: String?) in editor.setLetters("fontFamily", font) }
        field("style.size", style.size, sizes) { (size: String?) in editor.setLetters("fontSize", size) }
    }

    @ViewBuilder private var lines: some View {
        let style = editor.state.style
        field("style.align", style.align, aligns) { (align: String?) in editor.setLine("textAlign", align) }
        field("style.direction", style.direction, directions) { (direction: String?) in editor.setLine("dir", direction) }
        if let list = style.list { field("style.list", style.listStyle, signs(of: list)) { (sign: String?) in editor.setListStyle(sign) } }
    }

    private func field(
        _ key: String, _ value: String?, _ options: [Choice], onChange: @escaping (String?) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: words(key)).text(.xs, .medium).foregroundStyle(.ink)
            Segments(label: words(key), options: options, value: value, onChange: onChange)
        }
    }
}
