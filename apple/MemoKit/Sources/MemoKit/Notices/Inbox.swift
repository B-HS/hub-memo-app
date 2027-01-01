import Foundation
import Observation

/// What the user was told, and what is still to ring. The hub keeps both, so whatever changes them needs a connection.
@MainActor @Observable public final class Inbox {
    public struct Shelf: Sendable {
        public fileprivate(set) var notices: [Notice]?
        public fileprivate(set) var hasFailed = false
        public fileprivate(set) var cursor: String?
    }

    /// How much the user has not seen yet. `0` until the hub has answered.
    public private(set) var unreadCount = 0
    public private(set) var schedules: [Schedule]?
    public private(set) var hasMissedSchedules = false
    private var shelves: [NoticeShelf: Shelf] = [:]
    @ObservationIgnored private let hub: HubClient

    public init(hub: HubClient) { self.hub = hub }

    public subscript(_ shelf: NoticeShelf) -> Shelf { shelves[shelf] ?? Shelf() }

    /// Reads the first ones again, or those that come after what is here.
    public func read(_ name: NoticeShelf, isMore: Bool = false) async {
        let cursor = isMore ? self[name].cursor : nil
        if isMore, cursor == nil { return }
        shelves[name, default: Shelf()].hasFailed = false
        do {
            let answer = try await hub.readNotices(name, after: cursor)
            var shelf = self[name]
            let known = isMore ? shelf.notices ?? [] : []
            shelf.notices = known + answer.items.filter { item in !known.contains { $0.id == item.id } }
            shelf.cursor = answer.nextCursor
            shelves[name] = shelf
            unreadCount = answer.unreadCount
        } catch { if !Task.isCancelled { shelves[name, default: Shelf()].hasFailed = true } }
    }

    public func readSchedules() async {
        hasMissedSchedules = false
        do { schedules = try await hub.readSchedules() } catch { if !Task.isCancelled { hasMissedSchedules = true } }
    }

    /// Shows at once what the hub has done. A shelf is read again when it is opened.
    private func show(_ change: (inout Notice) -> Bool) {
        for (name, shelf) in shelves {
            shelves[name]?.notices = shelf.notices?.compactMap {
                var notice = $0
                return change(&notice) ? notice : nil
            }
        }
    }

    /// Without `ids` it is about all of them.
    public func setRead(_ ids: [Int]? = nil, _ value: Bool = true) async throws {
        unreadCount = try await hub.setRead(ids, value)
        let now = Moment.write(Date())
        show { notice in
            if ids?.contains(notice.id) ?? true { notice.readAt = value ? notice.readAt ?? now : nil }
            return true
        }
    }

    public func setArchived(_ ids: [Int], _ value: Bool = true) async throws {
        unreadCount = try await hub.setArchived(ids, value)
        show { !ids.contains($0.id) }
    }

    public func complete(_ scheduleId: String) async throws {
        try await hub.complete(scheduleId)
        await finish(scheduleId)
    }

    public func snooze(_ scheduleId: String, until: Date) async throws {
        try await hub.snooze(scheduleId, until: until)
        await finish(scheduleId)
    }

    /// When a template makes a row by itself.
    public func rule(ofTemplate id: String) -> Schedule? { schedules?.first { $0.kind == .template && $0.pageId == id } }

    /// Lets a template make rows by itself from a moment on. Without a rule it stops.
    public func setRule(ofTemplate id: String, from startsAt: String, timeZone: String, _ rule: JSON?) async throws {
        if let rule { _ = try await hub.repeatTemplate(id, from: startsAt, in: timeZone, rule) } else { try await hub.stopTemplate(id) }
        await readSchedules()
    }

    private func finish(_ scheduleId: String) async {
        show { $0.scheduleId != scheduleId }
        await readSchedules()
        await read(.inbox)
    }
}
