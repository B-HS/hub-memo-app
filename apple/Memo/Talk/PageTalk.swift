import MemoKit
import SwiftUI

/// What shows of the conversations about the memo that is open in a window.
@Observable final class PageTalk {
    var isOpen = false
    /// The conversation that the user looks at.
    private(set) var activeId: String?
    /// What the user wants to talk about now.
    private(set) var draft: ThreadPlace?
    /// The text of the memo that is open.
    weak var marks: TextMarks?

    func toggle() { (isOpen, activeId, draft) = (!isOpen, nil, nil) }
    func open(_ threadId: String) { (isOpen, activeId, draft) = (true, threadId, nil) }
    func start(_ place: ThreadPlace) { (isOpen, activeId, draft) = (true, nil, place) }
    func endDraft() { draft = nil }
    func close() { (isOpen, activeId, draft) = (false, nil, nil) }
}

/// Says something about a page and answers others. The user is told why something did not work.
struct TalkCommands {
    let session: MemoSession
    let toasts: Toasts
    let words: Words

    private static let refusals = [
        "NETWORK": "needsConnection", "MEMO_NOT_ALLOWED": "notAllowed", "MEMO_PAGE_NOT_FOUND": "notAllowed", "MEMO_COMMENT_NOT_FOUND": "gone",
        "MEMO_BLOCK_NOT_FOUND": "blockGone", "MEMO_SUGGESTION_STALE": "stale", "MEMO_LIMIT_REACHED": "isFull",
    ]

    /// Returns whether it worked.
    func run(_ work: () async throws -> Void) async -> Bool {
        do {
            try await work()
            return true
        } catch {
            let code = (error as? HubError)?.code ?? (error is URLError ? "NETWORK" : "")
            toasts.fail(words("comment.\(Self.refusals[code] ?? "failed")"))
            return false
        }
    }

    /// The hub compares a suggestion with the text as it is, so it has to have all of that first.
    func answer(_ thread: MemoThread, _ outcome: MemoThread.Outcome, in threads: PageThreads) async {
        let store = session.store
        await store.sync()
        if await run({ try await threads.answer(thread.id, outcome) }), outcome == .accepted { await store.sync() }
    }
}

@propertyWrapper struct TalkTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words
    var wrappedValue: TalkCommands { TalkCommands(session: session, toasts: toasts, words: words) }
}

extension EnvironmentValues {
    /// The conversations about the page that something belongs to, where the user can see them.
    @Entry var propertyTalk: PropertyTalk?
}

/// Leads to what people say about the properties of a row.
struct PropertyTalk {
    let threads: PageThreads
    let talk: PageTalk
    let canTalk: Bool
}

/// Leads to what people say about one property of a row. Without a word it only shows where the pointer is, and a press begins one.
struct PropertyTalkButton: View {
    let property: MemoProperty
    let isHovered: Bool
    @Environment(\.propertyTalk) private var place
    @Environment(\.words) private var words

    var body: some View {
        if let place {
            let threads = place.threads.open.filter { $0.propertyId == property.id }
            if let first = threads.first {
                button(words("comment.propertyCount", ["name": .text(property.name), "count": .count(threads.count)])) {
                    Icon(.messageSquare, size: 12).foregroundStyle(.signal)
                    Text(threads.count, format: .number).text(.xxs, .regular, .mono).monospacedDigit()
                } action: { place.talk.open(first.id) }
            } else if place.canTalk {
                button(words("comment.onPropertyOf", ["name": .text(property.name)])) { Icon(.messageSquare, size: 12) } action: {
                    place.talk.start(ThreadPlace(propertyId: property.id))
                }
                .opacity(isHovered || Platform.isTouched ? 1 : 0)
            }
        }
    }

    private func button(_ label: String, @ViewBuilder _ face: () -> some View, action: @escaping () -> Void) -> some View {
        Button(action: action) { HStack(spacing: 4) { face() }.foregroundStyle(.mutedInk).padding(.horizontal, 6).frame(height: 24).contentShape(.rect) }
            .buttonStyle(.plain).fixedSize().accessibilityLabel(label).help(label)
    }
}

/// Who else is on the page now. Somebody with several devices stands there once.
struct PeerFaces: View {
    private static let shownCount = 3

    let peers: [ShownPeer]
    @Environment(\.words) private var words

    var body: some View {
        let people = peers.enumerated().filter { index, peer in peers.firstIndex { $0.peer.userId == peer.peer.userId } == index }.map(\.element)
        if !people.isEmpty {
            let label = words("presence.here", ["names": .text(people.map(\.name).joined(separator: ", "))])
            HStack(spacing: 4) {
                ForEach(people.prefix(Self.shownCount)) { peer in
                    VStack(spacing: 0) {
                        Avatar(name: peer.name, address: peer.image, size: 22)
                        Rectangle().fill(Tone.people[peer.tone]).frame(width: 22, height: 2)
                    }
                }
                if people.count > Self.shownCount {
                    Text(verbatim: "+\(people.count - Self.shownCount)").text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
            .padding(.horizontal, 10)
            .accessibilityElement()
            .accessibilityLabel(label)
            .help(label)
        }
    }
}
