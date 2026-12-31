import MemoCore
import MemoKit
import SwiftUI

/// The text view that an editor writes with.
protocol EditorView: AnyObject {
    var letters: NSTextStorage { get }
    var chosen: NSRange { get set }
    /// Whether a character is being put together, as of Japanese or Korean.
    var isComposing: Bool { get }
    func change(_ work: () -> Void)
    func setTyping(_ attributes: [NSAttributedString.Key: Any])
    /// On something that is no text the caret would be as high as that is, so it hides there.
    func setCaretHidden(_ isHidden: Bool)
    func showCaret()
    /// Scrolls so that letters stand at the top.
    func showTop(of range: Range<Int>)
    func showMiddle(of range: Range<Int>)
    /// Where letters are in the window.
    func frame(of range: Range<Int>) -> CGRect?
    /// Puts the views of blocks where their lines are.
    func placeBlocks()
    /// Takes a character that is being put together as it is.
    func finishComposing()
    func takeFocus()
    func leaveFocus()
}

/// Writes in one memo, or in a part of a block of it, such as a cell. The core has the text, and this keeps the letters of the view equal to it.
///
/// Letters within a line go into the view first, so that every way to type works as in other apps, and the core learns of them right after.
/// Everything that changes lines goes to the core first, and the view shows what has come of it.
@Observable final class BodyEditor {
    /// What the choice in the text has, for the bars.
    struct State: Equatable {
        var kind = "paragraph"
        var level = 0
        var marks: Set<String> = []
        var list: String?
        var isQuoted = false
        var isEmptyChoice = true
        var canIndent = false
        var canOutdent = false
        var isInItem = false
        /// The caret is on something that is no text.
        var isOnBlock = false
        /// Where the link of the caret leads.
        var link: String?
        var style = TextStyle()
        /// The text has a checklist, or headings that can fold.
        var hasChecklist = false
        var hasHeadings = false
        var canMoveUp = false
        var canMoveDown = false
        var columnCount = 0
        /// The chosen lines can become a table.
        var canMakeTable = false
    }

    let body: MemoBody
    /// The cell, the column or whatever else this writes in, and the block that it belongs to.
    let part: Body?
    @ObservationIgnored private(set) weak var block: BlockModel?
    private(set) var state = State()
    var isFocused = false { didSet { if isFocused { root.active = self } } }
    /// Where the user has written last: here, or in a part of a block.
    @ObservationIgnored private weak var activeEditor: BodyEditor?
    private var activeCount = 0
    private var isOpenToEdits = true
    /// The text belongs to a memo that may not be changed.
    var isClosedToEdits = false
    /// Counts the changes of the text, for what reads all of it.
    private(set) var changeCount = 0
    /// What was pressed between the letters, and where a link leads that was.
    var pressed: (editor: BodyEditor, place: PressedInline)?
    var openedAddress: String?
    var pressedButton: ButtonPlace?
    /// The day of a date in the text that the user wants an event on.
    var askedEventDay: String?
    /// What the user wants to put in that has to be chosen or made first.
    var insertRequest: InsertKind?
    /// Takes files that were pasted or dropped, for the text that they go into.
    @ObservationIgnored var takeFiles: ((BodyEditor, PastedFiles) -> Void)?
    /// The names of the blocks that go to another memo.
    var moveRequest: [String]?
    /// Ticked items go below the others, and a word after a `#` becomes a tag.
    @ObservationIgnored var sortsChecked = false
    @ObservationIgnored var detectsTags = true
    /// What becomes of a line that ends with `=`.
    @ObservationIgnored var mathResults = MathResults.suggest { didSet { if mathResults != oldValue { updateState() } } }
    /// What stands behind the caret for a sum or a number, and the answers that follow their sums.
    @ObservationIgnored var hint: CalculationHint? { didSet { if hint != oldValue { showHint(since: oldValue) } } }
    @ObservationIgnored var knownAnswers: [String: String] = [:]
    @ObservationIgnored var isFollowing = false
    /// Colors the words that somebody looks for.
    @ObservationIgnored weak var finder: Finder?
    /// Colors what people talk about, for the whole memo.
    @ObservationIgnored private(set) lazy var marks = TextMarks(self)
    /// Whether the box for an address is open.
    var isLinking = false
    /// What the letters before the caret ask for.
    var query: CursorQuery?
    /// Gives the choices at the caret a key before the text gets it. Returns whether they took it.
    @ObservationIgnored var takeKey: ((ChoiceKey) -> Bool)?
    /// The address that was pasted last, until something else is typed.
    @ObservationIgnored var pasted: (key: String, at: Int, href: String)?

    @ObservationIgnored weak var view: (any EditorView)?
    @ObservationIgnored private(set) var text = BodyText()
    @ObservationIgnored var styler: LineStyler {
        didSet {
            showEverything()
            for block in blocks.values { block.updateStyles() }
        }
    }
    @ObservationIgnored private var states = LineStates()
    @ObservationIgnored private var blocks: [String: BlockModel] = [:]
    /// How high the text of a part is, and how wide it would be without a break.
    var height = 24.0
    private(set) var naturalWidth = 0.0
    @ObservationIgnored private let id = UUID()
    /// The marks that the next letters get, when the user has just chosen them.
    @ObservationIgnored var typingMarks: [BodyMark]?
    @ObservationIgnored private var typedLine: Int?
    @ObservationIgnored private var isApplying = false
    @ObservationIgnored private var lastCaret = 0
    @ObservationIgnored private lazy var undoing = CoreUndo(editor: self)

