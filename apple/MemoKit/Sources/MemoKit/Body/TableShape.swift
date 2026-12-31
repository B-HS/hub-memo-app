import Foundation

public enum TableLine: String, Hashable, Sendable { case row, column }

/// A table as a grid, in which a cell can cover several places. Every change gives the block with its cells as the hub takes it.
public struct TableShape: Hashable, Sendable {
    public struct Cell: Hashable, Sendable {
        public var node: JSON
        public var row: Int
        public var column: Int
        public var rows: Int
        public var columns: Int

        public var isHeader: Bool { node["type"].string == "tableHeader" }
        /// Where it stands in the block: the number of its row and its number among the cells of that row.
        public var path: [Int]

        func covers(_ line: TableLine, _ index: Int) -> Bool {
            line == .row ? (row..<(row + rows)).contains(index) : (column..<(column + columns)).contains(index)
        }
    }

    public private(set) var cells: [Cell] = []
    public private(set) var rows = 0
    public private(set) var columns = 0
    private var table: JSON

    public init(_ table: JSON) {
        self.table = table
        let content = table["content"].array ?? []
        read(content.map { $0["content"].array ?? [] })
    }

    /// Reads only where the cells are. `parts` are the way to each cell and what it has beside its text.
    public init(parts: [(path: [Int], kind: String, attributes: JSON)]) {
        table = ["type": "table"]
        var lines: [[JSON]] = []
        for part in parts where part.path.count == 2 {
            while lines.count <= part.path[0] { lines.append([]) }
            lines[part.path[0]].append(["type": .string(part.kind), "attrs": part.attributes])
        }
        read(lines)
    }

    private mutating func read(_ lines: [[JSON]]) {
        cells = []
        rows = lines.count
        columns = 0
        var taken: Set<[Int]> = []
        for (row, nodes) in lines.enumerated() {
            var column = 0
            for (index, node) in nodes.enumerated() {
                while taken.contains([row, column]) { column += 1 }
                let height = min(max(1, node["attrs"]["rowspan"].int ?? 1), rows - row)
                let width = max(1, node["attrs"]["colspan"].int ?? 1)
                for down in 0..<height { for along in 0..<width { taken.insert([row + down, column + along]) } }
                cells.append(Cell(node: node, row: row, column: column, rows: height, columns: width, path: [row, index]))
                column += width
                columns = max(columns, column)
            }
        }
    }

    public func cell(row: Int, column: Int) -> Cell? { cells.first { $0.covers(.row, row) && $0.covers(.column, column) } }
    public func cell(path: [Int]) -> Cell? { cells.first { $0.path == path } }
    public func count(of line: TableLine) -> Int { line == .row ? rows : columns }

    /// The width that the user has given each column, if any.
    public var widths: [Double?] {
        (0..<columns).map { column in
            cells.lazy.compactMap { cell -> Double? in
                guard cell.covers(.column, column), let widths = cell.node["attrs"]["colwidth"].array, widths.count == cell.columns else { return nil }
                return widths[column - cell.column].number.flatMap { $0 > 0 ? $0 : nil }
            }.first
        }
    }

    public func isHeader(_ line: TableLine, _ index: Int = 0) -> Bool {
        let cells = cells.filter { $0.covers(line, index) }
        return !cells.isEmpty && cells.allSatisfy(\.isHeader)
    }

    // MARK: - Changing

    /// The block with other cells. They go into their rows by where they are.
    private func block(_ cells: [Cell], rows: Int) -> JSON {
        var next = table
        next["content"] = .array(
            (0..<rows).map { row in
                let line = cells.filter { $0.row == row }.sorted { $0.column < $1.column }.map { cell -> JSON in
                    var node = cell.node
                    var attributes = node["attrs"]
                    attributes["rowspan"] = cell.rows > 1 ? .number(Double(cell.rows)) : .null
                    attributes["colspan"] = cell.columns > 1 ? .number(Double(cell.columns)) : .null
                    if let widths = attributes["colwidth"].array, widths.count != cell.columns { attributes["colwidth"] = .null }
                    node["attrs"] = attributes.object?.isEmpty == false ? attributes : .null
                    return node
                }
                return ["type": "tableRow", "content": .array(line)]
            })
        return next
    }

    private static func emptyCell(isHeader: Bool = false) -> JSON {
        ["type": isHeader ? "tableHeader" : "tableCell", "content": [["type": "paragraph"]]]
    }

    public static func empty(rows: Int, columns: Int) -> JSON {
        [
            "type": "table",
            "content": .array(
                (0..<rows).map { row in
                    ["type": "tableRow", "content": .array((0..<columns).map { _ in emptyCell(isHeader: row == 0) })]
                }),
        ]
    }

