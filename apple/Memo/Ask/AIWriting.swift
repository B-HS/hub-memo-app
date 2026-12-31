import MemoCore
import MemoKit
import SwiftUI

/// The text that an AI works on: what is chosen, or everything. The place is that of the moment when it was read.
struct WritingTarget {
    let editor: BodyEditor
    /// `nil` for the whole memo.
    let points: (from: BodyPoint, to: BodyPoint)?
    let markdown: String

    private static func read(_ editor: BodyEditor, _ points: (from: BodyPoint, to: BodyPoint), _ writer: MarkdownWriter) -> String {
        let blocks = (JSON(stored: editor.core.copy(from: points.from, to: points.to)).array ?? []).filter { AIBlock($0["attrs"]) == nil }
        return writer.write(blocks).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Everything that a memo says, as Markdown. What an AI has written for a block of its own is no material for the next answer.
    static func whole(_ editor: BodyEditor, _ writer: MarkdownWriter) -> String {
        guard !editor.text.lines.isEmpty, let points = editor.points(0..<editor.text.end) else { return "" }
        return read(editor, points, writer)
    }

    init(_ editor: BodyEditor, _ writer: MarkdownWriter) {
        self.editor = editor
        if let range = editor.view.flatMap({ Range($0.chosen) }), !range.isEmpty, let points = editor.points(range), case let markdown = Self.read(editor, points, writer), !markdown.isEmpty {
            (self.points, self.markdown) = (points, markdown)
        } else {
            (points, markdown) = (nil, Self.whole(editor.root, writer))
        }
    }

    /// Writes an answer over the chosen text. Returns `false` when the text is no longer the one that was asked about.
    func replace(with answer: String, _ writer: MarkdownWriter) -> Bool {
        guard editor.isEditable, let points, let blocks = readMarkdown(text: answer), blocks != "[]", Self.read(editor, points, writer) == markdown else { return false }
        editor.perform { try $0.paste(from: points.from, to: points.to, blocks: blocks) }
        editor.view?.takeFocus()
        return true
    }

    /// Puts an answer below the chosen text, or at the caret when it is about the whole memo.
    func insert(_ answer: String) {
        guard let blocks = readMarkdown(text: answer).flatMap({ JSON(stored: $0).array }), !blocks.isEmpty else { return }
        if let points, editor.text.lines.contains(where: { $0.key == points.to.key }) { editor.insertBelow(points.to.key, blocks) } else { editor.insertBlocks(blocks) }
    }
}

extension MemoStore {
    /// Writes texts as Markdown with the names of the memos that they lead to.
    func markdownWriter(_ words: Words) -> MarkdownWriter { MarkdownWriter { [pages] id in pages[id].map(words.name(of:)) } }
}

/// Has an AI write in a memo: with the chosen text, with the whole memo or from nothing. Nothing changes before the user has seen the answer.
struct AIWritingDialog: View {
    private enum Stage { case task(WritingTask), suggest }
    private static let maxInstruction = 2000
    private static let icons: [WritingTask: IconName] = [
        .improve: .sparkles, .proofread: .spellCheck, .shorten: .scissors, .lengthen: .rows3, .polite: .briefcase, .casual: .smile, .summarize: .alignLeft,
        .todos: .listChecks, .korean: .languages, .english: .languages, .japanese: .languages, .continue: .cornerDownRight,
    ]

    let page: MemoPage
    @State private var target: WritingTarget
    @State private var stage: Stage?
    @State private var instruction = ""
    private let writer: MarkdownWriter
    @Environment(Toasts.self) private var toasts
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    init(editor: BodyEditor, page: MemoPage, writer: MarkdownWriter) {
        (self.page, self.writer) = (page, writer)
        _target = State(initialValue: WritingTarget(editor, writer))
    }

