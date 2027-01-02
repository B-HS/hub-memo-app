import Foundation
import MemoCore

/// A text of Apple Notes: its letters, and what is said of each stretch of them.
struct NotesText {
    enum Kind: Int {
        case title, heading, subheading, body, code
        case bullets = 100
        case dashes, numbers, tasks

        var headingLevel: Int? { rawValue <= Kind.subheading.rawValue ? rawValue + 1 : nil }

        /// What the lists and their items are called in a memo.
        var list: (name: String, item: String)? {
            switch self {
            case .bullets, .dashes: ("bulletList", "listItem")
            case .numbers: ("orderedList", "listItem")
            case .tasks: ("taskList", "taskItem")
            default: nil
            }
        }
    }

    struct Style {
        var kind = Kind.body
        var indent = 0
        /// The number with which a list begins.
        var start: Int?
        var isDone = false
        var isQuote = false
    }

    struct Attachment {
        static let inlinePrefix = "com.apple.notes.inlinetextattachment"

        var id: String
        var type: String

        var isInline: Bool { type.hasPrefix(Self.inlinePrefix) }
    }

    struct Part {
        var letters: String
        var style = Style()
        var isBold = false
        var isItalic = false
        var isUnderlined = false
        var isStruck = false
        var isMarked = false
        var link: String?
        var attachment: Attachment?
    }

    /// A paragraph, without the line break that ends it.
    struct Line {
        var style: Style
        var parts: [Part]

        var isBlank: Bool { parts.allSatisfy { $0.attachment == nil && $0.letters.allSatisfy(\.isWhitespace) } }
    }

    private(set) var lines: [Line] = []

    /// Reads what the database has for a note.
    init(packed data: Data) throws {
        guard let note = WireMessage(packed: data)?.message(2)?.message(3) else { throw ArchiveError.Unreadable }
        self.init(note)
    }

    init(_ note: WireMessage) {
        let letters = Array((note.text(2) ?? "").utf16)
        var place = 0
        var line: Line?
        func add(_ part: Part) {
            for (index, piece) in part.letters.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                // The line break belongs to the line that it ends. What comes after it says itself what it is.
                if index > 0 {
                    lines.append(line ?? Line(style: part.style, parts: []))
                    line = nil
                }
                if piece.isEmpty { continue }
                var own = part
                own.letters = String(piece)
                if line == nil { line = Line(style: part.style, parts: []) }
                line?.parts.append(own)
            }
        }
        for run in note.messages(5) {
            let end = min(letters.count, place + max(0, run.number(1) ?? 0))
            guard end > place else { continue }
            add(Self.part(run, String(decoding: letters[place..<end], as: UTF16.self)))
            place = end
        }
        if place < letters.count { add(Part(letters: String(decoding: letters[place...], as: UTF16.self))) }
        if let line { lines.append(line) }
    }

    private static func part(_ run: WireMessage, _ letters: String) -> Part {
        let weight = run.number(5) ?? 0
        return Part(
            letters: letters, style: run.message(2).map(style) ?? Style(), isBold: weight & 1 != 0, isItalic: weight & 2 != 0, isUnderlined: (run.number(6) ?? 0) != 0,
            isStruck: (run.number(7) ?? 0) != 0, isMarked: (run.number(14) ?? 0) != 0, link: run.text(9),
            attachment: run.message(12).flatMap { mark in mark.text(1).map { Attachment(id: $0, type: mark.text(2) ?? "") } })
    }

    private static func style(_ style: WireMessage) -> Style {
        Style(
            kind: style.number(1).flatMap(Kind.init) ?? .body, indent: max(0, style.number(4) ?? 0), start: style.number(7),
            isDone: style.message(5)?.number(2) == 1, isQuote: (style.number(8) ?? 0) > 0)
    }
}
