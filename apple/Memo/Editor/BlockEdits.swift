import MemoCore
import MemoKit
import SwiftUI

/// What can be done with the columns around the caret.
enum ColumnAction: String, CaseIterable {
    case columnAdd, columnRemove, columnUnwrap
}

/// Changes whole blocks: puts them in, moves, copies and removes them.
extension BodyEditor {
    static let emptyLine: JSON = ["type": "paragraph"]

    private var caretLine: Int { text.index(at: view?.chosen.location ?? 0) }

    /// Keeps the choice on its letters while something else changes.
    private func keepingChoice(_ work: () -> Void) {
        guard let view, let points = Range(view.chosen).flatMap(points) else { return work() }
        work()
        if let start = text.place(of: points.from), let end = text.place(of: points.to) { choose(start..<max(start, end)) }
        updateState()
    }

    // MARK: - Putting in

    /// Puts blocks in the place of the empty line of the caret, or below its line, and goes on writing in them or below them.
    @discardableResult
    func insertBlocks(_ blocks: [JSON], startsInside: Bool = false) -> BlockModel? {
        guard isEditable, !blocks.isEmpty, !text.lines.isEmpty else { return nil }
        let index = caretLine
        let (line, count) = (text.lines[index], text.lines.count)
        let isExchange = line.kind == "paragraph" && line.length == 0 && line.item == nil
        let depth = UInt32(line.path.count)
        let words = JSON.array(blocks).text
        var made: BlockModel?
        step {
            perform {
                isExchange
                    ? try $0.exchangeBlocks(from: line.key, to: line.key, depth: depth, blocks: words)
                    : try $0.insertBlocks(key: line.key, depth: depth, blocks: words)
            }
            let first = isExchange ? index : index + 1
            let next = first + text.lines.count - count + (isExchange ? 1 : 0)
            guard next > first else { return }
            if text.lines[first].isObject { made = block(text.lines[first].key) }
            let outer = line.path.map(\.key)
            if !text.lines.indices.contains(next) || Array(text.lines[next].path.prefix(outer.count).map(\.key)) != outer {
                perform { try $0.insertBlocks(key: text.lines[next - 1].key, depth: depth, blocks: JSON.array([Self.emptyLine]).text) }
            }
            let place = text.start(of: min(next, text.lines.count - 1))
            choose(place..<place)
        }
        view?.takeFocus()
        view?.showCaret()
        if startsInside, let made { made.focusFirst() }
        return made
    }

    func insertBelow(_ key: String, _ blocks: [JSON]) {
        guard isEditable, let line = text.lines.first(where: { $0.key == key }), !blocks.isEmpty else { return }
        perform { try $0.insertBlocks(key: key, depth: UInt32(line.path.count), blocks: JSON.array(blocks).text) }
    }

    /// Puts something that is no letter between the letters, such as a day, and a space behind it to go on with.
    func insertAtom(_ atom: JSON) {
        guard isEditable, let view, let points = Range(view.chosen).flatMap(points) else { return }
        step {
            if points.from != points.to { perform { $0.remove(from: points.from, to: points.to) } }
            guard let point = text.point(at: view.chosen.location) else { return }
            perform { try $0.insertAtom(point: point, removed: 0, atom: atom.text) }
            perform { $0.replace(point: BodyPoint(key: point.key, at: point.at + 1), removed: 0, text: " ", marks: []) }
        }
        view.takeFocus()
    }

    /// Puts a button where the caret is. It is a link, so that other apps can show it too.
    func insertButton(_ automation: Automation) {
        guard isEditable, let view, let points = Range(view.chosen).flatMap(points) else { return }
        step {
            if points.from != points.to { perform { $0.remove(from: points.from, to: points.to) } }
            guard let point = text.point(at: view.chosen.location) else { return }
            perform { $0.insertText(point: point, text: automation.name, marks: [BodyMark("link", ["href": .string(BodyLink.button + automation.id)])]) }
            perform { $0.replace(point: BodyPoint(key: point.key, at: point.at + UInt32(automation.name.utf16.count)), removed: 0, text: " ", marks: []) }
        }
        view.takeFocus()
    }