    private var isEmpty: Bool { target.markdown.isEmpty }
    private var isChosen: Bool { target.points != nil }
    private var trimmed: String { String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxInstruction)) }

    var body: some View {
        switch stage {
        case .suggest?: AISuggestDialog(editor: target.editor, page: page)
        case .task(let task)?:
            AIAnswerDialog(
                title: task == .ask ? words("aiWrite.title") : words("aiWrite.task.\(task.rawValue)"),
                description: task == .ask ? trimmed : words(isChosen ? "aiWrite.chosen" : "aiWrite.whole"), messages: task.messages(about: target.markdown, trimmed)
            ) { text in
                let insert = AIAnswerAction(id: "insert", label: words(isChosen ? "aiWrite.insertBelow" : "aiWrite.insert")) { target.insert(text) }
                let replace = AIAnswerAction(id: "replace", label: words("aiWrite.replace")) {
                    if target.replace(with: text, writer) { return }
                    target.insert(text)
                    toasts.show(words("aiWrite.moved"))
                }
                return !isChosen ? [insert] : task.isAdded ? [replace, insert] : [insert, replace]
            }
        case nil: choices
        }
    }

    private var choices: some View {
        DialogFrame(
            words("aiWrite.title"),
            description: words(isEmpty ? "aiWrite.empty" : isChosen ? "aiWrite.chosenCount" : "aiWrite.wholeCount", ["count": .count(target.markdown.count)]), width: 576
        ) {
            if page.isLocked {
                EmptyBox(words("aiWrite.lockedTitle"), description: words("aiWrite.lockedDescription"))
            } else {
                TextArea(
                    label: words("aiWrite.instruction"), text: $instruction, placeholder: words(isEmpty ? "aiWrite.draftPlaceholder" : "aiWrite.placeholder"), lines: 2, maxLines: 6,
                    isAutoFocused: true,
                    onKey: { press in
                        guard press.key == .return, !press.modifiers.contains(.shift), !Platform.isTouched else { return .ignored }
                        submit()
                        return .handled
                    }
                )
                .overlay(alignment: .bottomTrailing) { IconButton(words("aiWrite.submit"), .arrowUp, size: .sm, action: submit).disabled(trimmed.isEmpty).padding(6) }
                .padding(16)
                if !isEmpty {
                    Hairline()
                    BoundedScroll(360) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: width == .phone ? 1 : 2), spacing: 0) {
                            ForEach(WritingTask.allCases.filter { $0 != .ask }, id: \.self) { task in
                                choice(words("aiWrite.task.\(task.rawValue)"), Self.icons[task] ?? .sparkles) { stage = .task(task) }
                            }
                            choice(words("aiWrite.suggest"), .pencilLine) { stage = .suggest }
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(words("aiWrite.tasks"))
                }
            }
        }
    }

    private func submit() { if !trimmed.isEmpty { stage = .task(.ask) } }

    private func choice(_ name: String, _ icon: IconName, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: 10) {
                    Icon(icon, size: 14).foregroundStyle(.mutedInk)
                    Text(verbatim: name).text(.xs).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .frame(height: 36)
                .background(isHovered ? .muted.faded(0.6) : Tone.clear)
                .overlay(alignment: .bottom) { Hairline() }
                .overlay(alignment: .trailing) { Hairline(isVertical: true) }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }
}

/// What can be done with an answer.
struct AIAnswerAction: Identifiable {
    let id: String
    let label: String
    var isDisabled = false
    let run: () -> Void
}

/// Says that there is no AI yet, and where one is chosen.
struct AIMissing: View {
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        EmptyBox(words("askSetupTitle"), description: words("askSetupDescription")) {
            BoxButton(words("aiConnect"), size: .sm) {
                dismiss()
                navigator.open(.settings(.ai, webhookId: nil))
            }
        }
    }
}

/// Asks as soon as it opens and shows the answer, which goes into the text only when the user says so.
struct AIAnswerDialog: View {
    let title: String
    let description: String
    let messages: [ChatMessage]
    /// Shows a finished answer in another way than as a text.
    var shown: ((String) -> AnyView)?
    /// The last one is the main one.
    let actions: (String) -> [AIAnswerAction]
    @State private var answer = AIAnswer()
    @AskTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var room: AskRoom { session.asks }
    private var isWriting: Bool { answer.status == .writing }

    var body: some View {
        DialogFrame(title, description: description, width: 576) {
            let choices = room.choices
            if !choices.isEmpty {
                FormField(words("askModel")) {
                    OptionBox(label: words("askModel"), options: choices.map { ($0.id, $0.label) }, value: room.chosen?.id ?? "") { session.chooseAI($0) }
                }
                .disabled(isWriting)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Hairline()
            }
            BoundedScroll(400) { content.frame(maxWidth: .infinity, minHeight: 144, alignment: .topLeading) }
        } footer: {
            if isWriting { BoxButton(words("askStop"), icon: .square, look: .outline, size: .sm, action: answer.stop) }
            if answer.status == .done {
                IconButton(words("aiWriteAgain"), .rotateCcw, size: .sm, action: ask)
                if shown == nil { IconButton(words("askCopy"), .copy, size: .sm) { tools.copy(answer.text) } }
                let actions = actions(answer.text)
                ForEach(actions) { action in
                    BoxButton(action.label, look: action.id == actions.last?.id ? .strong : .outline, size: .sm) {
                        action.run()
                        dismiss()
                    }
                    .disabled(action.isDisabled)
                }
            }
        }
        .task { await room.readProviders() }
        // Another model answers at once.
        .onChange(of: room.chosen?.id, initial: true) { if room.chosen != nil { ask() } }
        .onDisappear(perform: answer.stop)
    }

