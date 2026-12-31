import Foundation
import Testing

@testable import MemoKit

@Suite struct PageTests {
    private func queued(_ operation: MemoOperation) -> QueuedOperation {
        QueuedOperation(order: 1, changedAt: "2026-12-31T00:00:00.000Z", operation: operation)
    }

    private var pages: PageMap {
        var notes = makePage("notes", kind: .folder)
        notes.systemName = "notes"
        return Dictionary([notes, makePage("f", kind: .folder), makePage("g", kind: .folder, in: "f"), makePage("m", in: "g")].map { ($0.id, $0) }) { $1 }
    }

    @Test func trashTakesWhatIsBelowAlongAndRestoreBringsItBack() {
        var pages = pages
        pages.apply(queued(.trashPage(id: "g")))
        #expect(pages["m"]?.trashRootId == "g" && pages["f"]?.trashedAt == nil)
        #expect(pages.list(.trash).map(\.id) == ["g"])
        pages.apply(queued(.trashPage(id: "f")))
        pages.apply(queued(.restorePage(id: "g")))
        #expect(pages["g"]?.parentId == "notes" && pages["m"]?.trashedAt == nil)
    }

    @Test func archiveIsAWholeBranch() {
        var pages = pages
        pages.apply(queued(.archivePage(id: "f")))
        #expect(pages.list(.archive).map(\.id) == ["f"] && pages.list(.all).isEmpty)
        pages.apply(queued(.unarchivePage(id: "f")))
        #expect(pages.list(.all).map(\.id) == ["m"])
    }

    @Test func foldersDoNotGoIntoThemselves() throws {
        let (folder, inner) = (try #require(pages["f"]), try #require(pages["m"]))
        #expect(!pages.canMove(folder, into: "g") && pages.canMove(folder, into: "notes") && pages.canMove(inner, into: "f"))
        #expect(!pages.canMove(try #require(pages["notes"]), into: "f"))
    }

    @Test(arguments: [(nil, nil), ("V", nil), (nil, "V"), ("V", "W"), ("a", "b"), ("Vz", "W")] as [(String?, String?)])
    func positionsGoBetween(last: String?, next: String?) {
        let position = Position.between(last, next)
        if let last { #expect(last.precedes(position)) }
        if let next { #expect(position.precedes(next)) }
    }

    @Test func pagesKeepWhatTheAppDoesNotKnow() throws {
        let source = try JSON(
            text: #"{"id":"a","kind":"page","position":"V","title":"T","icon":{"type":"new","x":1},"style":{"font":"mono","later":true},"filter":null,"createdAt":"2026-01-01T00:00:00.000Z","updatedAt":"2026-01-01T00:00:00.000Z","seq":4}"#)
        let page: MemoPage = try #require(source.read())
        let again: MemoPage = try #require(try JSON(encoding: page).read())
        #expect(again == page && page.icon == nil && page.iconSource["x"].int == 1 && page.style?.raw["later"].bool == true)
    }

    @Test func searchFindsConditionsInWords() {
        let today = "2026-12-31"
        let parsed = ParsedSearch("지난 7일 동안 고친 회의 사진이 있는 #일", today: today)
        #expect(parsed.words == "회의")
        #expect(parsed.phrases.map(\.condition) == [.within(.editedAt, .last(7, .day)), .attachment([.image]), .tag(.all, ["일"])])
        #expect(ParsedSearch("written yesterday plan", today: today).phrases.map(\.condition) == [.on(.createdAt, "2026-12-30")])
        #expect(ParsedSearch("오늘 할 일", today: today).phrases.isEmpty)
        #expect(ParsedSearch("고정한 것", today: today, keptTexts: ["고정한"]).words == "고정한 것")
    }

    @Test func listsAreGroupedByDate() {
        var pages = [makePage("a"), makePage("b"), makePage("c"), makePage("d"), makePage("e")]
        for (index, day) in ["2026-12-31", "2026-12-30", "2026-12-26", "2026-11-02", "2025-05-05"].enumerated() { pages[index].updatedAt = "\(day)T03:00:00.000Z" }
        pages[2].isPinned = true
        let sections = pages.sorted(by: MemoSort(.editedAt), name: \.title)
            .grouped(today: "2026-12-31", order: ListOrder(sort: MemoSort(.editedAt), isGrouped: true))
        #expect(sections.map(\.key) == [.pinned, .today, .yesterday, .monthOf("2026-11"), .year("2025")])
    }

    @Test func eventsComeInPieces() {
        var parser = EventParser()
        #expect(parser.read(Data("event: chan".utf8)).isEmpty)
        #expect(parser.read(Data("ged\ndata: {\"seq\":4}\n\n: beat\n\nevent: bye\ndata:\n\n".utf8)).map(\.name) == ["changed", "bye"])
        #expect(LiveEvent(name: "changed", data: "{\"seq\":4}") == .changed(seq: 4))
    }

    @Test func messagesAreRead() {
        let words = Words(.ko)
        #expect(words("allMemos").isEmpty == false)
    }
}
