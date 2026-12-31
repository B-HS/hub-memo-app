import Foundation
import MemoCore

/// Moves the addresses of a text to where they are in the app.
struct AddressMover {
    /// Gives the address that a link or a picture has in its new place, or `nil` for one that leads nowhere there.
    var resolve: (String) -> String?
    /// Whether a picture is behind the new address. Other files get a link.
    var isPicture: (String) -> Bool = { _ in true }
    /// What stands for a file of an Evernote note.
    var media: (String) -> JSON? = { _ in nil }

    /// The blocks of a page with their addresses in the app.
    func move(_ blocks: [JSON]) -> [JSON] { blocks.flatMap(move) }

    private func move(_ node: JSON) -> [JSON] {
        var node = node
        switch node["type"].string {
        case "text":
            guard let marks = node["marks"].array else { return [node] }
            node["marks"] = .array(
                marks.compactMap { mark in
                    guard mark["type"].string == "link" else { return mark }
                    guard let href = mark["attrs"]["href"].string.flatMap(resolve) else { return nil }
                    return ["type": "link", "attrs": ["href": .string(href)]]
                })
            return [node]
        case "media": return media(node["attrs"]["hash"].string ?? "").map { [$0] } ?? []
        case "image":
            guard let url = node["attrs"]["url"].string.flatMap(resolve) else { return [] }
            node["attrs"]["url"] = .string(url)
            return [node]
        case "bookmark":
            if let url = node["attrs"]["url"].string.flatMap(resolve) {
                node["attrs"]["url"] = .string(url)
                return [node]
            }
            let title = node["attrs"]["title"].string ?? node["attrs"]["url"].string ?? ""
            return [["type": "paragraph", "content": [["type": "text", "text": .string(title)]]]]
        default:
            guard let content = node["content"].array else { return [node] }
            node["content"] = .array(move(content))
            return [node]
        }
    }

    // MARK: - Markdown

    private struct Edit {
        var range: Range<Int>
        var text: String
    }

    /// Tags that the hub reads. The others would stand in the text as letters.
    private static func isKnownLineTag(_ tag: String) -> Bool { tag.lowercased().wholeMatch(of: /<\/?(?:u|mark|br)\s*\/?>/) != nil }
    private static func isKnownBlockTag(_ tag: String) -> Bool { tag.prefixMatch(of: /<\/?(?:columns|column|tabs|tab|synced)[\s>]/) != nil }

    /// What Notion writes for a callout.
    private static func readAsides(_ text: String) -> String {
        text.replacing(/(?m)^<aside>[ \t]*\n([\s\S]*?)\n?<\/aside>[ \t]*$/) { match in
            let lines = String(match.1).trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n", omittingEmptySubsequences: false)
            return lines.map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
        }
    }