    init(body: MemoBody, part: Body? = nil, of block: BlockModel? = nil, styler: LineStyler, isUnfolded: Bool = false) {
        self.body = body
        self.part = part
        self.block = block
        self.styler = styler
        text = BodyText((part ?? body.core).lines())
        states.isUnfolded = isUnfolded
        if part == nil, !isUnfolded { states.foldedHeadings = Set(UserDefaults.standard.stringArray(forKey: DeviceKey.foldedHeadings) ?? []) }
        hideFolded()
        measureWidth()
        followAnswers(isOwn: false)
        body.listen(id, to: part) { [weak self] in self?.receive($0) }
    }

    func close() {
        if part == nil { body.setHeld(false) }
        body.stopListening(id)
        for block in blocks.values { block.close() }
        blocks = [:]
        if root.active === self { root.active = root }
    }

    /// The editor of the whole memo.
    var root: BodyEditor { block?.editor?.root ?? self }
    /// The one that the bars work on.
    var active: BodyEditor {
        get {
            _ = activeCount
            return activeEditor ?? self
        }
        set {
            guard activeEditor !== newValue else { return }
            activeEditor = newValue
            activeCount += 1
        }
    }

    var isEditable: Bool {
        get { part == nil ? isOpenToEdits : !isClosedToEdits && root.isEditable }
        set { isOpenToEdits = newValue }
    }

    /// Whether the user writes here or somewhere in a block of this text.
    var isWriting: Bool { isFocused || blocks.values.contains { $0.isWriting } }

    var undoManager: UndoManager { undoing }
    var core: Body { part ?? body.core }
    /// Whether everything shows, as in an earlier version.
    var isUnfolded: Bool { states.isUnfolded }
    var isEmpty: Bool { text.lines.allSatisfy { $0.length == 0 && !$0.isObject } }

    // MARK: - Showing

    /// Writes the whole text into the view.
    func showEverything() {
        guard let view else { return }
        text = BodyText(core.lines())
        hideFolded()
        updateBlocks()
        let caret = view.chosen
        let whole = NSMutableAttributedString()
        let looks = looks
        for index in text.lines.indices { whole.append(looks.text(of: index, in: text.lines)) }
        applying { view.letters.replaceCharacters(in: NSRange(location: 0, length: view.letters.length), with: whole) }
        choose(min(caret.location, text.end)..<min(NSMaxRange(caret), text.end))
        noteChange()
        view.placeBlocks()
    }

    private var looks: LineStyler {
        var looks = styler
        looks.states = states
        return looks
    }

    private func noteChange() {
        changeCount += 1
        measureWidth()
        root.finder?.noteChange()
        root.marks.noteChange()
        root.marks.onCursorMove()
    }

    var talks: [String: [LineStates.Talk]] { states.talks }

    func showMarks(_ talks: [String: [LineStates.Talk]], _ company: [String: [LineStates.Company]]) {
        let (oldTalks, oldCompany) = (states.talks, states.company)
        guard talks != oldTalks || company != oldCompany else { return }
        (states.talks, states.company) = (talks, company)
        applying {
            for index in text.lines.indices {
                let key = text.lines[index].key
                if talks[key] != oldTalks[key] || company[key] != oldCompany[key] { restyle(index) }
            }
        }
    }

    /// Shows which buttons are at work.
    func showRunning(_ ids: Set<String>) {
        let changed = states.runningButtons.symmetricDifference(ids)
        guard !changed.isEmpty else { return }
        states.runningButtons = ids
        applying {
            for index in text.lines.indices {
                let isTouched = text.lines[index].runs.contains { run in
                    run.marks.contains { mark in mark.kind == "link" && BodyLink.buttonId(mark.values["href"].string).map(changed.contains) ?? false }
                }
                if isTouched { restyle(index) }
            }
        }
    }

    /// Brings a line into sight, wherever it is folded, and leaves the caret.
    func showWithin(_ key: String) {
        var chain: [(editor: BodyEditor, key: String)] = [(self, key)]
        while let block = chain[0].editor.block, let outer = block.editor { chain.insert((outer, block.key), at: 0) }
        for (index, step) in chain.enumerated() {
            step.editor.unfold(step.key)
            if index + 1 < chain.count, let part = chain[index + 1].editor.part { step.editor.block(step.key).show(of: part) }
        }
        guard let outer = chain.first, let index = outer.editor.text.index(of: outer.key) else { return }
        outer.editor.view?.showMiddle(of: outer.editor.text.range(of: index))
    }

    /// Colors the places where the words of a search stand.
    func showMatches(_ matches: [String: [LineStates.Match]]) {
        let old = states.matches
        guard matches != old else { return }
        states.matches = matches
        applying { for index in text.lines.indices where matches[text.lines[index].key] != old[text.lines[index].key] { restyle(index) } }
    }

    private func measureWidth() {
        guard part != nil else { return }
        let looks = looks
        let widths = text.lines.indices.map { index in
            let look = looks.look(of: index, in: text.lines)
            return Double(looks.text(of: index, in: text.lines).size().width) + look.right
        }
        let widest = ceil(widths.max() ?? 0)
        if widest != naturalWidth { naturalWidth = widest }
    }

    // MARK: - Blocks

    /// What the view of a block shows and changes. It is the same one while the block is in the text.
    func block(_ key: String) -> BlockModel {
        if let block = blocks[key] { return block }
        let block = BlockModel(key: key, editor: self)
        blocks[key] = block
        return block
    }

    func hasLine(for key: String) -> Bool { text.lines.contains { line in line.key == key || line.path.contains { $0.key == key } } }

