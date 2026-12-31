import Foundation
import Testing

@testable import MemoKit

@Suite struct LibraryTests {
    private var pages: PageMap {
        var first = makePage("a", "가을 준비", in: "f")
        first.tags = ["집"]
        first.updatedAt = "2026-12-01T00:00:00.000Z"
        var second = makePage("b", "나중에")
        second.updatedAt = "2026-12-02T00:00:00.000Z"
        var row = makePage("r", "한 줄", in: "d")
        row.sourceId = "s"
        let all = [first, second, row, makePage("f", "폴더", kind: .folder), makePage("d", "표", kind: .database)]
        return Dictionary(all.map { ($0.id, $0) }) { $1 }
    }

    private func ids(_ library: Library) -> [String] { pages.list(library) { $0.title }.map(\.id) }

    @Test func rowsOfDatabasesStayOut() {
        #expect(Set(ids(Library())) == ["a", "b", "f", "d"])
        #expect(ids(Library(kind: .page)) == ["b", "a"])
    }

    @Test func wordsAreLookedForInNamesAndTags() {
        #expect(ids(Library(words: "집")) == ["a"] && ids(Library(words: " 나중 ")) == ["b"])
    }

    @Test func aSecondPressOnAColumnTurnsItAround() {
        let byTitle = Library(kind: .page).sorted(by: .title)
        #expect(ids(byTitle) == ["a", "b"] && ids(byTitle.sorted(by: .title)) == ["b", "a"])
        #expect(!byTitle.sorted(by: .title).sorted(by: .title).isReversed)
    }

    @Test func aTagIsTakenInShutOutAndLetGo() {
        let first = TagsView().pressing("집")
        #expect(first.names == ["집"])
        let second = first.pressing("집")
        #expect(second.names.isEmpty && second.excluded == ["집"])
        #expect(second.pressing("집") == TagsView())
    }

    @Test func onlyTheOneInChargeLooksOverAMemoAgain() {
        var pages = pages
        pages["a"]?.verification = PageVerification(until: "2026-12-20", by: "me", at: nil)
        pages["b"]?.verification = PageVerification(until: "2026-12-20", by: "me", at: nil)
        pages["b"]?.ownerId = "somebody"
        #expect(pages.overdueChecks(of: "me", on: "2026-12-21").map(\.id) == ["a"])
        #expect(pages.overdueChecks(of: "me", on: "2026-12-20").isEmpty)
    }

    @Test func aSearchAsksForWhatWasTyped() {
        let body = HubClient.searchBody("장보기", [.pinned(true)], MemoSort(.title))
        #expect(body["text"] == "장보기" && body["filter"]["conditions"].array?.count == 1 && body["sorts"].array?.count == 1)
        #expect(HubClient.searchBody("", [], nil)["filter"].isNull)
    }
}
