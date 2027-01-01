import MemoKit
import SwiftUI

/// What was asked before, in the place of the list.
struct AsksPane: View {
    let selectedId: String?
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var room: AskRoom { session.asks }

    var body: some View {
        MemoPane(title: words("ask")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
            BarIconButton(words("askSettings"), .slidersHorizontal, width: 48) { navigator.open(.settings(.ai, webhookId: nil)) }
        } status: {
            PaneStatus(text: nil)
        } actions: {
            BarButton(words("askNew"), icon: .plus, look: .strong, line: .none, minWidth: width == .phone ? 112 : 80) {
                navigator.open(.asks(id: UUID().uuidString.lowercased()))
            }
        } content: {
            if let asks = room.asks {
                if asks.isEmpty {
                    VStack(spacing: 0) {
                        EmptyBox(words("asksEmptyTitle"), description: words("asksEmptyDescription"), icon: .messageCircleQuestionMark)
                        Spacer(minLength: 0)
                    }
                } else {
                    ThinScroll {
                        LazyVStack(spacing: 0) {
                            ForEach(asks, content: line)
                            if room.cursor != nil { ListEnd(hasFailed: room.hasMissedAsks) { await room.readAsks(isMore: true) }.id(room.cursor) }
                        }
                    }
                }
            } else if room.hasMissedAsks {
                VStack(spacing: 0) {
                    EmptyBox(words("asksFailed"), icon: .cloudOff) { BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await room.readAsks() } } }
                    Spacer(minLength: 0)
                }
            } else {
                RowSkeleton()
            }
        }
        .task { await room.readAsks() }
    }

    private func actions(_ ask: Ask) -> [MenuAction] {
        [
            MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameAsk(ask) },
            MenuAction("remove", words("remove"), .trash2, isDestructive: true) { navigator.dialog = .removeAsk(ask, isOpen: ask.id == selectedId) },
        ]
    }

    private func line(_ ask: Ask) -> some View {
        let title = ask.title ?? words("askUntitled")
        return ListLine(title, isCurrent: ask.id == selectedId, background: ask.id == selectedId ? .ink.faded(0.08) : .card) {
            navigator.open(.asks(id: ask.id))
        } leading: {
        } trailing: {
            MemoTime(moment: ask.updatedAt)
        } side: {
            BoxMenu { MenuRows(actions: actions(ask)) } label: { isOpen in BarIconFace(.ellipsis, line: .none, isOpen: isOpen) }
                .accessibilityLabel(words("askMenu", ["name": .text(title)]))
        }
        .actionMenu { actions(ask) }
    }
}

/// One conversation in the place of the memo.
struct AskPane: View {
    let askId: String
    /// Whether the address does not name it yet, because nothing was asked in it.
    let isDraft: Bool
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var title: String { session.asks.ask(askId).map { $0.title ?? words("askUntitled") } ?? words("askNew") }

    var body: some View {
        VStack(spacing: 0) {
            if !isPhoneScreen {
                PageBar(title) {
                    if !width.hasList { BarIconButton(words("backToList"), .chevronLeft, line: .trailing) { navigator.goUp(to: .asks(id: nil)) } }
                } content: {
                } end: {
                }
            }
            Conversation(askId: askId) { if isDraft { navigator.beginDraftAsk() } }.id(askId)
        }
        .background { Rectangle().fill(.background).ignoresSafeArea() }
        #if os(iOS)
            .modifier(PhoneFrame(heading: { if isPhoneScreen { PhoneTitle(title) } }, note: { EmptyView() }, end: { EmptyView() }, actions: { EmptyView() }))
        #endif
    }
}

/// A conversation beside the memo that is open.
struct SideAsk: View {
    let askId: String
    let page: MemoPage
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        SidePane(title: words("ask"), onClose: { navigator.sideAskId = nil }) {
            BarIconButton(words("askNew"), .plus) { navigator.sideAskId = Navigator.newAskId }
            BarIconButton(words("asks"), .history) { navigator.open(.asks(id: nil)) }
            BarIconButton(words("askWide"), .maximize2) { navigator.open(.asks(id: askId)) }
        } content: {
            Conversation(askId: askId, page: page).id(askId)
        }
    }
}

/// The conversation about the open memo over it, in a window without room for it beside.
struct AskSheet: ViewModifier {
    /// What the conversation stands over. `nil` where it has a place of its own or is not wanted.
    let page: MemoPage?
    let width: ShellWidth
    @State private var id = UUID()
    @Environment(Floating.self) private var floating
    @Environment(Navigator.self) private var navigator

    private struct Shown: Equatable { var askId: String; var page: MemoPage }
    private var shown: Shown? { page.flatMap { page in navigator.sideAskId.map { Shown(askId: $0, page: page) } } }

    func body(content: Content) -> some View {
        content.onChange(of: shown, initial: true) { _, shown in
            guard let shown else { return floating.hide(id) }
            let isPhone = width == .phone
            let pane = SideAsk(askId: shown.askId, page: shown.page).environment(\.shellWidth, width).foregroundStyle(.ink)
                .frame(maxWidth: isPhone ? .infinity : 448, maxHeight: 720)
                .overlay { if !isPhone, !Platform.isPhone { Rectangle().strokeBorder(.border).allowsHitTesting(false) } }
            floating.show(FloatingItem(id: id, kind: isPhone ? .drawer : .dialog, content: AnyView(pane)) { navigator.sideAskId = nil })
        }
    }
}
