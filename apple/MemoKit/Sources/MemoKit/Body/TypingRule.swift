import Foundation
import MemoCore

/// What some letters at the start of a line turn it into.
public enum LineRule: Hashable, Sendable {
    case heading(Int)
    case list(String)
    case task(isChecked: Bool)
    case quote, code, divider, details

    /// Reads what was typed before the caret. `removed` letters go away.
    public static func find(_ typed: String, in line: BodyLineKind) -> (rule: LineRule, removed: Int)? {
        guard line == .paragraph || (line == .heading && typed.hasSuffix(" ")) else { return nil }
        let removed = typed.utf16.count
        switch typed {
        case "# ", "## ", "### ", "#### ": return (.heading(typed.count - 1), removed)
        case "- ", "* ", "+ ": return line == .paragraph ? (.list("bulletList"), removed) : nil
        case "[] ", "[ ] ": return line == .paragraph ? (.task(isChecked: false), removed) : nil
        case "[x] ", "[X] ": return line == .paragraph ? (.task(isChecked: true), removed) : nil
        case "\" ", "“ ", "” ": return (.quote, removed)
        case "> ": return (.details, removed)
        case "``` ", "```": return (.code, removed)
        case "---", "***", "___", "—-": return (.divider, removed)
        default:
            let digits = typed.prefix(while: \.isNumber)
            return line == .paragraph && !digits.isEmpty && digits.count < 4 && typed.dropFirst(digits.count) == ". " ? (.list("orderedList"), removed) : nil
        }
    }
}

public enum BodyLineKind: Hashable, Sendable {
    case paragraph, heading, code, summary, item, other
}

/// Letters around some text that give it a mark, such as `**`.
public struct MarkRule: Hashable, Sendable {
    public var kind: String
    /// Where the text with its signs begins, and how many letters it has.
    public var at: Int
    public var length: Int
    /// How many letters each sign has.
    public var sign: Int

    private static let signs: [(sign: String, kind: String)] = [
        ("**", "bold"), ("__", "bold"), ("~~", "strike"), ("==", "highlight"), ("`", "code"), ("*", "italic"), ("_", "italic"),
    ]

    /// Looks for a pair of signs whose second one was just typed at the end of `typed`.
    public static func find(_ typed: String) -> MarkRule? {
        for (sign, kind) in signs where typed.hasSuffix(sign) {
            let inner = typed.dropLast(sign.count)
            guard let range = inner.range(of: sign, options: .backwards) else { continue }
            let text = inner[range.upperBound...]
            let before = inner[..<range.lowerBound].last
            guard let first = text.first, let last = text.last, !first.isWhitespace, !last.isWhitespace, !text.contains(BodyRun.object) else { continue }
            // The middle of a word keeps its signs, and one sign is not half of a longer one.
            if let before, sign.first == "_" ? before.isLetter || before.isNumber : String(before) == String(sign.prefix(1)) { continue }
            if first == sign.first || last == sign.first { continue }
            let length = text.utf16.count + 2 * sign.count
            return MarkRule(kind: kind, at: typed.utf16.count - length, length: length, sign: sign.count)
        }
        return nil
    }
}
