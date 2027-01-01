import Foundation
import MemoCore
import Testing

@testable import MemoKit

struct BodyTextTests {
    private func makeBody(_ text: String) throws -> (Body, BodyText) {
        let body = try Body.open(updates: [])
        let first = body.lines()[0].key
        _ = body.insertText(point: BodyPoint(key: first, at: 0), text: text, marks: [])
        return (body, BodyText(body.lines()))
    }

    @Test func findsPlaces() throws {
        let (_, text) = try makeBody("하나\n\n셋째 줄")
        #expect(text.lines.count == 3)
        #expect(text.length == 3 + 1 + 5)
        #expect(text.range(of: 0) == 0..<2)
        #expect(text.range(of: 1) == 3..<3)
        #expect([0, 2, 3, 4, 8].map(text.index(at:)) == [0, 0, 1, 2, 2])
        #expect(text.point(at: 5) == BodyPoint(key: text.lines[2].key, at: 1))
        #expect(text.place(of: BodyPoint(key: text.lines[2].key, at: 9)) == text.end)
        #expect(text.lines(in: 0..<4) == 0..<2)
    }

    @Test func followsTheCore() throws {
        var (body, text) = try makeBody("하나\n둘\n셋")
        let change = body.split(point: BodyPoint(key: text.lines[1].key, at: 1))
        let (replaced, added) = try #require(change.splice.map { text.apply($0) })
        #expect(replaced.lowerBound >= 3)
        #expect(!added.isEmpty)
        #expect(text.lines == body.lines())
        #expect(text.length == body.lines().reduce(0) { $0 + $1.length + 1 })
    }

    @Test func readsAddresses() {
        #expect(BodyLink.read("gumyo.net/a?b=1") == "https://gumyo.net/a?b=1")
        #expect(BodyLink.read("https://memo.gumyo.net/app/p/abc") == "/app/p/abc")
        #expect(BodyLink.read("mailto:a@b.co") == "mailto:a@b.co")
        #expect(BodyLink.read("javascript:alert(1)") == nil)
        #expect(BodyLink.read("hello") == nil)
    }

    @Test func opensNoOtherProgram() {
        for address in ["https://gumyo.net/a", "http://gumyo.net", "HTTPS://gumyo.net", "mailto:a@b.co", "tel:0212345678"] {
            #expect(BodyLink.isOpened(URL(string: address)!), "\(address)")
        }
        for address in ["file:///Applications/Calculator.app", "shortcuts://run-shortcut?name=a", "javascript:alert(1)", "data:text/html,a", "x-apple.systempreferences:", "ssh://a.b", "https://", "/app/p/abc"] {
            #expect(!BodyLink.isOpened(URL(string: address)!), "\(address)")
        }
    }

    @Test func tellsWhatWasTyped() {
        #expect(TextDifference(from: "가나", to: "가나") == nil)
        let typed = TextDifference(from: "가ㄴ", to: "가나")
        #expect(typed?.at == 1 && typed?.removed == 1 && typed?.added == "나")
        let doubled = TextDifference(from: "aa", to: "aaa", caret: 1)
        #expect(doubled?.at == 0 && doubled?.removed == 0 && doubled?.added == "a")
        let face = TextDifference(from: "😀", to: "😁")
        #expect(face?.at == 0 && face?.removed == 2 && face?.added == "😁")
    }

    @Test func readsLineRules() {
        #expect(LineRule.find("## ", in: .paragraph)?.rule == .heading(2))
        #expect(LineRule.find("1. ", in: .paragraph)?.rule == .list("orderedList"))
        #expect(LineRule.find("[x] ", in: .paragraph)?.rule == .task(isChecked: true))
        #expect(LineRule.find("- ", in: .code) == nil)
        #expect(LineRule.find("text ", in: .paragraph) == nil)
    }

    @Test func readsMarkRules() {
        #expect(MarkRule.find("이건 **굵게**") == MarkRule(kind: "bold", at: 3, length: 6, sign: 2))
        #expect(MarkRule.find("이건 **굵게*") == nil)
        #expect(MarkRule.find("`code`") == MarkRule(kind: "code", at: 0, length: 6, sign: 1))
        #expect(MarkRule.find("snake_case_") == nil)
        #expect(MarkRule.find("* *") == nil)
    }
}

