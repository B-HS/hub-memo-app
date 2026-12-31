import Foundation
import MemoCore

extension BodyRun {
    /// The letter that stands for a line break within a block, and the one that stands for everything that is no text.
    public static let lineBreak = "\u{2028}"
    public static let object = "\u{FFFC}"

    /// Whether this is a formula between letters.
    public var isFormula: Bool { atom.map { JSON(stored: $0)["type"].string == "inlineMath" } ?? false }

    /// What stands in the text view. It is as long as the core counts.
    public var shown: String {
        guard let atom else { return text.replacingOccurrences(of: "\n", with: Self.lineBreak) }
        return atom.contains(#""type":"hardBreak""#) ? Self.lineBreak : Self.object
    }

    public var length: Int { shown.utf16.count }
}

extension BodyLine {
    public var shown: String { isObject ? BodyRun.object : runs.map(\.shown).joined() }
    /// How many letters it has, as text views count them.
    public var length: Int { isObject ? 1 : runs.reduce(0) { $0 + $1.length } }

    public var isCode: Bool { kind == "codeBlock" }
    public var isHeading: Bool { kind == "heading" }
    public var level: Int { isHeading ? values["level"].int ?? 1 : 0 }
    public var values: JSON { JSON(stored: attributes) }
    /// The item whose text this is, rather than something further down in one.
    public var item: BodyContainer? { path.last.flatMap { $0.list != nil && $0.key == key ? $0 : nil } }
    public var isTask: Bool { item?.list == "taskList" }
    public var isChecked: Bool { item?.values["checked"].bool ?? false }
}

extension BodyContainer {
    public var values: JSON { JSON(stored: attributes) }
    public var listValues: JSON { JSON(stored: listAttributes) }
}

extension JSON {
    /// What the core writes out, which is always valid.
    public init(stored text: String) { self = text == "{}" ? [:] : (try? JSON(text: text)) ?? .null }
}

extension BodyMark {
    public var values: JSON { JSON(stored: attributes) }
    public init(_ kind: String, _ attributes: JSON = [:]) { self.init(kind: kind, attributes: attributes.text) }
}

/// The lines of a text and where each of them begins in the text view. Every line ends with a line feed there, the last one too, so that an
/// empty line has a letter that carries its look.
public struct BodyText: Sendable {
    public private(set) var lines: [BodyLine]
    /// Where each line begins, and at last where the text ends.
    private var starts: [Int]

    public init(_ lines: [BodyLine] = []) {
        self.lines = lines
        starts = [0]
        measure(from: 0)
    }

    private mutating func measure(from index: Int) {
        starts.removeSubrange((index + 1)...)
        for line in lines[index...] { starts.append((starts.last ?? 0) + line.length + 1) }
    }

    public var length: Int { starts.last ?? 0 }
    /// The last place that the caret can be at.
    public var end: Int { max(0, length - 1) }

    public func start(of index: Int) -> Int { starts[index] }
    /// The letters of a line, without the line feed at its end.
    public func range(of index: Int) -> Range<Int> { starts[index]..<(starts[index + 1] - 1) }
    /// The letters of several lines, line feeds included.
    public func range(of indexes: Range<Int>) -> Range<Int> { starts[indexes.lowerBound]..<starts[indexes.upperBound] }

    /// Which line a place is in.
    public func index(at place: Int) -> Int {
        var (low, high) = (0, max(0, lines.count - 1))
        while low < high {
            let middle = (low + high + 1) / 2
            if starts[middle] <= place { low = middle } else { high = middle - 1 }
        }
        return low
    }

    public func index(of key: String) -> Int? { lines.firstIndex { $0.key == key } }

    public func point(at place: Int) -> BodyPoint? {
        guard !lines.isEmpty else { return nil }
        let index = index(at: place)
        return BodyPoint(key: lines[index].key, at: UInt32(max(0, min(place - starts[index], lines[index].length))))
    }

