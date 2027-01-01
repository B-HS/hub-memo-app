import MemoCore
import MemoKit
import SwiftUI

/// Somebody else on the page, with a color that is the same on every device.
struct ShownPeer: Equatable, Identifiable {
    let peer: Peer
    let name: String
    let image: String?
    var tone: Int { peer.tone(of: Tone.people.count) }
    var id: String { peer.clientId }
}

nonisolated extension LineStates {
    /// Letters of a line that people talk about, or without a range the whole of it.
    struct Talk: Equatable {
        var range: Range<Int>?
        var threadId: String?
        var isActive: Bool
    }

    /// Letters that somebody else has chosen, and where their cursor stands.
    struct Company: Equatable {
        var range: Range<Int>?
        var cursor: Int?
        var tone: Int
        /// It shows for a while after the cursor has moved.
        var name: String?
    }
}

/// Colors the text that people talk about, and shows where the others on the page are. Neither is part of the text.
@Observable final class TextMarks {
    private static let nameTime = 3.0

    /// Whether the user may say something about the text.
    var canTalk = false
    /// The conversations whose text is gone.
    private(set) var lostIds: Set<String> = []
    @ObservationIgnored var onStart: (ThreadPlace) -> Void = { _ in }
    @ObservationIgnored var onOpen: (String) -> Void = { _ in }
    @ObservationIgnored var onCursorMove: () -> Void = {}
    @ObservationIgnored private weak var editor: BodyEditor?
    @ObservationIgnored private var threads: [MemoThread] = []
    @ObservationIgnored private var activeId: String?
    @ObservationIgnored private var draft: ThreadPlace?
    @ObservationIgnored private var peers: [ShownPeer] = []
    @ObservationIgnored private var movedAt: [String: Date] = [:]
    @ObservationIgnored private var colored: [BodyEditor] = []
    @ObservationIgnored private var later: Task<Void, Never>?

    init(_ editor: BodyEditor) { self.editor = editor }

    func show(_ threads: [MemoThread], activeId: String?, draft: ThreadPlace?) {
        guard threads != self.threads || activeId != self.activeId || draft != self.draft else { return }
        (self.threads, self.activeId, self.draft) = (threads.filter(\.isAboutText), activeId, draft)
        refresh()
    }