    /// What the caret is on, if that is no text.
    var blockAtCaret: BlockModel? {
        guard state.isOnBlock, let place = view?.chosen.location else { return nil }
        return block(text.lines[text.index(at: place)].key)
    }

    private func updateBlocks() {
        for (key, block) in blocks {
            if hasLine(for: key) { block.update() } else {
                block.close()
                blocks[key] = nil
            }
        }
    }

    /// Takes in how high the views of blocks are.
    func setHeights(_ heights: [String: Double]) {
        let changed = heights.filter { abs((states.heights[$0.key] ?? -1) - $0.value) > 0.5 }
        guard !changed.isEmpty else { return }
        states.heights.merge(changed) { $1 }
        let keys = Set(changed.keys.compactMap { $0.split(separator: " ").last.map(String.init) })
        applying { for index in text.lines.indices where keys.contains(text.lines[index].key) { restyle(index) } }
        view?.placeBlocks()
    }

    /// Shows the formulas between the letters that have been drawn by now.
    func refreshFormulas() {
        if view?.isComposing == false {
            applying { for index in text.lines.indices where text.lines[index].runs.contains(where: { $0.isFormula }) { restyle(index) } }
            view?.placeBlocks()
        }
        for block in blocks.values { block.refreshFormulas() }
    }

    func setHeight(_ height: Double) {
        let height = max(height, 1)
        guard abs(height - self.height) > 0.5 else { return }
        // This is found out while the views are being laid out, which must not change them.
        Task { self.height = height }
    }

    // MARK: - Folding

    private func hideFolded() {
        if states.isUnfolded { return states.openDetails = Set(text.lines.flatMap(\.path).filter { $0.kind == "details" }.map(\.key)) }
        states.hidden = LineStates.findHidden(in: text.lines, openDetails: states.openDetails, foldedHeadings: states.foldedHeadings)
    }

    /// Opens or closes a block that folds, or what is below a heading.
    func toggleFold(_ key: String) {
        guard !states.isUnfolded else { return }
        let before = states.hidden
        if text.lines.contains(where: { $0.key == key && $0.isHeading }) {
            states.foldedHeadings.formSymmetricDifference([key])
            UserDefaults.standard.set(Array(states.foldedHeadings.suffix(500)), forKey: DeviceKey.foldedHeadings)
        } else {
            states.openDetails.formSymmetricDifference([key])
        }
        hideFolded()
        showFolds(since: before, also: [key, "\(key):summary"])
        guard let view, let range = Range(view.chosen) else { return }
        let line = text.lines[text.index(at: range.lowerBound)]
        guard states.hidden.contains(line.key), let index = text.lines.firstIndex(where: { $0.key == key || $0.key == "\(key):summary" }) else { return }
        let end = text.range(of: index).upperBound
        choose(end..<end)
    }

    /// Folds or opens every heading.
    func foldAll(_ isFolded: Bool) {
        let before = states.hidden
        let headings = Set(text.lines.filter { $0.isHeading && $0.path.isEmpty }.map(\.key))
        if isFolded { states.foldedHeadings.formUnion(headings) } else { states.foldedHeadings.subtract(headings) }
        UserDefaults.standard.set(Array(states.foldedHeadings.suffix(500)), forKey: DeviceKey.foldedHeadings)
        hideFolded()
        showFolds(since: before, also: headings)
    }

    /// Opens everything that hides a line.
    func unfold(_ key: String) {
        guard states.hidden.contains(key), let index = text.index(of: key) else { return }
        let before = states.hidden
        states.openDetails.formUnion(text.lines[index].path.filter { $0.kind == "details" }.map(\.key))
        for heading in text.lines[..<index].reversed() where heading.isHeading && heading.path.isEmpty { states.foldedHeadings.remove(heading.key) }
        hideFolded()
        showFolds(since: before, also: Set(text.lines.filter(\.isHeading).map(\.key)))
    }

    private func showFolds(since before: Set<String>, also keys: Set<String>) {
        let changed = before.symmetricDifference(states.hidden).union(keys)
        applying { for index in text.lines.indices where changed.contains(text.lines[index].key) { restyle(index) } }
        view?.placeBlocks()
    }

    /// Shows or hides a code that describes a picture.
    func toggleCode(_ key: String) {
        states.hiddenCodes.formSymmetricDifference([key])
        block(key).isCodeHidden = states.hiddenCodes.contains(key)
        showFolds(since: states.hidden, also: [key])
    }

    /// Goes to a line, wherever it is hidden.
    func reveal(_ key: String) {
        unfold(key)
        guard let index = text.index(of: key), let view else { return }
        let start = text.start(of: index)
        if isEditable { view.takeFocus() }
        choose(start..<start)
        view.showTop(of: text.range(of: index))
    }

    /// Shows a block or a file that an address names, and marks it for a while. The caret stays where it is.
    func show(blockId: String?, fileId: String?) {
        let found = text.lines.firstIndex { line in
            if let blockId { return line.key == blockId || line.path.contains { $0.key == blockId } }
            return line.values["fileId"].string == fileId || line.content?.contains("\"\(fileId ?? "")\"") == true
        }
        guard let found, let view else { return }
        let key = text.lines[found].key
        unfold(key)
        view.showMiddle(of: text.range(of: found))
        guard states.matches.isEmpty, text.lines[found].length > 0 else { return }
        showMatches([key: [LineStates.Match(range: 0..<text.lines[found].length, isCurrent: true)]])
        Task {
            try? await Task.sleep(for: Self.markTime)
            if states.matches.count == 1, states.matches[key]?.count == 1 { showMatches([:]) }
        }
    }

