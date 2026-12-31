import Foundation

/// What the user has typed after a sign that opens choices, such as a slash.
public struct CursorQuery: Equatable, Sendable {
    public enum Kind: Sendable {
        case block, tag, person, page, address
    }

    public var kind: Kind
    public var text: String
    /// How many letters before the caret it begins, with its sign.
    public var length: Int

    public init(_ kind: Kind, _ text: String, length: Int) {
        self.kind = kind
        self.text = text
        self.length = length
    }

    /// The longest one is a hundred letters of a tag.
    private static let reach = 110

    /// Reads the letters of a line before the caret. Code has no choices, and only a paragraph takes other blocks.
    public static func read(_ typed: String, isParagraph: Bool) -> CursorQuery? {
        // A letter in place of what was left out, so that the rest does not look like the beginning of the line.
        let near = typed.count > reach ? "x" + typed.suffix(reach) : typed
        func query(_ kind: Kind, _ text: Substring, sign: Int = 1) -> CursorQuery {
            CursorQuery(kind, String(text), length: text.utf16.count + sign)
        }
        if isParagraph, let match = near.firstMatch(of: /(?:^|\s)\/([^\s\/]{0,20})$/) { return query(.block, match.1) }
        if let match = near.firstMatch(of: /(?:^|\s)#([\p{L}\p{N}_\/\-]{0,100})$/) { return query(.tag, match.1) }
        if let match = near.firstMatch(of: /(?:\[\[|(?:^|\s)>>)([^\n\[\]\x{FFFC}]{0,60})$/) { return query(.page, match.1, sign: 2) }
        if let match = near.firstMatch(of: /(?:^|\s)@([^\n@\x{FFFC}]{0,40})$/) { return query(.person, match.1) }
        return nil
    }
}
