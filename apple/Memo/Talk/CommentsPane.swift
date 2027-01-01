import MemoKit
import SwiftUI

nonisolated enum SidePaneWidth {
    static let panel = 320.0
}

/// Shows what people say over the memo in a window without room for it beside.
struct TalkSheet: ViewModifier {
    let isWanted: Bool
    let width: ShellWidth
    @State private var id = UUID()
    @Environment(Floating.self) private var floating
    @Environment(Navigator.self) private var navigator

    private var pageId: String? {
        guard isWanted, navigator.talk.isOpen, case .page(let place) = navigator.route else { return nil }
        return place.rowId ?? place.pageId
    }

    func body(content: Content) -> some View {
        content.onChange(of: pageId, initial: true) { _, pageId in
            guard let pageId else { return floating.hide(id) }
            let isPhone = width == .phone
            let pane = CommentsPane(pageId: pageId).environment(\.shellWidth, width).foregroundStyle(.ink).frame(maxWidth: isPhone ? .infinity : 448, maxHeight: 720)
                .overlay { if !isPhone, !Platform.isPhone { Rectangle().strokeBorder(.border).allowsHitTesting(false) } }
            floating.show(FloatingItem(id: id, kind: isPhone ? .drawer : .dialog, content: AnyView(pane)) { navigator.talk.close() })
        }
    }
}

/// The column at the end edge, which belongs to the open memo. Where there is no room for it, it lies over the memo.
struct SidePane<Actions: View, Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let content: () -> Content
    @Environment(\.isPhoneSheet) private var isPhoneSheet
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            PageBar(title) {
                actions()
                BarIconButton(words("close"), .x, action: onClose)
            }
            content()
        }
        .background(isPhoneSheet ? Tone.popover : .background)
    }
}

extension PageBar where Lead == EmptyView, Content == EmptyView {
    init(_ title: String, @ViewBuilder end: @escaping () -> End) { self.init(title, lead: { EmptyView() }, content: { EmptyView() }, end: end) }
}

/// What people say about the open memo, beside it.
struct CommentsPane: View {
    let pageId: String
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if let page = store.pages[pageId] { PageComments(page: page, talk: navigator.talk, marks: navigator.talk.marks).withPeople(of: page) }
    }
}

private struct PageComments: View {
    private enum Mode: Hashable { case comment, edit, insert, delete }