    /// Puts in a formula without letters and opens the field for them.
    func insertFormula() {
        insertAtom(["type": "inlineMath", "attrs": ["latex": ""]])
        guard let caret = view?.chosen.location, caret > 1 else { return }
        // The line has to be laid out before the box can stand beside the formula.
        Task { _ = press(at: caret - 2, isStrong: false) }
    }

    /// Goes on writing behind something that is no letter.
    func leaveAtom(_ pressed: PressedInline) {
        guard let start = text.place(of: BodyPoint(key: pressed.key, at: UInt32(pressed.range.lowerBound))) else { return }
        let place = min(start + (atom(pressed.key, pressed.range.lowerBound) == nil ? 0 : 1), text.end)
        choose(place..<place)
        view?.takeFocus()
    }

    /// Puts the block of the caret into a new one.
    @discardableResult
    func wrapBlock(_ build: ([JSON]) -> JSON) -> BlockModel? {
        guard isEditable, !text.lines.isEmpty else { return nil }
        let unit = text.block(at: caretLine)
        let (from, to) = (text.lines[unit.lines.lowerBound].key, text.lines[unit.lines.upperBound - 1].key)
        let blocks = JSON(stored: core.blocks(from: from, to: to, depth: UInt32(unit.depth))).array ?? []
        perform { try $0.exchangeBlocks(from: from, to: to, depth: UInt32(unit.depth), blocks: JSON.array([build(blocks)]).text) }
        let line = text.lines[min(unit.lines.lowerBound, text.lines.count - 1)]
        guard line.isObject else {
            let end = text.range(of: unit.lines.lowerBound).upperBound
            choose(end..<end)
            return nil
        }
        let made = block(line.key)
        made.focusFirst(atEnd: false)
        return made
    }

    /// Makes a table of the chosen lines.
    var canMakeTable: Bool {
        guard let view, let range = Range(view.chosen), !range.isEmpty else { return false }
        let indexes = text.lines(in: range)
        return indexes.count > 1 && indexes.allSatisfy { text.lines[$0].kind == "paragraph" && text.lines[$0].path.map(\.key) == text.lines[indexes.lowerBound].path.map(\.key) }
    }

    func makeTable() {
        guard canMakeTable, let keys = chosenKeys, let index = text.index(of: keys.from) else { return }
        let depth = UInt32(text.lines[index].path.count)
        let lines = JSON(stored: core.blocks(from: keys.from, to: keys.to, depth: depth)).array ?? []
        perform { try $0.exchangeBlocks(from: keys.from, to: keys.to, depth: depth, blocks: JSON.array([TableShape.table(of: lines)]).text) }
        if text.lines[index].isObject { block(text.lines[index].key).focusFirst() }
    }

    // MARK: - Moving, copying and removing

    /// The blocks that the choice reaches over.
    var chosenGroup: BodyUnit? { view.flatMap { Range($0.chosen) }.flatMap { text.lines.isEmpty ? nil : text.group(at: $0) } }

    private func keys(of unit: BodyUnit) -> (from: String, to: String) { (text.lines[unit.lines.lowerBound].key, text.lines[unit.lines.upperBound - 1].key) }

    /// What the outermost blocks are called.
    func names(of unit: BodyUnit) -> [String] {
        let names = text.lines[unit.lines].map { $0.path.dropFirst(unit.depth).first?.key ?? $0.key }
        return names.enumerated().filter { $0.offset == 0 || names[$0.offset - 1] != $0.element }.map(\.element)
    }

    /// Moves blocks one step up or down.
    @discardableResult
    func moveGroup(_ group: BodyUnit? = nil, isDown: Bool) -> Bool {
        guard isEditable, let unit = group ?? chosenGroup, let other = text.neighbor(of: unit, isDown: isDown) else { return false }
        moveGroup(unit, beside: other, isAfter: isDown)
        return true
    }

