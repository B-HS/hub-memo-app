import Foundation
import MemoCore
import Testing

@testable import MemoKit

private let notionId = "0123456789abcdef0123456789abcdef"

actor TransferHub: TransferAPI {
    var pages: [String: JSON] = [:]
    var order: [String] = []
    var files: [String: FileInfo] = [:]
    var bodies: [String: Data] = [:]
    var csv: [(id: String, csv: String)] = []
    var refusedTitles: Set<String> = []
    var failuresLeft = 0

    func refuse(_ title: String) { refusedTitles.insert(title) }
    func fail(_ count: Int) { failuresLeft = count }

    func importPages(_ pages: [JSON]) async throws -> Set<String> {
        if failuresLeft > 0 {
            failuresLeft -= 1
            throw HubError.network
        }
        var refused: Set<String> = []
        for page in pages {
            let id = page["id"].string!
            if refusedTitles.contains(page["title"].string ?? "") {
                refused.insert(id)
                continue
            }
            // A page that is there only gets its times.
            if let known = self.pages[id] {
                self.pages[id] = known.merging((page.object ?? [:]).filter { ["createdAt", "updatedAt"].contains($0.key) })
                continue
            }
            self.pages[id] = page
            order.append(id)
            let body = try Body.open(updates: [])
            _ = try body.insertBlocks(key: body.lines()[0].key, depth: 0, blocks: readMarkdown(text: page["markdown"].string ?? "") ?? "[]")
            bodies[id] = body.encode()
        }
        return refused
    }

    func exportPages(_ ids: [String]) async throws -> ExportedPages {
        let items = ids.prefix(1).map { id -> JSON in
            let page = makePage(id, id)
            return ["page": (try? JSON(encoding: page)) ?? .null, "markdown": "[나](/app/p/b) ![](/app/f/1)\n\n[밖](/app/p/z)\n", "fileIds": ["1"]]
        }
        return JSON.object(["items": .array(items), "remainingIds": .array(ids.dropFirst().map(JSON.string)), "missingIds": []]).read()!
    }

    func readSourceId(of databaseId: String) async throws -> String? { "s" }
    func addCsv(_ csv: String, id: String, to sourceId: String) async throws -> CsvReceipt {
        self.csv.append((id, csv))
        let count = csv.split(separator: "\n").count - 1
        return JSON.object(["source": ["id": "s", "databaseId": "d", "title": "", "properties": []], "rowCount": .number(Double(count)), "lostCount": 0]).read()!
    }
    func readCsv(of sourceId: String, _ viewId: String) async throws -> Data { Data("이름\n가".utf8) }
    func writeMarkdown(_ markdown: String, to pageId: String) async throws { pages[pageId] = ["markdown": .string(markdown)] }
    func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer {
        BodyAnswer(revision: 1, schemaVersion: 1, update: bodies[pageId]!, stateVector: Data())
    }
    func readRoom() async throws -> Int { 1_000_000 }
    func addToBody(_ pageId: String, _ update: Data) async throws -> BodyReceipt {
        pages[pageId]?["updatedAt"] = "now"
        bodies[pageId] = try mergeBodyUpdates(updates: [bodies[pageId]!, update])
        return BodyReceipt(revision: 2, seq: 2)
    }
    func readFile(_ id: String) async throws -> MemoFile {
        JSON.object(["id": .string(id), "kind": "image", "name": "사과.png", "status": "ready", "url": "x", "createdAt": "2026-12-30T00:00:00.000Z"]).read()!
    }
    func loadContent(_ address: String) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("png".utf8).write(to: url)
        return url
    }
    func sendFile(_ file: StoredFile, content: URL, onProgress: @escaping @Sendable (Int) -> Void) async throws { files[file.id] = file.info }

    func page(titled title: String) -> JSON? { pages.values.first { $0["title"].string == title } }
    func kinds(of title: String) throws -> [String] {
        let id = page(titled: title)?["id"].string ?? ""
        return try Body.open(updates: [bodies[id]!]).lines().map(\.kind)
    }
}

@Suite struct TransferTests {
    private let folder = makeFolder()