    private static func splitDetails(_ html: String) -> String {
        html
            .replacing(/\s*<(\/?)details(?:\s[^>]*)?>\s*/.ignoresCase()) { "\n\n<\($0.1)details>\n" }
            .replacing(/\s*<summary(?:\s[^>]*)?>([\s\S]*?)<\/summary>\s*/.ignoresCase()) { match in
                let line = String(match.1).replacing(/<[^>]+>/, with: "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                return "\n<summary>\(line)</summary>\n\n"
            }
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func picture(_ address: String, _ label: String) -> String {
        guard let moved = resolve(address) else { return label }
        return isPicture(moved) ? "![\(label)](\(MarkdownWriter.address(moved)))" : "[\(label.isEmpty ? moved : label)](\(MarkdownWriter.address(moved)))"
    }

    private func readLineTag(_ html: String) -> String? {
        if Self.isKnownLineTag(html) { return nil }
        guard html.lowercased().prefixMatch(of: /<img\s/) != nil else { return "" }
        let images = (try? JSON(text: readPage(html: html).blocks))?.array ?? []
        return images.map { picture($0["attrs"]["url"].string ?? "", MarkdownWriter.escape($0["attrs"]["caption"].string ?? "")) }.joined()
    }

    private func readBlockTag(_ html: String) -> String? {
        if Self.isKnownBlockTag(html) { return nil }
        if html.firstMatch(of: /<\/?(?:details|summary)[\s>]/.ignoresCase()) != nil { return Self.splitDetails(html) }
        let blocks = (try? JSON(text: readPage(html: html).blocks))?.array ?? []
        return MarkdownWriter().write(move(blocks)).trimmingCharacters(in: .newlines)
    }

    /// Moves the links and pictures of a text to their new addresses, and turns tags that the app does not know into Markdown.
    func move(markdown: String) -> String {
        let source = Array(Self.readAsides(markdown.replacing("\r\n", with: "\n")).utf8)
        let text = String(decoding: source, as: UTF8.self)
        var edits: [Edit] = []
        for part in listMarkdownParts(markdown: text) {
            var range = Int(part.start)..<Int(part.end)
            while case .blockTag = part.kind, range.count > 1, source[range.upperBound - 1] == 10 { range = range.lowerBound..<range.upperBound - 1 }
            let written = String(decoding: source[range], as: UTF8.self)
            switch part.kind {
            case .lineTag: if let text = readLineTag(written), text != written { edits.append(Edit(range: range, text: text)) }
            case .blockTag: if let text = readBlockTag(written), text != written { edits.append(Edit(range: range, text: text)) }
            case .image(let address, let label): edits.append(Edit(range: range, text: picture(address, MarkdownWriter.escape(label))))
            case .definition(let address, let label):
                let moved = resolve(address)
                if moved != address { edits.append(Edit(range: range, text: "[\(label)]: \(MarkdownWriter.address(moved ?? "#"))")) }
            case .link(let address, let inside):
                let moved = resolve(address)
                if moved == address { continue }
                if moved == nil { edits.append(Edit(range: range.lowerBound..<range.lowerBound + 1, text: "")) }
                edits.append(Edit(range: Int(inside)..<range.upperBound, text: moved.map { "](\(MarkdownWriter.address($0)))" } ?? ""))
            }
        }
        var result: [UInt8] = []
        var place = 0
        for edit in edits.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) where edit.range.lowerBound >= place {
            result += source[place..<edit.range.lowerBound]
            result += Array(edit.text.utf8)
            place = edit.range.upperBound
        }
        return String(decoding: result + source[place...], as: UTF8.self)
    }
}

/// What the app keeps elsewhere than in the text: the title, tags and dates.
struct MarkdownFacts {
    var title: String?
    var tags: [String] = []
    var createdAt: String?
    var updatedAt: String?
    var body: String

    private static func unquote(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespaces)
        guard value.count > 1, let first = value.first, first == value.last, first == "\"" || first == "'" else { return value }
        return String(value.dropFirst().dropLast())
    }

    private static func readFront(_ text: Substring) -> [String: String] {
        var facts: [String: String] = [:]
        var name = ""
        for line in text.split(whereSeparator: \.isNewline) {
            if !name.isEmpty, let item = line.wholeMatch(of: /[ \t]*-[ \t]+(.+)/) {
                facts[name] = [facts[name] ?? "", String(item.1)].filter { !$0.isEmpty }.joined(separator: ", ")
            } else if let fact = line.wholeMatch(of: /([\w\-]+):[ \t]*(.*)/) {
                name = fact.1.lowercased()
                facts[name] = String(fact.2)
            }
        }
        return facts
    }

    private static func readList(_ value: String) -> [String] {
        let inside = value.hasPrefix("[") && value.hasSuffix("]") ? String(value.dropFirst().dropLast()) : value
        return inside.split(separator: ",").map { unquote(String($0)) }.filter { !$0.isEmpty }
    }

    private static func readPlainLine(_ line: Substring) -> String {
        String(line)
            .replacing(/!?\[([^\]]*)\]\([^)]*\)/) { String($0.1) }
            .replacing(/(\*\*|__|~~|`)(.+?)\1/) { String($0.2) }
            .replacing(/\\([\\`*_\[\]<>$#~!()+.\-])/) { String($0.1) }
            .trimmingCharacters(in: .whitespaces)
    }

    init(_ file: String) {
        var rest = file.hasPrefix("\u{feff}") ? file.dropFirst() : file[...]
        var facts: [String: String] = [:]
        if let front = rest.prefixMatch(of: /---\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/) {
            facts = Self.readFront(front.1)
            rest = rest[front.range.upperBound...]
        }
        let named = Self.unquote(facts["title"] ?? "")
        let line = rest.prefixMatch(of: /\s*#[ \t]+(.+?)(?:[ \t]+#+)?[ \t]*(?:\r?\n|$)/)
        let heading = line.map { Self.readPlainLine($0.1) } ?? ""
        if !heading.isEmpty, named.isEmpty || named == heading, let line { rest = rest[line.range.upperBound...] }
        title = [named, heading].first { !$0.isEmpty }
        tags = Self.readList(facts["tags"] ?? facts["tag"] ?? "")
        createdAt = (facts["created"] ?? facts["date"]).flatMap { WrittenTime.read(Self.unquote($0)) }
        updatedAt = (facts["updated"] ?? facts["modified"]).flatMap { WrittenTime.read(Self.unquote($0)) }
        body = String(rest).replacing(/^\s*\n/, with: "", maxReplacements: 1)
    }
}

/// The times of other programs as the hub writes them.
enum WrittenTime {
    static func write(_ date: Date) -> String { date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true)) + "Z" }

    static func read(_ text: String) -> String? {
        for style in [Date.ISO8601FormatStyle(includingFractionalSeconds: true), Date.ISO8601FormatStyle()] {
            if let date = try? style.parse(text) { return write(date) }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "yyyy/MM/dd", "MMMM d, yyyy h:mm a", "MMMM d, yyyy"] {
            formatter.dateFormat = format
            // As browsers do, a day alone is one of Greenwich.
            formatter.timeZone = format == "yyyy-MM-dd" ? .gmt : .current
            if let date = formatter.date(from: text) { return write(date) }
        }
        return nil
    }
}

enum ImportedTags {
    /// Gives a tag the letters that tags have.
    static func name(_ written: String) -> String {
        let name = (written.hasPrefix("#") ? String(written.dropFirst()) : written).trimmingCharacters(in: .whitespaces)
        var tag = ""
        for letter in name {
            let isFitting = letter.isLetter || letter.isNumber || "_/-".contains(letter)
            if isFitting { tag.append(letter) } else if !tag.hasSuffix("-") { tag.append("-") }
        }
        return tag.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// Writes the tags of another application below the text.
    static func add(_ tags: [String], to markdown: String) -> String {
        var known: Set<String> = []
        let line = tags.map(name).filter { !$0.isEmpty && known.insert($0).inserted }.map { "#\($0)" }.joined(separator: " ")
        var text = markdown
        while text.last?.isWhitespace == true { text.removeLast() }
        return [text, line].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

enum PlainText {
    /// Keeps every line of a plain text where it is.
    static func write(_ text: String) -> String {
        let text = (text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text).replacing("\r\n", with: "\n")
        var parts: [[String]] = [[]]
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if !line.allSatisfy(\.isWhitespace) { parts[parts.count - 1].append(String(line)) } else if parts.last?.isEmpty == false { parts.append([]) }
        }
        let blocks = parts.filter { !$0.isEmpty }.map { lines in
            let content = lines.enumerated().flatMap { index, line -> [JSON] in
                let letters: JSON = ["type": "text", "text": .string(line)]
                return index == 0 ? [letters] : [["type": "hardBreak"], letters]
            }
            return ["type": "paragraph", "content": .array(content)] as JSON
        }
        return MarkdownWriter().write(blocks)
    }
}
