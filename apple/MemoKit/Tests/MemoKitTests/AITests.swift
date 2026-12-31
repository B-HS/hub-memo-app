import Foundation
import MemoCore
import Testing

@testable import MemoKit

@Suite struct AITests {
    private func roundTrip(_ markdown: String) throws -> String {
        let blocks = try #require(readMarkdown(text: markdown))
        return MarkdownWriter { $0 == "abc" ? "제주 여행" : nil }.write(JSON(stored: blocks).array ?? [])
    }

    @Test(arguments: [
        "# 제목\n\n본문의 **굵은 *기운* 글**과 `코드`, [링크](https://example.com).\n",
        "- 하나\n- 둘\n  - 안쪽\n\n1. 첫째\n2. 둘째\n",
        "- [x] 끝낸 일\n- [ ] 남은 일\n",
        "> 인용\n>\n> 둘째 줄\n\n---\n\n```swift\nlet a = 1\n```\n",
        "| 이름 | 값 |\n| --- | --- |\n| 가 | 1 |\n",
        "$$\nx^2\n$$\n",
    ]) func writesWhatItReads(_ markdown: String) throws { #expect(try roundTrip(markdown) == markdown) }

    @Test func escapesSigns() {
        #expect(MarkdownWriter.escape("1. 값 * 2 snake_case #태그 # 하나") == "1\\. 값 \\* 2 snake_case \\#태그 # 하나")
        #expect(MarkdownWriter.address("https://a.b/c d") == "<https://a.b/c d>")
    }

    @Test func leavesTheAnswerOfABlockOfItsOwn() {
        let block = AIBlock(prompt: "요약", answer: "세 줄 요약 ")
        #expect(MarkdownWriter().write([block.block]) == "세 줄 요약\n")
        #expect(AIBlock(block.attributes) == block)
        #expect(AIBlock(["type": "other"]) == nil)
    }

    @Test func linksTheSourcesOfAnAnswer() {
        let sources = [AskSource(number: 1, pageId: "p", pageTitle: "장보기")]
        #expect(AnswerText.linkSources("우유 [1], 없는 것 [2], `a[1]`", sources) == "우유 [1](#memo-source-1), 없는 것 [2], `a[1]`")
        #expect(AnswerText.markdown("우유 [1]입니다.", sources, label: "출처") == "우유입니다.\n\n출처: [장보기](/app/p/p)")
    }

    @Test func readsARangeBack() {
        for range in [AskRange.all, .page("p"), .folder("f"), .tag("집")] { #expect(AskRange(scope: range.scope) == range) }
        #expect(AskRange(scope: ["pageIds": ["a", "b"]]) == nil)
    }

    @Test func readsCorrectedLines() {
        let check = LineCheck([.init(blockId: "a", text: "맞춤뻡"), .init(blockId: "b", text: "좋은 줄"), .init(blockId: "c", text: "  ")])
        #expect(check.messages.last?.content == "[1] 맞춤뻡\n[2] 좋은 줄")
        #expect(check.read("[1] 맞춤법\n[2] 좋은 줄\n[9] 없음\nOK") == [.init(blockId: "a", before: "맞춤뻡", after: "맞춤법")])
    }

    @Test func takesOnlyAddressesOfThisComputer() {
        #expect(LocalModel.read(address: " http://localhost:11434/v1 ") == "http://localhost:11434")
        #expect(LocalModel.read(address: "https://localhost") == nil)
        #expect(LocalModel.read(address: "http://example.com") == nil)
    }
}
