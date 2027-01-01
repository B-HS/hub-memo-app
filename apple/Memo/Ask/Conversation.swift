import MemoKit
import SwiftUI

/// Questions about the memos with their answers, and the box to ask the next one. The first time it lets the user choose an AI.
struct Conversation: View {
    private static let maxQuestion = 4000

    let askId: String
    /// The memo beside it, which can take an answer and be asked about alone.
    var page: MemoPage?
    var onStart: () -> Void = {}
    @State private var question = ""
    @State private var draftRange = AskRange.all
    @State private var savingId: String?
    @State private var scroll = ScrollPosition(edge: .bottom)
    @AskTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private var room: AskRoom { session.asks }
    private var run: AskRun? { room.run(of: askId) }
    private var isRunning: Bool { run?.isRunning == true }
    private var ask: Ask? { room.ask(askId) }
    private var range: AskRange? { ask.map { AskRange(scope: $0.scope) } ?? draftRange }

    var body: some View {
        Group {
            if !room.hasAny, !room.isLoading { setup } else { talk }
        }
        .task { await room.readProviders() }
        .task(id: askId) {
            if room.asks == nil { await room.readAsks() }
            await room.readMessages(of: askId)
        }
    }

    private var setup: some View {
        ThinScroll {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: words("askSetupTitle")).text(.sm, .semibold, lineHeight: 24)
                    Text(verbatim: words("askSetupDescription")).text(.xs, lineHeight: 19).foregroundStyle(.mutedInk)
                }
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                Hairline()
                AIConnections()
            }
        }
    }

    // MARK: - What was said

    private var talk: some View {
        VStack(spacing: 0) {
            options
            if let messages = room.messages(of: askId) { list(messages) } else if room.hasMissedMessages(of: askId) {
                EmptyBox(words("askLoadFailed"), description: words("publishLoadFailedDescription"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await room.readMessages(of: askId) } }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                RowSkeleton(count: 3).frame(maxHeight: .infinity, alignment: .top)
            }
            input
        }
    }

    @ViewBuilder private func list(_ messages: [AskMessage]) -> some View {
        if messages.isEmpty, run == nil {
            EmptyBox(words("askEmptyTitle"), description: words("askEmptyDescription")).frame(maxHeight: .infinity, alignment: .top)
        } else {
            ThinScroll {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(Array(messages.enumerated()), id: \.element.id) { index, message in
                        if message.role == .user { Question(text: message.content) } else {
                            AskAnswer(text: message.content, found: message.found, open: open) {
                                actions(message, to: index > 0 ? messages[index - 1].content : "")
                            }
                        }
                    }
                    if let run {
                        Question(text: run.question)
                        if let error = run.error { failure(error, run) } else {
                            if let found = run.found { AskAnswer(text: run.text, found: found, open: open) }
                            if run.text.isEmpty {
                                HStack(spacing: 8) {
                                    Spinner()
                                    Text(verbatim: words(run.found == nil ? "askFinding" : "askWriting")).text(.xs).foregroundStyle(.mutedInk)
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .defaultScrollAnchor(.bottom)
            .frame(maxHeight: .infinity)
        }
    }

    private func failure(_ error: any Error, _ run: AskRun) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: words("askFailedTitle")).text(.xs, .semibold)
            Text(verbatim: words.trouble(withAI: error)).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk)
            HStack(spacing: 8) {
                BoxButton(words("askAgain"), icon: .rotateCw, look: .outline, size: .sm) { if let choice = room.chosen { room.ask(askId, run.question, choice, scope: run.scope) } }
                BoxButton(words("askPutAway"), look: .ghost, size: .sm, action: stop)
            }
        }
        .padding(12)
        .frame(maxWidth: 640, alignment: .leading)
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
    }

    @ViewBuilder private func actions(_ answer: AskMessage, to question: String) -> some View {
        FlowLayout(spacing: 0, lineSpacing: 0) {
            BoxButton(words("askCopy"), icon: .copy, look: .ghost, size: .sm) { tools.copy(answer.content) }
            BoxButton(words("askSave"), icon: .filePlus2, look: .ghost, size: .sm) { keep(answer) { await tools.save(answer, to: question) } }
            if let page, page.isEditable, !page.isReadOnly, page.trashedAt == nil {
                BoxButton(words("askInsert"), icon: .textCursorInput, look: .ghost, size: .sm) { keep(answer) { await tools.insert(answer, into: page) } }
            }
        }
        .disabled(savingId != nil)
    }

    private func keep(_ answer: AskMessage, _ task: @escaping () async -> Void) {
        savingId = answer.id
        Task {
            await task()
            savingId = nil
        }
    }

    /// Opens the memo at the part, and keeps the conversation beside it where there is room.
    private func open(_ source: AskSource) { navigator.open(source, from: askId) }

    // MARK: - The next question

    private var options: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BarChoice(label: words("askRange"), options: ranges, value: range, placeholder: words("askRangeOther"), onChange: changeRange).disabled(isRunning)
                Hairline(isVertical: true)
                BarChoice(
                    label: words("askModel"), options: room.choices.map { ($0.id, $0.label) }, value: room.chosen?.id,
                    placeholder: words(room.isLoading ? "askModelLoading" : "askModelNone")
                ) { session.chooseAI($0) }
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("askOptions"))
    }

    /// Everything, the open memo, a folder or a tag. What the conversation is about is there as well when it is something else.
    private var ranges: [(value: AskRange, name: String)] {
        let pages = store.pages
        func name(_ range: AskRange) -> String {
            switch range {
            case .all: words("allMemos")
            case .tag(let name): "#\(name)"
            case .page(let id): id == page?.id ? words("askRangeCurrent") : pages[id].map(words.name(of:)) ?? words("askRangeGone")
            case .folder(let id): pages.wayUp(from: id).isEmpty ? words("askRangeGone") : pages.wayUp(from: id).reversed().map(words.name(of:)).joined(separator: " / ")
            }
        }
        var ranges: [AskRange] = [.all]
        if let page { ranges.append(.page(page.id)) }
        ranges += listFolderRows(pages.foldersByParent, isOpen: { _ in true }).map { .folder($0.folder.id) }
        ranges += pages.tags.map { .tag($0.name) }
        if let range, !ranges.contains(range) { ranges.append(range) }
        return ranges.map { ($0, name($0)) }
    }

    private func changeRange(_ next: AskRange) { if ask == nil { draftRange = next } else { Task { _ = await tools.changeRange(of: askId, to: next) } } }

    private var trimmed: String { String(question.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxQuestion)) }
    private var canAsk: Bool { !trimmed.isEmpty && !isRunning && room.chosen != nil && room.messages(of: askId) != nil }

    private var input: some View {
        VStack(spacing: 0) {
            Hairline()
            TextArea(label: words("askQuestion"), text: $question, placeholder: words("askPlaceholder"), lines: 3, maxLines: 6, onKey: { press in
                // The return key of a phone makes a new line, since there is a button right above it.
                guard press.key == .return, !press.modifiers.contains(.shift), !Platform.isTouched else { return .ignored }
                submit()
                return .handled
            })
            .padding(14)
            Hairline()
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(verbatim: "\(question.count.formatted()) / \(Self.maxQuestion.formatted())").text(.xxs, .regular, .mono).foregroundStyle(question.count > Self.maxQuestion ? Tone.destructive : .mutedInk)
                    .padding(.horizontal, Hand.side)
                if isRunning {
                    BarButton(words("askStop"), icon: .square, action: stop)
                } else {
                    BarButton(words("askSend"), icon: .send, look: .signal, action: submit).disabled(!canAsk)
                }
            }
            .frame(height: BarHeight.section - 1)
        }
        .background { Rectangle().fill(.card).ignoresSafeArea(edges: .bottom) }
    }

    private func submit() {
        guard canAsk, let choice = room.chosen else { return }
        let words = trimmed
        question = ""
        room.ask(askId, words, choice, scope: draftRange.scope)
        onStart()
    }

    private func stop() {
        if let run, question.isEmpty { question = run.question }
        room.cancel(askId)
    }
}

