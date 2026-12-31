import MemoCore
import MemoKit
import SwiftUI

/// Finds words in the text of a memo and in the parts of its blocks, and puts others in their place.
@Observable final class Finder {
    struct Match: Equatable {
        let editor: BodyEditor
        let key: String
        let range: Range<Int>
        /// The place touches the name of another memo or a tag. It is found, but other words cannot be written into it.
        let isFixed: Bool

        static func == (one: Match, other: Match) -> Bool { one.editor === other.editor && one.key == other.key && one.range == other.range }
    }

    private struct Piece {
        var text: [UInt16]
        /// Where it begins in the line, and how many places it takes there.
        var at: Int
        var length: Int
        var isFixed: Bool
    }

    static let maxLength = 200
    /// Above this the page would only be colors.
    private static let maxMatches = 2000

    private(set) var words = ""
    private(set) var isCaseSensitive = false
    private(set) var matches: [Match] = []
    private(set) var index = 0
    @ObservationIgnored private let editor: BodyEditor
    @ObservationIgnored private var colored: [BodyEditor] = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?

    init(_ editor: BodyEditor) { self.editor = editor }

    /// Looks for other words, and shows the first place from the caret on.
    func look(for words: String? = nil, isCaseSensitive: Bool? = nil) {
        self.words = words.map { String($0.prefix(Self.maxLength)) } ?? self.words
        self.isCaseSensitive = isCaseSensitive ?? self.isCaseSensitive
        matches = list()
        let caret = editor.view?.chosen.location ?? 0
        index = matches.firstIndex { place(of: $0) >= caret } ?? 0
        color()
        if let match = current { show(match) }
    }

