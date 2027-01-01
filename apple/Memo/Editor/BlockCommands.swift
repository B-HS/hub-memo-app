import MemoKit
import SwiftUI

/// What has to be chosen or made before it can stand in the text.
enum InsertKind: String, CaseIterable, Identifiable {
    case ai, childPage, image, file, drawing, scan, recording, meeting, database, button, articleQuote, bookmark

    var id: String { rawValue }

    var icon: IconName {
        switch self {
        case .ai: .wandSparkles
        case .childPage: .filePlus
        case .image: .image
        case .file: .paperclip
        case .drawing: .pencil
        case .scan: .scanLine
        case .recording: .mic
        case .meeting: .users
        case .database: .database
        case .button: .circlePlay
        case .articleQuote: .bookmark
        case .bookmark: .link2
        }
    }

    var keywords: [String] {
        switch self {
        case .ai: ["ai", "인공지능", "써줘", "번역", "요약", "write", "translate", "summarize", "翻訳", "要約"]
        case .childPage: ["하위메모", "하위페이지", "새메모", "page", "subpage", "memo", "下位のメモ"]
        case .image: ["사진", "그림", "영상", "image", "photo", "picture", "video", "写真", "動画"]
        case .file: ["파일", "첨부", "file", "attachment", "pdf", "ファイル"]
        case .drawing: ["그리기", "손그림", "drawing", "sketch", "手書き"]
        case .scan: ["스캔", "문서스캔", "카메라", "scan", "camera", "document", "スキャン"]
        case .recording: ["녹음", "소리", "마이크", "record", "audio", "voice", "録音"]
        case .meeting: ["회의록", "회의", "미팅", "meeting", "minutes", "議事録", "会議"]
        case .database: ["데이터베이스", "database", "linkedview", "データベース"]
        case .button: ["버튼", "단추", "button", "ボタン"]
        case .articleQuote:
            [
                "내북마크", "북마크인용", "인용", "기사", "trend", "mybookmarks", "quotebookmark", "article", "マイブックマーク", "ブックマークから引用", "記事",
            ]
        case .bookmark: ["북마크", "bookmark", "webpage", "ブックマーク"]
        }
    }

    /// These belong to the memo itself, and not to a part of it that other memos show.
    var isOfWholeMemo: Bool { [.childPage, .database, .button].contains(self) }
}

/// A block that the user can choose by its name.
struct BlockCommand: Identifiable {
    let id: String
    let icon: IconName
    /// What makes the same block when it is typed at the beginning of a line.
    var mark = ""
    var isText = false
    var isOfWholeMemo = false
    /// Whatever has to do with places is for administrators only.
    var isForAdmin = false
    /// Names in every language, so that `/표` and `/table` find the same whatever the language of the screen is.
    let keywords: [String]
    let run: (BodyEditor) -> Void

    static let all: [BlockCommand] = texts + inserts + InsertKind.allCases.map { kind in
        BlockCommand(id: kind.rawValue, icon: kind.icon, isOfWholeMemo: kind.isOfWholeMemo, keywords: kind.keywords) { $0.root.insertRequest = kind }
    }

    private static func text(_ id: String, _ icon: IconName, _ mark: String, _ keywords: [String], _ run: @escaping (BodyEditor) -> Void) -> BlockCommand {
        BlockCommand(id: id, icon: icon, mark: mark, isText: true, keywords: keywords, run: run)
    }

    private static let texts: [BlockCommand] = [
        text("paragraph", .type, "", ["본문", "text", "body", "本文"]) { $0.become("paragraph") },
        text("heading1", .heading1, "#", ["머리말", "제목1", "heading", "h1", "見出し"]) { $0.become("heading", level: 1) },
        text("heading2", .heading2, "##", ["부머리말", "제목2", "subheading", "h2", "小見出し"]) { $0.become("heading", level: 2) },
        text("heading3", .heading3, "###", ["작은머리말", "제목3", "smallheading", "h3", "小さい見出し"]) { $0.become("heading", level: 3) },
        text("heading4", .heading4, "####", ["더작은머리말", "제목4", "smallestheading", "h4", "最小の見出し"]) { $0.become("heading", level: 4) },
        text("taskList", .listChecks, "[]", ["체크리스트", "할일", "checklist", "todo", "チェックリスト"]) { $0.becomeItem(of: "taskList") },
        text("bulletList", .list, "-", ["목록", "글머리표", "list", "bullet", "リスト", "箇条書き"]) { $0.becomeItem(of: "bulletList") },
        text("orderedList", .listOrdered, "1.", ["번호목록", "numberedlist", "orderedlist", "番号リスト"]) { $0.becomeItem(of: "orderedList") },
        text("details", .chevronRight, ">", ["접는글", "토글", "toggle", "折りたたみ"]) {
            $0.become("paragraph")
            $0.wrap("details")
        },
        text("blockquote", .quote, "\"", ["인용", "quote", "引用"]) {
            $0.become("paragraph")
            $0.wrap("blockquote")
        },
        text("codeBlock", .code, "```", ["코드", "code", "コード"]) { $0.become("codeBlock") },
        text("callout", .lightbulb, "", ["콜아웃", "강조", "callout", "コールアウト"]) {
            $0.wrapBlock { ["type": "callout", "attrs": ["id": .string(newId)], "content": .array($0)] }
        },
    ]

    private static var newId: String { UUID().uuidString.lowercased() }