    private func ask() { if let choice = room.chosen { answer.ask(room, choice, messages) } }

    @ViewBuilder private var content: some View {
        if !room.hasAny, !room.isLoading { AIMissing() } else if answer.status == .failed, let error = answer.error {
            EmptyBox(words("askFailedTitle"), description: words.trouble(withAI: error)) { BoxButton(words("askAgain"), icon: .rotateCw, look: .outline, size: .sm, action: ask) }
        } else if answer.text.isEmpty || isWriting && shown != nil {
            Spinner().frame(maxWidth: .infinity, minHeight: 144).accessibilityLabel(words("askWriting"))
        } else if let shown {
            shown(answer.text)
        } else {
            MarkdownView(markdown: AnswerText.withoutPictures(answer.text), size: .answer).padding(.horizontal, 16).padding(.vertical, 12)
        }
    }
}

/// Has an AI look through the lines of a memo. What it would change is left in the memo as suggestions, to be accepted one by one.
struct AISuggestDialog: View {
    let page: MemoPage
    @State private var check: LineCheck
    @State private var refused: Set<String> = []
    @TalkTools private var talk
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    init(editor: BodyEditor, page: MemoPage) {
        self.page = page
        // A line with a link to a memo or a formula stays out, because a suggestion holds only letters.
        let chosen = editor.view.flatMap { Range($0.chosen) }.flatMap { $0.isEmpty ? nil : $0 }
        let lines = editor.text.lines.indices.filter { index in
            guard let chosen else { return true }
            let start = editor.text.start(of: index)
            return start < chosen.upperBound && start + Int(editor.text.lines[index].length) >= chosen.lowerBound
        }.map { editor.text.lines[$0] }
        _check = State(
            initialValue: LineCheck(
                lines.compactMap { line in
                    guard !line.isObject, !line.isCode, line.runs.allSatisfy({ $0.atom == nil }) else { return nil }
                    return LineCheck.Line(blockId: line.blockId, text: line.shown)
                }))
    }

    var body: some View {
        AIAnswerDialog(title: words("aiWrite.suggest"), description: words("aiWrite.suggestDescription"), messages: check.messages, shown: { AnyView(list($0)) }) { text in
            let chosen = check.read(text).filter { !refused.contains($0.id) }
            return [
                AIAnswerAction(id: "leave", label: words("aiWrite.leaveSuggestions", ["count": .count(chosen.count)]), isDisabled: chosen.isEmpty) { leave(chosen) }
            ]
        }
    }

    @ViewBuilder private func list(_ text: String) -> some View {
        let changes = check.read(text)
        if changes.isEmpty {
            Text(verbatim: words("aiWrite.nothingToFix")).text(.xs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 144)
        } else {
            VStack(spacing: 0) {
                ForEach(changes) { change in
                    HStack(alignment: .top, spacing: 12) {
                        Checkbox(label: change.after, isOn: !refused.contains(change.id)) { if $0 { refused.remove(change.id) } else { refused.insert(change.id) } }.padding(.top, 4)
                        ChangeView(before: change.before, after: change.after)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    if change.id != changes.last?.id { Hairline() }
                }
            }
        }
    }

    /// The hub compares a suggestion with the text as it is, so it has to have all of that first.
    private func leave(_ changes: [LineCheck.Change]) {
        let threads = session.threads(of: page.id)
        Task {
            await session.store.sync()
            var count = 0
            for change in changes {
                guard await talk.run({ _ = try await threads.start(ThreadPlace(blockId: change.blockId), "", .edit(change.after)) }) else { break }
                count += 1
            }
            if count > 0 { toasts.show(Toast(text: words("aiWrite.suggested", ["count": .count(count)]), kind: .success)) }
        }
    }
}

/// A request to an AI that stays in the text with its answer. It is asked again only when the user presses for it.
struct AIBlockView: View {
    private static let maxPrompt = 2000

