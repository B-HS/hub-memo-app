import Foundation
import Testing

@testable import MemoKit

/// The notes in the fixture are made up. Apple Notes of macOS 27.2 has written them, by way of `docs/utils/notes-fixture.m`.
@Suite struct AppleNotesTests {
    private let root = Bundle.module.resourceURL!.appending(path: "Fixtures/AppleNotes", directoryHint: .isDirectory)
    private let folder = makeFolder()

    private func open(_ root: URL? = nil, known: Set<String> = []) throws -> NotesLibrary {
        try NotesLibrary.open(root ?? self.root, userId: "u", notesName: "메모") { known.contains($0) }
    }

    private func run(_ library: NotesLibrary, _ hub: TransferHub, only folderIds: Set<String>? = nil) async throws -> ImportProgress {
        let all = Set(library.folders.map(\.id))
        let job = try library.pack(folderIds ?? all, into: folder.appending(path: UUID().uuidString), name: "Apple 메모") { _ in nil }
        let runner = ImportRunner(job, api: hub, knowledge: .plain, patience: Patience(delays: []), folder: folder.appending(path: "unpacked")) { _ in }
        return try await runner.run().progress
    }

    @Test func foldersAreCountedWithoutTheTrash() throws {
        let library = try open()
        defer { library.close() }
        #expect(library.folders.map { "\($0.depth) \($0.name)" } == ["0 iCloud", "1 메모", "1 여행/출장", "2 일본", "0 나의 Mac", "1 메모"])
        #expect(library.folders.map(\.count) == [0, 1, 1, 1, 0, 1])
        #expect(library.folders.map(\.lockedCount) == [0, 1, 0, 0, 0, 0])
        #expect(library.folders.map(\.distantCount) == [0, 0, 1, 0, 0, 0])
        #expect(library.folders[3].missingFileCount == 1 && library.folders[3].size > 0)
    }