/// A cell of a bar that shows one of several names and opens the list of them.
struct BarChoice<Value: Hashable>: View {
    let label: String
    let options: [(value: Value, name: String)]
    let value: Value?
    var placeholder = ""
    let onChange: (Value) -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        BoxMenu(alignsEnd: false) {
            MenuRows(actions: options.enumerated().map { index, option in MenuAction(String(index), option.name, isOn: option.value == value) { onChange(option.value) } })
        } label: { isOpen in
            Hovering { isHovered in
                HStack(spacing: 8) {
                    let chosen = options.first { $0.value == value }
                    Text(verbatim: chosen?.name ?? placeholder).text(.xs).foregroundStyle(chosen == nil ? Tone.mutedInk : .ink).lineLimit(1)
                    Spacer(minLength: 0)
                    Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk)
                }
                .padding(.horizontal, Hand.side)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isOpen ? .muted : isHovered ? .muted.faded(0.6) : Tone.clear)
                .contentShape(.rect)
            }
        }
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityLabel(label)
        .accessibilityValue(options.first { $0.value == value }?.name ?? placeholder)
    }
}

private struct Question: View {
    let text: String
    @Environment(\.words) private var words

    var body: some View {
        Text(verbatim: text).text(.xs, lineHeight: 19)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.muted, in: .rect(cornerRadius: 2))
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
            .frame(maxWidth: 640, alignment: .trailing)
            .padding(.leading, 40)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityHint(words("askQuestion"))
    }
}

