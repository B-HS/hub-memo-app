import Foundation

public enum EventStatus: String, Codable, CaseIterable, Sendable { case confirmed, tentative, cancelled }

/// The colors that the calendar has for events and groups. The hub writes them as `bg-red-500`.
public enum EventColor: String, CaseIterable, Sendable {
    case red, orange, amber, green, emerald, blue, indigo, purple, pink

    public init?(name: String?) {
        guard let color = Self.allCases.first(where: { $0.name == name }) else { return nil }
        self = color
    }

    public var name: String { "bg-\(rawValue)-500" }
}

public struct CalendarGroup: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var color: String
    public var isVisible: Bool
}

/// How far a change of an event that repeats goes.
public enum EventScope: String, CaseIterable, Sendable { case one, following, all }

/// One time that an event happens. All times of one that repeats have the same `uid`.
public struct CalendarEvent: Codable, Hashable, Sendable, Identifiable {
    public var uid: String
    public var title: String
    public var description: String?
    public var location: String?
    public var startDate: String
    /// The last day. The hub ends an event of whole days on the day after it.
    public var endDate: String
    public var startTime: String?
    public var endTime: String?
    public var isAllDay: Bool
    public var groupId: String?
    public var status: EventStatus?
    public var color: String?
    public var rrule: JSON?
    /// Which of its times this is.
    public var occurrenceDate: String
    /// Only for one that a search has found: when it happens next.
    public var nextOccurrence: String?

    public var id: String { "\(uid):\(occurrenceDate)" }
    public var repeats: Bool { rrule != nil }
    public var place: EventPlace { EventPlace(uid: uid, date: occurrenceDate) }

    public init?(hub json: JSON) {
        guard let uid = json["uid"].string, let title = json["title"].string, let start = json["startDate"].string, let end = json["endDate"].string,
            Day.isDay(start), Day.isDay(end), let isAllDay = json["isAllDay"].bool
        else { return nil }
        self.uid = uid
        self.title = title
        description = json["description"].string
        location = json["location"].string
        startDate = start
        endDate = isAllDay ? max(start, Day.adding(-1, to: end)) : end
        startTime = json["startTime"].string
        endTime = json["endTime"].string
        self.isAllDay = isAllDay
        groupId = json["groupId"].string
        status = json["status"].string.flatMap { EventStatus(rawValue: $0.lowercased()) }
        color = json["color"].string
        rrule = json["rrule"].object.map(JSON.object)
        occurrenceDate = json["occurrenceDate"].string ?? start
        nextOccurrence = json["nextOccurrence"].string
    }

    /// The same event on another day on which it begins.
    public func moved(to day: String) -> CalendarEvent {
        var next = self
        next.startDate = day
        next.endDate = Day.adding(Day.between(startDate, endDate), to: day)
        next.occurrenceDate = day
        return next
    }

    /// Its rule without until when it goes on, since the days themselves show that.
    public var shownRule: JSON? {
        rrule.map { rule in .object((rule.object ?? [:]).filter { name, value in name != "count" && name != "until" && value.array?.isEmpty != true }) }
    }

    public func color(in groups: [CalendarGroup]) -> EventColor? { EventColor(name: color ?? groups.first { $0.id == groupId }?.color) }
}

/// What the form of an event has in it.
public struct EventDraft: Hashable, Sendable {
    public enum Field: String, Sendable { case title, description, location, startDate, endDate, startTime, endTime }
    public enum Problem: String, Sendable { case titleRequired, invalidDate, invalidTime, endDateBeforeStartDate, endTimeBeforeStartTime, invalidValue }

    /// Times of an event that turns out not to take whole days.
    public static let times = (start: "09:00", end: "10:00")

    public var title: String
    public var description = ""
    public var location = ""
    public var isAllDay = true
    public var startDate: String
    public var endDate: String
    public var startTime = Self.times.start
    public var endTime = Self.times.end
    public var groupId: String?
    public var color: String?

    public init(title: String = "", day: String) {
        self.title = title
        startDate = day
        endDate = day
    }

