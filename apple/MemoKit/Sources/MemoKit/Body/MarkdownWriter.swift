import Foundation

/// Writes blocks as Markdown, in the same way as the hub does.
public struct MarkdownWriter {
    /// What a link to another memo says.
    let title: (String) -> String?

    public init(title: @escaping (String) -> String? = { _ in nil }) { self.title = title }

    private static let unknownPage = "페이지"
    private static let cardTitle = "bookmark"
    private static let lists: Set = ["bulletList", "orderedList", "taskList"]
    private static let inline: Set = ["text", "hardBreak", "inlineMath", "tag", "dateMention", "pageMention"]
    /// Tags of blocks that Markdown has no signs for. The hub reads them again.
    private static let tags = ["columnList": "columns", "column": "column", "tabList": "tabs", "tab": "tab", "syncedBlock": "synced"]
    private static let signs = ["bold": ("**", "**"), "italic": ("*", "*"), "strike": ("~~", "~~"), "underline": ("<u>", "</u>"), "highlight": ("<mark>", "</mark>")]
    /// The same order as in the hub, so that a mark that goes on stays around the others.
    private static let markOrder = ["link", "bold", "italic", "strike", "underline", "highlight", "code"]

    public func write(_ blocks: [JSON]) -> String {
        let text = writeBlocks(blocks)
        return text.isEmpty ? "" : text + "\n"
    }

    // MARK: - Letters

    /// Puts a backslash before letters that would mean something else otherwise.
    public static func escape(_ text: String) -> String {
        let letters = Array(text)
        func isWord(_ letter: Character) -> Bool { letter.isLetter || letter.isNumber }
        var result = ""
        for (index, letter) in letters.enumerated() {
            let before = index > 0 ? letters[index - 1] : " "
            let after = index + 1 < letters.count ? letters[index + 1] : " "
            let isInWord = isWord(before) && isWord(after)
            let isSpecial =
                switch letter {
                case "\\", "`", "*", "[", "]", "<", "$": true
                case "_": !isInWord
                case "~": !isInWord && !(before == " " && after == " ")
                case "#":
                    before.isWhitespace && letters[(index + 1)...].prefix { isWord($0) || "_/-".contains($0) }.contains { $0.isLetter || $0 == "_" }
                default: false
                }
            if isSpecial { result.append("\\") }
            result.append(letter)
        }
        return escapeBeginning(result)
    }

    /// A line that begins like a heading or a list would become one.
    private static func escapeBeginning(_ text: String) -> String {
        let word = String(text.prefix { $0 != " " })
        if word.wholeMatch(of: /\d+[.)]/) != nil { return "\(word.dropLast())\\\(text.dropFirst(word.count - 1))" }
        return word.wholeMatch(of: /[-+]|>.*|#+|-{3,}/) != nil ? "\\\(text)" : text
    }

    /// An address with spaces or brackets needs brackets of its own.
    static func address(_ address: String) -> String {
        guard address.contains(where: { $0.isWhitespace || "()<>".contains($0) }) else { return address }
        return "<\(address.replacing("<", with: "%3C").replacing(">", with: "%3E").replacing("\n", with: ""))>"
    }

    private static func joinWords(_ text: String) -> String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    private static func longest(_ text: String, _ sign: Character) -> Int {
        var (longest, run) = (0, 0)
        for letter in text {
            run = letter == sign ? run + 1 : 0
            longest = max(longest, run)
        }
        return longest
    }

    private static func code(_ text: String) -> String {
        let fence = String(repeating: "`", count: longest(text, "`") + 1)
        let space = text.hasPrefix("`") || text.hasSuffix("`") ? " " : ""
        return fence + space + text + space + fence
    }

    private static func put(_ first: String, _ rest: String, before text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().map { index, line in
            var start = index == 0 ? first : rest
            if line.isEmpty { while start.last?.isWhitespace == true { start.removeLast() } }
            return start + line
        }.joined(separator: "\n")
    }

    // MARK: - Inline

    private struct Mark: Equatable {
        var kind: String
        var href: String?

        var opening: String { kind == "link" ? "[" : signs[kind]?.0 ?? "" }
        var closing: String { kind == "link" ? "](\(MarkdownWriter.address(href ?? "")))" : signs[kind]?.1 ?? "" }
    }

    private static func marks(of node: JSON) -> [Mark] {
        let all = node["marks"].array ?? []
        return markOrder.compactMap { kind in all.first { $0["type"].string == kind }.map { Mark(kind: kind, href: kind == "link" ? $0["attrs"]["href"].string : nil) } }
    }

