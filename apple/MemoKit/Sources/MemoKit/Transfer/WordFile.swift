import Foundation
import MemoCore

/// What a Word file says, as the blocks of a memo. Headers, footers, comments and what was deleted stay behind.
struct WordFile {
    private struct Style {
        var name: String
        var level: Int?
        var list: (numberId: String, level: Int)?
        var basedOn: String?
    }
    private struct ListLevel {
        var isOrdered: Bool
        var start: Int
    }
    private struct ListLine {
        var level: Int
        var isOrdered: Bool
        var start: Int
        var checked: Bool?
        var content: [JSON]
    }
    private enum Piece {
        case block(JSON)
        case line(ListLine)
    }

    private static let maxHeading = 6
    private static let bodyLevel = 9
    private static let marks = [
        ("w:b", "bold"), ("w:i", "italic"), ("w:strike", "strike"), ("w:dstrike", "strike"), ("w:u", "underline"), ("w:highlight", "highlight"),
    ]
    /// Wrappers that say nothing about the text in them.
    private static let wrappers: Set = [
        "w:ins", "w:moveTo", "w:smartTag", "w:customXml", "w:sdt", "w:sdtContent", "w:fldSimple", "mc:AlternateContent", "mc:Choice", "w:dir", "w:bdo",
    ]

    private(set) var title: String?
    private(set) var blocks: [JSON] = []
    private(set) var createdAt: String?
    private(set) var updatedAt: String?

    private let relations: [String: (target: String, isOutside: Bool)]
    private let styles: [String: Style]
    private let numbering: [String: [ListLevel]]
    /// Gives the address that a picture of the file has in the app, or `nil` for one that the app cannot show.
    private let picture: (String) -> String?
    private var counts: [String: [Int: Int]] = [:]
    private var footnoteIds: [String] = []

    /// `picture` gets the place of a picture in the archive, and what is in it.
    init(_ data: Data, picture: @escaping (String, FileContent) -> String?) throws {
        let archive = try ArchiveReader.openData(data: data)
        let entries = Dictionary(try archive.entries().map { (String(decoding: $0.name, as: UTF8.self), $0.index) }) { first, _ in first }
        func read(_ path: String) -> XMLTree? { entries[path].flatMap { try? archive.read(index: $0) }.flatMap(XMLTree.read) }

        let root = read("_rels/.rels")?.children.first { $0.attributes["Type"]?.hasSuffix("/officeDocument") == true }
        let written = root?.attributes["Target"] ?? "word/document.xml"
        let path = written.hasPrefix("/") ? String(written.dropFirst()) : written
        let folder = ArchivePath.folder(path)
        guard let body = read(path)?["w:body"] else { throw ArchiveError.Unreadable }

        relations = Dictionary(
            (read(ArchivePath.join(folder, "_rels/\(ArchivePath.name(path)).rels"))?.children ?? []).map {
                ($0.attributes["Id"] ?? "", (target: $0.attributes["Target"] ?? "", isOutside: $0.attributes["TargetMode"] == "External"))
            }) { first, _ in first }
        styles = Self.readStyles(read(ArchivePath.join(folder, "styles.xml")))
        numbering = Self.readNumbering(read(ArchivePath.join(folder, "numbering.xml")))
        self.picture = { target in
            let place = target.hasPrefix("/") ? String(target.dropFirst()) : ArchivePath.join(folder, target)
            return entries[place].flatMap { picture(place, .packed(archive, $0)) }
        }

        var first: XMLTree?
        for paragraph in body.all("w:p") where first == nil {
            let line = readLine(paragraph)
            if !Self.isBlank(line) { first = paragraph }
        }
        let titleStyle = first?["w:pPr", "w:pStyle"]?.value
        let isTitled = first != nil && findInStyle(titleStyle) { $0.name } == "title"
        (footnoteIds, counts) = ([], [:])
        if isTitled, let text = first?.wholeText.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { title = text }
        blocks = readBlocks(body.children.filter { !isTitled || $0 !== first })
        blocks += readFootnotes(read(ArchivePath.join(folder, "footnotes.xml")))
        let facts = read("docProps/core.xml")
        createdAt = facts?["dcterms:created"].flatMap { WrittenTime.read($0.wholeText) }
        updatedAt = facts?["dcterms:modified"].flatMap { WrittenTime.read($0.wholeText) }
    }