    @Test func textsKeepTheirShape() async throws {
        let library = try open()
        defer { library.close() }
        let hub = TransferHub()
        _ = try await run(library, hub)
        let page = try #require(await hub.page(titled: "모든 모양 😀"))
        let second = try #require(await hub.page(titled: "교토")?["id"].string)
        #expect(
            page["markdown"].string == """
                보통 **굵게** *기울임* <u>밑줄</u> ~~취소선~~ <mark>형광</mark> [링크](https://example.com/a?b=c)

                ## 머리

                ### 작은 머리

                - 점
                  - 안쪽 줄
                - 다시 점

                3. 셋부터
                4. 넷

                - [x] 한 일
                - [ ] 할 일

                > 인용 첫 줄
                >
                > 인용 둘째 줄

                ```
                let a = 1

                let b = 2
                ```

                한 문단의\\
                두 줄

                ---

                태그 #여행 사람 @가나 메모 [교토](/app/p/\(second))

                | 이름 | 값 |
                | --- | --- |
                |  |  |
                | **사과** | 1\\|2 |

                끝
                """)
        #expect(page["createdAt"] == "2020-09-14T12:26:40.000Z" && page["updatedAt"] == "2020-09-15T12:26:40.000Z")
    }

    @Test func aListThatBeginsANoteStaysAList() async throws {
        let library = try open()
        defer { library.close() }
        let hub = TransferHub()
        _ = try await run(library, hub)
        #expect(await hub.page(titled: "우유")?["markdown"] == "- [x] 우유\n- [ ] 빵")
    }

    @Test func filesComeAlongAndTheTimesStay() async throws {
        let library = try open()
        defer { library.close() }
        let hub = TransferHub()
        let progress = try await run(library, hub)
        #expect(await hub.files.values.map(\.name).sorted() == ["Drawing.png", "둘째 장.png", "새로운 녹음.m4a", "영수증.pdf", "은각사.png", "쪽.html", "첫 장.png", "표.pdf"])
        let page = try #require(await hub.page(titled: "교토"))
        let markdown = try #require(page["markdown"].string)
        let order = ["사진", "![](/app/f/", "다음", "표.pdf", "쪽.html", "[교토 여행](https://example.com/kyoto", "영수증.pdf", "새로운 녹음.m4a", "받지 않은 것.jpg", "문단 [머리](/app/p/"]
        var rest = markdown[...]
        for part in order {
            let place = try #require(rest.range(of: part), "\(part) is missing in \(rest)")
            rest = rest[place.upperBound...]
        }
        #expect(markdown.components(separatedBy: "![](/app/f/").count == 5)
        #expect(try await hub.kinds(of: "교토").filter { ["pdf", "file", "audio"].contains($0) }.count == 4)
        #expect(page["updatedAt"] == "2020-09-17T12:26:40.000Z")
        #expect(
            Set(progress.left) == [
                ImportLeft("iCloud/메모/비밀", .locked), ImportLeft("iCloud/여행 출장/아직 iCloud 에만", .notHere), ImportLeft("iCloud/여행 출장/일본/교토/받지 않은 것.jpg", .fileNotHere),
            ])
    }

    @Test func foldersStayAroundTheNotes() async throws {
        let library = try open()
        defer { library.close() }
        let hub = TransferHub()
        _ = try await run(library, hub)
        func path(_ title: String, _ kind: String) async -> [String] {
            var names: [String] = []
            var page = await hub.pages.values.first { $0["title"].string == title && $0["kind"].string == kind }
            while let id = page?["parentId"].string {
                page = await hub.pages[id]
                names.append(page?["title"].string ?? "")
            }
            return names
        }
        #expect(await path("교토", "page") == ["일본", "여행/출장", "iCloud", "Apple 메모"])
        // A note of the same name as the folder beside it takes nothing into itself.
        #expect(await path("일본", "page") == ["여행/출장", "iCloud", "Apple 메모"])
        #expect(await hub.pages.values.contains { ["버린 것", "지우는 중", "비밀"].contains($0["title"].string ?? "") } == false)
    }

    @Test func anotherTimeOnlyBringsWhatIsNew() async throws {
        let hub = TransferHub()
        let first = try open()
        defer { first.close() }
        let own = try #require(first.folders.last?.id)
        _ = try await run(first, hub, only: [own])
        let before = await hub.pages
        #expect(before.count == 4)

        let second = try open(known: Set(before.keys))
        defer { second.close() }
        #expect(second.folders.last?.count == 0 && second.folders.last?.knownCount == 1)
        let progress = try await run(second, hub)
        #expect(progress.importedCount == 3)
        for (id, page) in before { #expect(await hub.pages[id] == page) }

        let third = try open(known: Set(await hub.pages.keys))
        defer { third.close() }
        #expect(third.folders.allSatisfy { $0.count == 0 })
        #expect(try await run(third, hub).importedCount == 0)
    }

    @Test func nothingChangesInTheFolderOfAppleNotes() async throws {
        func state() throws -> [String: Data] {
            let all = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
            return Dictionary(uniqueKeysWithValues: try all.filter { !$0.hasDirectoryPath }.map { ($0.path, try Data(contentsOf: $0)) })
        }
        let before = try state()
        let library = try open()
        _ = try await run(library, TransferHub())
        library.close()
        #expect(try state() == before)
    }

    @Test func whatIsNotInTheDatabaseYetIsReadAsWell() throws {
        try FileManager.default.copyItem(at: root, to: folder)
        let database = try SQLite(path: folder.appending(path: "NoteStore.sqlite").path)
        defer { database.close() }
        try database.run("UPDATE ZICCLOUDSYNCINGOBJECT SET ZISPASSWORDPROTECTED = 0 WHERE ZTITLE1 = '비밀'")
        #expect(FileManager.default.fileExists(atPath: folder.appending(path: "NoteStore.sqlite-wal").path))
        let library = try open(folder)
        defer { library.close() }
        #expect(library.folders[1].count == 2 && library.folders[1].lockedCount == 0)
    }

    @Test @MainActor func goesOnAfterTheAppWasClosed() async throws {
        let (hub, place) = (TransferHub(), makeFolder())
        await hub.fail(1)
        let library = try open()
        let first = ImportRoom(api: hub, knowledge: .plain, patience: Patience(delays: []), folder: place) {}
        try await first.begin(library, Set(library.folders.map(\.id)), name: "Apple 메모") { _ in nil }
        library.close()
        try await wait { first.status == .waiting }
        let second = ImportRoom(api: hub, knowledge: .plain, patience: Patience(delays: []), folder: place) {}
        #expect(second.restore())
        second.resume()
        try await wait { second.status == .done }
        #expect(second.importedCount == 4 && second.left.count == 3)
        #expect(await hub.page(titled: "교토") != nil)
    }

    @Test func linesFindTheirPlace() {
        func line(_ kind: NotesText.Kind, _ letters: String, _ indent: Int = 0, link: String? = nil, attachment: String? = nil) -> NotesText.Line {
            let style = NotesText.Style(kind: kind, indent: indent)
            let mark = attachment.map { NotesText.Attachment(id: $0, type: $0) }
            return NotesText.Line(style: style, parts: [NotesText.Part(letters: letters, style: style, link: link, attachment: mark)])
        }
        let blocks = NotesBlocks { mark in
            mark.id == "tag" ? .inline([["type": "tag", "attrs": ["name": "집"]]]) : .blocks([["type": "image", "attrs": ["url": "a.png"]]])
        } memo: { $0 == "applenotes:note/1" ? "/app/p/1" : nil }
        func write(_ lines: [NotesText.Line]) -> String { MarkdownWriter().write(blocks.write(lines[...])) }
        // A list can begin further inside than it goes on.
        #expect(write([line(.dashes, "가", 1), line(.dashes, "나"), line(.numbers, "다", 2), line(.numbers, "라", 1)]) == "- 가\n\n- 나\n  1. 다\n  1. 라\n")
        #expect(write([line(.bullets, "가"), line(.bullets, ""), line(.bullets, "나")]) == "- 가\n- 나\n")
        #expect(write([line(.code, "a"), line(.code, "", attachment: "picture"), line(.code, "b")]) == "```\na\n```\n\n![](a.png)\n\n```\nb\n```\n")
        #expect(write([line(.body, "안", link: "applenotes:note/1"), line(.body, "밖", link: "applenotes:note/2"), line(.body, "틀", link: "javascript:x")]) == "[안](/app/p/1)\n\n밖\n\n틀\n")
        // Letters that touch a tag would become a part of it.
        var tagged = line(.body, "가")
        tagged.parts += [line(.body, "", attachment: "tag").parts[0], NotesText.Part(letters: "은 \u{2028}"), NotesText.Part(letters: "# 1. *별*")]
        #expect(write([tagged]) == "가 #집 은 \\\n\\# 1. \\*별\\*\n")
    }

    @Test func aFolderOfSomethingElseIsRefused() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(!NotesLibrary.isLibrary(folder))
        try Data("x".utf8).write(to: folder.appending(path: "NoteStore.sqlite"))
        #expect(throws: (any Error).self) { try open(folder) }
    }
}
