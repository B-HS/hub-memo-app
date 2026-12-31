import Foundation
import Observation

/// What people say about one page. The hub keeps all of it, so whatever changes it needs a connection.
@MainActor @Observable public final class PageThreads {
    public struct Shelf: Sendable {
        public fileprivate(set) var threads: [MemoThread]?
        public fileprivate(set) var hasMore = false
        public fileprivate(set) var isReading = false
        public fileprivate(set) var hasFailed = false
        fileprivate var cursor: String?
    }

    public let pageId: String
    private var shelves: [MemoThread.State: Shelf] = [:]
    @ObservationIgnored private let hub: HubClient

    public init(pageId: String, hub: HubClient) {
        self.pageId = pageId
        self.hub = hub
    }

    public subscript(_ state: MemoThread.State) -> Shelf { shelves[state] ?? Shelf() }
    /// What people still talk about.
    public var open: [MemoThread] { self[.open].threads ?? [] }
    public func thread(_ id: String?) -> MemoThread? { shelves.values.lazy.compactMap { $0.threads?.first { $0.id == id } }.first }

    // MARK: - Reading

    /// Reads the first ones again, or those that come after what is here.
    public func read(_ state: MemoThread.State, isMore: Bool = false) async {
        var shelf = self[state]
        guard !shelf.isReading, !isMore || shelf.hasMore else { return }
        (shelf.isReading, shelf.hasFailed) = (true, false)
        shelves[state] = shelf
        do {
            let answer = try await hub.readThreads(of: pageId, state, after: isMore ? shelf.cursor : nil)
            let known = isMore ? shelf.threads ?? [] : []
            shelf.threads = known + answer.items.filter { item in !known.contains { $0.id == item.id } }
            (shelf.cursor, shelf.hasMore) = (answer.nextCursor, answer.nextCursor != nil)
        } catch { shelf.hasFailed = true }
        shelf.isReading = false
        shelves[state] = shelf
    }

    /// Reads one that somebody has changed, or that a link leads to.
    @discardableResult public func readAgain(_ id: String) async -> MemoThread? {
        do {
            let thread = try await hub.readThread(id)
            keep(thread)
            return thread
        } catch {
            if (error as? HubError)?.status == 404 { drop(id) }
            return nil
        }
    }

    /// Puts a conversation where the old one was, or at the end of the list, as the hub sorts them.
    private func keep(_ thread: MemoThread) {
        for state in MemoThread.State.allCases {
            guard var shelf = shelves[state], var threads = shelf.threads else { continue }
            if state != thread.state {
                threads.removeAll { $0.id == thread.id }
            } else if let index = threads.firstIndex(where: { $0.id == thread.id }) {
                threads[index] = thread
            } else if !shelf.hasMore {
                threads.append(thread)
            }
            shelf.threads = threads
            shelves[state] = shelf
        }
    }

    private func drop(_ id: String) { for state in MemoThread.State.allCases { shelves[state]?.threads?.removeAll { $0.id == id } } }

    // MARK: - Talking

    /// Returns the id of the conversation.
    public func start(_ place: ThreadPlace, _ text: String, _ suggestion: NewSuggestion? = nil) async throws -> String {
        let id = UUID().uuidString.lowercased()
        keep(try await hub.startThread(id, about: pageId, place, text: text, suggestion))
        return id
    }

    public func reply(to threadId: String, _ text: String) async throws { keep(try await hub.reply(to: threadId, text, id: UUID().uuidString.lowercased())) }
    public func change(_ commentId: String, to text: String) async throws { keep(try await hub.changeComment(commentId, text)) }
    public func react(to commentId: String, _ emoji: String, isGiven: Bool) async throws { keep(try await hub.react(to: commentId, emoji, isGiven: isGiven)) }
    public func settle(_ threadId: String, isResolved: Bool) async throws { keep(try await hub.settleThread(threadId, isResolved: isResolved)) }
    /// The hub writes an accepted suggestion into the text, which comes back like any other change.
    public func answer(_ threadId: String, _ outcome: MemoThread.Outcome) async throws { keep(try await hub.answerSuggestion(threadId, outcome)) }

    /// A conversation without a comment is gone as well.
    public func removeComment(_ id: String, of threadId: String) async throws {
        try await ignoringGone { try await hub.removeComment(id) }
        await readAgain(threadId)
    }

    public func remove(_ threadId: String) async throws {
        try await ignoringGone { try await hub.removeThread(threadId) }
        drop(threadId)
    }

    private func ignoringGone(_ work: () async throws -> Void) async throws {
        do { try await work() } catch let error as HubError where error.status == 404 {}
    }
}