    /// The text has changed. This is looked at once the user pauses.
    func noteChange() {
        guard !words.isEmpty else { return }
        refreshing?.cancel()
        refreshing = Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { refresh() }
        }
    }

    private func refresh() {
        matches = list()
        index = min(index, max(0, matches.count - 1))
        color()
    }

    func step(_ step: Int) {
        guard !matches.isEmpty else { return }
        index = (index + step + matches.count) % matches.count
        color()
        if let match = current { show(match) }
    }

    func stop() {
        refreshing?.cancel()
        (words, matches) = ("", [])
        color()
    }

    private var current: Match? { matches.indices.contains(index) ? matches[index] : nil }

    // MARK: - Replacing

    /// Writes other words in the place that shows, in the looks of the old ones, and goes on to the next.
    func replace(_ replacement: String) {
        guard let match = current else { return }
        if match.isFixed { return step(1) }
        let end = place(of: match)
        match.editor.replaceLetters(match.key, match.range, replacement)
        matches = list()
        index = matches.firstIndex { place(of: $0) > end || $0.editor === match.editor && $0.key == match.key && $0.range.lowerBound >= match.range.lowerBound + replacement.utf16.count } ?? 0
        color()
        if let match = current { show(match) }
    }

    /// Returns how many places were replaced. They go back in one step.
    func replaceAll(_ replacement: String) -> Int {
        let replaced = matches.filter { !$0.isFixed }
        editor.step { for match in replaced.reversed() { match.editor.replaceLetters(match.key, match.range, replacement) } }
        refresh()
        return replaced.count
    }

    // MARK: - Looking

    /// Where a match is in the text of the memo. One in a part is where its block is.
    private func place(of match: Match) -> Int {
        var (editor, key, at) = (match.editor, match.key, match.range.lowerBound)
        while let block = editor.block, let outer = block.editor { (editor, key, at) = (outer, block.key, 0) }
        return editor.text.index(of: key).map { editor.text.start(of: $0) + at } ?? 0
    }

    private func list() -> [Match] {
        guard !words.isEmpty else { return [] }
        var found: [Match] = []
        let wanted = Array((isCaseSensitive ? words : words.lowercased()).utf16)
        func look(in editor: BodyEditor) {
            for line in editor.text.lines {
                guard found.count < Self.maxMatches else { return }
                if line.isObject {
                    let block = editor.block(line.key)
                    for part in block.parts { if let editor = block.editor(of: part) { look(in: editor) } }
                } else {
                    let pieces = Self.pieces(of: line, editor.styler.names)
                    for (range, isFixed) in Self.places(of: wanted, in: pieces, isCaseSensitive) {
                        if found.last?.key == line.key, found.last?.editor === editor, found.last?.range.upperBound == range.upperBound { continue }
                        found.append(Match(editor: editor, key: line.key, range: range, isFixed: isFixed))
                    }
                }
            }
        }
        look(in: editor)
        return Array(found.prefix(Self.maxMatches))
    }

    private static func pieces(of line: BodyLine, _ names: InlineNames) -> [Piece] {
        var at = 0
        return line.runs.map { run in
            defer { at += run.length }
            let atom = run.atom.map(JSON.init(stored:))
            var text = run.shown
            if atom?["type"].string == "tag" { text = "#\(atom?["attrs"]["name"].string ?? "")" }
            if atom?["type"].string == "pageMention", let name = atom?["attrs"]["pageId"].string.flatMap(names.getPageName) { text = name }
            return Piece(text: Array(text.utf16), at: at, length: run.length, isFixed: atom != nil)
        }
    }

    /// Finds the words among the letters that show, and turns them into places of the line.
    private static func places(of wanted: [UInt16], in pieces: [Piece], _ isCaseSensitive: Bool) -> [(range: Range<Int>, isFixed: Bool)] {
        let letters = pieces.flatMap(\.text)
        guard !wanted.isEmpty, letters.count >= wanted.count else { return [] }
        // A letter that changes its length when it is written small would move the places, so such a line is compared as it is.
        let small = Array(String(decoding: letters, as: UTF16.self).lowercased().utf16)
        let searched = isCaseSensitive || small.count != letters.count ? letters : small
        var found: [(range: Range<Int>, isFixed: Bool)] = []
        var at = 0
        while at + wanted.count <= searched.count {
            guard searched[at] == wanted[0], searched[at..<(at + wanted.count)].elementsEqual(wanted) else {
                at += 1
                continue
            }
            var (start, from, to, isFixed) = (0, 0, 0, false)
            for piece in pieces {
                let end = start + piece.text.count
                if start <= at, at < end { from = piece.isFixed ? piece.at : piece.at + at - start }
                if start < at + wanted.count, at + wanted.count <= end { to = piece.isFixed ? piece.at + piece.length : piece.at + at + wanted.count - start }
                if start < at + wanted.count, at < end, piece.isFixed { isFixed = true }
                start = end
            }
            found.append((from..<max(from, to), isFixed))
            at += wanted.count
        }
        return found
    }

    // MARK: - Showing

    private func color() {
        let editors = colored
        colored = []
        for match in matches where colored.last !== match.editor { if !colored.contains(where: { $0 === match.editor }) { colored.append(match.editor) } }
        for editor in editors where !colored.contains(where: { $0 === editor }) { editor.showMatches([:]) }
        for editor in colored {
            var marks: [String: [LineStates.Match]] = [:]
            for (index, match) in matches.enumerated() where match.editor === editor {
                marks[match.key, default: []].append(LineStates.Match(range: match.range, isCurrent: index == self.index))
            }
            editor.showMatches(marks)
        }
    }

    /// Brings a place into sight, wherever it is folded, and leaves the focus in the field.
    private func show(_ match: Match) {
        var chain: [(editor: BodyEditor, key: String)] = [(match.editor, match.key)]
        while let block = chain[0].editor.block, let outer = block.editor { chain.insert((outer, block.key), at: 0) }
        for (index, step) in chain.enumerated() {
            step.editor.unfold(step.key)
            if index + 1 < chain.count, let part = chain[index + 1].editor.part { step.editor.block(step.key).show(of: part) }
        }
        if let start = match.editor.text.index(of: match.key).map(match.editor.text.start(of:)) {
            match.editor.choose((start + match.range.lowerBound)..<(start + match.range.upperBound))
        }
        guard let outer = chain.first, let index = outer.editor.text.index(of: outer.key) else { return }
        outer.editor.view?.showMiddle(of: outer.editor.text.range(of: index))
    }
}

extension BodyEditor {
    func replaceLetters(_ key: String, _ range: Range<Int>, _ letters: String) {
        guard let index = text.index(of: key) else { return }
        let marks = text.marks(at: text.start(of: index) + range.lowerBound + 1)
        performInPlace { $0.replace(point: BodyPoint(key: key, at: UInt32(range.lowerBound)), removed: UInt32(range.count), text: letters, marks: marks) }
    }