    /// Moves blocks before or behind another one.
    func moveGroup(_ unit: BodyUnit, beside other: BodyUnit, isAfter: Bool) {
        guard !unit.lines.overlaps(other.lines) else { return }
        let (own, target) = (keys(of: unit), keys(of: other))
        keepingChoice {
            performInPlace {
                $0.moveLines(
                    from: own.from, to: own.to, depth: UInt32(unit.depth), target: isAfter ? target.to : target.from, isAfter: isAfter,
                    targetDepth: UInt32(other.depth))
            }
        }
        view?.showCaret()
    }

    func duplicateGroup(_ group: BodyUnit? = nil) {
        guard isEditable, let view, let unit = group ?? chosenGroup else { return }
        let own = keys(of: unit)
        let blocks = core.blocks(from: own.from, to: own.to, depth: UInt32(unit.depth))
        let start = text.start(of: unit.lines.lowerBound)
        let offset = (view.chosen.location - start, NSMaxRange(view.chosen) - start)
        perform { try $0.insertBlocks(key: own.to, depth: UInt32(unit.depth), blocks: blocks) }
        guard text.lines.indices.contains(unit.lines.upperBound), offset.0 >= 0 else { return }
        let next = text.start(of: unit.lines.upperBound)
        choose(min(next + offset.0, text.end)..<min(next + offset.1, text.end))
        view.showCaret()
        updateState()
    }

    func removeGroup(_ group: BodyUnit? = nil) {
        guard isEditable, let unit = group ?? chosenGroup else { return }
        let own = keys(of: unit)
        perform { try $0.exchangeBlocks(from: own.from, to: own.to, depth: UInt32(unit.depth), blocks: "[]") }
    }

    /// The chosen blocks if a block is one of them, or else this block alone.
    func group(around unit: BodyUnit) -> BodyUnit {
        guard let chosen = chosenGroup, chosen.lines.count > unit.lines.count, chosen.depth <= unit.depth,
            chosen.lines.lowerBound <= unit.lines.lowerBound, unit.lines.upperBound <= chosen.lines.upperBound
        else { return unit }
        return chosen
    }

    /// Puts a block into one that copies in other memos can show.
    func canShare(_ unit: BodyUnit) -> Bool {
        guard part == nil, text.lines.indices.contains(unit.lines.lowerBound) else { return false }
        return !text.lines[unit.lines].contains { ["syncedBlock", "childPage"].contains($0.kind) }
    }

    /// The table or the item of a list that a database can be made of, with the heading right above it as its name.
    func convertible(_ unit: BodyUnit) -> (blockId: String, title: String)? {
        guard part == nil, text.lines.indices.contains(unit.lines.lowerBound) else { return nil }
        let line = text.lines[unit.lines.lowerBound]
        guard let blockId = line.item?.key ?? (line.kind == "table" ? line.key : nil) else { return nil }
        var start = unit.lines.lowerBound
        if let outer = line.path.first?.key { while start > 0, text.lines[start - 1].path.first?.key == outer { start -= 1 } }
        guard start > 0, text.lines[start - 1].kind == "heading", text.lines[start - 1].path.isEmpty else { return (blockId, "") }
        return (blockId, text.lines[start - 1].runs.reduce(into: "") { title, run in if run.atom == nil { title += run.text } })
    }

    func share(_ unit: BodyUnit) {
        let own = keys(of: unit)
        let blocks = JSON(stored: core.blocks(from: own.from, to: own.to, depth: UInt32(unit.depth)))
        let shared: JSON = ["type": "syncedBlock", "attrs": ["id": .string(UUID().uuidString.lowercased())], "content": blocks]
        performInPlace { try $0.exchangeBlocks(from: own.from, to: own.to, depth: UInt32(unit.depth), blocks: JSON.array([shared]).text) }
    }

    func chooseGroup(_ unit: BodyUnit) { choose(text.start(of: unit.lines.lowerBound)..<text.range(of: unit.lines.upperBound - 1).upperBound) }

    // MARK: - Checklists

