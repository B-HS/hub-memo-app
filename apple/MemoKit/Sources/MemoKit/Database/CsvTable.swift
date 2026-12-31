import Foundation

/// The lines as they are written, because a line break in quotes belongs to a cell.
public struct CsvTable: Hashable, Sendable {
    /// The hub takes this much in one request.
    private static let linesAtOnce = 500
    private static let bytesAtOnce = 900_000
    /// What Excel writes on a Korean computer.
    private static let korean = String.Encoding(rawValue: 0x8000_0940)

    public let head: String
    public private(set) var lines: [String]
    public let separator: Character

    /// Reads a file that is in UTF-8 or comes from Excel on a Korean computer. `nil` for anything else.
    public static func decode(_ data: Data) -> String? { String(data: data, encoding: .utf8) ?? String(data: data, encoding: korean) }

    /// Finds the lines of a table, whose cells have commas, semicolons or tabs between them. `nil` when there is nothing below the head.
    public init?(_ text: String) {
        let lines = Self.split(text.hasPrefix("\u{feff}") ? String(text.dropFirst()) : text)
        guard let head = lines.first, lines.count > 1 else { return nil }
        self.head = head
        self.lines = Array(lines.dropFirst())
        separator = ([",", ";", "\t"] as [Character]).max { one, other in head.count { $0 == one } < head.count { $0 == other } } ?? ","
    }

    private static func split(_ text: String) -> [String] {
        var lines: [String] = []
        var line = ""
        var isQuoted = false
        func add() {
            if !line.allSatisfy(\.isWhitespace) { lines.append(line) }
            line = ""
        }
        for letter in text {
            if letter == "\"" { isQuoted.toggle() }
            if letter.isNewline, !isQuoted { add() } else { line.append(letter) }
        }
        add()
        return lines
    }

    public func cells(_ line: String) -> [String] {
        var cells = [""]
        var isQuoted = false
        var before: Character?
        for letter in line {
            if letter == "\"" {
                if !isQuoted, before == "\"" { cells[cells.count - 1].append(letter) }
                isQuoted.toggle()
            } else if letter == separator, !isQuoted {
                cells.append("")
            } else {
                cells[cells.count - 1].append(letter)
            }
            before = letter
        }
        return cells
    }

    /// Divides a table into pieces that the hub takes, each with the head.
    public var pieces: [(csv: String, count: Int)] {
        var pieces: [[String]] = []
        var size = 0
        for line in lines {
            let length = line.utf8.count + 2
            if pieces.isEmpty || pieces[pieces.count - 1].count == Self.linesAtOnce || size + length > Self.bytesAtOnce {
                pieces.append([])
                size = head.utf8.count + 2
            }
            pieces[pieces.count - 1].append(line)
            size += length
        }
        return pieces.map { (([head] + $0).joined(separator: "\n"), $0.count) }
    }
}

extension CsvTable {
    /// Lines without a word do not become rows.
    var withoutEmptyLines: CsvTable {
        var table = self
        table.lines = lines.filter { cells($0).contains { !$0.allSatisfy(\.isWhitespace) } }
        return table
    }
}
