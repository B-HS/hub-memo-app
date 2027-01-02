import Foundation

/// Turns a text of Apple Notes into the blocks of a memo.
struct NotesBlocks {
    /// What stands for an attachment: among the letters, or in lines of its own.
    enum Piece {
        case inline([JSON])
        case blocks([JSON])
    }

    /// A longer first line is no title, but a text.
    private static let titleMaxLength = 200

    let attachment: (NotesText.Attachment) -> Piece
    /// Gives the address of the memo that a link leads to, if it leads to a note that comes along.
    let memo: (String) -> String?

    /// The first line of a note is its title. It stays in the text as well when the title cannot say all of it.
    func write(_ text: NotesText) -> (title: String?, blocks: [JSON]) {
        guard let first = text.lines.firstIndex(where: { !$0.isBlank }) else { return (nil, []) }
        let line = text.lines[first]
        let title = self.title(line)
        let isWhole =
            !title.isEmpty && title.count <= Self.titleMaxLength && line.style.kind.list == nil && line.style.kind != .code && !line.style.isQuote
            && line.parts.allSatisfy { $0.link == nil && $0.attachment == nil }
        return (title.isEmpty ? nil : title, write(text.lines[(isWhole ? first + 1 : first)...]))
    }

    private func title(_ line: NotesText.Line) -> String {
        let letters = line.parts.map { part in
            guard let attachment = part.attachment else { return part.letters }
            guard case .inline(let nodes) = self.attachment(attachment) else { return "" }
            return nodes.map { $0["text"].string ?? $0["attrs"]["name"].string.map { "#\($0)" } ?? "" }.joined()
        }
        return letters.joined().split { $0.isWhitespace || $0 == "\u{fffc}" }.joined(separator: " ")
    }

    func write(_ lines: ArraySlice<NotesText.Line>) -> [JSON] {
        var blocks: [JSON] = []
        var rest = lines
        /// Takes the lines from here on for which something is so.
        func take(_ isPart: (NotesText.Line) -> Bool) -> ArraySlice<NotesText.Line> {
            let part = rest.prefix(while: isPart)
            rest = rest.dropFirst(part.count)
            return part
        }
        while let line = rest.first {
            if line.style.isQuote {
                let inside = take(\.style.isQuote).map { line in
                    var line = line
                    line.style.isQuote = false
                    return line
                }
                let content = write(inside[...])
                if !content.isEmpty { blocks.append(["type": "blockquote", "content": .array(content)]) }
            } else if line.style.kind == .code {
                blocks += code(take { $0.style.kind == .code && !$0.style.isQuote })
            } else if line.style.kind.list != nil {
                blocks += lists(take { $0.style.kind.list != nil && !$0.style.isQuote }.filter { !$0.isBlank })
            } else {
                rest = rest.dropFirst()
                blocks += pieces(line) { paragraph($0, line.style.kind) }
            }
        }
        return blocks
    }

    private func paragraph(_ content: [JSON], _ kind: NotesText.Kind) -> JSON {
        guard let level = kind.headingLevel else { return ["type": "paragraph", "content": .array(content)] }
        return ["type": "heading", "attrs": ["level": .number(Double(level))], "content": .array(content)]
    }

    private func code(_ lines: ArraySlice<NotesText.Line>) -> [JSON] {
        var blocks: [JSON] = []
        var written: [String] = []
        func flush() {
            let code = written.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !code.isEmpty { blocks.append(["type": "codeBlock", "content": [["type": "text", "text": .string(code)]]]) }
            written = []
        }
        for line in lines {
            var letters = ""
            for part in line.parts {
                guard let attachment = part.attachment else {
                    letters += part.letters.replacing("\u{2028}", with: "\n").replacing("\u{fffc}", with: "")
                    continue
                }
                switch self.attachment(attachment) {
                case .inline(let nodes): letters += nodes.compactMap(\.["text"].string).joined()
                case .blocks(let own):
                    if !letters.isEmpty { written.append(letters) }
                    letters = ""
                    flush()
                    blocks += own
                }
            }
            written.append(letters)
        }
        flush()
        return blocks
    }