    /// Ticks an item or takes the tick away. Ticked ones go below the others if the user wants that.
    func press(_ key: String, _ isChecked: Bool) {
        guard root.sortsChecked else { return check(key, isChecked) }
        keepingChoice {
            step {
                check(key, isChecked)
                guard let index = text.index(of: key), let depth = text.lines[index].path.firstIndex(where: { $0.key == key }) else { return }
                let items = text.items(at: index, depth: depth)
                let isTicked = { [text] (item: Range<Int>) in text.lines[item.lowerBound].isChecked }
                let sorted = items.filter { !isTicked($0) } + items.filter(isTicked)
                guard let old = items.firstIndex(where: { $0.lowerBound == index }), let new = sorted.firstIndex(of: items[old]), old != new else { return }
                moveGroup(BodyUnit(lines: items[old], depth: depth), beside: BodyUnit(lines: items[new], depth: depth), isAfter: new > old)
            }
        }
    }

    /// Changes the checklist of the caret, or every one of the text when the caret is in none.
    func change(_ action: ChecklistAction) {
        guard isEditable, !text.lines.isEmpty else { return }
        func outer(_ index: Int) -> BodyUnit? {
            guard let depth = text.lines[index].path.firstIndex(where: { $0.list == "taskList" }) else { return nil }
            let items = text.items(at: index, depth: depth)
            guard let first = items.first, let last = items.last else { return nil }
            return BodyUnit(lines: first.lowerBound..<last.upperBound, depth: depth)
        }
        var lists: [BodyUnit] = []
        if let own = outer(caretLine) {
            lists = [own]
        } else {
            var index = 0
            while index < text.lines.count {
                if let list = outer(index) { lists.append(list) }
                index = max(index + 1, lists.last?.lines.upperBound ?? 0)
            }
        }
        keepingChoice {
            step {
                for list in lists.reversed() {
                    let own = keys(of: list)
                    let blocks = JSON(stored: core.blocks(from: own.from, to: own.to, depth: UInt32(list.depth))).array ?? []
                    let next = blocks.compactMap(action.change)
                    perform {
                        try $0.exchangeBlocks(
                            from: own.from, to: own.to, depth: UInt32(list.depth), blocks: JSON.array(next.isEmpty ? [Self.emptyLine] : next).text)
                    }
                }
            }
        }
        if let view, view.chosen.location > text.end { choose(text.end..<text.end) }
    }

    // MARK: - Columns

    /// The columns around the caret and the one that it is in.
    var columns: (block: BlockModel, index: Int)? {
        var editor: BodyEditor? = self
        while let current = editor, let block = current.block {
            if block.kind == "columnList", let index = block.parts.firstIndex(where: block.isActive) { return (block, index) }
            editor = block.editor
        }
        return nil
    }

    func change(_ action: ColumnAction) {
        guard isEditable, let (block, index) = columns, var columns = block.content["content"].array else { return }
        switch action {
        case .columnAdd:
            columns.insert(["type": "column", "content": .array([Self.emptyLine])], at: index + 1)
            block.exchange(block.content.merging(["content": .array(columns)]))
            if block.parts.indices.contains(index + 1) { block.focus(block.parts[index + 1]) }
        case .columnRemove where columns.count > 2:
            columns.remove(at: index)
            block.exchange(block.content.merging(["content": .array(columns)]))
            if let part = block.parts.dropFirst(min(index, columns.count - 1)).first { block.focus(part) }
        case .columnRemove, .columnUnwrap:
            if action == .columnRemove { columns.remove(at: index) }
            block.exchange(columns.flatMap { $0["content"].array ?? [] })
        }
    }

    // MARK: - What is being typed

    /// Reads whether the letters before the caret ask for choices. A character that is being put together counts too.
    func readQuery() {
        var next: CursorQuery?
        if let view, isEditable, isFocused, view.chosen.length == 0 || view.isComposing, !text.lines.isEmpty {
            let letters = view.letters.string as NSString
            let caret = min(NSMaxRange(view.chosen), letters.length)
            let start = letters.paragraphRange(for: NSRange(location: caret, length: 0)).location
            let line = text.lines[text.index(at: min(start, text.end))]
            let isCode = line.isCode || text.marks(at: min(caret, text.end)).contains { $0.kind == "code" }
            if let pasted, pasted.key == line.key, start + pasted.at + pasted.href.utf16.count == caret {
                next = CursorQuery(.address, pasted.href, length: pasted.href.utf16.count)
            } else {
                pasted = nil
                if !line.isObject, !isCode {
                    next = CursorQuery.read(letters.substring(with: NSRange(location: start, length: caret - start)), isParagraph: line.kind == "paragraph")
                }
            }
        }
        if next != query { query = next }
    }