    // MARK: - Styles and lists

    private static func isOn(_ tree: XMLTree?) -> Bool { tree.map { !["0", "false", "off", "none"].contains($0.value ?? "1") } ?? false }

    private static func listPlace(_ properties: XMLTree?) -> (numberId: String, level: Int)? {
        guard let place = properties?["w:numPr"], let number = place["w:numId"]?.value else { return nil }
        return (number, place["w:ilvl"]?.value.flatMap(Int.init) ?? 0)
    }

    private static func readStyles(_ root: XMLTree?) -> [String: Style] {
        Dictionary(
            (root?.all("w:style") ?? []).map { style in
                let name = style["w:name"]?.value ?? ""
                let properties = style["w:pPr"]
                let named = name.lowercased().wholeMatch(of: /heading ([1-9])/).flatMap { Int($0.1) }
                let level = named ?? (properties?["w:outlineLvl"]?.value.flatMap(Int.init) ?? bodyLevel) + 1
                return (
                    style.attributes["w:styleId"] ?? "",
                    Style(name: name.lowercased(), level: level > bodyLevel ? nil : level, list: listPlace(properties), basedOn: style["w:basedOn"]?.value)
                )
            }) { _, last in last }
    }

    private static func readNumbering(_ root: XMLTree?) -> [String: [ListLevel]] {
        let kinds = Dictionary(
            (root?.all("w:abstractNum") ?? []).map { kind in
                let levels = kind.all("w:lvl").map { level in
                    ListLevel(
                        isOrdered: !["bullet", "none"].contains(level["w:numFmt"]?.value ?? "bullet"), start: level["w:start"]?.value.flatMap(Int.init) ?? 1)
                }
                return (kind.attributes["w:abstractNumId"] ?? "", levels)
            }) { _, last in last }
        return Dictionary(
            (root?.all("w:num") ?? []).map { ($0.attributes["w:numId"] ?? "", kinds[$0["w:abstractNumId"]?.value ?? ""] ?? []) }) { _, last in last }
    }

    /// What a style says, or the one that it is based on.
    private func findInStyle<Found>(_ id: String?, _ read: (Style) -> Found?) -> Found? {
        var next = id
        for _ in 0...styles.count {
            guard let style = next.flatMap({ styles[$0] }) else { return nil }
            if let found = read(style) { return found }
            next = style.basedOn
        }
        return nil
    }

    /// Puts the lines of a list into each other by their level.
    private static func nest(_ lines: [ListLine]) -> [JSON] {
        guard let top = lines.map(\.level).min() else { return [] }
        var items: [(line: ListLine, below: [ListLine])] = []
        for line in lines {
            if line.level > top, !items.isEmpty { items[items.count - 1].below.append(line) } else { items.append((line, [])) }
        }
        var lists: [JSON] = []
        for (line, below) in items {
            let kind = line.checked != nil ? "taskList" : line.isOrdered ? "orderedList" : "bulletList"
            var item: JSON = ["type": line.checked == nil ? "listItem" : "taskItem", "content": .array([paragraph(line.content)] + nest(below))]
            if let checked = line.checked { item["attrs"] = ["checked": .bool(checked)] }
            if let last = lists.last, last["type"].string == kind {
                lists[lists.count - 1]["content"] = .array((last["content"].array ?? []) + [item])
            } else {
                var list: JSON = ["type": .string(kind), "content": [item]]
                if kind == "orderedList", line.start != 1 { list["attrs"] = ["start": .number(Double(line.start))] }
                lists.append(list)
            }
        }
        return lists
    }

    // MARK: - Lines

    private static func paragraph(_ content: [JSON] = []) -> JSON { ["type": "paragraph", "content": .array(content)] }
    private static func letters(_ text: String, _ marks: [JSON] = []) -> JSON {
        marks.isEmpty ? ["type": "text", "text": .string(text)] : ["type": "text", "text": .string(text), "marks": .array(marks)]
    }