    /// Puts an empty row or column before the one with a number.
    public func inserting(_ line: TableLine, at index: Int) -> JSON {
        let isRow = line == .row
        var cells = cells
        var covered: Set<Int> = []
        for place in cells.indices {
            let (start, count) = isRow ? (cells[place].row, cells[place].rows) : (cells[place].column, cells[place].columns)
            if start >= index {
                if isRow { cells[place].row += 1 } else { cells[place].column += 1 }
            } else if start + count > index {
                if isRow { cells[place].rows += 1 } else { cells[place].columns += 1 }
                let across = isRow ? cells[place].column..<(cells[place].column + cells[place].columns) : cells[place].row..<(cells[place].row + cells[place].rows)
                covered.formUnion(across)
            }
        }
        // The new one looks like the one before it, but does not go on with the names of the table.
        let isAtEdge = index == 0 || index == count(of: line)
        let before = index > 0 ? index - 1 : 0
        let model: Int? = isHeader(line, before) ? (isAtEdge ? nil : index) : before
        for other in 0..<(isRow ? columns : rows) where !covered.contains(other) {
            let like = model.flatMap { isRow ? cell(row: $0, column: other) : cell(row: other, column: $0) }
            cells.append(
                Cell(
                    node: Self.emptyCell(isHeader: like?.isHeader ?? false), row: isRow ? index : other, column: isRow ? other : index, rows: 1, columns: 1,
                    path: []))
        }
        return block(cells, rows: isRow ? rows + 1 : rows)
    }

    /// Takes rows or columns away. Gives nothing when no cell is left.
    public func removing(_ line: TableLine, _ indexes: ClosedRange<Int>) -> JSON? {
        guard indexes.count < count(of: line) else { return nil }
        let isRow = line == .row
        let cells = cells.compactMap { cell -> Cell? in
            var cell = cell
            let (start, count) = isRow ? (cell.row, cell.rows) : (cell.column, cell.columns)
            let removed = (start..<(start + count)).filter(indexes.contains).count
            if removed == count { return nil }
            let next = start - min(indexes.count, max(0, start - indexes.lowerBound))
            if isRow { (cell.row, cell.rows) = (next, count - removed) } else { (cell.column, cell.columns) = (next, count - removed) }
            return cell
        }
        return block(cells, rows: isRow ? rows - indexes.count : rows)
    }

    /// The names of a table stay where they are, and cells that cover several places are not taken apart.
    public func canMove(_ line: TableLine, from: Int, to: Int) -> Bool {
        let first = isHeader(line) ? 1 : 0
        let isInside = { (index: Int) in index >= first && index < count(of: line) }
        return from != to && isInside(from) && isInside(to) && cells.allSatisfy { line == .row ? $0.rows == 1 : $0.columns == 1 }
    }

    public func moving(_ line: TableLine, from: Int, to: Int) -> JSON {
        let isRow = line == .row
        let cells = cells.map { cell in
            var cell = cell
            let index = isRow ? cell.row : cell.column
            let next = index == from ? to : from < to && index > from && index <= to ? index - 1 : from > to && index >= to && index < from ? index + 1 : index
            if isRow { cell.row = next } else { cell.column = next }
            return cell
        }
        return block(cells, rows: rows)
    }

    /// Makes the first row or column the names of the table, or an ordinary one again.
    public func togglingHeader(_ line: TableLine) -> JSON {
        let other: TableLine = line == .row ? .column : .row
        let (isOn, isOtherOn) = (isHeader(line), isHeader(other))
        let cells = cells.map { cell in
            guard cell.covers(line, 0) else { return cell }
            var cell = cell
            let stays = isOtherOn && cell.covers(other, 0)
            cell.node["type"] = !isOn || stays ? "tableHeader" : "tableCell"
            return cell
        }
        return block(cells, rows: rows)
    }

    /// Makes one cell of all in a rectangle. What was in them stands below each other.
    public func merging(rows chosenRows: ClosedRange<Int>, columns chosenColumns: ClosedRange<Int>) -> JSON? {
        let inside = cells.filter { cell in chosenRows.contains(cell.row) && chosenColumns.contains(cell.column) }
        let isWhole = cells.allSatisfy { cell in
            let isTouched = chosenRows.contains { cell.covers(.row, $0) } && chosenColumns.contains { cell.covers(.column, $0) }
            return !isTouched
                || chosenRows.contains(cell.row) && chosenRows.contains(cell.row + cell.rows - 1) && chosenColumns.contains(cell.column)
                    && chosenColumns.contains(cell.column + cell.columns - 1)
        }
        guard inside.count > 1, isWhole, var first = inside.min(by: { ($0.row, $0.column) < ($1.row, $1.column) }) else { return nil }
        let content = inside.sorted { ($0.row, $0.column) < ($1.row, $1.column) }.flatMap { $0.node["content"].array ?? [] }
        let written = content.filter { !($0["content"].array ?? []).isEmpty || $0["type"].string != "paragraph" }
        first.node["content"] = .array(written.isEmpty ? [["type": "paragraph"]] : written)
        (first.rows, first.columns) = (chosenRows.count, chosenColumns.count)
        return block(cells.filter { !inside.contains($0) } + [first], rows: rows)
    }