    func show(_ peers: [ShownPeer]) {
        guard peers != self.peers else { return }
        for peer in peers where peer.peer.cursor != self.peers.first(where: { $0.id == peer.id })?.peer.cursor { movedAt[peer.id] = Date() }
        self.peers = peers
        refresh()
        guard !peers.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(Self.nameTime + 0.1))
            refresh()
        }
    }

    /// The places are found again, since letters before them may have come or gone.
    func noteChange() { if !threads.isEmpty || draft != nil || !peers.isEmpty { refresh() } }

    // MARK: - Finding

    /// The text and all parts of its blocks that are open.
    private func listEditors() -> [BodyEditor] {
        func list(_ editor: BodyEditor) -> [BodyEditor] {
            [editor]
                + editor.text.lines.filter(\.isObject).flatMap { line in
                    let block = editor.block(line.key)
                    return block.parts.compactMap(block.editor(of:)).flatMap(list)
                }
        }
        return editor.map(list) ?? []
    }

    private func refresh() {
        guard let editor else { return }
        // A character that is being put together would break apart.
        if editor.active.view?.isComposing == true {
            later?.cancel()
            later = Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { refresh() }
            }
            return
        }
        let editors = threads.isEmpty && draft == nil && peers.isEmpty ? [] : listEditors()
        var talks: [ObjectIdentifier: [String: [LineStates.Talk]]] = [:]
        var company: [ObjectIdentifier: [String: [LineStates.Company]]] = [:]
        var lost: Set<String> = []

        let places = threads.map { (ThreadPlace(blockId: $0.blockId, anchor: $0.anchor), $0.id as String?) } + (draft.map { [($0, nil)] } ?? [])
        for (place, id) in places {
            guard let (found, ranges) = Self.find(place, in: editors) else {
                if let id { lost.insert(id) }
                continue
            }
            for (key, range) in ranges {
                talks[ObjectIdentifier(found), default: [:]][key, default: []].append(LineStates.Talk(range: range, threadId: id, isActive: id == nil || id == activeId))
            }
        }
        for peer in peers {
            guard let cursor = peer.peer.cursor, let anchor = Data(base64Encoded: cursor.anchor), let head = Data(base64Encoded: cursor.head) else { continue }
            for editor in editors {
                guard let from = editor.findPlace(anchor), let to = editor.findPlace(head), let end = editor.text.point(at: to) else { continue }
                let isFresh = (movedAt[peer.id] ?? .distantPast).timeIntervalSinceNow > -Self.nameTime
                for (key, range) in editor.pieces(of: min(from, to)..<max(from, to)) {
                    company[ObjectIdentifier(editor), default: [:]][key, default: []].append(LineStates.Company(range: range, cursor: nil, tone: peer.tone))
                }
                company[ObjectIdentifier(editor), default: [:]][end.key, default: []].append(
                    LineStates.Company(range: nil, cursor: Int(end.at), tone: peer.tone, name: isFresh ? peer.name : nil))
                break
            }
        }
        for editor in colored where !editors.contains(where: { $0 === editor }) { editor.showMarks([:], [:]) }
        colored = editors
        for editor in editors { editor.showMarks(talks[ObjectIdentifier(editor)] ?? [:], company[ObjectIdentifier(editor)] ?? [:]) }
        if lost != lostIds { lostIds = lost }
    }

    /// Finds the text of a conversation again: by its places, then by what it said, then by its block. `nil` when the text is gone.
    private static func find(_ place: ThreadPlace, in editors: [BodyEditor]) -> (BodyEditor, [(key: String, range: Range<Int>?)])? {
        if let anchor = place.anchor, let start = anchor.start.flatMap({ Data(base64Encoded: $0) }), let end = anchor.end.flatMap({ Data(base64Encoded: $0) }) {
            for editor in editors {
                guard let from = editor.findPlace(start), let to = editor.findPlace(end), from < to else { continue }
                let pieces = editor.pieces(of: from..<to)
                if !pieces.isEmpty { return (editor, pieces) }
            }
        }
        guard let blockId = place.blockId else { return nil }
        for editor in editors {
            let lines = editor.text.lines.filter { line in line.key == blockId || line.path.contains { $0.key == blockId } }
            guard !lines.isEmpty else { continue }
            guard let anchor = place.anchor else { return (editor, lines.map { ($0.key, nil) }) }
            for line in lines where !line.isObject {
                guard let range = line.shown.range(of: anchor.quote) else { continue }
                let from = range.lowerBound.utf16Offset(in: line.shown)
                return (editor, [(line.key, from..<(from + anchor.quote.utf16.count))])
            }
            // What was quoted may stand in a cell or a column of the block.
            for line in lines where line.isObject {
                let block = editor.block(line.key)
                let inner = block.parts.compactMap(block.editor(of:))
                for part in inner {
                    for line in part.text.lines where !line.isObject {
                        guard let range = line.shown.range(of: anchor.quote) else { continue }
                        let from = range.lowerBound.utf16Offset(in: line.shown)
                        return (part, [(line.key, from..<(from + anchor.quote.utf16.count))])
                    }
                }
            }
            return nil
        }
        return nil
    }

    // MARK: - The user

    /// Where a conversation about the chosen text or the block of the caret begins.
    var place: ThreadPlace {
        guard let editor = editor?.active, let view = editor.view, let range = Range(view.chosen), !editor.text.lines.isEmpty else { return ThreadPlace() }
        let blockId = editor.text.lines[editor.text.index(at: range.lowerBound)].blockId
        let quote = String(editor.chosenText.prefix(ThreadAnchor.maxQuote)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !quote.isEmpty else { return ThreadPlace(blockId: blockId) }
        return ThreadPlace(blockId: blockId, anchor: ThreadAnchor(quote: quote, start: editor.writePlace(range.lowerBound), end: editor.writePlace(range.upperBound)))
    }

    /// Where the caret of the user stands for the others. `nil` while it is not in the text.
    var cursor: TextCursor? {
        guard let editor = editor?.active, editor.isFocused, let range = editor.view.flatMap({ Range($0.chosen) }) else { return nil }
        guard let anchor = editor.writePlace(range.lowerBound), let head = editor.writePlace(range.upperBound) else { return nil }
        return TextCursor(anchor: anchor, head: head)
    }

    func startTalk() { if canTalk { onStart(place) } }

    /// Brings the text of a conversation into sight.
    func reveal(_ threadId: String) {
        guard let thread = threads.first(where: { $0.id == threadId }) else { return }
        guard let (found, ranges) = Self.find(ThreadPlace(blockId: thread.blockId, anchor: thread.anchor), in: listEditors()), let key = ranges.first?.key else { return }
        found.showWithin(key)
    }

    /// What a block says, for a suggestion to change it. `nil` for one that is more than a line of text.
    func text(of blockId: String?) -> String? {
        guard let blockId else { return nil }
        for editor in listEditors() {
            let lines = editor.text.lines.filter { line in line.key == blockId || line.path.contains { $0.key == blockId } }
            if lines.isEmpty { continue }
            guard lines.count == 1, !lines[0].isObject, lines[0].key == blockId, lines[0].item == nil else { return nil }
            return lines[0].shown.replacing(BodyRun.object, with: "")
        }
        return nil
    }
}

nonisolated extension BodyLine {
    /// The name by which the hub knows the block of this line.
    var blockId: String { item?.key ?? (kind == "detailsSummary" ? path.last?.key : nil) ?? key }
}

extension BodyEditor {
    func writePlace(_ place: Int) -> Data? { text.point(at: place).flatMap { (part ?? body.core).place(point: $0) } }
    func findPlace(_ place: Data) -> Int? { (part ?? body.core).findPlace(place: place).flatMap(text.place(of:)) }

    /// The letters of each line between two places. Something that is no text counts as a whole.
    func pieces(of range: Range<Int>) -> [(key: String, range: Range<Int>?)] {
        guard !range.isEmpty, !text.lines.isEmpty else { return [] }
        return (text.index(at: range.lowerBound)...text.index(at: range.upperBound)).compactMap { index in
            let (line, start) = (text.lines[index], text.start(of: index))
            let (from, to) = (max(0, range.lowerBound - start), min(line.length, range.upperBound - start))
            guard from < to else { return nil }
            return (line.key, line.isObject ? nil : from..<to)
        }
    }

    /// Opens what people say about a letter. Returns whether there is something.
    @discardableResult func openThread(at place: Int) -> Bool {
        guard !text.lines.isEmpty, place < text.end else { return false }
        let index = text.index(at: place)
        let at = place - text.start(of: index)
        let talks = talks[text.lines[index].key] ?? []
        guard let id = (talks.first { $0.range?.contains(at) == true && $0.threadId != nil } ?? talks.first { $0.range == nil && $0.threadId != nil })?.threadId else { return false }
        root.marks.onOpen(id)
        return true
    }
}
