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

    @Test func sumsAreAnswered() async throws {
        let typist = try await open()
        typist.type("값 = 4")
        typist.pressReturn()
        typist.type("값 * 3 =")
        #expect(typist.editor.hint?.result == "12")
        typist.pressReturn()
        #expect(typist.lines == ["paragraph 값 = 4", "paragraph 값 * 3 = 12", "paragraph "])
        typist.put(at: 5)
        #expect(typist.editor.hint?.number?.text == "4")
        typist.type("0")
        #expect(typist.lines == ["paragraph 값 = 40", "paragraph 값 * 3 = 120", "paragraph "])
        #expect(typist.isTrue)
    }

    @Test func wordsAreFoundAndReplaced() async throws {
        let typist = try await open([("paragraph", "Tea and tea"), ("paragraph", "coffee, TEA")])
        let finder = Finder(typist.editor)
        typist.editor.finder = finder
        finder.look(for: "tea")
        #expect(finder.matches.count == 3)
        finder.look(isCaseSensitive: true)
        #expect(finder.matches.count == 1)
        finder.look(isCaseSensitive: false)
        finder.replace("milk")
        #expect(typist.lines == ["paragraph Tea and milk", "paragraph coffee, TEA"])
        #expect(finder.replaceAll("water") == 2)
        #expect(typist.lines == ["paragraph water and milk", "paragraph coffee, water"])
        typist.editor.undo()
        #expect(typist.lines == ["paragraph Tea and milk", "paragraph coffee, TEA"])
        #expect(typist.isTrue)
    }

    @Test func dollarsMakeAFormula() async throws {
        let typist = try await open()
        typist.type("넓이는 $$x^2$$")
        #expect(typist.editor.text.lines[0].runs.last?.isFormula == true)
        #expect(typist.isTrue)
    }

    @Test func formulasAndDiagramsAreDrawn() async throws {
        let formula = try await ArtRoom.shared.draw(.formula("\\frac{a}{b}", isBlock: false, size: 14, isDark: false))
        #expect(formula.size.width > 5 && formula.size.width < 60)
        #expect(formula.depth > 0)
        let diagram = try await ArtRoom.shared.draw(.diagram("flowchart LR\n  A --> B", isDark: true))
        #expect(diagram.size.width > 60)
        await #expect(throws: (any Error).self) { try await ArtRoom.shared.draw(.diagram("flowchart LR\n  A --", isDark: true)) }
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
        let press = try #require(typist.editor.pressMarker(at: 8, of: 700, line: typist.editor.text.index(at: second)))
        press()
        #expect(typist.editor.text.lines.map(\.isChecked) == [false, true])
        #expect(typist.isTrue)
    }

    @Test func aCellIsWrittenIn() async throws {
        let body = Sample.makeBody([("paragraph", "앞"), ("paragraph", "뒤")])
        _ = try body.insertBlock(key: body.lines()[0].key, block: TableShape.empty(rows: 2, columns: 2).text)
        let typist = try await Typist(body: body)
        self.typist = typist
        let table = typist.editor.block(typist.editor.text.lines[1].key)
        #expect(table.parts.count == 4)
        try await typist.settle()
        let cell = try #require(table.editor(of: table.parts[2]))
        let view = try #require(cell.view as? MemoTextView)
        #expect(view.window != nil)
        #expect(cell.height > 10)
        cell.insert("칸")
        #expect(table.table.rows == 2)
        #expect(TableShape(table.content).paragraphs[1]["content"].array?.first?["text"].string == "칸")
        table.exchange(TableShape(table.content).inserting(.row, at: 2))
        #expect(table.parts.count == 6)
        #expect(typist.isTrue)
    }

    @Test func blocksMoveAndAreCopied() async throws {
        let typist = try await open([("paragraph", "가"), ("paragraph", "나"), ("paragraph", "다")])
        typist.put(at: 3)
        typist.editor.moveGroup(isDown: false)
        #expect(typist.lines == ["paragraph 나", "paragraph 가", "paragraph 다"])
        #expect(typist.view.chosen.location == 1)
        typist.editor.duplicateGroup()
        #expect(typist.lines == ["paragraph 나", "paragraph 나", "paragraph 가", "paragraph 다"])
        typist.editor.undo()
        #expect(typist.lines.count == 3)
        #expect(typist.isTrue)
    }

    @Test func aSlashOpensTheBlocks() async throws {
        let typist = try await open([("paragraph", "앞")])
        typist.put(at: 1)
        typist.pressReturn()
        typist.view.takeFocus()
        typist.type("/3단")
        #expect(typist.editor.query == CursorQuery(.block, "3단", length: 3))
        let command = try #require(BlockCommand.find("3단", isWithinShared: false, isAdmin: true).first)
        typist.editor.answerQuery { command.run(typist.editor) }
        #expect(typist.editor.text.lines[1].kind == "columnList")
        #expect(typist.editor.block(typist.editor.text.lines[1].key).parts.count == 3)
        typist.editor.undo()
        #expect(typist.lines == ["paragraph 앞", "paragraph /3단"])
        #expect(typist.isTrue)
    }

    @Test func lettersGetTheirLook() async throws {
        let typist = try await open([("paragraph", "하나 둘")])
        typist.put(at: 0, length: 2)
        typist.editor.setLetters("color", "red")
        typist.editor.setLetters("fontSize", "24px")
        typist.editor.setLine("textAlign", "center")
        #expect(typist.editor.state.style.ink == .red)
        #expect(typist.editor.state.style.size == "24px")
        #expect(typist.editor.state.style.align == "center")
        typist.editor.clearStyle()
        #expect(typist.editor.state.style == TextStyle())
        #expect(typist.isTrue)
    }

    @Test func aTagIsMadeOfItsWord() async throws {
        let typist = try await open()
        typist.type("집 #할일 끝")
        #expect(typist.editor.core.tags() == ["할일"])
        #expect(typist.isTrue)
    }

    @Test func whatIsFoldedTakesNoRoom() async throws {
        let typist = try await open([("heading2", "가"), ("paragraph", "나"), ("heading2", "다")])
        let whole = typist.textHeight
        typist.editor.toggleFold(typist.editor.text.lines[0].key)
        #expect(typist.textHeight < whole - 20)
        typist.put(at: 1)
        typist.put(at: 2)
        #expect(typist.editor.text.index(at: typist.view.chosen.location) == 2)
        typist.editor.toggleFold(typist.editor.text.lines[0].key)
        #expect(typist.textHeight == whole)
    }

    @Test func everyLineIsDrawnOnce() async throws {
        let typist = try await open((0..<30).map { ("paragraph", "줄 \($0)") })
        #expect(typist.drawnLines == 30)
    }

    #if os(iOS)
        /// The text of a cell begins where its view does.
        /// The letters in a block stand where its own text begins, and not above it.
        @Test func aCellStandsAtItsTop() async throws {
            let body = Sample.makeBody([("paragraph", "표")])
            let key = try #require(body.lines().first?.key)
            let table = "[\(body.blocks(from: key, to: key, depth: 0).dropFirst().dropLast()), {\"type\":\"syncedBlock\",\"attrs\":{\"id\":\"s\"},\"content\":[{\"type\":\"paragraph\",\"content\":[{\"type\":\"text\",\"text\":\"글\"}]}]}]"
            _ = try body.exchangeBlocks(from: key, to: key, depth: 0, blocks: table)
            let typist = try await Typist(body: body)
            self.typist = typist
            try await typist.settle()
            let part = try #require(typist.view.firstPart)
            let window = try #require(part.window)
            let place = part.convert(part.bounds, to: window)
            let picture = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
            let rows = picture.darkRows(in: place.insetBy(dx: 0, dy: -12))
            let tree = part.value(forKey: "recursiveDescription") as? String ?? ""
            #expect(
                rows.first.map { Double($0) >= place.minY + 3 } == true && rows.last.map { Double($0) <= place.maxY } == true,
                "\(rows.first ?? -1)...\(rows.last ?? -1) in \(place), \(part.contentOffset) \(part.adjustedContentInset) \(part.safeAreaInsets) \(part.layer.bounds)\n\(tree)")
        }
    #endif
}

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

    convenience init(_ lines: [(kind: String, text: String)]) async throws { try await self.init(body: Sample.makeBody(lines)) }

    init(body: Body) async throws {
        let hub = MemoryHub()
        let page = MemoPage(id: "test", position: "V", title: "시험", createdAt: "2026-12-30T00:00:00.000Z")
        await hub.put(page, body)
        store = MemoStore(userId: "test", sample: hub, folder: FileManager.default.temporaryDirectory.appending(path: UUID().uuidString))
        await store.start()
        let body = store.openBody("test")
        for _ in 0..<200 where body.status != .ready { try await Task.sleep(for: .milliseconds(10)) }
        try #require(body.status == .ready)

        editor = BodyEditor(body: body, styler: LineStyler())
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
        var values = EnvironmentValues()
        values.words = Words(.ko)
        values[MemoStore.self] = store
        values[Navigator.self] = Navigator()
        values[Toasts.self] = Toasts()
        values[Floating.self] = Floating()
        view.slots.surroundings.values = values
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

    var textHeight: Double {
        guard let layout = view.textLayoutManager else { return 0 }
        layout.ensureLayout(for: layout.documentRange)
        return Double(layout.usageBoundsForTextContainer.height)
    }

    /// Lets the views of blocks come into the window and find out how high they are.
    func settle() async throws {
        for _ in 0..<10 {
            view.placeBlocks()
            #if os(macOS)
                window.contentView?.layoutSubtreeIfNeeded()
            #else
                window.layoutIfNeeded()
            #endif
            try await Task.sleep(for: .milliseconds(30))
        }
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

#if os(iOS)
    extension UIView {
        /// The first text of a block inside of this one.
        fileprivate var firstPart: MemoTextView? {
            for view in subviews { if let found = view as? MemoTextView ?? view.firstPart { return found } }
            return nil
        }
    }

    extension UIImage {
        /// The rows that have letters, in points.
        fileprivate func darkRows(in rect: CGRect) -> [Int] {
            let (width, height) = (Int(size.width), Int(size.height))
            var pixels = [UInt8](repeating: 255, count: width * height)
            pixels.withUnsafeMutableBytes { bytes in
                guard let image = cgImage,
                    let context = CGContext(
                        data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                        bitmapInfo: CGImageAlphaInfo.none.rawValue)
                else { return }
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            let columns = max(0, Int(rect.minX) + 2)..<min(width, Int(rect.maxX) - 2)
            return (max(0, Int(rect.minY))..<min(height, Int(rect.maxY))).filter { row in columns.contains { pixels[row * width + $0] < 110 } }
        }
    }
#endif