@Suite struct BodyUnitTests {
    private func makeText() throws -> BodyText {
        let body = try Body.open(updates: [])
        func text(_ words: String) -> JSON { ["type": "paragraph", "content": [["type": "text", "text": .string(words)]]] }
        let blocks: JSON = [
            text("a"),
            ["type": "bulletList", "content": [
                ["type": "listItem", "content": [text("b"), ["type": "bulletList", "content": [["type": "listItem", "content": [text("c")]]]]]],
                ["type": "listItem", "content": [text("d")]],
            ]],
            ["type": "blockquote", "content": [text("e"), text("f")]],
        ]
        let key = body.lines()[0].key
        _ = try body.exchangeBlocks(from: key, to: key, depth: 0, blocks: blocks.text)
        return BodyText(body.lines())
    }

    @Test func blocksGoWithWhatIsInThem() throws {
        let text = try makeText()
        #expect(text.lines.map(\.shown) == ["a", "b", "c", "d", "e", "f"])
        #expect(text.unit(at: 1) == BodyUnit(lines: 1..<3, depth: 0))
        #expect(text.unit(at: 2) == BodyUnit(lines: 2..<3, depth: 1))
        #expect(text.unit(at: 4) == BodyUnit(lines: 4..<5, depth: 1))
        #expect(text.neighbor(of: text.unit(at: 0), isDown: true) == BodyUnit(lines: 1..<3, depth: 0))
        #expect(text.neighbor(of: text.unit(at: 3), isDown: false) == BodyUnit(lines: 1..<3, depth: 0))
        #expect(text.neighbor(of: text.unit(at: 2), isDown: false) == nil)
        #expect(text.neighbor(of: text.unit(at: 4), isDown: false) == nil)
        #expect(text.neighbor(of: text.unit(at: 3), isDown: true) == BodyUnit(lines: 4..<6, depth: 0))
        #expect(text.group(at: 0..<3) == BodyUnit(lines: 0..<3, depth: 0))
        #expect(text.group(at: 8..<11) == BodyUnit(lines: 4..<6, depth: 1))
    }
}

@Suite struct MarkdownSignsTests {
    @Test(arguments: ["# 제목", "글\n- 하나", "1. 하나", "> 인용", "**굵게**", "`code`", "[집](https://a.b)", "| a | b |\n|---|---|", "---"]) func areFound(_ text: String) {
        #expect(MarkdownSigns.isIn(text))
    }

    @Test(arguments: ["#태그 글", "그냥 글 - 그리고", "2 * 3 * 4", "3.5 점", "a_b_c"]) func otherTextStays(_ text: String) { #expect(!MarkdownSigns.isIn(text)) }
}

@Suite struct CursorQueryTests {
    @Test(arguments: [
        ("/", CursorQuery.Kind.block, "", 1), ("앞 /표", .block, "표", 2), ("#", .tag, "", 1), ("글 #할일/집", .tag, "할일/집", 5),
        ("[[부엌 고", .page, "부엌 고", 6), ("글[[", .page, "", 2), (">>", .page, "", 2), ("글 @내일", .person, "내일", 3), ("@김 민", .person, "김 민", 4),
    ]) func aSignOpensChoices(_ typed: String, _ kind: CursorQuery.Kind, _ text: String, _ length: Int) {
        #expect(CursorQuery.read(typed, isParagraph: true) == CursorQuery(kind, text, length: length))
    }

    @Test(arguments: ["글/표", "/표 를", "a#b", "글>>", "메일@집", "[[끝]]", String(repeating: "가", count: 200) + "/"]) func otherLettersStay(_ typed: String) {
        #expect(CursorQuery.read(typed, isParagraph: true) == nil)
    }

    @Test func onlyAParagraphTakesBlocks() {
        #expect(CursorQuery.read("/표", isParagraph: false) == nil)
        #expect(CursorQuery.read("#표", isParagraph: false)?.kind == .tag)
    }
}