    private static func isBlank(_ nodes: [JSON]) -> Bool {
        nodes.allSatisfy { $0["type"].string == "text" && ($0["text"].string ?? "").allSatisfy(\.isWhitespace) }
    }

    private func readPictures(_ tree: XMLTree) -> [JSON] {
        let ids = tree.find("a:blip").compactMap { $0.attributes["r:embed"] } + tree.find("v:imagedata").compactMap { $0.attributes["r:id"] }
        let caption = tree.find("wp:docPr").first?.attributes["descr"] ?? ""
        return ids.compactMap { id in
            relations[id].flatMap { picture($0.target) }.map { ["type": "image", "attrs": ["url": .string($0), "caption": .string(caption)]] }
        }
    }

    private static func readMarks(_ properties: XMLTree?, link: JSON?) -> [JSON] {
        var names: [String] = []
        for (tag, mark) in marks where isOn(properties?[tag]) && !names.contains(mark) && !(link != nil && mark == "underline") { names.append(mark) }
        return (link.map { [$0] } ?? []) + names.map { ["type": .string($0)] }
    }

    private mutating func readRun(_ run: XMLTree, link: JSON?) -> [JSON] {
        let marks = Self.readMarks(run["w:rPr"], link: link)
        var nodes: [JSON] = []
        for part in run.children { nodes += readPart(part, marks) }
        return nodes
    }

    private mutating func readPart(_ part: XMLTree, _ marks: [JSON]) -> [JSON] {
        switch part.name {
        case "w:t": return part.text.isEmpty ? [] : [Self.letters(part.text, marks)]
        case "w:tab": return [Self.letters(" ", marks)]
        case "w:noBreakHyphen": return [Self.letters("-", marks)]
        case "w:cr": return [["type": "hardBreak"]]
        case "w:br": return (part.attributes["w:type"] ?? "textWrapping") == "textWrapping" ? [["type": "hardBreak"]] : []
        case "w:footnoteReference":
            footnoteIds.append(part.attributes["w:id"] ?? "")
            return [Self.letters("[\(footnoteIds.count)]")]
        case "mc:AlternateContent":
            var nodes: [JSON] = []
            for child in (part["mc:Choice"] ?? part).children { nodes += readPart(child, marks) }
            return nodes
        case "w:drawing", "w:pict":
            var nodes = readPictures(part)
            for box in part.find("w:txbxContent") { nodes += readBlocks(box.children) }
            return nodes
        default: return []
        }
    }

    /// What stands in a line, with pictures and boxes of text between it.
    private mutating func readLine(_ tree: XMLTree, link: JSON? = nil) -> [JSON] {
        var nodes: [JSON] = []
        for child in tree.children {
            switch child.name {
            case "w:r": nodes += readRun(child, link: link)
            case "m:oMath", "m:oMathPara": nodes.append(Self.letters(child.find("m:t").map(\.wholeText).joined()))
            case "w:hyperlink":
                let relation = child.attributes["r:id"].flatMap { relations[$0] }
                nodes += readLine(child, link: relation?.isOutside == true ? ["type": "link", "attrs": ["href": .string(relation?.target ?? "")]] : link)
            case _ where Self.wrappers.contains(child.name): nodes += readLine(child, link: link)
            default: break
            }
        }
        return nodes
    }

    // MARK: - Blocks

