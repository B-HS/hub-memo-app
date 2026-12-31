import MemoKit
import SwiftUI

/// The keys that choices at the caret take from the text.
enum ChoiceKey {
    case up, down, take, close
}

struct CursorChoice: Identifiable {
    let id: String
    let label: String
    let icon: IconName
    var mark = ""
    var group: String?
    let run: () -> Void
}

/// Which of the choices the keys are at.
@Observable final class ChoiceState {
    var choices: [CursorChoice] = []
    var active = 0
    var isClosed = false

    /// Goes on by one, and from an end to the other.
    func step(_ step: Int) { if !choices.isEmpty { active = (active + step + choices.count) % choices.count } }
}

/// Shows the choices for what is being typed at the caret: blocks, tags, memos, days and what an address can become.
struct CursorMenu: View {
    private static let limit = 8
    private static let nearLimit = 6

    let editor: BodyEditor
    let page: MemoPage
    @State private var id = UUID()
    @State private var state = ChoiceState()
    @Commands private var commands
    @Environment(Floating.self) private var floating
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: editor.query, initial: true) { old, new in
                if new == nil || old?.kind != new?.kind { state.isClosed = false }
                if old?.text != new?.text { state.active = 0 }
                show()
            }
            .onAppear { editor.takeKey = take }
            .onDisappear {
                editor.takeKey = nil
                floating.hide(id)
            }
    }

    private func show() {
        state.choices = editor.query.map(list) ?? []
        guard !state.choices.isEmpty, !state.isClosed, let anchor = editor.queryFrame else { return floating.hide(id) }
        floating.show(
            FloatingItem(id: id, kind: .choices(anchor: anchor), content: AnyView(ChoiceBox(state: state, label: label, onChoose: choose)), onDismiss: {}))
    }

    private var label: String {
        switch editor.query?.kind {
        case .tag: words("tags")
        case .person: words("mention.title")
        case .page: words("mention.memos")
        case .address: words("address.title")
        default: words("blockMenu")
        }
    }

    private func choose(_ choice: CursorChoice) {
        floating.hide(id)
        choice.run()
    }

    private func take(_ key: ChoiceKey) -> Bool {
        guard editor.query != nil, !state.isClosed, !state.choices.isEmpty else { return false }
        switch key {
        case .up: state.step(-1)
        case .down: state.step(1)
        case .take: choose(state.choices[min(state.active, state.choices.count - 1)])
        case .close:
            state.isClosed = true
            floating.hide(id)
        }
        return true
    }

    // MARK: - What there is to choose

    private func list(_ query: CursorQuery) -> [CursorChoice] {
        switch query.kind {
        case .block: blocks(query.text)
        case .tag: tags(query.text)
        case .page: pages(query.text)
        case .person: days(query.text) + memos(query.text, limit: Self.nearLimit, group: words("mention.memos"))
        case .address: addresses(query.text)
        }
    }

    private func blocks(_ text: String) -> [CursorChoice] {
        BlockCommand.find(text, isWithinShared: editor.isWithinShared, isAdmin: session.account.isAdmin).map { command in
            CursorChoice(
                id: command.id, label: words("blockName.\(command.id)"), icon: command.icon, mark: command.mark,
                group: text.isEmpty ? words(command.isText ? "blockGroupText" : "blockGroupInsert") : nil
            ) { editor.answerQuery { command.run(editor) } }
        }
    }

    private func tags(_ text: String) -> [CursorChoice] {
        let query = text.lowercased()
        let tags = store.pages.tags.filter { $0.name.lowercased().contains(query) }
        let begins = tags.filter { $0.name.lowercased().hasPrefix(query) }
        let sorted = begins + tags.filter { !$0.name.lowercased().hasPrefix(query) }
        let known = sorted.prefix(Self.limit).map { tag in
            CursorChoice(id: "tag \(tag.name)", label: tag.name, icon: .hash, mark: String(tag.count)) { put(tag: tag.name) }
        }
        guard TagName.isValid(text), !tags.contains(where: { TagName.isSame($0.name, text) }) else { return known }
        return known + [CursorChoice(id: "new", label: words("tagCreate", ["name": .text(text)]), icon: .plus) { put(tag: text) }]
    }

    private func put(tag: String) { editor.answerQuery { editor.insertAtom(["type": "tag", "attrs": ["name": .string(tag)]]) } }
    private func put(page id: String) { editor.answerQuery { editor.insertAtom(["type": "pageMention", "attrs": ["pageId": .string(id)]]) } }

    private func memos(_ text: String, limit: Int, group: String? = nil) -> [CursorChoice] {
        store.pages.called(text, limit: limit, except: page.id) { words.name(of: $0) }.map { memo in
            CursorChoice(id: memo.id, label: words.name(of: memo), icon: .fileText, group: group) { put(page: memo.id) }
        }
    }

    private func pages(_ text: String) -> [CursorChoice] {
        let title = text.trimmingCharacters(in: .whitespaces)
        let choices = memos(text, limit: Self.limit)
        guard !title.isEmpty, !choices.contains(where: { $0.label.lowercased() == title.lowercased() }) else { return choices }
        return choices + [
            CursorChoice(id: "new", label: words("mention.newMemo", ["title": .text(title)]), icon: .filePlus) {
                put(page: commands.createMemo(in: store.pages.folder(of: page)?.id, title: title))
            }
        ]
    }

    private func days(_ text: String) -> [CursorChoice] {
        let word = text.trimmingCharacters(in: .whitespaces).lowercased()
        return [("today", 0), ("tomorrow", 1), ("yesterday", -1)].compactMap { name, distance in
            let label = words("mention.\(name)")
            guard label.lowercased().hasPrefix(word) else { return nil }
            return CursorChoice(id: name, label: label, icon: .calendarDays, group: words("mention.days")) {
                let day = Day.of(Date(timeIntervalSinceNow: Double(distance * Day.secondsOfDay)))
                editor.answerQuery { editor.insertAtom(["type": "dateMention", "attrs": ["from": .string(day)]]) }
            }
        }
    }

    // MARK: - An address

    private func addresses(_ href: String) -> [CursorChoice] {
        if let match = href.wholeMatch(of: /(?:https:\/\/memo\.gumyo\.net)?\/p\/([\w-]+)(?:#([\w-]+))?/) {
            return [
                CursorChoice(id: "link", label: words("address.link"), icon: .link2) { editor.forgetAddress() },
                CursorChoice(id: "named", label: words("address.memo"), icon: .heading) {
                    let attributes: JSON = ["pageId": .string(String(match.1)), "blockId": .optional(match.2.map(String.init))]
                    editor.answerQuery { editor.insertAtom(["type": "pageMention", "attrs": attributes]) }
                },
            ]
        }
        let embed = EmbedSource.read(href) == nil
            ? []
            : [
                CursorChoice(id: "embed", label: words("address.embed"), icon: .appWindow) {
                    editor.answerQuery { editor.insertBlocks([["type": "embed", "attrs": ["url": .string(href)]]]) }
                }
            ]
        return [
            CursorChoice(id: "link", label: words("address.link"), icon: .link2) { editor.forgetAddress() },
            CursorChoice(id: "named", label: words("address.named"), icon: .heading) {
                editor.forgetAddress()
                Task { editor.nameAddress(href, await session.hub.readBookmark(href)["title"].string ?? "") }
            },
        ] + embed + [
            CursorChoice(id: "bookmark", label: words("address.bookmark"), icon: .bookmark) {
                editor.answerQuery {}
                Task { editor.insertBlocks([["type": "bookmark", "attrs": await session.hub.readBookmark(href)]]) }
            },
        ]
    }
}

