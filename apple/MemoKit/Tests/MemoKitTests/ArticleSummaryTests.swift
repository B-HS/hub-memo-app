import MemoKit
import Testing

@Suite struct ArticleSummaryTests {
    @Test func sentencesOfAPageAreLeft() {
        let html = "<h1>제목</h1><p>첫 <b>문장</b>입니다.</p><pre><code>let a = 1</code></pre><p>둘째 &amp; 셋째</p><table><tr><td>칸</td></tr></table>"
        #expect(ArticleSummary.make(html) == "첫 문장입니다. 둘째 & 셋째")
    }

    @Test func markdownLosesItsSigns() {
        let markdown = "# 제목\n\n**굵은** 글과 [링크](https://example.com)\n\n```\ncode\n```\n\n- 하나\n- 둘\n\n| 표 | 칸 |\n"
        #expect(ArticleSummary.make(markdown) == "굵은 글과 링크 하나 둘")
    }

    @Test func aLongOneIsCut() {
        let text = ArticleSummary.make(String(repeating: "가", count: 300))
        #expect(text?.count == 200)
        #expect(text?.last == "…")
    }

    @Test func anEmptyOneIsNothing() { #expect(ArticleSummary.make("<h2>제목</h2>") == nil) }
    @Test func whatWasEscapedTwiceIsRead() { #expect(ArticleSummary.make("&lt;p&gt;안녕&lt;/p&gt;") == "안녕") }
}
