import Foundation
import Testing

@testable import MemoKit

private let mina = MemoPerson(id: "u1", name: "이민아", image: nil)
private let minaPark = MemoPerson(id: "u2", name: "이민아 [개발]", image: nil)

struct CommentTextTests {
    @Test func namesBecomeLinksAndBack() {
        let written = CommentText.encode("@이민아 [개발] 님과 @이민아, 메일은 a@b.c", [mina, minaPark])
        #expect(written == "[@이민아 \\[개발\\]](/app/u/u2) 님과 [@이민아](/app/u/u1), 메일은 a@b.c")
        let read = CommentText.decode(written)
        #expect(read.text == "@이민아 [개발] 님과 @이민아, 메일은 a@b.c")
        #expect(read.people.map(\.id) == ["u2", "u1"])
    }

    @Test func filesStandBelowTheWords() {
        let files = [CommentText.File(id: "f1", name: "견적 [1].pdf"), CommentText.File(id: "f2", name: "사진.jpg")]
        let written = CommentText.join("봐 주세요", files)
        #expect(written == "봐 주세요\n\n[견적 \\[1\\].pdf](/app/f/f1)\n[사진.jpg](/app/f/f2)")
        let read = CommentText.splitFiles(written)
        #expect(read.text == "봐 주세요")
        #expect(read.files == files)
    }

    @Test func aNameIsLookedForAsItIsTyped() {
        #expect(CommentText.query(in: "안녕 @이민") == "이민")
        #expect(CommentText.query(in: "a@b") == nil)
        #expect(CommentText.people([MemoPerson(id: "3", name: "박이민", image: nil), mina], like: "이민").map(\.id) == ["u1", "3"])
    }
}

struct PublicationTests {
    @Test func anAddressHasOneForm() {
        #expect(Publication.slug(from: "My  Trip_2027") == "my-trip-2027")
        #expect(Publication.isSlug("my-trip"))
        #expect(!Publication.isSlug("my--trip") && !Publication.isSlug("ab"))
    }

    @Test func itEndsWithItsLastDay() {
        var publication = Publication()
        publication.lastDay = "2027-01-31"
        #expect(publication.lastDay == "2027-01-31")
        #expect(!publication.hasEnded(at: Day.start("2027-01-31")!.addingTimeInterval(86_000)))
        #expect(publication.hasEnded(at: Day.start("2027-02-01")!))
        #expect(publication.request["slug"].isNull && publication.request["audience"].string == "anyone")
    }

    @Test func aMemoShowsThroughWhatIsAboveIt() {
        var folder = makePage("folder", "폴더")
        folder.kind = .folder
        var page = makePage("page", "메모")
        page.parentId = "folder"
        let pages: PageMap = ["folder": folder, "page": page]
        var above = Publication(raw: Publication().raw.merging(["pageId": "folder", "slug": "all"]))
        #expect(pages.publication(of: page, in: [above])?.slug == "all")
        above.includesChildren = false
        #expect(pages.publication(of: page, in: [above]) == nil)
        #expect(above.embedCode(title: "A \"B\"").contains("title=\"A &quot;B&quot;\""))
    }
}