    private mutating func readParagraph(_ tree: XMLTree) -> [Piece] {
        let properties = tree["w:pPr"]
        let style = properties?["w:pStyle"]?.value
        let name = findInStyle(style) { $0.name } ?? ""
        let level = properties?["w:outlineLvl"]?.value.flatMap(Int.init).map { $0 + 1 } ?? findInStyle(style) { $0.level }
        let place = Self.listPlace(properties) ?? findInStyle(style) { $0.list }
        // The styles of Word for deeper lists have lists of their own.
        let styleDepth = name.wholeMatch(of: /list (?:bullet|number|paragraph)? ?([2-9])/).flatMap { Int($0.1) }.map { $0 - 1 } ?? 0

        func wrap(_ line: [JSON], _ counts: inout [String: [Int: Int]]) -> Piece {
            if let level, level <= Self.bodyLevel {
                return .block(["type": "heading", "attrs": ["level": .number(Double(min(level, Self.maxHeading)))], "content": .array(line)])
            }
            var content = line
            var checked: Bool?
            if let text = line.first?["text"].string, let box = text.prefixMatch(of: /\s*([☐☑☒])\s*/) {
                checked = box.1 != "☐"
                content[0]["text"] = .string(String(text[box.range.upperBound...]))
                if content[0]["text"].string == "" { content.removeFirst() }
            }
            if let place, let levels = numbering[place.numberId], levels.indices.contains(place.level) {
                let count = counts[place.numberId]?[place.level] ?? levels[place.level].start
                counts[place.numberId] = (counts[place.numberId] ?? [:]).filter { $0.key < place.level }.merging([place.level: count + 1]) { $1 }
                return .line(
                    ListLine(
                        level: place.level == 0 ? styleDepth : place.level, isOrdered: levels[place.level].isOrdered, start: count, checked: checked,
                        content: content))
            }
            if checked != nil { return .line(ListLine(level: 0, isOrdered: false, start: 1, checked: checked, content: content)) }
            return .block(name.hasSuffix("quote") ? ["type": "blockquote", "content": [Self.paragraph(line)]] : Self.paragraph(line))
        }

        var pieces: [Piece] = []
        var line: [JSON] = []
        for node in readLine(tree) {
            if ["text", "hardBreak"].contains(node["type"].string ?? "") {
                line.append(node)
                continue
            }
            if !Self.isBlank(line) { pieces.append(wrap(line, &counts)) }
            pieces.append(.block(node))
            line = []
        }
        if !Self.isBlank(line) { pieces.append(wrap(line, &counts)) }
        return pieces
    }

    private mutating func readTable(_ table: XMLTree) -> JSON {
        var rows: [JSON] = []
        for row in table.children.flatMap({ $0.name == "w:sdt" ? $0["w:sdtContent"]?.children ?? [] : [$0] }) where row.name == "w:tr" {
            var cells: [JSON] = []
            for cell in row.children.flatMap({ $0.name == "w:sdt" ? $0["w:sdtContent"]?.children ?? [] : [$0] }) where cell.name == "w:tc" {
                let properties = cell["w:tcPr"]
                let merged = properties?["w:vMerge"]
                let isCovered = merged != nil && merged?.value != "restart"
                let span = properties?["w:gridSpan"]?.value.flatMap(Int.init) ?? 1
                let content = isCovered ? [Self.paragraph()] : readBlocks(cell.children)
                cells.append(["type": "tableCell", "attrs": ["colspan": .number(Double(span))], "content": .array(content)])
            }
            rows.append(["type": "tableRow", "content": .array(cells)])
        }
        return ["type": "table", "content": .array(rows)]
    }

    private mutating func readPieces(_ trees: [XMLTree]) -> [Piece] {
        var pieces: [Piece] = []
        for tree in trees {
            switch tree.name {
            case "w:p": pieces += readParagraph(tree)
            case "w:tbl": pieces.append(.block(readTable(tree)))
            case _ where Self.wrappers.contains(tree.name): pieces += readPieces(tree.children)
            default: break
            }
        }
        return pieces
    }

    private mutating func readBlocks(_ trees: [XMLTree]) -> [JSON] {
        var blocks: [JSON] = []
        var lines: [ListLine] = []
        for piece in readPieces(trees) {
            switch piece {
            case .line(let line): lines.append(line)
            case .block(let block):
                blocks += Self.nest(lines) + [block]
                lines = []
            }
        }
        return blocks + Self.nest(lines)
    }

    private mutating func readFootnotes(_ root: XMLTree?) -> [JSON] {
        let notes = root?.all("w:footnote") ?? []
        var texts: [JSON] = []
        for (index, id) in footnoteIds.enumerated() {
            let content = notes.first { $0.attributes["w:id"] == id }.map { readBlocks($0.children) } ?? []
            texts.append(Self.paragraph([Self.letters("[\(index + 1)] ")] + (content.first?["content"].array ?? [])))
            texts += content.dropFirst()
        }
        return texts.isEmpty ? [] : [["type": "horizontalRule"]] + texts
    }
}