    let model: BlockModel
    @State private var draft: String?
    @State private var hasBegun = false
    @State private var answer = AIAnswer()
    @AskTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private var data: AIBlock { AIBlock(model.attributes) ?? AIBlock() }
    private var isWriting: Bool { answer.status == .writing }

    var body: some View {
        let data = data
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(.sparkles, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: data.prompt.isEmpty ? words("blockName.aiBlock") : data.prompt).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).lineLimit(1)
                Spacer(minLength: 0)
                if isWriting { IconButton(words("askStop"), .square, size: .sm, action: answer.stop) } else if model.isEditable, !data.prompt.isEmpty {
                    IconButton(words("aiWriteAgain"), .rotateCcw, size: .sm) { run(data.prompt) }.disabled(session.asks.isLoading)
                }
                let actions = actions(data)
                if !actions.isEmpty {
                    BoxMenu { MenuRows(actions: actions) } label: { isOpen in BarIconFace(.ellipsis, line: .none, isOpen: isOpen, width: 28).frame(height: 28) }
                        .accessibilityLabel(words("aiBlock.menu"))
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 2)
            .frame(minHeight: 32)
            if let draft, model.isEditable { form(draft) }
            if answer.status == .failed, let error = answer.error {
                part { Text(verbatim: words.trouble(withAI: error)).text(.xs, lineHeight: 20).foregroundStyle(.destructive) }
            }
            let text = isWriting ? answer.text : data.answer
            if isWriting, text.isEmpty {
                part {
                    HStack(spacing: 8) {
                        Spinner()
                        Text(verbatim: words("askWriting")).text(.xs).foregroundStyle(.mutedInk)
                    }
                }
            } else if !text.isEmpty {
                part { MarkdownView(markdown: AnswerText.withoutPictures(text), size: .answer).opensMemos() }
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        .padding(.vertical, 2)
        .onAppear {
            guard !hasBegun else { return }
            hasBegun = true
            if data.prompt.isEmpty { draft = "" }
            Task { await session.asks.readProviders() }
        }
        .onDisappear(perform: answer.stop)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("blockName.aiBlock"))
    }

    private func part(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Hairline()
            content().padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func form(_ draft: String) -> some View {
        part {
            VStack(alignment: .trailing, spacing: 8) {
                TextArea(label: words("aiWrite.instruction"), text: Binding { draft } set: { self.draft = String($0.prefix(Self.maxPrompt)) }, placeholder: words("aiBlock.placeholder"), lines: 2, isAutoFocused: true)
                BoxButton(words("aiWrite.submit"), size: .sm) {
                    let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.draft = nil
                    save(AIBlock(prompt: prompt, answer: data.answer, madeAt: data.madeAt))
                    run(prompt)
                }
                .disabled(draft.allSatisfy(\.isWhitespace))
            }
        }
    }

    private func save(_ data: AIBlock) { model.exchange(data.block) }

    private func run(_ prompt: String) {
        guard let editor = model.editor else { return }
        guard let choice = session.asks.chosen else { return navigator.open(.settings(.ai, webhookId: nil)) }
        let messages = WritingTask.ask.messages(about: WritingTarget.whole(editor.root, store.markdownWriter(words)), prompt)
        answer.ask(session.asks, choice, messages) { save(AIBlock(prompt: prompt, answer: $0, madeAt: Moment.write(Date()))) }
    }

    private func actions(_ data: AIBlock) -> [MenuAction] {
        var actions: [MenuAction] = []
        if model.isEditable { actions.append(MenuAction("edit", words("aiBlock.edit"), .pencilLine) { draft = data.prompt }) }
        if !data.answer.isEmpty {
            actions.append(MenuAction("copy", words("askCopy"), .copy) { tools.copy(data.answer) })
            if model.isEditable {
                // The answer becomes a text like any other.
                actions.append(
                    MenuAction("release", words("aiBlock.release"), .textCursorInput) {
                        if let blocks = readMarkdown(text: data.answer).flatMap({ JSON(stored: $0).array }), !blocks.isEmpty { model.exchange(blocks) }
                    })
            }
        }
        if model.isEditable { actions.append(MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.exchange([JSON]()) }) }
        return actions
    }
}

/// Has an AI fill in one property of many rows, only when the user presses for it. The values go into the table after they were seen.
struct AIFillDialog: View {
    private static let maxInstruction = 1000

