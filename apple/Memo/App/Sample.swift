import MemoCore
import MemoKit
import PDFKit
import SwiftUI

/// Memos that belong to nobody, for pictures and tests of the app. They are only in builds for development, behind the argument `-sample YES`.
enum Sample {
    #if DEBUG
        /// The tests run inside the app as well, and must not come near the memos of the user of that Mac.
        static let isAsked = UserDefaults.standard.bool(forKey: "sample") || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

        /// `-open <address>` names the first screen.
        static let route = isAsked ? UserDefaults.standard.string(forKey: "open").flatMap(MemoRoute.init(address:)) : nil

        /// `-beside trip` and `-over trip` open a memo beside or over the first screen.
        static var peek: Peek? {
            guard isAsked else { return nil }
            let defaults = UserDefaults.standard
            return defaults.string(forKey: "beside").map { Peek(pageId: $0, place: .side) } ?? defaults.string(forKey: "over").map { Peek(pageId: $0, place: .middle) }
        }

        /// `-dialog search` opens the search over the first screen.
        static var dialog: DialogRequest? {
            guard isAsked, let name = UserDefaults.standard.string(forKey: "dialog") else { return nil }
            switch name {
            case "search": return .search
            case "smart":
                return .smartFolder(
                    nil, draft: SmartFolderDraft(name: "이번 주 집안일", filter: MemoFilter([.tag(.any, ["집"]), .within(.editedAt, .last(7, .day))])))
            case "quick": return .quickNote(QuickNote(text: "현관 전구 60W 하나"))
            case "share", "publish": return pages.first { $0.0.id == SampleTalk.pageId }.map { .share($0.0, name == "share" ? .people : .web) }
            case "icon": return pages.first { $0.0.id == "book" }.map { .pageIcon($0.0) }
            case "import": return .importMemos
            case "export": return .export(nil)
            default: return SampleWork.dialog(name, pages.map(\.0))
            }
        }
        /// `-present <id>` shows a memo to others.
        static var presented: MemoPage? {
            guard isAsked, let id = UserDefaults.standard.string(forKey: "present") else { return nil }
            return pages.first { $0.0.id == id }?.0
        }

        /// `-notes <folder>` reads the notes of a folder as if they were those of Apple Notes, when the import is open.
        static let appleNotes = isAsked ? UserDefaults.standard.string(forKey: "notes").map { URL(filePath: $0, directoryHint: .isDirectory) } : nil

        /// A photo of a receipt that lies aslant on a table, when the scanner is opened with `-insert scan`.
        static var paper: CGImage? {
            guard isAsked else { return nil }
            return DrawingInk.render(width: 900, height: 1200, isOpaque: true) { context in
                context.setFillColor(CGColor(srgbRed: 0.42, green: 0.33, blue: 0.27, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 900, height: 1200))
                context.translateBy(x: 210, y: 140)
                context.rotate(by: 0.09)
                context.setFillColor(CGColor(srgbRed: 0.9, green: 0.88, blue: 0.82, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 540, height: 880))
                context.setFillColor(CGColor(gray: 0.2, alpha: 1))
                context.fill(CGRect(x: 60, y: 70, width: 260, height: 34))
                for line in 0..<14 { context.fill(CGRect(x: 60, y: 170 + line * 44, width: line % 4 == 3 ? 220 : 400, height: 12)) }
                context.fill(CGRect(x: 320, y: 790, width: 160, height: 26))
            }
        }

        /// `-find <words>` opens the search in the memo.
        static let words = isAsked ? UserDefaults.standard.string(forKey: "find") : nil

        /// `-authors YES` colors an earlier version by who has written it.
        static let showsAuthors = isAsked && UserDefaults.standard.bool(forKey: "authors")

        /// `-look YES` opens what a memo can look like.
        static let showsLook = isAsked && UserDefaults.standard.bool(forKey: "look")
        /// `-create YES` opens what the button of a phone offers.
        static let isCreating = isAsked && UserDefaults.standard.bool(forKey: "create")
        /// `-choose YES` chooses the first two memos of a list.
        static let isChoosing = isAsked && UserDefaults.standard.bool(forKey: "choose")
        /// `-login YES` shows the screen of somebody who is not signed in.
        static let isSignedOut = isAsked && UserDefaults.standard.bool(forKey: "login")