    /// The chosen letters of one line, to look for them.
    var chosenWords: String {
        guard let view, let range = Range(view.chosen), text.lines(in: range).count == 1 else { return "" }
        return String(chosenText.prefix(Finder.maxLength))
    }
}

/// The field for the words, how many there are, and the field for what comes in their place.
struct FindBar: View {
    let editor: BodyEditor
    let onClose: () -> Void
    @State private var finder: Finder
    @State private var words: String
    @State private var replacement: String?
    @FocusState private var focus: Field?
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var texts

    private enum Field { case words, replacement }

    init(editor: BodyEditor, onClose: @escaping () -> Void) {
        (self.editor, self.onClose) = (editor, onClose)
        _finder = State(initialValue: Finder(editor))
        _words = State(initialValue: Sample.words ?? editor.active.chosenWords)
    }

    var body: some View {
        let isEmpty = finder.matches.isEmpty
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                HStack(spacing: 10) {
                    Icon(.search, size: 14).foregroundStyle(.mutedInk)
                    field(texts("find.words"), Binding(get: { words }, set: { write($0) }), .words) { finder.step(1) }
                }
                .padding(.leading, 14)
                if !words.isEmpty {
                    Text(verbatim: isEmpty ? "0" : "\(finder.index + 1)/\(finder.matches.count)").text(.xxs, .regular, .mono).monospacedDigit()
                        .foregroundStyle(.mutedInk).padding(.horizontal, 12)
                        .accessibilityLabel(
                            isEmpty ? texts("find.none") : texts("find.count", ["count": .count(finder.matches.count), "index": .count(finder.index + 1)]))
                }
                BarIconButton(texts("find.case"), .caseSensitive, isActive: finder.isCaseSensitive) { finder.look(isCaseSensitive: !finder.isCaseSensitive) }
                BarIconButton(texts("find.previous"), .chevronUp) { finder.step(-1) }.disabled(isEmpty)
                BarIconButton(texts("find.next"), .chevronDown) { finder.step(1) }.disabled(isEmpty)
                if editor.isEditable {
                    BarIconButton(texts("find.replaceOpen"), .replace, isActive: replacement != nil) {
                        replacement = replacement == nil ? "" : nil
                        focus = replacement == nil ? .words : .replacement
                    }
                }
                BarIconButton(texts("find.close"), .x, action: close)
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
            if let replacement, editor.isEditable {
                HStack(spacing: 0) {
                    field(texts("find.replacement"), Binding(get: { replacement }, set: { self.replacement = $0 }), .replacement) { finder.replace(replacement) }
                        .padding(.leading, 38)
                    BarButton(texts("find.replace"), line: .leading) { finder.replace(replacement) }.disabled(isEmpty)
                    BarButton(texts("find.replaceAll"), line: .leading) {
                        toasts.show(texts("find.replaced", ["count": .count(finder.replaceAll(replacement))]))
                    }
                    .disabled(isEmpty)
                }
                .frame(height: BarHeight.section - 1)
                Hairline()
            }
        }
        .background(.card)
        .onAppear {
            editor.finder = finder
            finder.look(for: words)
            focus = .words
        }
        .onDisappear {
            finder.stop()
            editor.finder = nil
        }
        .onKeyPress(.escape) {
            close()
            return .handled
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(texts("find.open"))
    }

    private func field(_ label: String, _ text: Binding<String>, _ field: Field, onSubmit: @escaping () -> Void) -> some View {
        TextField("", text: text, prompt: Text(verbatim: label).foregroundStyle(.mutedInk)).textFieldStyle(.plain).text(.xs).foregroundStyle(.ink)
            .autocorrectionDisabled().focused($focus, equals: field).accessibilityLabel(label)
            .onSubmit {
                onSubmit()
                focus = field
            }
            .onKeyPress(.return, phases: .down) { press in
                guard field == .words, press.modifiers.contains(.shift) else { return .ignored }
                finder.step(-1)
                return .handled
            }
            .frame(maxWidth: .infinity)
    }

    private func write(_ next: String) {
        words = String(next.prefix(Finder.maxLength))
        finder.look(for: words)
    }

    private func close() {
        onClose()
        editor.active.view?.takeFocus()
    }
}