    private static let markTime = Duration.seconds(2)

    func hover(_ key: String?) {
        guard states.hoveredHeading != key else { return }
        let keys = [states.hoveredHeading, key]
        states.hoveredHeading = key
        applying { for index in text.lines.indices where keys.contains(text.lines[index].key) { restyle(index) } }
    }

    /// Makes room for the handle behind a number, and takes it back.
    private func showHint(since old: CalculationHint?) {
        let gap = hint?.gap
        if gap != states.gap {
            let keys = [states.gap?.key, gap?.key]
            states.gap = gap
            applying { for index in text.lines.indices where keys.contains(text.lines[index].key) { restyle(index) } }
        }
        view?.placeBlocks()
    }

    /// How far from the left edge a line begins, without what stands before its letters.
    func indent(of index: Int) -> Double { looks.look(of: index, in: text.lines).left }
    func isHidden(_ index: Int) -> Bool { states.hidden.contains(text.lines[index].key) }

    private func applying(_ work: () -> Void) {
        isApplying = true
        view?.change(work)
        isApplying = false
    }

    private func receive(_ change: BodyChange?) {
        guard let change else { return showEverything() }
        show(change, isOwn: false)
    }

    /// Shows a change of the core. After one of the user the caret goes to where the core says, and otherwise it stays with its letters.
    private func show(_ change: BodyChange, isOwn: Bool) {
        guard let view else { return }
        if let splice = change.splice, isWithinBlock(splice) {
            _ = text.apply(splice)
            blocks[splice.lines[0].key]?.update()
            changeCount += 1
        } else if let splice = change.splice {
            let old = view.chosen
            let hiddenBefore = states.hidden
            let (replaced, added) = text.apply(splice)
            if isOwn { openNewDetails(in: added, since: hiddenBefore) }
            hideFolded()
            updateBlocks()
            let looks = looks
            let letters = NSMutableAttributedString()
            for index in added { letters.append(looks.text(of: index, in: text.lines)) }
            let refolded = hiddenBefore.symmetricDifference(states.hidden)
            applying {
                view.letters.replaceCharacters(in: NSRange(replaced), with: letters)
                if !refolded.isEmpty {
                    for index in text.lines.indices where !added.contains(index) && refolded.contains(text.lines[index].key) { restyle(index) }
                }
                // The lines beside it may begin or end a box now.
                for index in [added.lowerBound - 1, added.upperBound] where text.lines.indices.contains(index) { restyle(index) }
            }
            if change.caret == nil || !isOwn {
                let start = BodyText.moved(old.location, by: replaced, letters.length)
                let end = BodyText.moved(NSMaxRange(old), by: replaced, letters.length)
                choose(min(start, text.end)..<min(max(start, end), text.end))
            }
            noteChange()
            view.placeBlocks()
        }
        if isOwn, let place = change.caret.flatMap(text.place(of:)) { choose(place..<place) }
        if isOwn { view.showCaret() }
        if change.splice != nil { followAnswers(isOwn: isOwn) }
        updateState()
    }

    /// Whether only something in the view of a block is different. Its line stays as it is then.
    private func isWithinBlock(_ splice: BodySplice) -> Bool {
        guard splice.removed == 1, splice.lines.count == 1, let line = splice.lines.first, text.lines.indices.contains(Int(splice.start)) else { return false }
        let old = text.lines[Int(splice.start)]
        return line.isObject && old.isObject && line.kind == old.kind && line.key == old.key && line.path == old.path && blocks[line.key] != nil
    }

    /// A block that the user has just made shows what is in it.
    private func openNewDetails(in added: Range<Int>, since hidden: Set<String>) {
        for line in text.lines[added] {
            for container in line.path where container.kind == "details" && !hidden.contains(line.key) { states.openDetails.insert(container.key) }
        }
    }

    /// Gives a line its look again, and leaves its letters.
    private func restyle(_ index: Int) {
        guard let view else { return }
        let (range, letters) = (NSRange(text.range(of: index..<(index + 1))), looks.text(of: index, in: text.lines))
        guard range.length == letters.length, NSMaxRange(range) <= view.letters.length else { return }
        letters.enumerateAttributes(in: NSRange(location: 0, length: letters.length)) { attributes, part, _ in
            view.letters.setAttributes(attributes, range: NSRange(location: range.location + part.location, length: part.length))
        }
    }

    func choose(_ range: Range<Int>) { view?.chosen = NSRange(range) }

    // MARK: - Typing

    /// Whether the view may put letters in by itself. When it may not, the core has done it already.
    func shouldChange(_ range: NSRange, _ replacement: String) -> Bool {
        guard !isApplying, isEditable, !text.lines.isEmpty else { return isApplying }
        let range = max(0, range.lowerBound)..<min(max(range.lowerBound, range.upperBound), text.length)
        let index = text.index(at: range.lowerBound)
        let isWithinLine = range.upperBound <= text.range(of: index).upperBound
        let hasBreak = replacement.contains { $0.isNewline }

        if isWithinLine, !hasBreak, !text.lines[index].isObject {
            typedLine = index
            return true
        }
        if view?.isComposing == true { return true }
        if replacement.isEmpty {
            removeLetters(range)
        } else if replacement == "\n" {
            if takeKey?(.take) == true { return false }
            breakLine(range)
        } else {
            insert(replacement, in: range)
        }
        return false
    }

    func points(_ range: Range<Int>) -> (from: BodyPoint, to: BodyPoint)? {
        guard let from = text.point(at: range.lowerBound), let to = text.point(at: min(range.upperBound, text.end)) else { return nil }
        return (from, to)
    }