    /// Gives every place that a cell covers a cell of its own.
    public func splitting(_ cell: Cell) -> JSON? {
        guard cell.rows > 1 || cell.columns > 1 else { return nil }
        var added: [Cell] = []
        for row in cell.row..<(cell.row + cell.rows) {
            for column in cell.column..<(cell.column + cell.columns) {
                let isFirst = row == cell.row && column == cell.column
                added.append(
                    Cell(node: isFirst ? cell.node : Self.emptyCell(isHeader: cell.isHeader), row: row, column: column, rows: 1, columns: 1, path: []))
            }
        }
        return block(cells.filter { $0 != cell } + added, rows: rows)
    }

    public func settingWidth(_ width: Double, of column: Int) -> JSON {
        let cells = cells.map { cell in
            guard cell.covers(.column, column) else { return cell }
            var cell = cell
            var attributes = cell.node["attrs"]
            var widths = attributes["colwidth"].array ?? Array(repeating: 0, count: cell.columns)
            if widths.count != cell.columns { widths = Array(repeating: 0, count: cell.columns) }
            widths[column - cell.column] = .number(width.rounded())
            attributes["colwidth"] = .array(widths)
            cell.node["attrs"] = attributes
            return cell
        }
        return block(cells, rows: rows)
    }

    /// Gives the cells in a rectangle a color, as `color` or `background`.
    public func painting(_ name: String, _ color: OptionColor?, rows: ClosedRange<Int>, columns: ClosedRange<Int>) -> JSON {
        let cells = cells.map { cell in
            guard rows.contains(cell.row), columns.contains(cell.column) else { return cell }
            var cell = cell
            cell.node["attrs"] = cell.node["attrs"].merging([name: .optional(color?.rawValue)])
            return cell
        }
        return block(cells, rows: self.rows)
    }

    // MARK: - Tables and text

    /// Every row as a paragraph, with tabs between its cells.
    public var paragraphs: [JSON] {
        (0..<rows).map { row in
            var content: [JSON] = []
            for (index, cell) in cells.filter({ $0.row == row }).sorted(by: { $0.column < $1.column }).enumerated() {
                if index > 0 { content.append(["type": "text", "text": "\t"]) }
                for (number, block) in Self.textBlocks(in: cell.node).enumerated() {
                    if number > 0 { content.append(["type": "text", "text": " "]) }
                    content += block["content"].array ?? []
                }
            }
            return ["type": "paragraph", "content": .array(content)]
        }
    }

    private static func textBlocks(in node: JSON) -> [JSON] {
        (node["content"].array ?? []).flatMap { child -> [JSON] in
            ["paragraph", "heading", "codeBlock", "detailsSummary"].contains(child["type"].string) ? [child] : textBlocks(in: child)
        }
    }

    /// Makes a table of paragraphs. Tabs, bars or commas that every one of them has divide the cells.
    public static func table(of paragraphs: [JSON]) -> JSON {
        let texts = paragraphs.map { paragraph in
            (paragraph["content"].array ?? []).map { $0["text"].string ?? "\u{FFFC}" }.joined()
        }
        func trim(_ text: String) -> String { text.replacing(/^\s*\|\s*|\s*\|\s*$/, with: "") }
        let separators: [Regex<Substring>] = [/\t/, /\s*\|\s*/, /\s*,\s*/]
        let separator = separators.first { separator in texts.allSatisfy { trim($0).contains(separator) } }
        let lines = zip(paragraphs, texts).map { paragraph, text -> [[JSON]] in
            let content = paragraph["content"].array ?? []
            guard let separator else { return [content] }
            let isBarred = text.contains(/^\s*\|/)
            var pieces = cut(content, text.ranges(of: separator), in: text)
            if isBarred { pieces.removeFirst() }
            if isBarred, text.contains(/\|\s*$/), pieces.count > 1 { pieces.removeLast() }
            return pieces
        }
        let width = lines.map(\.count).max() ?? 1
        return [
            "type": "table",
            "content": .array(
                lines.map { cells in
                    [
                        "type": "tableRow",
                        "content": .array(
                            (0..<width).map { index in
                                ["type": "tableCell", "content": [["type": "paragraph", "content": .array(index < cells.count ? cells[index] : [])]]]
                            }),
                    ]
                }),
        ]
    }

    /// Cuts letters with their marks at some places of the whole text.
    private static func cut(_ content: [JSON], _ cuts: [Range<String.Index>], in text: String) -> [[JSON]] {
        let starts = [text.startIndex] + cuts.map(\.upperBound)
        let ends = cuts.map(\.lowerBound) + [text.endIndex]
        return zip(starts, ends).map { start, end in
            let wanted = text.utf16.distance(from: text.startIndex, to: start)..<max(
                text.utf16.distance(from: text.startIndex, to: start), text.utf16.distance(from: text.startIndex, to: end))
            var at = 0
            return content.compactMap { node in
                let letters = Array((node["text"].string ?? "\u{FFFC}").utf16)
                let range = at..<(at + letters.count)
                at = range.upperBound
                let kept = range.clamped(to: wanted)
                guard !kept.isEmpty else { return nil }
                guard node["text"].string != nil else { return node }
                return node.merging(["text": .string(String(decoding: letters[(kept.lowerBound - range.lowerBound)..<(kept.upperBound - range.lowerBound)], as: UTF16.self))])
            }
        }
    }
}
