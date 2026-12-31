import MemoCore
import MemoKit
import SwiftUI
import Testing

@testable import Memo

/// Types into the text view of the app itself, as a keyboard does.
@MainActor final class EditorTests {
    private var typist: Typist!

    private func open(_ lines: [(kind: String, text: String)] = []) async throws -> Typist {
        let typist = try await Typist(lines)
        self.typist = typist
        return typist
    }

    @Test func lettersReachTheCore() async throws {
        let typist = try await open()
        typist.type("오늘 할 일")
        #expect(typist.lines == ["paragraph 오늘 할 일"])
        #expect(typist.isTrue)
    }

    @Test func aSignMakesAHeading() async throws {
        let typist = try await open()
        typist.type("## 남은 일")
        #expect(typist.lines == ["heading 남은 일"])
        typist.pressReturn()
        typist.type("다음")
        #expect(typist.lines == ["heading 남은 일", "paragraph 다음"])
        #expect(typist.isTrue)
    }

    @Test func listsGoOnAndEnd() async throws {
        let typist = try await open()
        typist.type("- 우유")
        typist.pressReturn()
        typist.type("달걀")
        #expect(typist.editor.state.list == "bulletList")
        typist.pressReturn()
        typist.pressReturn()
        typist.type("끝")
        #expect(typist.lines == ["paragraph 우유", "paragraph 달걀", "paragraph 끝"])
        #expect(typist.editor.state.list == nil)
        #expect(typist.isTrue)
    }

    @Test func aCharacterThatIsPutTogetherIsWrittenOnce() async throws {
        let typist = try await open([("paragraph", "앞 뒤")])
        typist.put(at: 2)
        for part in ["ㅎ", "하", "한"] { typist.compose(part) }
        #expect(typist.lines == ["paragraph 앞 뒤"])
        typist.finishComposing()
        #expect(typist.lines == ["paragraph 앞 한뒤"])
        for part in ["ㄱ", "그", "글"] { typist.compose(part) }
        typist.finishComposing()
        #expect(typist.lines == ["paragraph 앞 한글뒤"])
        #expect(typist.isTrue)
    }

    @Test func backspaceJoinsLines() async throws {
        let typist = try await open([("paragraph", "하나"), ("paragraph", "둘")])
        typist.put(at: 3)
        typist.pressBackspace()
        #expect(typist.lines == ["paragraph 하나둘"])
        typist.pressBackspace()
        #expect(typist.lines == ["paragraph 하둘"])
        #expect(typist.isTrue)
    }

    @Test func marksFollowTheirSigns() async throws {
        let typist = try await open()
        typist.type("**굵게** 보통")
        #expect(typist.lines == ["paragraph 굵게 보통"])
        let runs = typist.editor.text.lines[0].runs
        #expect(runs.first?.text == "굵게")
        #expect(runs.first?.marks.map(\.kind) == ["bold"])
        #expect(runs.last?.marks.isEmpty == true)
        #expect(typist.isTrue)
    }

    @Test func aChoiceOverLinesIsReplaced() async throws {
        let typist = try await open([("paragraph", "하나"), ("bulletList", "둘"), ("paragraph", "셋")])
        typist.put(at: 1, length: 5)
        typist.type("x")
        #expect(typist.lines == ["paragraph 하x"])
        #expect(typist.isTrue)
    }

    @Test func undoTakesBack() async throws {
        let typist = try await open([("paragraph", "그대로")])
        typist.put(at: 3)
        typist.type(" 더")
        typist.editor.undo()
        #expect(typist.lines == ["paragraph 그대로"])
        typist.editor.redo()
        #expect(typist.lines == ["paragraph 그대로 더"])
        #expect(typist.isTrue)
    }

    @Test func aBoxIsTicked() async throws {
        let typist = try await open([("taskList", "우유"), ("taskList", "달걀")])
        let second = typist.editor.text.start(of: 1)
        #expect(typist.editor.isMarker(at: 8, line: typist.editor.text.index(at: second)))
        #expect(typist.editor.press(at: 8, line: 1))
        #expect(typist.editor.text.lines.map(\.isChecked) == [false, true])
        #expect(typist.isTrue)
    }

    @Test func everyLineIsDrawnOnce() async throws {
        let typist = try await open((0..<30).map { ("paragraph", "줄 \($0)") })
        #expect(typist.drawnLines == 30)
    }
}

/// One text view in a window, and the keys that are pressed in it.
@MainActor private final class Typist {
    let editor: BodyEditor
    let view: MemoTextView
    #if os(macOS)
        private let window: NSWindow
        private let page: PageView
    #else
        private let window: UIWindow
    #endif
    private let store: MemoStore

    init(_ lines: [(kind: String, text: String)]) async throws {
        let hub = MemoryHub()
        let page = MemoPage(id: "test", position: "V", title: "시험", createdAt: "2026-12-30T00:00:00.000Z")
        await hub.put(page, Sample.makeBody(lines))
        store = MemoStore(userId: "test", sample: hub, folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        await store.start()
        let body = store.openBody("test")
        for _ in 0..<200 where body.status != .ready { try await Task.sleep(for: .milliseconds(10)) }
        try #require(body.status == .ready)

        editor = BodyEditor(body: body, styler: LineStyler(font: .standard, scale: 1, placeholder: "", noticeText: "") { _ in nil })
        let frame = CGRect(x: 0, y: 0, width: 700, height: 900)
        #if os(macOS)
            self.page = PageView(editor: editor)
            view = self.page.text
            window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let scroll = NSScrollView(frame: frame)
            scroll.documentView = self.page
            self.page.watch(scroll)
            window.contentView = scroll
            scroll.layoutSubtreeIfNeeded()
        #else
            view = MemoTextView(editor: editor)
            view.frame = frame
            window = UIWindow(frame: frame)
            window.addSubview(view)
            window.isHidden = false
        #endif
        editor.view = view
        editor.showEverything()
        view.takeFocus()
        put(at: editor.text.end)
    }

    /// The lines as the core has them.
    var lines: [String] { editor.core.lines().map { "\($0.kind) \($0.shown)" } }

    /// Whether the view shows the same letters as the core.
    var isTrue: Bool { view.letters.string == editor.core.lines().map { $0.shown + "\n" }.joined() }

    var drawnLines: Int {
        guard let layout = view.textLayoutManager else { return 0 }
        layout.ensureLayout(for: layout.documentRange)
        var count = 0
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location) { fragment in
            if fragment is LineFragment { count += 1 }
            return true
        }
        return count
    }

    func put(at place: Int, length: Int = 0) { view.chosen = NSRange(location: place, length: length) }
    func type(_ text: String) { for letter in text { insert(String(letter)) } }
    func pressReturn() { insert("\n") }

    #if os(macOS)
        private static let none = NSRange(location: NSNotFound, length: 0)
        private func insert(_ text: String) {
            if text == "\n" { view.insertNewline(nil) } else { view.insertText(text, replacementRange: Self.none) }
        }
        func pressBackspace() { view.deleteBackward(nil) }
        func compose(_ text: String) {
            view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0), replacementRange: Self.none)
        }
    #else
        private func insert(_ text: String) { view.insertText(text) }
        func pressBackspace() { view.deleteBackward() }
        func compose(_ text: String) { view.setMarkedText(text, selectedRange: NSRange(location: text.utf16.count, length: 0)) }
    #endif
    func finishComposing() { view.unmarkText() }
}