    private func removeLetters(_ range: Range<Int>) {
        let next = text.index(at: range.upperBound)
        // Only the end of the line before the caret goes, so the two lines come together.
        if range.count == 1, range.upperBound == text.start(of: next), next > 0, next < text.lines.count {
            let key = text.lines[next].key
            return perform { $0.joinBack(key: key) }
        }
        guard let (from, to) = points(range) else { return }
        perform { $0.remove(from: from, to: to) }
    }

    /// What the return key does.
    func breakLine(_ range: Range<Int>? = nil) {
        let isAnswered = acceptResult()
        let range = (isAnswered ? nil : range) ?? Range(view?.chosen ?? NSRange()) ?? 0..<0
        if !range.isEmpty, let (from, to) = points(range) { perform { $0.remove(from: from, to: to) } }
        guard let caret = view?.chosen.location, let point = text.point(at: min(caret, text.end)) else { return }
        if applyLineRule(at: caret, endsWithReturn: true) { return }
        perform { $0.split(point: point) }
    }

    /// Goes on in the next line of the same block.
    func breakSoftly() {
        guard let range = view.flatMap({ Range($0.chosen) }), let (from, to) = points(range) else { return }
        if from.key != to.key { perform { $0.remove(from: from, to: to) } }
        guard let caret = view.flatMap({ Range($0.chosen) }), let (start, end) = points(caret) else { return }
        perform { $0.replace(point: start, removed: end.at - start.at, text: "\n", marks: []) }
    }

    /// The backspace key at the start of a line. Returns whether there was something to do.
    func removeBackward() -> Bool {
        guard isEditable, let view, !view.isComposing, view.chosen.length == 0 else { return false }
        let index = text.index(at: view.chosen.location)
        guard text.lines.indices.contains(index), view.chosen.location == text.start(of: index) else { return false }
        let key = text.lines[index].key
        perform { $0.joinBack(key: key) }
        return true
    }

    func insert(_ letters: String, in range: Range<Int>? = nil) {
        let range = range ?? view.flatMap { Range($0.chosen) } ?? 0..<0
        guard isEditable, let (from, to) = points(range) else { return }
        let plain = letters.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let marks = typingMarks ?? text.marks(at: range.lowerBound)
        if let index = text.index(of: from.key), text.lines[index].isObject, from == to {
            perform { $0.split(point: from) }
            guard let point = view.flatMap({ text.point(at: $0.chosen.location) }) else { return }
            return perform { $0.insertText(point: point, text: plain, marks: marks) }
        }
        perform { $0.exchange(from: from, to: to, text: plain, marks: marks) }
    }

    /// Tells the core what the view has put in.
    func didChange() {
        guard !isApplying, let view else { return }
        if view.isComposing {
            readQuery()
            return body.setHeld(true)
        }
        readTyped()
        body.setHeld(false)
        updateState()
    }

    private func readTyped() {
        guard let view, !text.lines.isEmpty else { return }
        let caret = view.chosen.location
        let growth = view.letters.length - text.length
        let index = typedLine ?? text.index(at: max(0, min(caret, caret - growth)))
        typedLine = nil
        let line = text.lines[index]
        let old = text.range(of: index)
        guard old.count + growth >= 0, old.lowerBound + old.count + growth <= view.letters.length else { return showEverything() }

        let place = NSRange(location: old.lowerBound, length: old.count + growth)
        let written = (view.letters.string as NSString).substring(with: place)
        guard let difference = TextDifference(from: line.shown, to: written, caret: caret - old.lowerBound) else { return }
        let added = difference.added.replacingOccurrences(of: BodyRun.lineBreak, with: "\n").replacingOccurrences(of: BodyRun.object, with: "")
        let marks = typingMarks ?? text.marks(at: old.lowerBound + difference.at + (difference.removed > 0 ? 1 : 0))
        let change = body.edit(part, as: id) {
            $0.replace(point: BodyPoint(key: line.key, at: UInt32(difference.at)), removed: UInt32(difference.removed), text: added, marks: marks)
        }
        guard let splice = change.splice else { return showEverything() }
        _ = text.apply(splice)
        noteChange()
        if view.letters.length != text.length || text.lines[index].shown != written { return showEverything() }
        defer { followAnswers(isOwn: true, hasTypedEquals: difference.removed == 0 && added == "=") }

        typingMarks = nil
        applying { restyle(index) }
        view.placeBlocks()
        if difference.removed == 0, added.utf16.count == 1 || added.hasSuffix(" ") { applyTypingRules(at: caret) }
    }

    // MARK: - Signs that become something

    private func kind(of line: BodyLine) -> BodyLineKind {
        switch line.kind {
        case "paragraph": line.item == nil ? .paragraph : .item
        case "heading": .heading
        case "codeBlock": .code
        case "detailsSummary": .summary
        default: .other
        }
    }

    private func applyTypingRules(at caret: Int) {
        if applyLineRule(at: caret) { return }
        let index = text.index(at: caret)
        let line = text.lines[index]
        if applyTagRule(at: caret, in: index) || applyFormulaRule(at: caret, in: index) { return }
        guard !line.isCode, let typed = typed(before: caret, in: index), let rule = MarkRule.find(typed) else { return }
        guard !text.marks(at: caret).contains(where: { $0.kind == "code" }) else { return }

        let attributes: JSON = rule.kind == "highlight" ? ["color": .string(MarkerColor.current.rawValue)] : [:]
        let (start, sign) = (UInt32(rule.at), UInt32(rule.sign))
        let end = start + UInt32(rule.length)
        func point(_ at: UInt32) -> BodyPoint { BodyPoint(key: line.key, at: at) }
        perform { $0.replace(point: point(end - sign), removed: sign, text: "", marks: []) }
        perform { $0.replace(point: point(start), removed: sign, text: "", marks: []) }
        perform { $0.setMark(from: point(start), to: point(end - 2 * sign), kind: rule.kind, attributes: attributes.text) }
        let place = text.start(of: index) + Int(end - 2 * sign)
        choose(place..<place)
        typingMarks = text.marks(at: place).filter { $0.kind != rule.kind }
        updateState()
    }

