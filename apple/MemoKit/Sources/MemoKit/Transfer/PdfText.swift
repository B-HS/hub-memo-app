import Foundation

/// A line of a PDF, which only says where letters stand. `bottom` grows upwards.
public struct PdfLine: Hashable, Sendable {
    public var text: String
    public var size: Double
    public var right: Double
    public var bottom: Double

    public init(text: String, size: Double, right: Double, bottom: Double) { (self.text, self.size, self.right, self.bottom) = (text, size, right, bottom) }
}

/// Guesses from the room and the size of the lines what belongs together.
enum PdfText {
    private enum Kind { case heading, item, text }
    private struct Block {
        var kind: Kind
        var size: Double
        var text: String
        var last: PdfLine
        var page: Int
    }

    /// So much larger than the rest makes a line a heading.
    private static let headingScale = 1.15
    private static let headingMaxLength = 120
    private static let headingMaxLevel = 3
    /// So much more room than usual between two lines ends a paragraph.
    private static let gapScale = 1.3
    /// A line that ends before this part of the widest one is the last of its paragraph.
    private static let shortLine = 0.8
    private static let repeatingMinPages = 3
    /// The last two are the bullets of the symbol fonts of Word.
    private static let bullets: Set<Character> = ["•", "◦", "▪", "▸", "‣", "●", "○", "■", "□", "∙", "·", "–", "-", "\u{f0b7}", "\u{f0a7}"]

    private static func withoutBullet(_ text: String) -> String? {
        guard let first = text.first, bullets.contains(first), text.dropFirst().first?.isWhitespace == true else { return nil }
        return String(text.dropFirst().drop { $0.isWhitespace })
    }

    private static func isWrittenWithoutSpaces(_ letter: Character?) -> Bool {
        guard let scalar = letter?.unicodeScalars.first?.value else { return false }
        return (0x3000...0x30ff).contains(scalar) || (0x3400...0x9fff).contains(scalar) || (0xf900...0xfaff).contains(scalar)
    }

    private static func join(_ before: String, _ after: String) -> String {
        if let last = before.last, last == "-" || last == "\u{ad}", let letter = before.dropLast().last, letter.isLetter, letter.unicodeScalars.first!.value < 0x250 {
            return before.dropLast() + after
        }
        return isWrittenWithoutSpaces(before.last) && isWrittenWithoutSpaces(after.first) ? before + after : "\(before) \(after)"
    }

    /// Leaves out page numbers and what stands at the top or the bottom of most pages.
    private static func dropRepeating(_ pages: [[PdfLine]]) -> [[PdfLine]] {
        guard pages.count >= repeatingMinPages else { return pages }
        func key(_ line: PdfLine) -> String { line.text.replacing(/\d+/, with: "#") }
        var counts: [String: Int] = [:]
        for page in pages { for edge in Set([page.first, page.last].compactMap { $0.map(key) }) { counts[edge, default: 0] += 1 } }
        return pages.map { page in
            page.enumerated().filter { index, line in !((index == 0 || index == page.count - 1) && (counts[key(line)] ?? 0) > pages.count / 2) }.map(\.element)
        }
    }

    static func blocks(_ allPages: [[PdfLine]]) -> [JSON] {
        let pages = dropRepeating(allPages)
        let lines = pages.joined()
        let bodySize = lines.reduce(into: [Double: Int]()) { $0[$1.size, default: 0] += $1.text.count }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? 0
        let widest = lines.map(\.right).max() ?? 0
        let gaps = pages.flatMap { page in
            zip(page, page.dropFirst()).compactMap { above, line in
                above.size == line.size && above.bottom > line.bottom ? (above.bottom - line.bottom) / line.size : nil
            }
        }.sorted()
        let usualGap = gaps.isEmpty ? 0 : gaps[gaps.count / 2]

        func goesOn(_ block: Block, _ line: PdfLine, _ page: Int) -> Bool {
            if block.size != line.size || withoutBullet(line.text) != nil { return false }
            if block.last.right < widest * shortLine, block.kind != .heading { return false }
            if block.page != page { return block.kind != .heading }
            let gap = (block.last.bottom - line.bottom) / line.size
            return gap > 0 && gap <= usualGap * gapScale
        }

        var blocks: [Block] = []
        for (page, lines) in pages.enumerated() {
            for line in lines {
                if let last = blocks.last, goesOn(last, line, page) {
                    blocks[blocks.count - 1] = Block(kind: last.kind, size: last.size, text: join(last.text, line.text), last: line, page: page)
                    continue
                }
                let item = withoutBullet(line.text)
                let isHeading = line.size >= bodySize * headingScale && line.text.count <= headingMaxLength
                blocks.append(Block(kind: isHeading ? .heading : item == nil ? .text : .item, size: line.size, text: item ?? line.text, last: line, page: page))
            }
        }
        let sizes = Set(blocks.filter { $0.kind == .heading }.map(\.size)).sorted(by: >)
        return blocks.reduce(into: []) { nodes, block in
            let content: JSON = [["type": "text", "text": .string(block.text)]]
            switch block.kind {
            case .heading:
                let level = min((sizes.firstIndex(of: block.size) ?? 0) + 1, headingMaxLevel)
                nodes.append(["type": "heading", "attrs": ["level": .number(Double(level))], "content": content])
            case .text: nodes.append(["type": "paragraph", "content": content])
            case .item:
                let item: JSON = ["type": "listItem", "content": [["type": "paragraph", "content": content]]]
                if let last = nodes.last, last["type"].string == "bulletList" {
                    nodes[nodes.count - 1]["content"] = .array((last["content"].array ?? []) + [item])
                } else {
                    nodes.append(["type": "bulletList", "content": [item]])
                }
            }
        }
    }
}