/// An answer below the memos that it is from. A press on a number in it opens that memo.
struct AskAnswer<Actions: View>: View {
    let text: String
    let found: AskFound
    let open: (AskSource) -> Void
    @ViewBuilder var actions: () -> Actions
    @Environment(\.words) private var words

    init(text: String, found: AskFound, open: @escaping (AskSource) -> Void, @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }) {
        (self.text, self.found, self.open, self.actions) = (text, found, open, actions)
    }

    private var note: String? {
        if found.coverage == "cut" { return words("askCut") }
        return found.coverage != "whole" && found.usedVectors == false && !found.sources.isEmpty ? words("askPlain") : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let note { Text(verbatim: note).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }
            if !found.sources.isEmpty { SourceList(sources: found.sources, open: open) }
            if !text.isEmpty {
                MarkdownView(markdown: AnswerText.linkSources(AnswerText.withoutPictures(text), found.sources), size: .answer) { link in
                    guard link.absoluteString.hasPrefix(AnswerText.anchor) else { return nil }
                    var look = AttributeContainer()
                    look.font = .memo(TextSize.xxs.rawValue, .regular, .mono)
                    look.backgroundColor = Tone.muted.color
                    return look
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(.card, in: .rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
                .modifier(SourceOpening(sources: found.sources, open: open))
            }
            actions()
        }
        .frame(maxWidth: 640, alignment: .leading)
    }
}

private struct SourceOpening: ViewModifier {
    let sources: [AskSource]
    let open: (AskSource) -> Void
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content.environment(
            \.openURL,
            OpenURLAction { url in
                if url.absoluteString.hasPrefix(AnswerText.anchor), let number = Int(url.absoluteString.dropFirst(AnswerText.anchor.count)) {
                    if let source = sources.first(where: { $0.number == number }), source.pageTitle != nil { open(source) }
                    return .handled
                }
                guard let route = MemoRoute(address: url.absoluteString) else { return url.scheme == nil ? .handled : .systemAction }
                navigator.open(route)
                return .handled
            })
    }
}

/// The memos that an answer is made from. A press opens one at the part that was used.
private struct SourceList: View {
    private static let firstCount = 4

    let sources: [AskSource]
    let open: (AskSource) -> Void
    @State private var isWhole = false
    @Environment(\.words) private var words

    var body: some View {
        let shown = isWhole ? sources : Array(sources.prefix(Self.firstCount))
        VStack(spacing: 0) {
            ForEach(shown, id: \.number) { source in
                if source.number != shown.first?.number { Hairline() }
                if source.pageTitle == nil { line(source).foregroundStyle(.mutedInk) } else {
                    Button { open(source) } label: { Hovering { isHovered in line(source).background(isHovered ? .muted.faded(0.6) : Tone.clear).contentShape(.rect) } }
                        .buttonStyle(.plain)
                        .help(source.quote ?? "")
                }
            }
            if sources.count > shown.count {
                Hairline()
                Button { isWhole = true } label: {
                    Text(verbatim: words("askSourcesRest", ["count": .count(sources.count - shown.count)])).text(.xs).foregroundStyle(.mutedInk)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("askSources"))
    }

    private func line(_ source: AskSource) -> some View {
        HStack(spacing: 10) {
            Text(verbatim: String(source.number)).text(.xxs, .regular, .mono).frame(minWidth: 18, minHeight: 18).background(.muted, in: .rect(cornerRadius: 2))
                .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
            let title = source.pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            Text(verbatim: title.map { $0.isEmpty ? words("nameless") : $0 } ?? words("askSourceGone")).text(.xs).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
    }
}