    let page: MemoPage
    let talk: PageTalk
    /// Knows where the text is that they talk about. `nil` until the text is there.
    let marks: TextMarks?
    @State private var chosen: MemoThread.State?
    @State private var mode = Mode.comment
    @TalkTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.people) private var people
    @Environment(\.words) private var words

    private var threads: PageThreads { session.threads(of: page.id) }
    private var canTalk: Bool { page.allows(.commenter) && page.hasComments }
    private var filesPageId: String? { page.isEditable ? page.id : nil }
    private var placeholder: String { words(people.isEmpty ? "comment.placeholder" : "comment.placeholderPeople") }

    /// A link may lead to a conversation that is over.
    private var state: MemoThread.State { chosen ?? threads.thread(talk.activeId)?.state ?? .open }

    var body: some View {
        SidePane(title: words("comment.title"), onClose: talk.close) {
            if page.hasComments { NotifyMenu(page: page) }
        } content: {
            Segments(
                label: words("comment.shelf"), options: MemoThread.State.allCases.map { ($0, .text(words("comment.state.\($0.rawValue)"))) }, value: state, isFlush: true,
                fillsWidth: true
            ) { chosen = $0 }
            .frame(height: BarHeight.section - 1)
            Hairline()
            ScrollViewReader { reader in
                ThinScroll {
                    LazyVStack(spacing: 0) {
                        if let draft = talk.draft, canTalk { draftBox(draft).id("draft") }
                        list
                    }
                }
                .onChange(of: talk.activeId, initial: true) { if let id = talk.activeId { reader.scrollTo(id) } }
                .onChange(of: talk.draft) { if talk.draft != nil { reader.scrollTo("draft", anchor: .top) } }
            }
            .frame(maxHeight: .infinity)
            if canTalk, talk.draft == nil, state == .open {
                Hairline()
                CommentBox(words("comment.field"), placeholder: placeholder, submitLabel: words("comment.submit"), people: people, filesPageId: filesPageId) { text in
                    await begin(ThreadPlace(), text)
                }
                .id(threads.pageId)
                .padding(14)
                .background { Rectangle().fill(.card).ignoresSafeArea(edges: .bottom) }
            }
        }
        .task(id: state) { if page.hasComments { await threads.read(state) } }
        .task(id: talk.activeId) { if let id = talk.activeId, threads.thread(id) == nil { await threads.readAgain(id) } }
        .onChange(of: talk.draft) { mode = .comment }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("comment.title"))
    }

    private func begin(_ place: ThreadPlace, _ text: String, _ suggestion: NewSuggestion? = nil) async -> Bool {
        var id: String?
        let isDone = await tools.run { id = try await threads.start(place, text, suggestion) }
        guard isDone, let id else { return false }
        (chosen, mode) = (.open, .comment)
        talk.open(id)
        return true
    }

    // MARK: - Something new

    private func propertyName(_ id: String?) -> String? {
        guard let id, let source = page.sourceId.flatMap({ store.sources[$0] }) else { return nil }
        return source.properties.first { $0.id == id }?.name
    }

    private func draftBox(_ place: ThreadPlace) -> some View {
        let text = marks?.text(of: place.blockId)
        let about = place.anchor?.quote ?? propertyName(place.propertyId) ?? text.flatMap { $0.isEmpty ? nil : $0 }
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: about ?? words(place.blockId == nil ? "comment.onPage" : "comment.onBlock")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).lineLimit(2)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(.signal).frame(width: 2) }
            if place.blockId != nil {
                Segments(label: words("comment.kind"), options: modes(hasText: text != nil), value: mode == .edit && text == nil ? .comment : mode) { mode = $0 }
            }
            box(place, text).id(mode)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ink.faded(0.05))
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func modes(hasText: Bool) -> [(value: Mode, face: SegmentFace)] {
        [(.comment, .text(words("comment.title")))] + (hasText ? [(.edit, .text(words("comment.suggestEdit")))] : [])
            + [(.insert, .text(words("comment.suggestInsert"))), (.delete, .text(words("comment.suggestDelete")))]
    }

    @ViewBuilder private func box(_ place: ThreadPlace, _ text: String?) -> some View {
        if mode == .edit, let text {
            CommentBox(
                words("comment.suggestEdit"), placeholder: words("comment.suggestPlaceholder"), submitLabel: words("comment.suggest"), text: text, isAutoFocused: true,
                onCancel: talk.endDraft
            ) { await begin(ThreadPlace(blockId: place.blockId), "", .edit($0)) }
        } else if mode == .insert, let blockId = place.blockId {
            CommentBox(
                words("comment.suggestInsert"), placeholder: words("comment.insertPlaceholder"), submitLabel: words("comment.suggest"), isAutoFocused: true,
                onCancel: talk.endDraft
            ) { await begin(ThreadPlace(), "", .insert(markdown: $0, afterId: blockId)) }
        } else {
            let isRemoval = mode == .delete && place.blockId != nil
            CommentBox(
                words("comment.field"), placeholder: isRemoval ? words("comment.reasonPlaceholder") : placeholder,
                submitLabel: words(isRemoval ? "comment.suggest" : "comment.submit"), people: people, filesPageId: filesPageId, isAutoFocused: true, canBeEmpty: isRemoval,
                onCancel: talk.endDraft
            ) { isRemoval ? await begin(ThreadPlace(blockId: place.blockId), $0, .delete) : await begin(place, $0) }
        }
    }

    // MARK: - What there is

    @ViewBuilder private var list: some View {
        let shelf = threads[state]
        if !page.hasComments {
            EmptyBox(words("comment.noneTitle"), description: words("comment.noneDescription"), icon: .messageSquare)
        } else if let shown = shelf.threads {
            if shown.isEmpty, talk.draft == nil {
                EmptyBox(
                    words(state == .open ? "comment.emptyTitle" : "comment.emptyResolved"), description: state == .open && canTalk ? words("comment.emptyDescription") : nil,
                    icon: .messageSquare)
            }
            ForEach(shown) { thread in
                ThreadItem(
                    page: page, thread: thread, threads: threads, isActive: thread.id == talk.activeId,
                    placeText: thread.anchor?.quote ?? propertyName(thread.propertyId) ?? marks?.text(of: thread.blockId),
                    hasText: marks?.lostIds.contains(thread.id) != true
                ) {
                    talk.open(thread.id)
                    marks?.reveal(thread.id)
                }
                .id(thread.id)
            }
            if shelf.hasMore {
                if shelf.hasFailed {
                    BoxButton(words("retry"), icon: .rotateCw, look: .ghost, size: .sm) { Task { await threads.read(state, isMore: true) } }.padding(12)
                } else {
                    Spinner().foregroundStyle(.mutedInk).padding(16).task(id: shown.count) { await threads.read(state, isMore: true) }
                }
            }
        } else if shelf.hasFailed {
            EmptyBox(words("comment.loadFailed"), icon: .cloudOff) { BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await threads.read(state) } } }
        } else {
            RowSkeleton(count: 3)
        }
    }
}

/// Which comments on a page the user is told of. It is only for them.
private struct NotifyMenu: View {
    let page: MemoPage
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        BarMenu(words("comment.notify"), page.notify == PageNotify.none ? .bellOff : .bell) {
            MenuHeading(words("comment.notify"))
            MenuRows(
                actions: [option(nil, words(page.isOwn ? "comment.notifyUsualOwner" : "comment.notifyUsual"))]
                    + PageNotify.allCases.map { option($0, words("comment.notifyOption.\($0.rawValue)")) })
        }
    }

    private func option(_ value: PageNotify?, _ label: String) -> MenuAction {
        MenuAction(value?.rawValue ?? "usual", label, isOn: page.notify == value) {
            Task { do { try await store.save(.notify(value), of: page.id) } catch { toasts.fail(words("settingsFailed")) } }
        }
    }
}