    /// Makes a tag of a word after a `#` when a space follows, unless the user wants none.
    private func applyTagRule(at caret: Int, in index: Int) -> Bool {
        let line = text.lines[index]
        guard root.detectsTags, !line.isCode, let typed = typed(before: caret, in: index), typed.hasSuffix(" "),
            let query = CursorQuery.read(String(typed.dropLast()), isParagraph: false), query.kind == .tag, TagName.isValid(query.text),
            !text.marks(at: caret).contains(where: { $0.kind == "code" })
        else { return false }
        let start = UInt32(typed.utf16.count - 1 - query.length)
        step {
            perform { $0.replace(point: BodyPoint(key: line.key, at: start), removed: UInt32(query.length + 1), text: "", marks: []) }
            insertAtom(["type": "tag", "attrs": ["name": .string(query.text)]])
        }
        return true
    }

    /// Makes a formula of `$$x$$`. There are two signs on each side, so that prices stay as they are.
    private func applyFormulaRule(at caret: Int, in index: Int) -> Bool {
        let line = text.lines[index]
        guard !line.isCode, let typed = typed(before: caret, in: index), let match = typed.firstMatch(of: /\$\$([^$\n\x{FFFC}]+)\$\$$/),
            case let latex = match.1.trimmingCharacters(in: .whitespaces), !latex.isEmpty, !text.marks(at: caret).contains(where: { $0.kind == "code" })
        else { return false }
        let length = match.0.utf16.count
        let point = BodyPoint(key: line.key, at: UInt32(typed.utf16.count - length))
        let atom: JSON = ["type": "inlineMath", "attrs": ["latex": .string(latex)]]
        perform { try $0.insertAtom(point: point, removed: UInt32(length), atom: atom.text) }
        return true
    }

    private func typed(before caret: Int, in index: Int) -> String? {
        let line = text.lines[index]
        let at = caret - text.start(of: index)
        guard at >= 0, at <= line.length else { return nil }
        return String(decoding: Array(line.shown.utf16.prefix(at)), as: UTF16.self)
    }

    private func applyLineRule(at caret: Int, endsWithReturn: Bool = false) -> Bool {
        let index = text.index(at: caret)
        let line = text.lines[index]
        guard let typed = typed(before: caret, in: index), let (rule, removed) = LineRule.find(typed, in: kind(of: line)) else { return false }
        // Three signs of code become a block with the return key, and the others at once.
        if endsWithReturn != (typed == "```") { return false }
        perform { $0.replace(point: BodyPoint(key: line.key, at: 0), removed: UInt32(removed), text: "", marks: []) }
        let key = line.key
        switch rule {
        case .heading(let level): perform { $0.setKind(from: key, to: key, kind: "heading", attributes: JSON.object(["level": .number(Double(level))]).text) }
        case .list(let list): perform { $0.setList(from: key, to: key, list: list) }
        case .task(let isChecked):
            perform { $0.setList(from: key, to: key, list: "taskList") }
            if isChecked, let item = text.index(of: key).flatMap({ text.lines[$0].item }) { check(item.key, true) }
        case .quote: perform { $0.wrap(from: key, to: key, kind: "blockquote") }
        case .details: perform { $0.wrap(from: key, to: key, kind: "details") }
        case .code: perform { $0.setKind(from: key, to: key, kind: "codeBlock", attributes: "{}") }
        case .divider: insertBlock(["type": "horizontalRule"])
        }
        return true
    }

    // MARK: - Changing

    /// Changes the text through the core, and shows what has come of it.
    func perform(_ work: (Body) throws -> BodyChange) {
        guard isEditable else { return }
        do {
            let change = try body.edit(part, as: id, work)
            show(change, isOwn: true)
        } catch {
            Log.error("본문을 고치지 못했다", error)
        }
    }

    var chosenKeys: (from: String, to: String)? {
        guard let view, let range = Range(view.chosen) else { return nil }
        let indexes = text.lines(in: range)
        guard !indexes.isEmpty else { return nil }
        return (text.lines[indexes.lowerBound].key, text.lines[indexes.upperBound - 1].key)
    }

    /// Does something to the lines that are chosen, and leaves the choice as it is.
    private func performOnLines(_ work: (Body, String, String) -> BodyChange) {
        guard isEditable, let view, let keys = chosenKeys, let (from, to) = Range(view.chosen).flatMap(points) else { return }
        perform { work($0, keys.from, keys.to) }
        if let start = text.place(of: from), let end = text.place(of: to) { choose(start..<max(start, end)) }
        updateState()
    }

    func setKind(_ kind: String, level: Int = 0) {
        performOnLines { $0.setKind(from: $1, to: $2, kind: kind, attributes: level > 0 ? JSON.object(["level": .number(Double(level))]).text : "{}") }
    }

    func toggleHeading(_ level: Int) { if state.kind == "heading", state.level == level { setKind("paragraph") } else { setKind("heading", level: level) } }
    func toggleList(_ list: String) { performOnLines { [current = state.list] in $0.setList(from: $1, to: $2, list: current == list ? nil : list) } }