        static func makeModel() -> AppModel {
            let defaults = UserDefaults(suiteName: "sample") ?? .standard
            defaults.removePersistentDomain(forName: "sample")
            for key in [DeviceKey.theme, DeviceKey.language] { defaults.set(UserDefaults.standard.string(forKey: key), forKey: key) }
            defaults.set(["work", "home"], forKey: DeviceKey.openFolders)
            return AppModel(session: makeSession(defaults), defaults: defaults)
        }

        private static weak var session: MemoSession?

        static func makeSession(_ defaults: UserDefaults) -> MemoSession {
            let hub = MemoryHub()
            SampleHub.thumbnail = SampleFiles.thumbnail
            let account = Account(id: "sample", name: "김메모", email: "memo@example.com", role: "admin")
            let folder = FileManager.default.temporaryDirectory.appending(path: "sample-\(UUID().uuidString)")
            let session = MemoSession(
                account: account, hub: SampleHub.makeClient(), store: MemoStore(userId: account.id, sample: hub, folder: folder),
                defaults: defaults)
            self.session = session
            let pages = pages
            let talked = pages.first { $0.0.id == SampleTalk.pageId }?.1
            if let talked { SampleHub.added = SampleTalk.answers(talked).merging(SampleWork.answers) { $1 } }
            Task {
                if let talked { await hub.put(company: SampleTalk.company(talked)) }
                for (id, info, content) in SampleFiles.make() { await hub.put(id, info, content: content) }
                for (page, body) in pages {
                    if let body { await hub.put(page, body) } else { await hub.put(page) }
                }
                for row in SampleDatabase.rows(makeRow) { await hub.put(row, makeBody(row.id == "row-books" ? [("taskList!", "소설"), ("taskList", "요리책"), ("taskList", "사진첩")] : [("paragraph", "")])) }
                await hub.put(SampleDatabase.structure)
                for (version, body) in versions { await hub.put(version, body, of: "trip") }
                await hub.put(MemoActivity(kind: .renamed, userName: "김메모", at: moment(daysAgo: 0, hour: 6)), of: "trip")
                await session.store.start()
            }
            return session
        }

        /// `-insert drawing` opens what is put in by that name, and `-type /` writes letters at the end of the memo.
        static func act(on editor: BodyEditor) async {
            guard isAsked else { return }
            let defaults = UserDefaults.standard
            try? await Task.sleep(for: .seconds(1))
            if let kind = defaults.string(forKey: "insert").flatMap(InsertKind.init) { editor.insertRequest = kind }
            if let letters = defaults.string(forKey: "type") {
                editor.choose(editor.text.end..<editor.text.end)
                editor.view?.takeFocus()
                editor.insert(letters)
            }
        }

        #if os(macOS)
            /// `-picture <file>` writes what the window shows into a file and quits. `-size 1280x820` gives the window a size.
            static func takePicture() async {
                guard isAsked, let path = UserDefaults.standard.string(forKey: "picture") else { return }
                try? await Task.sleep(for: .seconds(2))
                guard let window = NSApplication.shared.windows.first(where: \.isVisible) else { exit(1) }
                let size = UserDefaults.standard.string(forKey: "size")?.split(separator: "x").compactMap { Double($0) } ?? []
                if size.count == 2 { window.setFrame(CGRect(x: 0, y: 0, width: size[0], height: size[1]), display: true) }
                try? await Task.sleep(for: .seconds(2))
                if let sheet = UserDefaults.standard.string(forKey: "sheet").flatMap(Int.init), let paper = await drawSheet(sheet) {
                    try? paper.write(to: URL(filePath: path))
                    exit(0)
                }
                guard let view = window.contentView?.superview, let picture = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
                view.cacheDisplay(in: view.bounds, to: picture)
                try? picture.representation(using: .png, properties: [:])?.write(to: URL(filePath: path))
                exit(0)
            }
        #endif