    private func lists(_ lines: [NotesText.Line]) -> [JSON] {
        var blocks: [JSON] = []
        var rest = lines[...]
        while let first = rest.first, let list = first.style.kind.list {
            var items: [JSON] = []
            while let line = rest.first, line.style.indent == first.style.indent, line.style.kind.list?.name == list.name {
                let inside = rest.dropFirst().prefix { $0.style.indent > first.style.indent }
                rest = rest.dropFirst(inside.count + 1)
                let own = pieces(line) { paragraph($0, .body) }
                let content = (own.first?["type"] == "paragraph" ? own : [["type": "paragraph"]] + own) + lists(Array(inside))
                var item: JSON = ["type": .string(list.item), "content": .array(content)]
                if line.style.kind == .tasks { item["attrs"] = ["checked": .bool(line.style.isDone)] }
                items.append(item)
            }
            var block: JSON = ["type": .string(list.name), "content": .array(items)]
            if first.style.kind == .numbers, let start = first.style.start, start > 1 { block["attrs"] = ["start": .number(Double(start))] }
            blocks.append(block)
        }
        return blocks
    }

    // MARK: - Letters

    /// Divides a line where something stands in it that needs lines of its own.
    private func pieces(_ line: NotesText.Line, _ make: ([JSON]) -> JSON) -> [JSON] {
        var blocks: [JSON] = []
        var inline: [JSON] = []
        func flush() {
            let isBreak = { (node: JSON) in node["type"] == "hardBreak" || (node["type"] == "text" && node["text"].string?.allSatisfy(\.isWhitespace) == true) }
            let content = Array(inline.trimmingPrefix(while: isBreak).reversed().trimmingPrefix(while: isBreak).reversed())
            if !content.isEmpty { blocks.append(make(content)) }
            inline = []
        }
        for part in line.parts {
            guard let attachment = part.attachment else {
                add(letters(part, isHeading: line.style.kind.headingLevel != nil), to: &inline)
                continue
            }
            switch self.attachment(attachment) {
            case .inline(let nodes): add(nodes, to: &inline)
            case .blocks(let own):
                flush()
                blocks += own
            }
        }
        flush()
        return blocks
    }

    /// A tag ends where a letter does not fit into it, so that it must not touch the words beside it.
    private func add(_ nodes: [JSON], to inline: inout [JSON]) {
        for node in nodes {
            if let last = inline.last {
                let space: JSON = ["type": "text", "text": " "]
                if node["type"] == "tag", last["type"] == "tag" || last["text"].string?.last?.isWhitespace == false { inline.append(space) }
                if last["type"] == "tag", node["type"] == "text", let next = node["text"].string?.first, next.isLetter || next.isNumber || "_/-".contains(next) {
                    inline.append(space)
                }
            }
            inline.append(node)
        }
    }

    private func letters(_ part: NotesText.Part, isHeading: Bool) -> [JSON] {
        var marks: [JSON] = []
        if let link = part.link, let address = memo(link) ?? (link.prefixMatch(of: /(?:https?|mailto|tel):/.ignoresCase()) == nil ? nil : link) {
            marks.append(["type": "link", "attrs": ["href": .string(address)]])
        }
        for (isSo, mark) in [
            (part.isBold && !isHeading, "bold"), (part.isItalic, "italic"), (part.isStruck, "strike"), (part.isUnderlined && marks.isEmpty, "underline"), (part.isMarked, "highlight"),
        ] where isSo { marks.append(["type": .string(mark)]) }
        var nodes: [JSON] = []
        for (index, line) in part.letters.replacing("\u{fffc}", with: "").split(separator: "\u{2028}", omittingEmptySubsequences: false).enumerated() {
            if index > 0 { nodes.append(["type": "hardBreak"]) }
            if line.isEmpty { continue }
            var node: JSON = ["type": "text", "text": .string(String(line))]
            if !marks.isEmpty { node["marks"] = .array(marks) }
            nodes.append(node)
        }
        return nodes
    }
}