    private func chosen(_ files: [(String, String)], zipped name: String? = nil) throws -> [ChosenFile] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let name else {
            return try files.enumerated().map { index, file in
                let url = folder.appending(path: "\(index)")
                try Data(file.1.utf8).write(to: url)
                return ChosenFile(path: file.0, url: url)
            }
        }
        let url = folder.appending(path: name)
        let archive = try ArchiveWriter.create(path: url.path)
        for (path, text) in files { try archive.addData(name: path, time: ArchiveTime(Date(timeIntervalSince1970: 1_700_000_000)), data: Data(text.utf8)) }
        try archive.finish()
        return [ChosenFile(path: name, url: url)]
    }

    private func run(_ files: [ChosenFile], _ hub: TransferHub, _ progress: ImportProgress = ImportProgress()) async throws -> (ImportProgress, String?) {
        var job = ImportJob(seed: "seed", files: files, memoParentId: "notes", name: "가져온 메모")
        job.progress = progress
        let runner = ImportRunner(job, api: hub, knowledge: .plain, patience: Patience(delays: [0.01]), folder: folder.appending(path: "unpacked")) { _ in }
        return try await runner.run()
    }

    @Test func notionComesWithItsLinksFilesAndRows() async throws {
        let table = "이름,상태\n첫 줄,좋음\n둘째 줄,나쁨\n"
        let files = try chosen(
            [
                ("Export/집 \(notionId).md", "# 집\n\n[표](%ED%91%9C%20\(notionId).csv) ![사진](files/a.png)\n\n<aside>\n🍎 사과\n</aside>\n\n[영상](files/b.mp4)\n"),
                ("Export/files/a.png", "png"), ("Export/files/b.mp4", "mp4"), ("Export/files/c.txt.bin", "x"),
                ("Export/표 \(notionId).csv", table), ("Export/표 \(notionId)_all.csv", table),
                ("Export/표 \(notionId)/둘째 줄 \(notionId).md", "# 둘째 줄\n\n상태: 나쁨\n\n행의 글"),
                ("__MACOSX/x", ""),
            ], zipped: "내보낸 것.zip")
        let hub = TransferHub()
        let (progress, folderId) = try await run(files, hub)
        #expect(progress.left == [ImportLeft("files/c.txt.bin", .unusedFile)])
        #expect(await hub.pages[folderId ?? ""]?["title"] == "Export")
        let markdown = await hub.page(titled: "집")?["markdown"].string ?? ""
        #expect(markdown.contains("](/app/p/") && markdown.contains("![사진](/app/f/") && markdown.contains("> 🍎 사과"))
        #expect(await hub.files.count == 2)
        #expect(try await hub.kinds(of: "집").contains("video"))
        let piece = try #require(await hub.csv.first)
        #expect(await hub.pages[ImportId.row(piece.id, 1)]?["markdown"] == "행의 글")
    }

    @Test func aSingleTextGetsNoFolder() async throws {
        let hub = TransferHub()
        let text = "---\ntags: [집, 큰 일]\ncreated: 2026-01-02\n---\n# 제목\n글 <b>굵게</b> <img src=\"https://a.kr/b.png\" alt=\"가\">\n"
        let (progress, folderId) = try await run(try chosen([("메모.md", text)]), hub)
        #expect(folderId == nil && progress.importedCount == 1)
        let page = try #require(await hub.page(titled: "제목"))
        #expect(page["parentId"] == "notes" && page["createdAt"] == "2026-01-02T00:00:00.000Z")
        #expect(page["markdown"] == "글 굵게 ![가](https://a.kr/b.png)\n\n#집 #큰-일")
    }

    @Test func goesOnAfterTheNetworkCameBack() async throws {
        let files = try chosen([("a/b/c.txt", "글\n둘째 줄\n\n새 문단"), ("a/d.html", "<h1>쪽</h1><p>글</p>")], zipped: "a.zip")
        let hub = TransferHub()
        await hub.fail(2)
        await #expect(throws: HubError.network) { try await run(files, hub) }
        await hub.refuse("b")
        let (progress, folderId) = try await run(files, hub)
        #expect(progress.left == [ImportLeft("b", .refused)])
        #expect(await hub.page(titled: "c")?["parentId"].string == folderId)
        #expect(await hub.page(titled: "c")?["markdown"] == "글\\\n둘째 줄\n\n새 문단\n")
        #expect(await hub.page(titled: "쪽")?["markdown"] == "글\n")
    }

    @Test func evernoteNotesKeepTheirFiles() async throws {
        let data = Data("png".utf8)
        let xml = """
            <?xml version="1.0"?><en-export><note><title>장보기 &amp; 일</title><created>20260102T030405Z</created><tag>집</tag>
            <content><![CDATA[<en-note><div><en-todo checked="true"/>우유</div><en-media hash="\(ImportId.hash(data))" type="image/png"/></en-note>]]></content>
            <resource><data encoding="base64">\(data.base64EncodedString())</data><mime>image/png</mime>
            <resource-attributes><file-name>a.png</file-name></resource-attributes></resource></note></en-export>
            """
        let hub = TransferHub()
        let (progress, _) = try await run(try chosen([("노트.enex", xml)]), hub)
        #expect(progress.left.isEmpty && progress.importedCount == 2)
        let page = try #require(await hub.page(titled: "장보기 & 일"))
        #expect(page["createdAt"] == "2026-01-02T03:04:05.000Z")
        #expect(page["markdown"].string?.hasPrefix("- [x] 우유\n\n![](/app/f/") == true)
    }

    @Test func wordKeepsHeadingsListsAndTables() async throws {
        let ns = #"xmlns:w="w" xmlns:r="r""#
        let document = """
            <w:document \(ns)><w:body><w:p><w:pPr><w:pStyle w:val="T"/></w:pPr><w:r><w:t>보고서</w:t></w:r></w:p>
            <w:p><w:pPr><w:pStyle w:val="H"/></w:pPr><w:r><w:t>머리</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="0"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:rPr><w:b/></w:rPr><w:t>하나</w:t></w:r></w:p>
            <w:p><w:pPr><w:numPr><w:ilvl w:val="1"/><w:numId w:val="1"/></w:numPr></w:pPr><w:r><w:t>안쪽</w:t></w:r></w:p>
            <w:tbl><w:tr><w:tc><w:p><w:r><w:t>칸</w:t></w:r></w:p></w:tc></w:tr></w:tbl></w:body></w:document>
            """
        let styles = """
            <w:styles \(ns)><w:style w:styleId="T"><w:name w:val="Title"/></w:style><w:style w:styleId="H"><w:name w:val="heading 2"/></w:style></w:styles>
            """
        let numbering = """
            <w:numbering \(ns)><w:abstractNum w:abstractNumId="0"><w:lvl><w:numFmt w:val="decimal"/></w:lvl><w:lvl><w:numFmt w:val="bullet"/></w:lvl></w:abstractNum>
            <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num></w:numbering>
            """
        let files = try chosen([("word/document.xml", document), ("word/styles.xml", styles), ("word/numbering.xml", numbering)], zipped: "b.docx")
        let hub = TransferHub()
        _ = try await run(files, hub)
        #expect(await hub.page(titled: "보고서")?["markdown"] == "## 머리\n\n1. **하나**\n   - 안쪽\n\n| 칸 |\n| --- |\n")
    }

    @Test func pdfLinesBecomeParagraphs() {
        func line(_ text: String, _ size: Double, _ right: Double, _ bottom: Double) -> PdfLine { PdfLine(text: text, size: size, right: right, bottom: bottom) }
        let blocks = PdfText.blocks([
            [
                line("제목", 20, 100, 700), line("첫 줄이 길게 이어지고", 10, 500, 660), line("다음 줄", 10, 200, 646), line("• 하나", 10, 100, 620),
                line("• 둘", 10, 100, 606),
            ]
        ])
        #expect(MarkdownWriter().write(blocks) == "# 제목\n\n첫 줄이 길게 이어지고 다음 줄\n\n- 하나\n- 둘\n")
    }

    @Test func everythingGoesOutWithLinksThatWork() async throws {
        var pages: PageMap = [:]
        for page in [makePage("f", "폴더", kind: .folder), makePage("a", "가/나", in: "f"), makePage("b", "나", in: "f"), makePage("c", "나", in: "f")] { pages[page.id] = page }
        let plan = ExportPlan(pages, [], root: nil) { $0.title }
        #expect(plan.items.map(\.path).sorted() == ["폴더/가 나", "폴더/나", "폴더/나 2"])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: "out.zip")
        let runner = try ExportRunner(plan, as: .markdown, language: "ko", to: target, api: TransferHub()) { _ in }
        let result = try await runner.run()
        #expect(result.count == 3 && result.left.isEmpty)
        let archive = try ArchiveReader.openFile(path: target.path)
        let entries = Dictionary(uniqueKeysWithValues: try archive.entries().map { (String(decoding: $0.name, as: UTF8.self), $0.index) })
        #expect(entries["files/사과.png"] != nil && entries.count == 4)
        let text = String(decoding: try archive.read(index: try #require(entries["폴더/가 나.md"])), as: UTF8.self)
        #expect(text.contains("](\("나".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!).md)") || text.contains("](나.md)"))
        #expect(text.contains("](../files/") && text.contains("](https://memo.gumyo.net/app/p/z)"))
    }

    @MainActor @Test func anImportGoesOnAfterTheAppWasClosed() async throws {
        let hub = TransferHub()
        await hub.fail(100)
        let files = try chosen([("가.txt", "글")])
        let place = makeFolder()
        let first = ImportRoom(api: hub, knowledge: .plain, patience: Patience(delays: []), folder: place) {}
        try await first.begin(files, memoParentId: nil, name: "가져온 메모")
        try await wait { first.status == .waiting }
        #expect(first.failure == .offline)
        await hub.fail(0)
        let second = ImportRoom(api: hub, knowledge: .plain, patience: Patience(delays: []), folder: place) {}
        #expect(second.restore())
        second.resume()
        try await wait { second.status == .done }
        #expect(second.importedCount == 1 && !FileManager.default.fileExists(atPath: place.appending(path: "import").path))
        second.dismiss()
        #expect(second.status == .idle && !second.restore())
    }
}