    func toggleQuote() {
        guard let index = view.map({ text.index(at: $0.chosen.location) }), text.lines.indices.contains(index) else { return }
        if let quote = text.lines[index].path.last(where: { $0.kind == "blockquote" }) {
            performOnLines { core, _, _ in core.unwrap(container: quote.key) }
        } else {
            performOnLines { $0.wrap(from: $1, to: $2, kind: "blockquote") }
        }
    }

    func wrap(_ kind: String) { performOnLines { $0.wrap(from: $1, to: $2, kind: kind) } }

    func indent(isDeeper: Bool) {
        guard let view, let range = Range(view.chosen), let (from, to) = points(range) else { return }
        let keys = text.lines(in: range).map { text.lines[$0].key }
        for key in isDeeper ? keys : keys.reversed() { perform { isDeeper ? $0.indent(key: key) : $0.outdent(key: key) } }
        if let start = text.place(of: from), let end = text.place(of: to) { choose(start..<max(start, end)) }
        updateState()
    }

    func toggleMark(_ kind: String, _ attributes: JSON = [:]) {
        guard isEditable, let view, let range = Range(view.chosen) else { return }
        let isOn = state.marks.contains(kind)
        if range.isEmpty {
            var marks = (typingMarks ?? text.marks(at: range.lowerBound)).filter { $0.kind != kind }
            if !isOn { marks.append(BodyMark(kind, attributes)) }
            typingMarks = marks
            updateState()
            updateTyping()
            return
        }
        setMark(kind, isOn ? nil : attributes, in: range)
    }

    /// Gives letters a mark, or takes it away with `nil`.
    func setMark(_ kind: String, _ attributes: JSON?, in range: Range<Int>) {
        guard let (from, to) = points(range) else { return }
        perform { $0.setMark(from: from, to: to, kind: kind, attributes: attributes?.text) }
        choose(range)
        updateState()
    }

    /// Makes the chosen letters, or the link of the caret, lead somewhere. Without either the address becomes the text.
    func setLink(_ words: String) {
        guard let address = BodyLink.read(words), let range = view.flatMap({ Range($0.chosen) }) else { return }
        let link: JSON = ["href": .string(address)]
        let known = text.link(at: range.lowerBound)
        if range.isEmpty, known == nil {
            guard let point = text.point(at: range.lowerBound) else { return }
            return perform { $0.insertText(point: point, text: words, marks: [BodyMark("link", link)]) }
        }
        setMark("link", link, in: range.isEmpty ? known?.range ?? range : range)
    }

    func removeLink() {
        guard let caret = view?.chosen.location, let link = text.link(at: caret) else { return }
        setMark("link", nil, in: link.range)
    }

    func insertBlock(_ block: JSON) {
        guard let keys = chosenKeys else { return }
        perform { try $0.insertBlock(key: keys.to, block: block.text) }
    }

    func check(_ key: String, _ isChecked: Bool) { setAttributes(key, ["checked": .bool(isChecked)]) }

    /// Changes what a block has beside its text, and leaves the caret where it is. `null` takes something away.
    func setAttributes(_ key: String, _ changes: [String: JSON]) {
        performInPlace { $0.setAttributes(key: key, attributes: JSON.object(changes).text) }
    }

    /// Does something elsewhere in the text than at the caret.
    func performInPlace(_ work: (Body) throws -> BodyChange) {
        guard isEditable else { return }
        do {
            let change = try body.edit(part, as: id, work)
            show(change, isOwn: false)
        } catch {
            Log.error("본문을 고치지 못했다", error)
        }
    }

    /// Ticks the item of the caret.
    func toggleCheck() {
        guard let place = view?.chosen.location else { return }
        // On a button the same keys press it.
        if pressButton(at: place) || place > 0 && pressButton(at: place - 1) { return }
        let index = text.index(at: place)
        guard text.lines.indices.contains(index) else { return }
        guard let item = text.lines[index].path.last(where: { $0.list == "taskList" }) else { return }
        press(item.key, !(item.values["checked"].bool ?? false))
    }

    /// What a press beside the letters of a line does. `x` counts from the left of the text, which is `width` wide.
    func pressMarker(at x: Double, of width: Double, line index: Int) -> (() -> Void)? {
        guard text.lines.indices.contains(index) else { return nil }
        let (line, look) = (text.lines[index], looks.look(of: index, in: text.lines))
        if x > width - 24, line.isHeading, line.path.isEmpty, part == nil { return { self.toggleFold(line.key) } }
        guard x < look.left, x > look.left - 30, let key = look.markerKey else { return nil }
        switch look.marker {
        case .checkbox(let isChecked) where isEditable: return { self.press(key, !isChecked) }
        case .fold: return { self.toggleFold(key) }
        default: return nil
        }
    }

    func undo() { perform { $0.undo() } }
    func redo() { perform { $0.redo() } }

    /// Goes on writing at the end, in a line of its own when the last one is no text.
    func focusEnd() {
        if let last = text.lines.last, last.kind != "paragraph" || !last.path.isEmpty { perform { $0.appendParagraph() } }
        choose(text.end..<text.end)
        view?.takeFocus()
    }

    /// Goes on from the title to the text. The first line of an empty one gets the look that the user has chosen.
    func start(_ firstLine: FirstLine) {
        choose(0..<0)
        view?.takeFocus()
        guard isEmpty else { return }
        if firstLine == .heading { setKind("heading", level: 1) } else if firstLine == .subheading { setKind("heading", level: 2) }
    }