    let source: MemoSource
    let property: MemoProperty
    let rows: [MemoPage]
    @State private var instruction = ""
    @State private var isEmptyOnly = true
    @State private var withText = true
    @State private var fill = AIFill()
    @DatabaseTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Texts private var texts
    @Environment(\.words) private var words

    private var room: AskRoom { session.asks }
    private var key: String { "memo-ai-fill:\(property.id)" }
    private var wanted: [MemoPage] { Array(rows.filter { !$0.isLocked && (!isEmptyOnly || $0.value(of: property) == nil) }.prefix(FillTask.limit)) }
    private var found: [(page: MemoPage, value: RowValue)] { fill.cells.compactMap { cell in rows.first { $0.id == cell.rowId }.map { ($0, cell.value) } } }

    var body: some View {
        DialogFrame(words("aiFill.title", ["name": .text(property.name)]), description: words("aiFill.description"), width: 512) {
            if !room.hasAny, !room.isLoading { AIMissing() } else if fill.status == .idle { form } else { result }
        } footer: {
            if fill.status == .filling { BoxButton(words("askStop"), look: .outline, action: fill.stop) } else {
                BoxButton(words("cancel"), look: .outline, action: dismiss)
                if fill.status == .idle {
                    BoxButton(words("aiFill.start", ["count": .count(wanted.count)]), action: start).disabled(room.chosen == nil || wanted.isEmpty)
                } else {
                    BoxButton(words("aiFill.apply", ["count": .count(found.count)]), action: apply).disabled(found.isEmpty)
                }
            }
        }
        .task { await room.readProviders() }
        .onAppear { instruction = session.defaults.string(forKey: key) ?? "" }
        .onDisappear(perform: fill.stop)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            FormField(words("aiFill.instruction"), hint: words("aiFill.instructionHint")) {
                TextArea(label: words("aiFill.instruction"), text: $instruction, placeholder: words("aiFill.placeholder"), lines: 2, maxLines: 6)
            }
            FormField(words("askModel")) {
                OptionBox(label: words("askModel"), options: room.choices.map { ($0.id, $0.label) }, value: room.chosen?.id ?? "") { session.chooseAI($0) }
            }
            SwitchField(words("aiFill.emptyOnly"), isOn: isEmptyOnly) { isEmptyOnly = $0 }
            SwitchField(words("aiFill.withText"), hint: words("aiFill.withTextHint"), isOn: withText) { withText = $0 }
        }
        .padding(16)
    }

    @ViewBuilder private var result: some View {
        if fill.status == .filling {
            LabeledProgress(label: words("aiFill.filling"), value: Double(fill.doneCount), total: Double(wanted.count), text: "\(fill.doneCount)/\(wanted.count)").padding(16)
            Hairline()
        }
        if let error = fill.error {
            Text(verbatim: words.trouble(withAI: error)).text(.xs, lineHeight: 20).foregroundStyle(.destructive).padding(.horizontal, 16).padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
        }
        if found.isEmpty, fill.status != .filling {
            Text(verbatim: words("aiFill.nothing")).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk).multilineTextAlignment(.center).padding(24).frame(maxWidth: .infinity)
        } else {
            BoundedScroll(400) {
                VStack(spacing: 0) {
                    ForEach(found, id: \.page.id) { page, value in
                        HStack(alignment: .top, spacing: 12) {
                            Text(verbatim: words.name(of: page)).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).lineLimit(1).frame(width: 180, alignment: .leading)
                            Text(verbatim: texts.value(value, of: property)).text(.xs, lineHeight: 20).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        Hairline()
                    }
                }
            }
        }
    }

    private func start() {
        guard let choice = room.chosen else { return }
        let instruction = String(instruction.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxInstruction))
        session.defaults.set(instruction, forKey: key)
        let others = source.properties.filter { $0.id != property.id && $0.type != .title }
        let rows = wanted.map { row in
            FillTask.Row(id: row.id, title: words.name(of: row), facts: others.map { ($0.name, texts.cell(row, $0)) }.filter { !$0.1.isEmpty }.map { (name: $0.0, value: $0.1) })
        }
        fill.start(room, choice, FillTask(property, instruction), rows, withText: withText)
    }

    private func apply() {
        tools.changeCells(found.map { CellChange(page: $0.page, property: property, value: $0.value) }, message: words("aiFill.applied", ["count": .count(found.count)]))
        dismiss()
    }
}
