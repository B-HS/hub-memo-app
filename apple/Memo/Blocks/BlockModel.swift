import MemoCore
import MemoKit
import SwiftUI

/// A block that has a view of its own, for that view.
@Observable final class BlockModel: Identifiable {
    /// Blocks that have others in several places.
    private static let withParts: Set = ["table", "columnList", "tabList", "syncedBlock"]

    let key: String
    @ObservationIgnored private(set) weak var editor: BodyEditor?
    private(set) var kind = ""
    private(set) var attributes: JSON = [:]
    /// What has lines of its own in it.
    private(set) var parts: [BodyPart] = []
    /// The text of code.
    private(set) var text = ""
    var isChosen = false
    /// Which cells of a table are chosen together.
    var tableChoice: TableChoice?
    var isCaptionOpen = false
    /// The block has just been put in and asks for its content by itself.
    var isNew = false
    /// Whether only the picture that a code describes shows.
    var isCodeHidden = false
    /// The tab that shows.
    private(set) var openPartId: String?
    @ObservationIgnored private var editors: [String: BodyEditor] = [:]

    var id: String { key }

    init(key: String, editor: BodyEditor) {
        self.key = key
        self.editor = editor
        update()
    }

    var isEditable: Bool { editor?.isEditable ?? false }
    /// The editor of the text that a synced block shows from elsewhere.
    @ObservationIgnored weak var source: BodyEditor?
    var isWriting: Bool { editors.values.contains { $0.isWriting } || source?.isWriting == true }
    private var line: BodyLine? { editor?.text.lines.first { $0.key == key } }

    /// Reads the block again. Only what is different is written, so that the view stays as it is while a cell gets its letters.
    func update() {
        guard let editor else { return }
        let line = line
        let container = line == nil ? editor.text.lines.lazy.flatMap(\.path).first { $0.key == self.key } : nil
        let nextKind = line?.kind ?? container?.kind ?? kind
        let nextAttributes = line?.values ?? container?.values ?? attributes
        let nextParts = Self.withParts.contains(nextKind) ? editor.core.parts(key: key) : []
        let nextText = line?.isCode == true ? line?.shown.replacingOccurrences(of: BodyRun.lineBreak, with: "\n") ?? "" : ""
        if nextKind != kind { kind = nextKind }
        if nextAttributes != attributes { attributes = nextAttributes }
        if nextText != text { text = nextText }
        if nextParts != parts {
            parts = nextParts
            let ids = Set(nextParts.map(\.id))
            for (id, editor) in editors where !ids.contains(id) {
                editor.close()
                editors[id] = nil
            }
        }
    }

    func close() {
        for editor in editors.values { editor.close() }
        editors = [:]
    }

    /// Writes in one of the parts.
    func editor(of part: BodyPart) -> BodyEditor? {
        if let editor = editors[part.id] { return editor }
        guard let editor, let core = editor.core.openPart(key: key, id: part.id) else { return nil }
        let next = BodyEditor(body: editor.body, part: core, of: self, styler: styler(of: part, editor), isUnfolded: editor.isUnfolded)
        editors[part.id] = next
        return next
    }

    func updateStyles() {
        guard let editor else { return }
        for part in parts { editors[part.id]?.styler = styler(of: part, editor) }
    }

    private func styler(of part: BodyPart, _ editor: BodyEditor) -> LineStyler {
        let kind = part.kind
        var styler = editor.styler
        styler.isRemoved = styler.isRemoved || line.map { line in ([line.values] + line.path.map(\.values)).contains { BodyChangeMark($0) == .removed } } ?? false
            || change(of: part) == .removed
        styler.placeholder = nil
        styler.isCell = kind == "tableCell" || kind == "tableHeader" || styler.isCell
        styler.isHeaderCell = kind == "tableHeader"
        return styler
    }

    /// What has become of the row of a cell, in a comparison of two versions.
    func change(of part: BodyPart) -> BodyChangeMark? {
        guard kind == "table", editor?.isUnfolded == true, let row = part.path.first else { return nil }
        let rows = content["content"].array ?? []
        return rows.indices.contains(Int(row)) ? BodyChangeMark(rows[Int(row)]["attrs"]) : nil
    }

    /// The grid of a table, without what is written in it.
    var table: TableShape { TableShape(parts: parts.map { ($0.path.map(Int.init), $0.kind, JSON(stored: $0.attributes)) }) }

    /// Whether the user writes in a part, or did so last.
    func isActive(_ part: BodyPart) -> Bool {
        guard let editor = editors[part.id], let root = self.editor?.root else { return false }
        var place: BodyEditor? = root.active
        while let found = place {
            if found === editor { return true }
            place = found.block?.editor
        }
        return false
    }

