import Testing

@testable import MemoKit

@Suite struct TableTests {
    private func table(_ rows: [String], header: Bool = false) -> JSON {
        [
            "type": "table",
            "content": .array(
                rows.enumerated().map { index, row in
                    [
                        "type": "tableRow",
                        "content": .array(
                            row.split(separator: " ").map { text in
                                [
                                    "type": header && index == 0 ? "tableHeader" : "tableCell",
                                    "content": [["type": "paragraph", "content": [["type": "text", "text": .string(String(text))]]]],
                                ]
                            }),
                    ]
                }),
        ]
    }

    private func shown(_ table: JSON?) -> [String] {
        guard let table else { return [] }
        return TableShape(table).paragraphs.map { line in (line["content"].array ?? []).compactMap(\.["text"].string).joined().replacing("\t", with: " ") }
    }

    @Test func rowsAndColumnsComeAndGo() {
        let shape = TableShape(table(["a b", "c d"], header: true))
        #expect(shown(shape.inserting(.row, at: 1)) == ["a b", " ", "c d"])
        #expect(!TableShape(shape.inserting(.row, at: 1)).isHeader(.row, 1))
        #expect(shown(shape.inserting(.column, at: 2)) == ["a b ", "c d "])
        #expect(TableShape(shape.inserting(.column, at: 2)).isHeader(.row))
        #expect(shown(shape.removing(.column, 0...0)) == ["b", "d"])
        #expect(shape.removing(.row, 0...1) == nil)
        #expect(!shape.canMove(.row, from: 1, to: 0))
        #expect(shown(shape.moving(.column, from: 0, to: 1)) == ["b a", "d c"])
    }

    @Test func cellsAreMergedAndSplit() throws {
        let shape = TableShape(table(["a b c", "d e f", "g h i"]))
        let merged = TableShape(try #require(shape.merging(rows: 0...1, columns: 0...1)))
        #expect(merged.cells.count == 6)
        #expect(merged.cell(row: 1, column: 1)?.path == [0, 0])
        #expect(merged.merging(rows: 1...2, columns: 0...1) == nil)
        let wider = TableShape(merged.inserting(.column, at: 1))
        #expect(wider.cell(row: 0, column: 2)?.columns == 3)
        #expect(wider.cell(row: 2, column: 1)?.path == [2, 1])
        let lower = TableShape(try #require(merged.removing(.row, 0...0)))
        #expect(lower.rows == 2)
        let cell = try #require(merged.cell(row: 0, column: 0))
        #expect(TableShape(try #require(merged.splitting(cell))).cells.count == 9)
    }

    @Test func textBecomesATable() {
        func line(_ text: String) -> JSON { ["type": "paragraph", "content": [["type": "text", "text": .string(text)]]] }
        #expect(shown(TableShape.table(of: [line("| a | b |"), line("| c | d |")])) == ["a b", "c d"])
        #expect(shown(TableShape.table(of: [line("a, b"), line("c")])) == ["a, b", "c"])
        #expect(shown(TableShape.table(of: [line("a\tb"), line("c\td")])) == ["a b", "c d"])
    }
}

@Suite struct CodeColorTests {
    private func read(_ code: String, _ language: String) -> [String] {
        CodeColors.read(code, language).map { "\($0.word) \(String(decoding: Array(code.utf16)[$0.range], as: UTF16.self))" }
    }

    @Test func wordsHaveTheirKinds() {
        #expect(read("let a = f(12) // go", "swift") == ["keyword let", "name f", "number 12", "comment // go"])
        #expect(read("x = 'a#b' # c", "py") == ["string 'a#b'", "comment # c"])
        #expect(read("SELECT 1 -- all", "sql") == ["keyword SELECT", "number 1", "comment -- all"])
        #expect(read("+a\n-b", "diff") == ["string +a", "removed -b"])
        #expect(read("<a href=\"x\">t</a>", "html") == ["keyword a", "name href", "string \"x\"", "keyword a"])
        #expect(CodeColors.read("a", "brainfuck").isEmpty)
    }
}