        #if os(macOS)
            /// `-sheet 1` takes a picture of a sheet of the printed memo instead of the window.
            private static func drawSheet(_ number: Int) async -> Data? {
                guard let store = session?.store, case .page(let place)? = route, let page = store.pages[place.pageId] else { return nil }
                let body = store.openBody(page.id)
                let words = Words(.ko)
                let styler = LineStyler.of(page, scale: 1, store: store, words: words, isDark: false)
                var values = EnvironmentValues()
                values.words = words
                let session = session
                values[MemoStore.self] = store
                values[MemoSession.self] = session
                values[Navigator.self] = Navigator()
                values[Toasts.self] = Toasts()
                values[Floating.self] = Floating()
                let data = await PagePrinter().draw(body, titled: words.name(of: page), styler: styler, values: values)
                guard let sheet = PDFDocument(data: data)?.page(at: number - 1) else { return nil }
                let size = sheet.bounds(for: .mediaBox).size
                let image = NSImage(size: size, flipped: false) { frame in
                    NSColor.white.setFill()
                    frame.fill()
                    guard let context = NSGraphicsContext.current?.cgContext else { return false }
                    sheet.draw(with: .mediaBox, to: context)
                    return true
                }
                guard let picture = NSBitmapImageRep(
                    bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                    hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
                else { return nil }
                picture.size = size
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
                image.draw(in: CGRect(origin: .zero, size: size))
                NSGraphicsContext.restoreGraphicsState()
                return picture.representation(using: .png, properties: [:])
            }
        #endif

        // MARK: - The memos

        private static func moment(daysAgo: Double, hour: Double = 0) -> String {
            Date.now.addingTimeInterval(-(daysAgo * 24 + hour) * 3600).formatted(.iso8601.year().month().day().time(includingFractionalSeconds: true))
        }

        private static func page(
            _ id: String, _ title: String, _ kind: PageKind = .page, in parentId: String? = nil, at position: String, daysAgo: Double = 0, hour: Double = 0,
            symbol: String? = nil, color: OptionColor? = nil, change: (inout MemoPage) -> Void = { _ in }
        ) -> MemoPage {
            var page = MemoPage(id: id, kind: kind, parentId: parentId, position: position, title: title, createdAt: moment(daysAgo: daysAgo + 3))
            page.updatedAt = moment(daysAgo: daysAgo, hour: hour)
            page.icon = symbol.map { .symbol(name: $0, color: color) }
            change(&page)
            return page
        }

        private static func makeRow(_ id: String, _ title: String, _ position: String, _ values: [String: JSON]) -> MemoPage {
            page(id, title, in: SampleDatabase.id, at: position, daysAgo: 1) { ($0.sourceId, $0.values) = (SampleDatabase.rowSourceId, values) }
        }

        private static var pages: [(MemoPage, Body?)] {
            [
                (page(SampleDatabase.id, "이사 준비", .database, in: "home", at: "n", symbol: "table-2"), nil),
                (page("move-memo", "이사 메모", in: "home", at: "o", daysAgo: 1), makeBlocks(SampleDatabase.blocks)),
                (page("work", "회사", .folder, at: "V", symbol: "briefcase", color: .blue), nil),
                (page("meetings", "회의", .folder, in: "work", at: "V"), nil),
                (page("home", "집", .folder, at: "k", symbol: "house", color: .orange), nil),
                (page("read", "읽을거리", .folder, at: "s", symbol: "book", color: .green), nil),
                (page("release", "가을 업데이트 준비", in: "work", at: "V", hour: 0.4) { ($0.isPinned, $0.tags, $0.isShared) = (true, ["업데이트", "할 일"], true) }, release),
                (page("blocks", "부엌 고치기", in: "home", at: "g", daysAgo: 12), blocks),
                (page("garden", "베란다 텃밭", in: "home", at: "h", daysAgo: 3) { $0.tags = ["텃밭", "주말"] }, garden),
                (page("study", "물리 공부", in: "read", at: "k", daysAgo: 5), study),
                (page("weekly", "주간 회의", in: "meetings", at: "V", hour: 2), makeBody([("heading2", "오늘 정한 것"), ("bulletList", "검색 결과를 두 줄로 보여 준다"), ("bulletList", "다음 회의는 목요일 오후 3시")])),
                (page("trip", "제주 여행", in: "home", at: "V", hour: 5) { ($0.favoritePosition, $0.tags) = ("V", ["여행", "할 일"]) }, makeBody([("paragraph", "비행기는 금요일 오전 9시 20분."), ("taskList!", "숙소 예약"), ("taskList", "렌터카 예약"), ("taskList", "우산 챙기기")])),
                (page("groceries", "장보기", in: "home", at: "k", daysAgo: 1) { $0.tags = ["할 일", "주말"] }, makeBody([("taskList", "우유"), ("taskList", "달걀 한 판"), ("taskList!", "대파")])),
                (page("coffee", "원두 기록", in: "home", at: "s", daysAgo: 2), makeBody([("paragraph", "에티오피아 예가체프, 15g에 물 240g. 2분 40초. 산미가 또렷하고 끝이 깔끔하다.")])),
                (page("book", "책에서 옮긴 문장", in: "read", at: "V", daysAgo: 4) {
                    $0.icon = .emoji("📖")
                    $0.cover = .file(id: "photo", offset: 0.6)
                    $0.style = PageStyle(raw: ["font": "serif", "paper": "lines"])
                    $0.ownerId = "sample"
                    $0.verification = PageVerification(until: Day.adding(20, to: Day.today), by: "sample", at: nil)
                }, makeBody([("heading2", "1장"), ("quote", "천천히 읽을수록 오래 남는다."), ("paragraph", "이 문장 때문에 아침마다 열 쪽씩만 읽기로 했다."), ("heading2", "2장"), ("quote", "좋은 질문은 오래 들고 다녀도 무겁지 않다.")])),
                (page("ideas", "앱에 넣고 싶은 것", at: "z", daysAgo: 9), makeBody([("orderedList", "위젯에서 바로 체크하기"), ("orderedList", "사진 속 글자 찾기")])),
                (page("run", "달리기 계획", in: "home", at: "x", daysAgo: 34) {
                    $0.originSource = ["at": "2026-11-27T00:10:00.000Z", "latitude": 37.529, "longitude": 126.934, "name": "한강공원"]
                }, makeBody([("paragraph", "주 3회, 한 번에 5km.")])),
            ]
        }

        /// Earlier states of a memo, the first one first.
        private static var versions: [(MemoVersion, Body)] {
            func version(_ id: String, _ reason: MemoVersion.Reason, _ name: String? = nil, by user: String, _ time: String) -> MemoVersion {
                MemoVersion(id: id, reason: reason, name: name, title: "제주 여행", userName: user, createdAt: time)
            }
            let flight = ("paragraph", "비행기는 금요일 오전 9시 20분.")
            return [
                (version("first", .auto, by: "김메모", moment(daysAgo: 2)), makeBody([("paragraph", "비행기는 금요일 아침."), ("taskList", "숙소 예약")])),
                (version("second", .manual, "숙소 정하기 전", by: "이지우", moment(daysAgo: 1, hour: 3)), makeBody([flight, ("taskList", "숙소 예약"), ("taskList", "렌터카 예약")])),
                (
                    version("third", .auto, by: "김메모", moment(daysAgo: 1)),
                    makeBody([flight, ("taskList!", "숙소 예약"), ("taskList", "렌터카 예약"), ("paragraph", "첫날은 동쪽, 이튿날은 한라산.")])
                ),
            ]
        }

        private static var release: Body {
            let body = makeBody([
                ("paragraph", "10월 둘째 주에 내보낸다. 남은 일은 아래에 모으고, 정한 것은 회의 메모에 적는다."),
                ("heading2", "남은 일"),
                ("taskList!", "아이콘 새로 그리기"),
                ("taskList!", "번역 확인"),
                ("taskList", "느린 화면 세 곳 고치기"),
                ("taskList", "공지 글 쓰기"),
                ("divider", ""),
                ("heading2", "순서"),
                ("orderedList", "시험 서버에 올린다"),
                ("orderedList", "이틀 동안 직접 써 본다"),
                ("orderedList", "문제가 없으면 운영에 올린다"),
                ("quote", "작게 자주 내보내면 되돌리기도 쉽다."),
                ("heading3", "배포 명령"),
                ("codeBlock", "git switch main\ngit pull\n./deploy.sh production"),
                ("paragraph", "자세한 순서는 배포 문서에 있다."),
            ])
            let lines = body.lines()
            mark(body, lines[0].key, "10월 둘째 주", "bold")
            mark(body, lines[0].key, "남은 일은 아래에", "highlight", ["color": "yellow"])
            mark(body, lines[lines.count - 1].key, "배포 문서", "link", ["href": "https://example.com/deploy"])
            return body
        }

        private static func text(_ text: String) -> JSON { ["type": "paragraph", "content": .array(text.isEmpty ? [] : [["type": "text", "text": .string(text)]])] }

        private static func row(_ cells: [String], isHeader: Bool = false) -> JSON {
            ["type": "tableRow", "content": .array(cells.map { ["type": isHeader ? "tableHeader" : "tableCell", "content": [text($0)]] })]
        }

        /// A memo with blocks of many kinds.
        private static var blocks: Body {
            func heading(_ words: String) -> JSON {
                ["type": "heading", "attrs": ["level": 2], "content": [["type": "text", "text": .string(words)]]]
            }
            let content: [JSON] = [
                ["type": "tableOfContents"],
                ["type": "callout", "attrs": ["icon": "🔧", "background": "yellow"], "content": [text("전기 공사는 3월 둘째 주 화요일. 그날은 냉장고를 꺼 둔다.")]],
                heading("견적"),
                [
                    "type": "table",
                    "content": [
                        row(["항목", "업체", "금액", "메모"], isHeader: true), row(["싱크대", "한빛 주방", "1,850,000원", "상판은 인조 대리석, 설거지통은 하나짜리로 넓게"]),
                        row(["타일", "동네 타일", "420,000원", "흰색 무광"]), row(["조명", "직접", "96,000원", ""]),
                    ],
                ],
                heading("할 일"),
                [
                    "type": "columnList",
                    "content": [
                        ["type": "column", "content": [text("먼저"), ["type": "taskList", "content": [
                            ["type": "taskItem", "attrs": ["checked": true], "content": [text("치수 재기")]], ["type": "taskItem", "attrs": ["checked": false], "content": [text("업체 고르기")]],
                        ]]]],
                        ["type": "column", "content": [text("나중에"), ["type": "bulletList", "content": [
                            ["type": "listItem", "content": [text("커튼 바꾸기")]], ["type": "listItem", "content": [text("의자 두 개 더")]],
                        ]]]],
                    ],
                ],
                [
                    "type": "tabList",
                    "content": [
                        ["type": "tab", "attrs": ["id": "one", "title": "색"], "content": [text("문짝은 연한 회색, 손잡이는 검은색.")]],
                        ["type": "tab", "attrs": ["id": "two", "title": "치수"], "content": [text("가로 2,400mm, 깊이 600mm.")]],
                    ],
                ],
                ["type": "syncedBlock", "attrs": ["id": "paint"], "content": [text("벽은 백색, 문틀은 연한 회색 반광.")]],
                ["type": "details", "content": [["type": "detailsSummary", "content": [["type": "text", "text": "지난번 공사에서 배운 것"]]], ["type": "detailsContent", "content": [text("방수는 이틀 말린다.")]]]],
                ["type": "codeBlock", "attrs": ["language": "swift"], "content": [["type": "text", "text": "let total = prices.reduce(0, +) // 원\nprint(\"합계: \\(total)\")"]]],
                ["type": "bookmark", "attrs": ["url": "https://example.com/kitchen/lighting", "title": "부엌 조명 고르는 법", "description": "작업대 위는 밝게, 식탁 위는 따뜻하게. 색온도와 높이를 정하는 순서를 사진과 함께 설명합니다."]],
                text(""),
            ]
            return makeBlocks(content)
        }

        /// A memo with files.
        private static var garden: Body {
            makeBlocks([
                text("토마토는 창가 쪽 화분 두 개에 심었다. 물은 이틀에 한 번."),
                ["type": "paragraph", "content": [["type": "tag", "attrs": ["name": "텃밭"]], ["type": "text", "text": " "], ["type": "tag", "attrs": ["name": "주말"]]]],
                ["type": "image", "attrs": ["fileId": "photo", "width": 0.75, "caption": "4월 셋째 주, 첫 싹"]],
                ["type": "syncedBlock", "attrs": ["id": "water"], "content": [text("물 주기: 월, 수, 금, 일 아침 7시")]],
                ["type": "file", "attrs": ["fileId": "guide", "name": "토마토 기르기.pdf"]],
                ["type": "audio", "attrs": ["fileId": "sound"]],
                ["type": "drawing", "attrs": ["fileId": "plan", "sourceFileId": "planSource", "width": 1000, "height": 420]],
                ["type": "syncedBlock", "attrs": ["id": "copy", "sourcePageId": "blocks", "sourceBlockId": "paint"]],
                text(""),
            ])
        }

        /// A memo with formulas, a diagram, a graph, a map and a film.
        private static var study: Body {
            makeBlocks([
                [
                    "type": "paragraph",
                    "content": [
                        ["type": "text", "text": "물체의 에너지는 "], ["type": "inlineMath", "attrs": ["latex": "E = mc^2"]],
                        ["type": "text", "text": ", 진자의 주기는 "], ["type": "inlineMath", "attrs": ["latex": "T = 2\\pi\\sqrt{\\frac{l}{g}}"]],
                        ["type": "text", "text": " 이다."],
                    ],
                ],
                ["type": "blockMath", "attrs": ["latex": "\\int_{-\\infty}^{\\infty} e^{-x^2}\\,dx = \\sqrt{\\pi}"]],
                text("반지름 = 12"),
                text("반지름 ^ 2 * 3.14 = 452.16"),
                [
                    "type": "codeBlock", "attrs": ["language": "mermaid"],
                    "content": [["type": "text", "text": "flowchart LR\n  A[가설] --> B{실험}\n  B -->|맞다| C[정리]\n  B -->|틀리다| A"]],
                ],
                ["type": "codeBlock", "attrs": ["language": "graph"], "content": [["type": "text", "text": "a = 1\ny = a * x^2\ny = sin(x) * 3"]]],
                ["type": "map", "attrs": ["latitude": 37.5663, "longitude": 126.9779, "name": "서울시청"]],
                ["type": "embed", "attrs": ["url": "https://www.youtube.com/watch?v=aqz-KE-bpKQ"]],
                text(""),
            ])
        }

        private static func makeBlocks(_ content: [JSON]) -> Body {
            guard let body = try? Body.open(updates: []), let key = body.lines().first?.key else { preconditionFailure("an empty text always opens") }
            _ = try? body.exchangeBlocks(from: key, to: key, depth: 0, blocks: JSON.array(content).text)
            return body
        }

        private static func mark(_ body: Body, _ key: String, _ words: String, _ kind: String, _ attributes: JSON = [:]) {
            guard let line = body.lines().first(where: { $0.key == key }), let range = line.shown.range(of: words) else { return }
            let start = line.shown.utf16.distance(from: line.shown.startIndex, to: range.lowerBound)
            _ = body.setMark(
                from: BodyPoint(key: key, at: UInt32(start)), to: BodyPoint(key: key, at: UInt32(start + words.utf16.count)), kind: kind,
                attributes: attributes.text)
        }

        /// Makes a text of lines with a kind each. A task that ends with `!` is done.
        static func makeBody(_ lines: [(kind: String, text: String)]) -> Body {
            guard let body = try? Body.open(updates: []) else { preconditionFailure("an empty text always opens") }
            for (index, line) in lines.enumerated() {
                if index > 0 { _ = body.appendParagraph() }
                guard let key = body.lines().last?.key else { continue }
                if line.kind == "codeBlock" { _ = body.setKind(from: key, to: key, kind: "codeBlock", attributes: "{}") }
                _ = body.insertText(point: BodyPoint(key: key, at: 0), text: line.text, marks: [])
                switch line.kind {
                case "paragraph", "codeBlock": break
                case "quote": _ = body.wrap(from: key, to: key, kind: "blockquote")
                case "divider": _ = try? body.insertBlocks(key: key, depth: 0, blocks: #"[{"type":"horizontalRule"}]"#)
                case let kind where kind.hasPrefix("heading"):
                    _ = body.setKind(from: key, to: key, kind: "heading", attributes: "{\"level\":\(kind.dropFirst(7))}")
                case let kind:
                    _ = body.setList(from: key, to: key, list: kind.replacingOccurrences(of: "!", with: ""))
                    if kind.hasSuffix("!"), let item = body.lines().last?.item { _ = body.setAttributes(key: item.key, attributes: "{\"checked\":true}") }
                }
            }
            return body
        }
    #else
        static let isAsked = false
        static let route: MemoRoute? = nil
        static let dialog: DialogRequest? = nil
        static let peek: Peek? = nil
        static let presented: MemoPage? = nil
        static let words: String? = nil
        static let showsAuthors = false
        static let showsLook = false
        static let isCreating = false
        static let isChoosing = false
        static let isSignedOut = false
        static func makeModel() -> AppModel { AppModel() }
        static func act(on editor: BodyEditor) async {}
        static let paper: CGImage? = nil
    #endif
}