    /// Where the letters that ask for choices are in the window.
    var queryFrame: CGRect? {
        guard let query, let view else { return nil }
        let caret = NSMaxRange(view.chosen)
        return view.frame(of: max(0, caret - query.length)..<caret)
    }

    /// Takes away what was typed to get here, and does what was chosen, in one step for the user.
    func answerQuery(_ work: () -> Void) {
        guard let query, let view else { return work() }
        view.finishComposing()
        let caret = NSMaxRange(view.chosen)
        step {
            if let points = points(max(0, caret - query.length)..<caret) { perform { $0.remove(from: points.from, to: points.to) } }
            work()
        }
        pasted = nil
        readQuery()
    }

    // MARK: - The clipboard

    func copy() {
        guard let view, let range = Range(view.chosen), !range.isEmpty, let points = points(range) else { return }
        Clipboard.copy(chosenText, blocks: core.copy(from: points.from, to: points.to))
    }

    /// Puts in what was copied. Blocks of this app stay as they are, and pages of others and the signs of Markdown become blocks.
    func paste() {
        guard isEditable, let view, let points = Range(view.chosen).flatMap(points) else { return }
        view.finishComposing()
        let isCode = text.lines[caretLine].isCode
        if !isCode, let blocks = Clipboard.blocks { return perform { try $0.paste(from: points.from, to: points.to, blocks: blocks) } }
        if !isCode, let files = Clipboard.files, let takeFiles = root.takeFiles { return takeFiles(self, files) }
        guard let letters = Clipboard.text, !letters.isEmpty else { return }
        if !isCode, pasteAddress(letters) { return }
        if !isCode, let html = Clipboard.html, !html.isEmpty {
            let blocks = readHtml(html: html)
            if blocks != "[]" { return perform { try $0.paste(from: points.from, to: points.to, blocks: blocks) } }
        } else if !isCode, MarkdownSigns.isIn(letters), let blocks = readMarkdown(text: letters) {
            return perform { try $0.paste(from: points.from, to: points.to, blocks: blocks) }
        }
        insert(letters)
    }

    /// Writes an address that was just pasted, as a link that can become something else as long as nothing else is typed.
    func pasteAddress(_ address: String) -> Bool {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isEditable, let view, view.chosen.length == 0, !text.lines.isEmpty, address.wholeMatch(of: /(?i)https?:\/\/\S+/) != nil, let href = BodyLink.read(address)
        else { return false }
        let line = text.lines[caretLine]
        let marks = text.marks(at: view.chosen.location)
        guard !line.isObject, !line.isCode, !marks.contains(where: { $0.kind == "code" }), let point = text.point(at: view.chosen.location) else { return false }
        perform {
            $0.replace(point: point, removed: 0, text: href, marks: marks.filter { $0.kind != "link" } + [BodyMark("link", ["href": .string(href)])])
        }
        pasted = (line.key, Int(point.at), href)
        typingMarks = marks.filter { $0.kind != "link" }
        updateTyping()
        readQuery()
        return true
    }

    func forgetAddress() {
        pasted = nil
        readQuery()
    }

    /// Writes the title over an address, wherever it stands by now. Whoever has changed it meanwhile keeps the change.
    func nameAddress(_ href: String, _ title: String) {
        guard !title.isEmpty else { return }
        for line in text.lines {
            var at = 0
            for run in line.runs {
                if run.atom == nil, run.text == href, run.marks.contains(where: { $0.kind == "link" && $0.values["href"].string == href }) {
                    let marks = run.marks
                    return keepingChoice {
                        performInPlace {
                            $0.replace(point: BodyPoint(key: line.key, at: UInt32(at)), removed: UInt32(href.utf16.count), text: title, marks: marks)
                        }
                    }
                }
                at += run.length
            }
        }
    }
}