    // MARK: - The choice

    func didChoose() {
        // While a letter goes in, the caret moves before the core knows of the letter.
        guard !isApplying, let view, view.isComposing || view.letters.length == text.length else { return }
        if !view.isComposing {
            let range = view.chosen
            if NSMaxRange(range) > text.end { return choose(min(range.location, text.end)..<text.end) }
            if range.length == 0, let place = visiblePlace(near: range.location) { return choose(place..<place) }
            lastCaret = range.location
            typingMarks = nil
        }
        updateState()
        updateTyping()
        root.marks.onCursorMove()
    }

    /// Where the caret goes when it comes into something that is folded.
    private func visiblePlace(near place: Int) -> Int? {
        let index = text.index(at: place)
        guard !states.hidden.isEmpty, text.lines.indices.contains(index), states.hidden.contains(text.lines[index].key) else { return nil }
        let isShown = { [states, text] (index: Int) in !states.hidden.contains(text.lines[index].key) }
        let before = text.lines[..<index].indices.last(where: isShown).map { text.range(of: $0).upperBound }
        let after = text.lines[index...].indices.first(where: isShown).map { text.start(of: $0) }
        return place > lastCaret ? after ?? before : before ?? after
    }

    func updateTyping() {
        guard let view, !view.isComposing, !text.lines.isEmpty else { return }
        let index = text.index(at: view.chosen.location)
        let end = text.range(of: index).upperBound
        guard end < view.letters.length else { return }
        let base = view.letters.attributes(at: end, effectiveRange: nil)
        view.setTyping(looks.attributes(of: typingMarks ?? text.marks(at: view.chosen.location), on: base, text.lines[index]))
    }

    func updateState() {
        guard let view, let range = Range(view.chosen), !text.lines.isEmpty else { return }
        let indexes = text.lines(in: range)
        let line = text.lines[indexes.lowerBound]
        var next = State()
        next.kind = line.kind
        next.level = line.level
        next.isEmptyChoice = range.isEmpty
        next.isOnBlock = line.isObject && line.kind != "horizontalRule"
        next.list = line.path.last { $0.list != nil }?.list
        next.isInItem = next.list != nil
        next.isQuoted = line.path.contains { $0.kind == "blockquote" }
        next.canOutdent = next.isInItem
        next.canIndent = line.path.last { $0.list != nil }.map { $0.place > 0 } ?? false
        next.marks = marks(in: range, indexes)
        next.link = text.link(at: range.lowerBound)?.address
        next.style = readStyle(at: range)
        next.hasChecklist = text.lines.contains(where: \.isTask)
        next.hasHeadings = part == nil && text.lines.contains { $0.isHeading && $0.path.isEmpty }
        if isEditable, !range.isEmpty || !next.isOnBlock || part == nil {
            let group = text.group(at: range)
            next.canMoveUp = text.neighbor(of: group, isDown: false) != nil
            next.canMoveDown = text.neighbor(of: group, isDown: true) != nil
            next.canMakeTable = canMakeTable
            next.columnCount = columns?.block.parts.count ?? 0
        }
        for (key, block) in blocks { block.isChosen = isFocused && indexes.contains { text.lines[$0].key == key && text.lines[$0].isObject } }
        view.setCaretHidden(next.isOnBlock && range.isEmpty)
        if next != state { state = next }
        readQuery()
        hint = findHint(at: range, in: indexes.lowerBound)
    }

    /// The marks that all chosen letters have.
    private func marks(in range: Range<Int>, _ indexes: Range<Int>) -> Set<String> {
        if range.isEmpty { return Set((typingMarks ?? text.marks(at: range.lowerBound)).map(\.kind)) }
        var common: Set<String>?
        for index in indexes {
            var at = text.start(of: index)
            for run in text.lines[index].runs {
                let runRange = at..<(at + run.length)
                if run.atom == nil, runRange.overlaps(range) {
                    let kinds = Set(run.marks.map(\.kind))
                    common = common?.intersection(kinds) ?? kinds
                }
                at = runRange.upperBound
            }
        }
        return common ?? []
    }

    /// The letters that are chosen, as other apps take them.
    var chosenText: String {
        guard let view, let range = Range(view.chosen) else { return "" }
        return (view.letters.string as NSString).substring(with: NSRange(range)).replacingOccurrences(of: BodyRun.lineBreak, with: "\n")
            .replacingOccurrences(of: BodyRun.object, with: "")
    }

    func cut() {
        guard let view, let range = Range(view.chosen), !range.isEmpty else { return }
        removeLetters(range)
    }
}

/// The color of the marker that the user took last.
enum MarkerColor {
    static var current: OptionColor {
        get { UserDefaults.standard.string(forKey: DeviceKey.markerColor).flatMap(OptionColor.init) ?? .yellow }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DeviceKey.markerColor) }
    }
}

/// Lets the system undo through the core, which only takes back what this user has written.
private final class CoreUndo: UndoManager {
    private weak var editor: BodyEditor?

    init(editor: BodyEditor) {
        self.editor = editor
        super.init()
    }

    override var canUndo: Bool { MainActor.assumeIsolated { editor?.isEditable == true && editor?.core.canUndo() == true } }
    override var canRedo: Bool { MainActor.assumeIsolated { editor?.isEditable == true && editor?.core.canRedo() == true } }
    override func undo() { MainActor.assumeIsolated { editor?.undo() } }
    override func redo() { MainActor.assumeIsolated { editor?.redo() } }
    override func registerUndo(withTarget target: Any, selector: Selector, object: Any?) {}
    override func removeAllActions() {}
}