    private func pageLink(_ node: JSON) -> String {
        func read(_ names: String...) -> String? { names.lazy.compactMap { node["attrs"][$0].string }.first { !$0.isEmpty } }
        guard let pageId = read("pageId", "sourcePageId") else { return "" }
        let name = title(pageId).flatMap { $0.isEmpty ? nil : $0 } ?? Self.unknownPage
        return "[\(Self.escape(name))](/app/p/\(pageId)\(read("blockId", "sourceBlockId").map { "#\($0)" } ?? ""))"
    }

    private func writeInline(node: JSON) -> String {
        let attributes = node["attrs"]
        switch node["type"].string {
        case "hardBreak": return "\\\n"
        case "inlineMath": return "$\(attributes["latex"].string ?? "")$"
        case "tag": return "#\(attributes["name"].string ?? "")"
        case "pageMention": return pageLink(node)
        default: return ["from", "to"].compactMap { attributes[$0].string }.filter { !$0.isEmpty }.joined(separator: " ~ ")
        }
    }

    private func writeInline(_ parts: [JSON]) -> String {
        var text = ""
        var open: [Mark] = []
        /// Closes marks from the inside. Spaces at the end go behind them.
        func close(to count: Int) {
            guard open.count > count else { return }
            let spaces = text.reversed().prefix { $0 == " " }.count
            text.removeLast(spaces)
            text += open[count...].reversed().map(\.closing).joined() + String(repeating: " ", count: spaces)
            open.removeSubrange(count...)
        }
        for node in parts {
            let marks = Self.marks(of: node)
            let shared = open.indices.first { $0 >= marks.count || open[$0] != marks[$0] } ?? open.count
            close(to: shared)
            guard node["type"].string == "text" else {
                text += writeInline(node: node)
                continue
            }
            let letters = node["text"].string ?? ""
            let trimmed = String(letters.drop { $0.isWhitespace })
            text += letters.prefix(letters.count - trimmed.count)
            if trimmed.isEmpty { continue }
            for mark in marks[shared...] {
                text += mark.opening
                open.append(mark)
            }
            text += marks.contains { $0.kind == "code" } ? Self.code(trimmed) : Self.escape(trimmed)
        }
        close(to: 0)
        return text
    }

    // MARK: - Blocks

    private func writeBlocks(_ blocks: [JSON]) -> String { blocks.map(write).filter { !$0.isEmpty }.joined(separator: "\n\n") }

    private func writeList(_ node: JSON) -> String {
        let items = node["content"].array ?? []
        let kind = node["type"].string ?? ""
        let isLoose = items.contains { ($0["content"].array ?? []).count { $0["type"].string == "paragraph" } > 1 }
        let start = node["attrs"]["start"].number.map(Int.init) ?? 1
        let written = items.enumerated().map { index, item in
            let sign = kind == "orderedList" ? "\(start + index). " : "- "
            let box = kind != "taskList" ? "" : item["attrs"]["checked"].bool == true ? "[x] " : "[ ] "
            let children = item["content"].array ?? []
            var text = children.first.map(write) ?? ""
            var isTight = !isLoose
            for child in children.dropFirst() {
                isTight = isTight && Self.lists.contains(child["type"].string ?? "")
                text += (isTight ? "\n" : "\n\n") + write(child)
            }
            return Self.put(sign + box, String(repeating: " ", count: sign.count), before: text)
        }
        return written.joined(separator: isLoose ? "\n\n" : "\n")
    }

    private func writeTable(_ node: JSON) -> String {
        let rows = (node["content"].array ?? []).map { row in
            (row["content"].array ?? []).flatMap { cell in
                let text = writeBlocks(cell["content"].array ?? []).replacing("\\\n", with: "<br>").replacing("\n\n", with: "<br>").replacing("\n", with: "<br>")
                let width = cell["attrs"]["colspan"].number.map(Int.init) ?? 1
                return [text.replacing("|", with: "\\|")] + Array(repeating: "", count: max(0, width - 1))
            }
        }
        let width = rows.map(\.count).max() ?? 0
        if width == 0 { return "" }
        var lines = rows.map { row in (0..<width).map { "| \($0 < row.count ? row[$0] : "") " }.joined() + "|" }
        lines.insert(String(repeating: "| --- ", count: width) + "|", at: 1)
        return lines.joined(separator: "\n")
    }

    /// Only pictures have a sign of their own, and the others are links.
    private func writeMedia(_ node: JSON, isPicture: Bool) -> String {
        let attributes = node["attrs"]
        let fileId = attributes["fileId"].string ?? ""
        let address = fileId.isEmpty ? attributes["url"].string ?? "" : "/app/f/\(fileId)"
        if address.isEmpty { return "" }
        let name = Self.joinWords(["caption", "name", "title"].lazy.compactMap { attributes[$0].string }.first { !$0.isEmpty } ?? "")
        return "\(isPicture ? "!" : "")[\(Self.escape(name.isEmpty && !isPicture ? address : name))](\(Self.address(address)))"
    }