    private static let inserts: [BlockCommand] =
        [
            BlockCommand(id: "table", icon: .table2, keywords: ["표", "table", "表"]) {
                $0.insertBlocks([TableShape.empty(rows: 3, columns: 3)], startsInside: true)
            },
            BlockCommand(id: "divider", icon: .minus, mark: "---", keywords: ["구분선", "divider", "line", "区切り線"]) {
                $0.insertBlocks([["type": "horizontalRule"]])
            },
            BlockCommand(
                id: "date", icon: .calendarDays, keywords: ["날짜", "오늘", "리마인더", "date", "today", "reminder", "日付", "今日", "リマインダー"]
            ) { $0.insertAtom(["type": "dateMention", "attrs": ["from": .string(Day.today)]]) },
            BlockCommand(
                id: "syncedBlock", icon: .repeat2, isOfWholeMemo: true, keywords: ["동기화블록", "같은내용", "synced", "sync", "同期ブロック"]
            ) { $0.wrapBlock { ["type": "syncedBlock", "attrs": ["id": .string(newId)], "content": .array($0)] } },
        ]
        + zip(2...5, [IconName.columns2, .columns3, .columns4, .columns4]).map { count, icon in
            BlockCommand(id: "columns\(count)", icon: icon, keywords: ["\(count)단", "단\(count)", "\(count)columns", "columns\(count)", "\(count)段"]) {
                $0.wrapBlock { blocks in
                    let empty: JSON = ["type": "column", "content": .array([BodyEditor.emptyLine])]
                    let first: JSON = ["type": "column", "content": .array(blocks)]
                    return ["type": "columnList", "content": .array([first] + Array(repeating: empty, count: count - 1))]
                }
            }
        } + [
            BlockCommand(id: "tabs", icon: .panelTop, keywords: ["탭", "tabs", "タブ"]) {
                $0.wrapBlock { blocks in
                    let tabs = [blocks, [BodyEditor.emptyLine]].map { content -> JSON in
                        ["type": "tab", "attrs": ["id": .string(newId)], "content": .array(content)]
                    }
                    return ["type": "tabList", "attrs": ["id": .string(newId)], "content": .array(tabs)]
                }
            },
            BlockCommand(id: "tableOfContents", icon: .listTree, keywords: ["목차", "tableofcontents", "toc", "目次"]) {
                $0.insertBlocks([["type": "tableOfContents"]])
            },
            BlockCommand(id: "breadcrumb", icon: .route, keywords: ["경로", "breadcrumb", "path", "パンくず"]) {
                $0.insertBlocks([["type": "breadcrumb"]])
            },
            BlockCommand(id: "blockMath", icon: .squareFunction, keywords: ["수식", "공식", "math", "equation", "latex", "数式"]) {
                $0.insertNew(["type": "blockMath", "attrs": ["latex": ""]])
            },
            BlockCommand(
                id: "inlineMath", icon: .pi, mark: "$$x$$", keywords: ["줄안수식", "수식줄안", "inlinemath", "inlineequation", "行内数式", "数式行内"]
            ) { $0.insertFormula() },
            BlockCommand(id: "graph", icon: .chartSpline, keywords: ["그래프", "함수", "graph", "plot", "function", "グラフ"]) {
                $0.insertBlocks([
                    ["type": "codeBlock", "attrs": ["language": .string(CodeLanguage.graph)], "content": [["type": "text", "text": "a = 1\ny = a * x^2"]]]
                ])
            },
            BlockCommand(
                id: "embed", icon: .appWindow, keywords: ["임베드", "유튜브", "embed", "youtube", "vimeo", "figma", "spotify", "codepen", "埋め込み"]
            ) { $0.insertNew(["type": "embed", "attrs": [:]]) },
            BlockCommand(id: "aiBlock", icon: .sparkles, keywords: ["ai블록", "자동", "aiblock", "prompt", "AIブロック"]) { $0.insertBlocks([AIBlock().block]) },
            BlockCommand(id: "map", icon: .mapPin, isForAdmin: true, keywords: ["지도", "장소", "map", "place", "地図"]) {
                $0.insertNew(["type": "map", "attrs": [:]])
            },
        ]

    static func run(_ id: String, in editor: BodyEditor) { all.first { $0.id == id }?.run(editor) }

    /// The commands whose name begins with or contains the text, those that begin with it first.
    static func find(_ text: String, isWithinShared: Bool, isAdmin: Bool) -> [BlockCommand] {
        let query = text.lowercased()
        let commands = all.filter { (!isWithinShared || !$0.isOfWholeMemo) && (isAdmin || !$0.isForAdmin) }
        let begins = commands.filter { $0.keywords.contains { $0.lowercased().hasPrefix(query) } }
        let known = Set(begins.map(\.id))
        return begins + commands.filter { !known.contains($0.id) && $0.keywords.contains { $0.lowercased().contains(query) } }
    }
}

extension BodyEditor {
    /// Puts in a block that asks for its content by itself.
    func insertNew(_ block: JSON) { insertBlocks([block])?.isNew = true }

    /// Makes the lines of the choice text of a kind, in no list.
    func become(_ kind: String, level: Int = 0) {
        if state.isInItem { leaveList() }
        setKind(kind, level: level)
    }

    func becomeItem(of list: String) {
        if state.kind != "paragraph" { setKind("paragraph") }
        if state.list != list { toggleList(list) }
    }

    private func leaveList() { if let list = state.list { toggleList(list) } }

    /// Whether this is a part of a block that other memos show too.
    var isWithinShared: Bool {
        var editor: BodyEditor? = self
        while let current = editor {
            if current.block?.kind == "syncedBlock" { return true }
            editor = current.block?.editor
        }
        return false
    }
}
