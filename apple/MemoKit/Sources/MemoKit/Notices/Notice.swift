import Foundation

/// Something that the hub has told the user.
public struct Notice: Decodable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Decodable, Sendable {
        case reminder, mention, comment, reply, reaction, suggestion, invite, assigned, automation
        case accessRequest = "access_request"
        /// One that this version of the app does not know.
        case other

        public init(from decoder: any Decoder) throws { self = Kind(rawValue: (try? decoder.singleValueContainer().decode(String.self)) ?? "") ?? .other }
    }

    struct Actor: Decodable, Hashable { var name: String }

    public let id: Int
    public let kind: Kind
    public let pageId: String?
    let pageTitle: String?
    public let scheduleId: String?
    let actor: Actor?
    /// What it says depends on its kind.
    let data: JSON?
    public internal(set) var readAt: String?
    public let createdAt: String

    /// The conversation that it is about.
    public var threadId: String? { data?["threadId"].string }
    /// A request that somebody has already granted waits for nothing.
    public var waitsForAnswer: Bool { kind == .accessRequest && data?["isGranted"].bool != true }
}

/// What is still to ring. A template makes a row instead.
public struct Schedule: Decodable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Decodable, Sendable { case reminder, template }

    public var id: String
    public var pageId: String
    public var kind: Kind
    public var startsAt: String
    public var timeZone: String
    /// The date of a row that it belongs to. Missing for one in a text.
    public var propertyId: String?
    public var `repeat`: JSON?
    /// Missing when it is over.
    public var nextAt: String?
    /// `alarm` rings until somebody turns it off, also on a silent device.
    public var alert: String?
}

public enum NoticeShelf: String, CaseIterable, Sendable { case inbox, unread, archived }

/// When something rings again that is put off now.
public enum Snooze: String, CaseIterable, Sendable {
    case minutes, hour, morning

    public func end(from now: Date, in calendar: Calendar = .current) -> Date {
        switch self {
        case .minutes: return now.addingTimeInterval(10 * 60)
        case .hour: return now.addingTimeInterval(60 * 60)
        case .morning:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
            return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        }
    }
}

extension Words {
    public func title(of notice: Notice) -> String {
        let title = notice.pageTitle ?? notice.data?["title"].string ?? ""
        return title.isEmpty ? self("nameless") : title
    }

    /// Says what has happened there.
    public func detail(of notice: Notice) -> String {
        let data = notice.data ?? .null
        let name = notice.actor?.name ?? self("database.somebody")
        let said = CommentText.splitFiles(data["text"].string ?? "")
        let text = said.text.isEmpty ? said.files.map(\.name).joined(separator: ", ") : said.text
        func write(_ key: String, _ values: [String: WordValue] = [:]) -> String { self("notificationText.\(key)", values) }

        switch notice.kind {
        case .reminder: return data["at"].string.map { write("reminder", ["time": .text(Moment.whole($0))]) } ?? self("reminder")
        case .mention, .comment, .reply, .assigned: return write(notice.kind.rawValue, ["name": .text(name), "text": .text(text)])
        case .reaction: return write("reaction", ["name": .text(name), "emoji": .text(data["emoji"].string ?? ""), "text": .text(text)])
        case .suggestion:
            guard let outcome = data["outcome"].string else { return write("suggestion", ["name": .text(name), "text": .text(text)]) }
            return write(outcome == "accepted" ? "suggestionTaken" : "suggestionLeft", ["name": .text(name)])
        case .invite: return write("invite", ["name": .text(name)])
        case .accessRequest: return data["isGranted"].bool == true ? write("accessGranted") : write("accessRequest", ["name": .text(name)])
        case .automation:
            let automation = data["name"].string ?? ""
            return data["failure"].string == nil
                ? write("automation", ["name": .text(automation), "text": .text(text)]) : write("automationFailed", ["name": .text(automation)])
        case .other: return write("other")
        }
    }
}

struct NoticeList: Decodable, Sendable {
    var items: [Notice]
    var nextCursor: String?
    var unreadCount: Int
}

private struct UnreadCount: Decodable { var unreadCount: Int }

extension HubClient {
    private static let noticeCount = 30
    private static func schedulePath(_ id: String, _ part: String) -> String { "/api/memo/schedules/\(escape(id))/\(part)" }

    func readNotices(_ shelf: NoticeShelf, after cursor: String?) async throws -> NoticeList {
        try await send(.get, "/api/memo/notifications", query: ["state": shelf.rawValue, "cursor": cursor, "limit": String(Self.noticeCount)])
    }

    /// Without `ids` it is about all of them, and with `value: false` it takes back. Returns how many are unread.
    private func change(_ part: String, _ ids: [Int]?, _ value: Bool) async throws -> Int {
        var body: [String: JSON] = ["value": .bool(value)]
        body["ids"] = ids.map { .array($0.map { .number(Double($0)) }) }
        let answer: UnreadCount = try await send(.post, "/api/memo/notifications/\(part)", body: .object(body))
        return answer.unreadCount
    }

    func setRead(_ ids: [Int]?, _ value: Bool) async throws -> Int { try await change("read", ids, value) }
    func setArchived(_ ids: [Int]?, _ value: Bool) async throws -> Int { try await change("archive", ids, value) }

    public func readSchedules() async throws -> [Schedule] { try await send(.get, "/api/memo/schedules") }
    /// Ends it, or only this time when it repeats.
    public func complete(_ scheduleId: String) async throws { try await perform(.post, Self.schedulePath(scheduleId, "complete")) }
    public func snooze(_ scheduleId: String, until: Date) async throws {
        try await perform(.post, Self.schedulePath(scheduleId, "snooze"), body: ["until": .string(Moment.write(until))])
    }

    /// Lets a template make rows by itself, from a moment on.
    public func repeatTemplate(_ templateId: String, from startsAt: String, in timeZone: String, _ rule: JSON) async throws -> Schedule {
        try await send(.put, Self.pagePath(templateId, "recurrence"), body: ["startsAt": .string(startsAt), "timeZone": .string(timeZone), "repeat": rule])
    }

    public func stopTemplate(_ templateId: String) async throws { try await perform(.delete, Self.pagePath(templateId, "recurrence")) }
}