    /// A page of the web with what it says about itself.
    private func writeCard(_ node: JSON) -> String {
        let attributes = node["attrs"]
        guard let url = attributes["url"].string, !url.isEmpty else { return "" }
        let title = Self.joinWords(attributes["title"].string ?? "")
        let description = Self.joinWords(attributes["description"].string ?? "")
        let link = "[\(Self.escape(title.isEmpty ? url : title))](\(Self.address(url)) \"\(Self.cardTitle)\")"
        return Self.put("> ", "> ", before: description.isEmpty ? link : "\(link)\n\n\(Self.escape(description))")
    }

    private func writeTagged(_ node: JSON, _ tag: String) -> String {
        let attributes = node["attrs"]
        var more = ""
        if tag == "tab", let title = attributes["title"].string {
            let quoted = title.replacing("&", with: "&amp;").replacing("\"", with: "&quot;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\n", with: " ")
            more += " title=\"\(quoted)\""
        }
        if tag == "column", !attributes["width"].isNull, attributes["width"].number != nil { more += " width=\"\(attributes["width"].text)\"" }
        return "<\(tag)\(more)>\n\n\(writeBlocks(node["content"].array ?? []))\n\n</\(tag)>"
    }

    private func write(_ node: JSON) -> String {
        let content = node["content"].array ?? []
        let attributes = node["attrs"]
        let kind = node["type"].string ?? ""
        switch kind {
        case "heading":
            let level = min(6, max(1, attributes["level"].number.map(Int.init) ?? 1))
            return String(repeating: "#", count: level) + " " + writeInline(content).replacing("\\\n", with: " ").replacing("\n", with: " ")
        case "blockquote": return Self.put("> ", "> ", before: writeBlocks(content))
        case "callout": return Self.put("> ", "> ", before: (attributes["icon"]["value"].string.map { "\($0) " } ?? "") + writeBlocks(content))
        case "horizontalRule": return "---"
        case "codeBlock":
            let code = content.map { $0["text"].string ?? "" }.joined()
            let fence = String(repeating: "`", count: max(3, Self.longest(code, "`") + 1))
            return "\(fence)\(attributes["language"].string ?? "")\n\(code)\n\(fence)"
        case "blockMath": return "$$\n\(attributes["latex"].string ?? "")\n$$"
        case "bulletList", "orderedList", "taskList": return writeList(node)
        case "details":
            let inside = content.dropFirst().map { writeBlocks($0["content"].array ?? []) }.joined(separator: "\n\n")
            return "<details>\n<summary>\(writeInline(content.first?["content"].array ?? []))</summary>\n\n\(inside)\n\n</details>"
        case "table": return writeTable(node)
        case "childPage", "pageLink": return pageLink(node)
        case "image", "drawing": return writeMedia(node, isPicture: true)
        case "video", "audio", "file", "embed": return writeMedia(node, isPicture: false)
        case "bookmark": return writeCard(node)
        case "map":
            guard attributes["latitude"].number != nil, attributes["longitude"].number != nil else { return "" }
            let position = "\(attributes["latitude"].text),\(attributes["longitude"].text)"
            let name = attributes["name"].string ?? ""
            return "[\(Self.escape(name.isEmpty ? position : name))](geo:\(position))"
        case "syncedBlock" where content.isEmpty: return pageLink(node)
        case "syncedBlock", "columnList", "column", "tabList", "tab": return writeTagged(node, Self.tags[kind] ?? "")
        case "tableOfContents", "breadcrumb": return ""
        case "unsupported": return AIBlock(attributes)?.answer.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        default: return content.contains { Self.inline.contains($0["type"].string ?? "") } ? writeInline(content) : writeBlocks(content)
        }
    }
}

/// What an AI has written for a request that stays in the text. The document has no kind of its own for it: a block of an unknown kind keeps its data
/// in every version of the app and of the hub, and is left out where a memo is published.
public struct AIBlock: Codable, Hashable, Sendable {
    public static let kind = "aiBlock"

    public var prompt: String
    public var answer: String
    public var madeAt: String?

    public init(prompt: String = "", answer: String = "", madeAt: String? = nil) { (self.prompt, self.answer, self.madeAt) = (prompt, answer, madeAt) }

    /// Reads the attributes of a block. `nil` for one of another kind.
    public init?(_ attributes: JSON) {
        guard attributes["type"].string == Self.kind else { return nil }
        self = attributes["data"].string.flatMap { try? JSONDecoder().decode(Self.self, from: Data($0.utf8)) } ?? AIBlock()
    }

    public var attributes: JSON {
        let data: JSON = ["prompt": .string(prompt), "answer": .string(answer), "madeAt": madeAt.map(JSON.string) ?? .null]
        return ["type": .string(Self.kind), "data": .string(data.text)]
    }

    public var block: JSON { ["type": "unsupported", "attrs": attributes] }
}
