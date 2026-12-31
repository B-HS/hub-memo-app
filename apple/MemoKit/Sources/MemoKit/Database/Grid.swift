import Foundation

/// A cell by the ids of its row and its property, so that it stays the same one when others come and go.
public struct GridCell: Hashable, Sendable {
    public var rowId: String
    public var propertyId: String

    public init(_ rowId: String, _ propertyId: String) {
        self.rowId = rowId
        self.propertyId = propertyId
    }
}

/// The cells between two corners. The keyboard moves the second one.
public struct GridRange: Hashable, Sendable {
    public var from: GridCell
    public var to: GridCell

    public init(from: GridCell, to: GridCell) {
        self.from = from
        self.to = to
    }

    public init(_ cell: GridCell) { self.init(from: cell, to: cell) }

    public var isSingle: Bool { from == to }
}

public struct GridBounds: Hashable, Sendable {
    public var rows: ClosedRange<Int>
    public var columns: ClosedRange<Int>

    public init(rows: ClosedRange<Int>, columns: ClosedRange<Int>) {
        self.rows = rows
        self.columns = columns
    }

    public func contains(_ row: Int, _ column: Int) -> Bool { rows.contains(row) && columns.contains(column) }
}

/// The arrow keys and those that go further.
public enum GridKey: Sendable { case up, down, left, right, home, end, pageUp, pageDown }

/// The rows and the columns of a table by their ids.
public struct GridShape: Hashable, Sendable {
    private static let pageStep = 10

    public let rowIds: [String]
    public let propertyIds: [String]

    public init(rowIds: [String], propertyIds: [String]) {
        self.rowIds = rowIds
        self.propertyIds = propertyIds
    }

    private func place(of cell: GridCell) -> (row: Int, column: Int)? {
        guard let row = rowIds.firstIndex(of: cell.rowId), let column = propertyIds.firstIndex(of: cell.propertyId) else { return nil }
        return (row, column)
    }

    private func cell(_ row: Int, _ column: Int) -> GridCell? {
        rowIds.indices.contains(row) && propertyIds.indices.contains(column) ? GridCell(rowIds[row], propertyIds[column]) : nil
    }

    public var first: GridCell? { cell(0, 0) }
    public var last: GridCell? { cell(rowIds.count - 1, propertyIds.count - 1) }

    /// Where a range begins and ends, or `nil` when one of its corners is gone.
    public func bounds(of range: GridRange) -> GridBounds? {
        guard let from = place(of: range.from), let to = place(of: range.to) else { return nil }
        return GridBounds(rows: min(from.row, to.row)...max(from.row, to.row), columns: min(from.column, to.column)...max(from.column, to.column))
    }

    /// The cell that a key goes to, or the one at the edge. With the modifier key it goes to the edge at once.
    public func cell(_ key: GridKey, from cell: GridCell, isToEdge: Bool = false) -> GridCell {
        guard let place = place(of: cell) else { return cell }
        let (lastRow, lastColumn) = (rowIds.count - 1, propertyIds.count - 1)
        let next: (row: Int, column: Int) = switch key {
        case .up: (isToEdge ? 0 : place.row - 1, place.column)
        case .down: (isToEdge ? lastRow : place.row + 1, place.column)
        case .left: (place.row, isToEdge ? 0 : place.column - 1)
        case .right: (place.row, isToEdge ? lastColumn : place.column + 1)
        case .home: (isToEdge ? 0 : place.row, 0)
        case .end: (isToEdge ? lastRow : place.row, lastColumn)
        case .pageUp: (isToEdge ? 0 : place.row - Self.pageStep, place.column)
        case .pageDown: (isToEdge ? lastRow : place.row + Self.pageStep, place.column)
        }
        return self.cell(min(max(next.row, 0), lastRow), min(max(next.column, 0), lastColumn)) ?? cell
    }

    /// The next cell as the Tab key goes: along the row and on to the next one. `nil` at the end of the table.
    public func neighbor(of cell: GridCell, isBack: Bool) -> GridCell? {
        guard let place = place(of: cell) else { return nil }
        let index = place.row * propertyIds.count + place.column + (isBack ? -1 : 1)
        return index < 0 ? nil : self.cell(index / propertyIds.count, index % propertyIds.count)
    }
}

/// Cells as spreadsheets have them on the clipboard.
public enum GridText {
    public static func write(_ rows: [[String]]) -> String {
        rows.map { cells in
            cells.map { $0.contains { "\"\t\n\r\r\n".contains($0) } ? "\"\($0.replacing("\"", with: "\"\""))\"" : $0 }.joined(separator: "\t")
        }.joined(separator: "\n")
    }

    /// Quotes keep the lines and tabs of one cell together. A quote that is never closed is a letter like any other.
    public static func read(_ written: String) -> [[String]] {
        var text = Array(written.replacing("\r\n", with: "\n").unicodeScalars)
        if text.last == "\n" { text.removeLast() }
        guard !text.isEmpty else { return [] }
        var rows = [[""]]
        var index = 0
        while index < text.count {
            if text[index] == "\n" {
                rows.append([""])
                index += 1
            } else if text[index] == "\t" {
                rows[rows.count - 1].append("")
                index += 1
            } else if text[index] == "\"", let (cell, end) = quoted(text, from: index) {
                rows[rows.count - 1][rows[rows.count - 1].count - 1] = cell
                index = end
            } else {
                let end = text[index...].firstIndex { $0 == "\t" || $0 == "\n" } ?? text.count
                rows[rows.count - 1][rows[rows.count - 1].count - 1] = string(text[index..<end])
                index = end
            }
        }
        return rows
    }

    private static func string(_ part: ArraySlice<Unicode.Scalar>) -> String {
        var string = String.UnicodeScalarView()
        string.append(contentsOf: part)
        return String(string)
    }

    private static func quoted(_ text: [Unicode.Scalar], from start: Int) -> (cell: String, end: Int)? {
        var (index, cell) = (start + 1, String.UnicodeScalarView())
        while index < text.count {
            guard text[index] == "\"" else {
                cell.append(text[index])
                index += 1
                continue
            }
            let next = index + 1 < text.count ? text[index + 1] : nil
            if next == "\"" {
                cell.append("\"")
                index += 2
            } else {
                return next == nil || next == "\t" || next == "\n" ? (String(cell), index + 1) : nil
            }
        }
        return nil
    }
}