    public func place(of point: BodyPoint) -> Int? {
        index(of: point.key).map { starts[$0] + min(Int(point.at), lines[$0].length) }
    }

    /// The lines that a selection touches. The end of a selection at the start of a line does not touch that line.
    public func lines(in selection: Range<Int>) -> Range<Int> {
        guard !lines.isEmpty else { return 0..<0 }
        let first = index(at: selection.lowerBound)
        let last = selection.isEmpty ? first : max(first, index(at: selection.upperBound - 1))
        return first..<(last + 1)
    }

    /// The letters around a place that have the same link, and where it leads.
    public func link(at place: Int) -> (address: String, range: Range<Int>)? {
        guard lines.indices.contains(index(at: place)) else { return nil }
        let index = index(at: place)
        var found: (address: String, range: Range<Int>)?
        var at = starts[index]
        for run in lines[index].runs {
            let end = at + run.length
            let address = run.marks.first { $0.kind == "link" }?.values["href"].string
            if let known = found, known.address == address, known.range.upperBound == at {
                found = (known.address, known.range.lowerBound..<end)
            } else if let known = found, known.range.contains(place) || known.range.upperBound == place {
                return known
            } else {
                found = address.map { ($0, at..<end) }
            }
            at = end
        }
        return found.flatMap { $0.range.contains(place) || $0.range.upperBound == place ? $0 : nil }
    }

    /// Takes in a change of the core. Returns which letters of the text view the new lines take the place of.
    public mutating func apply(_ splice: BodySplice) -> (replaced: Range<Int>, added: Range<Int>) {
        let removed = Int(splice.start)..<Int(splice.start + splice.removed)
        let replaced = starts[removed.lowerBound]..<starts[removed.upperBound]
        lines.replaceSubrange(removed, with: splice.lines)
        measure(from: removed.lowerBound)
        return (replaced, removed.lowerBound..<(removed.lowerBound + splice.lines.count))
    }

    /// Where a place is after a change that somebody else has made.
    public static func moved(_ place: Int, by replaced: Range<Int>, _ newLength: Int) -> Int {
        if place < replaced.lowerBound { return place }
        if place >= replaced.upperBound { return place - replaced.count + newLength }
        return min(place, replaced.lowerBound + max(0, newLength - 1))
    }

    /// The marks that a letter typed at a place gets: those of the letter before it, and at the start of a line those of the first one.
    /// A link does not go on.
    public func marks(at place: Int) -> [BodyMark] {
        guard !lines.isEmpty else { return [] }
        let index = index(at: place)
        guard !lines[index].isObject else { return [] }
        var at = place - starts[index]
        for run in lines[index].runs {
            if at <= run.length, run.atom == nil { return run.marks.filter { $0.kind != "link" || at < run.length && at > 0 } }
            at -= run.length
        }
        return []
    }
}

/// What has to be exchanged to make one text out of another.
public struct TextDifference: Hashable, Sendable {
    public var at: Int
    public var removed: Int
    public var added: String

    /// `caret` is where the user has stopped typing in the new text. It tells which of several equal letters is the new one.
    public init?(from old: String, to new: String, caret: Int? = nil) {
        let (old, new) = (Array(old.utf16), Array(new.utf16))
        if old == new { return nil }
        let shorter = min(old.count, new.count)
        let tail = caret.map { max(0, new.count - $0) } ?? 0
        var end = 0
        while end < min(shorter, tail), old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }
        var start = 0
        while start < shorter - end, old[start] == new[start] { start += 1 }
        while end < shorter - start, old[old.count - 1 - end] == new[new.count - 1 - end] { end += 1 }

        // A letter of two units is not taken apart.
        while start > 0, UTF16.isLeadSurrogate(new[start - 1]) { start -= 1 }
        while end > 0, UTF16.isTrailSurrogate(new[new.count - end]) { end -= 1 }
        at = start
        removed = old.count - start - end
        added = String(decoding: new[start..<(new.count - end)], as: UTF16.self)
    }
}
