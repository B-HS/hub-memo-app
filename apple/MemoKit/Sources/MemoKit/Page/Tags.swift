import Foundation

public struct MemoTag: Hashable, Sendable, Identifiable {
    public var name: String
    public var count: Int
    public var id: String { name.lowercased() }
}

public enum TagName {
    /// Longest name that the hub takes.
    public static let maxLength = 100

    /// Whether a word can be a tag, as the hub decides it. Numbers after `#` usually mean something else.
    public static func isValid(_ name: String) -> Bool {
        !name.isEmpty && name.utf16.count <= maxLength && name.unicodeScalars.contains(where: isLetter)
            && name.unicodeScalars.allSatisfy { isLetter($0) || isNumber($0) || "_/-".unicodeScalars.contains($0) }
    }

    private static func isLetter(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter: true
        default: false
        }
    }

    private static func isNumber(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }

    public static func isSame(_ left: String, _ right: String) -> Bool { left.lowercased() == right.lowercased() }
}

extension MemoPage {
    public func hasTag(_ name: String) -> Bool { tags.contains { TagName.isSame($0, name) } }
}

extension PageMap {
    /// Every tag that a memo has, those with the most memos first. Only the spelling of a tag that is met first is kept.
    public var tags: [MemoTag] {
        var tags: [String: MemoTag] = [:]
        for page in values.filter({ $0.kind == .page && $0.isListed && !$0.tags.isEmpty }).sorted(by: { $0.id.precedes($1.id) }) {
            for name in page.tags { tags[name.lowercased(), default: MemoTag(name: name, count: 0)].count += 1 }
        }
        return tags.values.sorted {
            $0.count == $1.count ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.count > $1.count
        }
    }

    public var taggedCount: Int { values.count { $0.kind == .page && $0.isListed && !$0.tags.isEmpty } }
}