/// The list of the choices. The focus stays in the text.
struct ChoiceBox: View {
    let state: ChoiceState
    let label: String
    let onChoose: (CursorChoice) -> Void
    @State private var height = 0.0

    var body: some View {
        ScrollViewReader { reader in
            ThinScroll {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(state.choices.enumerated()), id: \.element.id) { index, choice in
                        if let group = choice.group, index == 0 || state.choices[index - 1].group != group { heading(group, isFirst: index == 0) }
                        row(choice, isActive: index == state.active).id(choice.id).onHover { if $0 { state.active = index } }
                    }
                }
                .padding(4)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
            }
            .onChange(of: state.active) { if state.choices.indices.contains(state.active) { reader.scrollTo(state.choices[state.active].id) } }
        }
        .frame(width: 256, height: min(height, 360))
        .overlay { Rectangle().strokeBorder(.border) }
        .background { Rectangle().fill(.popover).shadow(color: .black.opacity(0.18), radius: 8, y: 4) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    @ViewBuilder private func heading(_ text: String, isFirst: Bool) -> some View {
        if !isFirst { Hairline().padding(.horizontal, -4).padding(.top, 4) }
        Text(verbatim: text).text(.xxs).foregroundStyle(.mutedInk).padding(.horizontal, 8).frame(height: 28)
    }

    private func row(_ choice: CursorChoice, isActive: Bool) -> some View {
        Button { onChoose(choice) } label: {
            HStack(spacing: 8) {
                Icon(choice.icon, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: choice.label).text(.xs).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                Text(verbatim: choice.mark).text(.xxxs, .regular, .mono).tracking(1).foregroundStyle(.mutedInk).accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(height: MenuRow.height)
            .background(isActive ? .muted : Tone.clear, in: .rect(cornerRadius: 2))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
