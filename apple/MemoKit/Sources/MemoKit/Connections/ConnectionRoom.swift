import Foundation
import Observation

/// What the memos are connected to in the other apps of the hub. The hub keeps it, so changing it needs a connection.
@MainActor @Observable public final class ConnectionRoom {
    public enum Sending: Hashable, Sendable {
        case done(BlogDraft)
        /// The post was changed in the blog since, or is about to be published.
        case conflict
    }

    private static let maxParts = 10
    private static let longestWait = 60.0

    private var byPage: [String: [Connection]] = [:]
    private var pagesOfEvents: [String: [ConnectedPage]] = [:]
    /// Counts the changes, for whoever has read something here.
    public private(set) var news = 0
    @ObservationIgnored private let hub: HubClient
    @ObservationIgnored private let store: MemoStore

    public init(hub: HubClient, store: MemoStore) {
        self.hub = hub
        self.store = store
    }

    public subscript(pageId: String) -> [Connection] { byPage[pageId] ?? [] }

    /// A memo that the hub does not have yet is connected to nothing. Without a connection what was there stays.
    public func read(_ pageId: String) async {
        guard let page = store.pages[pageId], page.seq > 0, let found = try? await hub.readConnections(of: pageId) else { return }
        if byPage[pageId] != found { byPage[pageId] = found }
    }

    public func readPages(ofEvents uids: Set<String>) async {
        guard !uids.isEmpty, let found = try? await hub.readConnectedPages(ofEvents: uids.sorted()) else { return }
        let grouped = Dictionary(grouping: found, by: \.uid)
        for uid in uids where pagesOfEvents[uid] != grouped[uid] ?? [] { pagesOfEvents[uid] = grouped[uid] ?? [] }
    }

    private func pages(of event: CalendarEvent) -> [ConnectedPage] {
        (pagesOfEvents[event.uid] ?? []).filter { store.pages[$0.pageId].map { $0.trashedAt == nil } ?? false }
    }

    /// The memos of one time that an event happens, and of the event as a whole.
    public func own(of event: CalendarEvent) -> [ConnectedPage] {
        pages(of: event).filter { $0.occurrenceDate == nil || $0.occurrenceDate == event.occurrenceDate }
    }

    /// Those of its other times, the newest first.
    public func others(of event: CalendarEvent) -> [ConnectedPage] {
        pages(of: event).filter { $0.occurrenceDate != nil && $0.occurrenceDate != event.occurrenceDate }.sorted { ($0.occurrenceDate ?? "") > ($1.occurrenceDate ?? "") }
    }

    public func hearNews() { news += 1 }

    /// What the user has just written has to be at the hub before.
    public func connect(_ pageId: String, to target: ConnectionTarget) async throws {
        try await store.sendEverything()
        try await hub.connect(pageId, id: UUID().uuidString.lowercased(), to: target)
        await read(pageId)
        news += 1
    }

    public func disconnect(_ id: String) async throws {
        try await hub.disconnect(id)
        for (pageId, connections) in byPage { byPage[pageId] = connections.filter { $0.id != id } }
        for (uid, pages) in pagesOfEvents { pagesOfEvents[uid] = pages.filter { $0.id != id } }
        news += 1
    }

    /// Makes a memo about something in the notes, and returns its id.
    public func make(_ title: String, about target: ConnectionTarget) async throws -> String {
        let id = UUID().uuidString.lowercased()
        var page: [String: JSON] = ["id": .string(id), "title": .string(title)]
        if let folder = store.pages.notesFolder {
            page["parentId"] = .string(folder.id)
            page["position"] = .string(store.pages.lastPosition(in: folder.id))
        }
        try await hub.clip(page, to: target)
        await store.sync()
        news += 1
        return id
    }

    /// Sends a memo to the blog, where only its writers see it. The hub copies many pictures in parts, and says after how long the same request goes on.
    public func sendToBlog(_ pageId: String, id: String, isNew: Bool, overwrites: Bool) async throws -> Sending {
        try await store.sendEverything()
        var part = 1
        while true {
            do {
                let draft = try await hub.sendToBlog(pageId, id: id, isNew: isNew, overwrites: overwrites)
                await read(pageId)
                news += 1
                return .done(draft)
            } catch let error as HubError {
                if error.code == "BLOG_POST_CONFLICT" { return .conflict }
                guard error.status == 503, let seconds = error.retrySeconds, seconds <= Self.longestWait, part < Self.maxParts else { throw error }
                part += 1
                try await Task.sleep(for: .seconds(seconds))
            }
        }
    }
}