    public init(_ event: CalendarEvent) {
        title = event.title
        description = event.description ?? ""
        location = event.location ?? ""
        isAllDay = event.isAllDay
        startDate = event.startDate
        endDate = event.endDate
        startTime = event.startTime ?? ""
        endTime = event.endTime ?? ""
        groupId = event.groupId
        color = event.color
    }

    private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func isTime(_ text: String) -> Bool { text.wholeMatch(of: /(?:[01]\d|2[0-3]):[0-5]\d/) != nil }

    private func hasPeriod(of other: EventDraft) -> Bool {
        (startDate, endDate, startTime, endTime, isAllDay) == (other.startDate, other.endDate, other.startTime, other.endTime, other.isAllDay)
    }

    /// What is wrong. Other calendar apps can store an event that ends before it begins, so days and times that are still those of `opened` are fine.
    public func problems(since opened: EventDraft? = nil) -> [Field: Problem] {
        var problems: [Field: Problem] = [:]
        if Self.trim(title).isEmpty { problems[.title] = .titleRequired } else if Self.trim(title).count > 500 { problems[.title] = .invalidValue }
        if Self.trim(description).count > 5000 { problems[.description] = .invalidValue }
        if Self.trim(location).count > 500 { problems[.location] = .invalidValue }
        if let opened, hasPeriod(of: opened) { return problems }
        if !Day.isDay(startDate) { problems[.startDate] = .invalidDate }
        if !Day.isDay(endDate) { problems[.endDate] = .invalidDate } else if Day.isDay(startDate), endDate < startDate { problems[.endDate] = .endDateBeforeStartDate }
        if isAllDay { return problems }
        if !Self.isTime(startTime) { problems[.startTime] = .invalidTime }
        if !Self.isTime(endTime) { problems[.endTime] = .invalidTime } else if startDate == endDate, Self.isTime(startTime), endTime <= startTime {
            problems[.endTime] = .endTimeBeforeStartTime
        }
        return problems
    }

    /// The days, the times and whether they are whole days always go to the hub together.
    static func period(_ startDate: String, _ endDate: String, _ startTime: String?, _ endTime: String?, isAllDay: Bool) -> [String: JSON] {
        var values: [String: JSON] = ["startDate": .string(startDate), "endDate": .string(isAllDay ? Day.adding(1, to: endDate) : endDate), "isAllDay": .bool(isAllDay)]
        if !isAllDay {
            if let startTime { values["startTime"] = .string(startTime) }
            if let endTime { values["endTime"] = .string(endTime) }
        }
        return values
    }

    private var period: [String: JSON] { Self.period(startDate, endDate, startTime, endTime, isAllDay: isAllDay) }

    /// What the hub needs for a new event.
    public var created: [String: JSON] {
        var values = period
        values["title"] = .string(Self.trim(title))
        values["groupId"] = .optional(groupId)
        if !Self.trim(description).isEmpty { values["description"] = .string(Self.trim(description)) }
        if !Self.trim(location).isEmpty { values["location"] = .string(Self.trim(location)) }
        if let color { values["color"] = .string(color) }
        return values
    }

    /// What is different from `opened`. Days that did not change stay out, because those of one time would move an event that repeats.
    public func changes(since opened: EventDraft) -> [String: JSON] {
        var values: [String: JSON] = [:]
        if Self.trim(title) != Self.trim(opened.title) { values["title"] = .string(Self.trim(title)) }
        if Self.trim(description) != Self.trim(opened.description) { values["description"] = .string(Self.trim(description)) }
        if Self.trim(location) != Self.trim(opened.location) { values["location"] = .string(Self.trim(location)) }
        if groupId != opened.groupId { values["groupId"] = .optional(groupId) }
        if color != opened.color { values["color"] = .optional(color) }
        if !hasPeriod(of: opened) { values.merge(period) { $1 } }
        return values
    }
}

extension CalendarEvent {
    /// What the hub needs to put it where a bar was dragged to.
    public func changes(after change: BarChange) -> [String: JSON] {
        let bar = CalendarItem(self).changing(change)
        return EventDraft.period(bar.from, bar.to, startTime, endTime, isAllDay: isAllDay)
    }
}