    /// Writes in a part, at its beginning or its end.
    func focus(_ part: BodyPart, atEnd: Bool = false) {
        guard let editor = editor(of: part) else { return }
        openPartId = part.id
        let place = atEnd ? editor.text.end : 0
        editor.choose(place..<place)
        editor.view?.takeFocus()
        // A part that has just come into the window can take the focus only after that.
        if editor.view == nil || !editor.isFocused {
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                editor.view?.takeFocus()
            }
        }
    }

    func focusFirst(atEnd: Bool = false) {
        if kind == "tabList" {
            if let part = openPart { focus(part, atEnd: atEnd) }
        } else if let part = atEnd ? parts.last : parts.first {
            focus(part, atEnd: atEnd)
        }
    }

    func focusCell(row: Int, column: Int) {
        let table = table
        guard let path = table.cell(row: min(row, table.rows - 1), column: min(column, table.columns - 1))?.path else { return }
        if let part = parts.first(where: { $0.path.map(Int.init) == path }) { focus(part) }
    }

    /// Goes on to the next cell, and from the last one to a new row. Returns whether this is a table.
    func step(from editor: BodyEditor, by step: Int) -> Bool {
        guard kind == "table", let index = parts.firstIndex(where: { editors[$0.id] === editor }) else { return false }
        if parts.indices.contains(index + step) {
            focus(parts[index + step])
        } else if step > 0, isEditable {
            let shape = TableShape(content)
            exchange(shape.inserting(.row, at: shape.rows))
            focusCell(row: shape.rows, column: 0)
        }
        return true
    }

    /// Leaves a part over its upper or lower edge.
    func leave(_ editor: BodyEditor, isUp: Bool) {
        if kind == "table", let index = parts.firstIndex(where: { editors[$0.id] === editor }) {
            let table = table
            if let cell = table.cell(path: parts[index].path.map(Int.init)),
                let next = table.cell(row: isUp ? cell.row - 1 : cell.row + cell.rows, column: cell.column),
                let part = parts.first(where: { $0.path.map(Int.init) == next.path })
            {
                return focus(part, atEnd: isUp)
            }
        }
        if isUp { leaveUpwards() } else { leave() }
    }

    func show(_ part: BodyPart) { openPartId = part.id }
    func show(of core: Body) { if let id = editors.first(where: { $0.value.part === core })?.key { openPartId = id } }

    var openPart: BodyPart? { parts.first { $0.id == openPartId } ?? parts.first }

    // MARK: - Changing

    /// Everything that is in the block.
    var content: JSON { line?.content.map(JSON.init(stored:)) ?? .null }

    /// Whether the block was new until now.
    func takeNew() -> Bool {
        defer { if isNew { isNew = false } }
        return isNew
    }

    func refreshFormulas() { for editor in editors.values { editor.refreshFormulas() } }

    func set(_ changes: [String: JSON]) { editor?.setAttributes(key, changes) }
    func exchange(_ block: JSON) { editor?.performInPlace { [key] in try $0.exchangeBlock(key: key, block: block.text) } }

    /// Puts other blocks in the place of this one.
    func exchange(_ blocks: [JSON]) {
        guard let line, let editor else { return }
        let depth = UInt32(line.path.count)
        editor.perform { [key] in try $0.exchangeBlocks(from: key, to: key, depth: depth, blocks: JSON.array(blocks).text) }
        editor.view?.takeFocus()
    }

    func remove() {
        editor?.perform { [key] in $0.removeBlock(key: key) }
        editor?.view?.takeFocus()
    }

    func unwrap() {
        editor?.perform { [key] in $0.unwrap(container: key) }
        editor?.view?.takeFocus()
    }

    /// Puts the caret behind the block.
    func leave() {
        guard let editor, let index = editor.text.index(of: key) else { return }
        let next = min(index + 1, editor.text.lines.count - 1)
        let place = next > index ? editor.text.start(of: next) : editor.text.end
        editor.choose(place..<place)
        editor.view?.takeFocus()
    }

    private func leaveUpwards() {
        guard let editor, let index = editor.text.index(of: key), index > 0 else { return choose() }
        let place = editor.text.range(of: index - 1).upperBound
        editor.choose(place..<place)
        editor.view?.takeFocus()
    }

    /// Puts the caret on the block itself.
    func choose() {
        guard let editor, let index = editor.text.index(of: key) else { return }
        let start = editor.text.start(of: index)
        editor.view?.takeFocus()
        editor.choose(start..<start)
    }
}
