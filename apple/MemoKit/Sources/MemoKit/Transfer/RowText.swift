import Foundation

/// The page of a row that Notion has written. The values stand above the text, and are in the table as well.
struct RowText: Sendable {
    var path: String
    var title: String
    var values: [String: String] = [:]
    var body: String

    init(path: String, _ file: String, columns: [String]) {
        self.path = path
        let facts = MarkdownFacts(file)
        title = facts.title ?? ""
        var lines = facts.body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)[...]
        while let line = lines.first, let part = line.wholeMatch(of: /([^:]+): ?(.*)/) {
            let name = part.1.trimmingCharacters(in: .whitespaces)
            guard columns.contains(name) else { break }
            values[name] = part.2.trimmingCharacters(in: .whitespaces)
            lines = lines.dropFirst()
        }
        body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Finds the line of the table for each page. Where several lines have the same title, the one whose values fit best gets it.
    static func match(_ table: CsvTable, _ texts: [RowText]) -> [String: Int] {
        func cells(_ line: String) -> [String] { table.cells(line).map { $0.trimmingCharacters(in: .whitespaces) } }
        let columns = cells(table.head)
        var byTitle: [String: [(index: Int, cells: [String])]] = [:]
        for (index, line) in table.lines.enumerated() {
            let cells = cells(line)
            byTitle[cells.first ?? "", default: []].append((index, cells))
        }
        var taken: Set<Int> = []
        var places: [String: Int] = [:]
        for text in texts {
            let fits = (byTitle[text.title.trimmingCharacters(in: .whitespaces)] ?? []).filter { !taken.contains($0.index) }
            let scored = fits.map { fit in
                (index: fit.index, score: columns.enumerated().count { place, name in (text.values[name] ?? "") == (fit.cells.indices.contains(place) ? fit.cells[place] : "") })
            }
            guard let best = scored.max(by: { ($0.score, $1.index) < ($1.score, $0.index) }) else { continue }
            taken.insert(best.index)
            places[text.path] = best.index
        }
        return places
    }
}
