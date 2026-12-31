import Foundation

/// Something on the calendar.
public struct CalendarItem: DayBar, Hashable, Sendable, Identifiable {
    public enum Subject: Hashable, Sendable {
        case event(CalendarEvent)
        /// The date of a row.
        case row(MemoPage, MemoSource, DateSource, isDone: Bool)
        case reminder(MemoPage, Schedule)
    }

    public let id: String
    public var from: String
    public var to: String
    /// When it begins, or `nil` for whole days.
    public var time: String?
    public let subject: Subject

    public init(_ event: CalendarEvent) {
        id = event.id
        from = event.startDate
        to = max(event.startDate, event.endDate)
        time = event.isAllDay ? nil : event.startTime
        subject = .event(event)
    }

    fileprivate init(id: String, from: String, to: String, time: String?, _ subject: Subject) {
        self.id = id
        self.from = from
        self.to = max(from, to)
        self.time = time
        self.subject = subject
    }

    public var event: CalendarEvent? { if case .event(let event) = subject { event } else { nil } }

    public var page: MemoPage? {
        switch subject {
        case .event: nil
        case .row(let page, _, _, _), .reminder(let page, _): page
        }
    }

    public var isOver: Bool {
        switch subject {
        case .event(let event): event.status == .cancelled
        case .row(_, _, _, let isDone): isDone
        case .reminder: false
        }
    }

    public func isOn(_ day: String) -> Bool { from <= day && to >= day }
}

extension Moment {
    /// Which day and which minute it is where the clocks of `timeZone` are. A day without a time is the same everywhere.
    static func split(_ moment: String, in timeZone: TimeZone) -> (day: String, time: String?) {
        guard !Day.isDay(moment), let date = read(moment) else { return (String(moment.prefix(10)), nil) }
        let day = Day.of(date, in: timeZone)
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + timeZone.secondsFromGMT(for: date)
        let rest = seconds - Day.floorDivide(seconds, Day.secondsOfDay) * Day.secondsOfDay
        return (day, "\(Day.pad(rest / 3600, 2)):\(Day.pad(rest / 60 % 60, 2))")
    }
}

extension MemoSource {
    /// The date that its rows stand on: that of its first calendar or timeline, or the one that its tasks are due on.
    public func calendarDates(in views: ViewMap) -> DateSource? {
        let view = views.values.filter { $0.sourceId == id && $0.blockId == nil && ($0.type == .calendar || $0.type == .timeline) }
            .min { ($0.position, $0.id) < ($1.position, $1.id) }
        if let view { return dateSource(of: view) }
        let dates = shownProperties.filter { $0.type == .date }
        return (dates.first { $0.id == settings["tasks"]["dateId"].string } ?? dates.first).map { DateSource(start: $0, end: nil) }
    }
}

/// The rows of all databases that have a date.
public func listRowItems(_ pages: PageMap, _ sources: SourceMap, _ views: ViewMap, in timeZone: TimeZone) -> [CalendarItem] {
    let dated = sources.compactMapValues { source in source.trashedAt == nil ? source.calendarDates(in: views).map { (source, $0) } : nil }
    if dated.isEmpty { return [] }
    return pages.values.compactMap { page in
        guard page.isListed, let (source, dates) = page.sourceId.flatMap({ dated[$0] }), let date = page.value(of: dates.start)?.date else { return nil }
        let (from, time) = Moment.split(date.from, in: timeZone)
        let last = dates.end.map { page.value(of: $0)?.date?.from } ?? date.to
        return CalendarItem(
            id: "row:\(page.id)", from: from, to: last.map { Moment.split($0, in: timeZone).day } ?? from, time: time,
            .row(page, source, dates, isDone: page.isDone(in: source)))
    }
}

/// What is still to ring. The reminder of a date that is on the calendar itself is left out.
public func listReminderItems(_ schedules: [Schedule], _ pages: PageMap, beside rows: [CalendarItem], in timeZone: TimeZone) -> [CalendarItem] {
    let shown = Set(rows.compactMap { item in if case .row(let page, _, let dates, _) = item.subject { "\(page.id):\(dates.start.id)" } else { nil } })
    return schedules.compactMap { schedule in
        guard schedule.kind == .reminder, let nextAt = schedule.nextAt, let page = pages[schedule.pageId], !shown.contains("\(page.id):\(schedule.propertyId ?? "")")
        else { return nil }
        let (day, time) = Moment.split(nextAt, in: timeZone)
        return CalendarItem(id: "reminder:\(schedule.id)", from: day, to: day, time: time, .reminder(page, schedule))
    }
}

public struct AgendaDay: Hashable, Sendable, Identifiable {
    public let day: String
    public let items: [CalendarItem]
    public var id: String { day }
}

extension [CalendarItem] {
    /// Whole days first, then by the clock.
    public var byTime: [CalendarItem] { sorted { ($0.time ?? "", $0.from, $0.id) < ($1.time ?? "", $1.from, $1.id) } }

    /// Every day that has something on it, the first one also without. What has begun before has no time there.
    public func agenda(from day: String, count: Int) -> [AgendaDay] {
        (0..<count).compactMap { index in
            let on = Day.adding(index, to: day)
            let found = filter { $0.isOn(on) }.map { item in
                var item = item
                if item.from != on { item.time = nil }
                return item
            }
            return index == 0 || !found.isEmpty ? AgendaDay(day: on, items: found.byTime) : nil
        }
    }
}

/// Days from one to another, both included.
public struct DayRange: DayBar, Codable, Hashable, Sendable {
    public var from: String
    public var to: String

    public init(from: String, to: String) {
        self.from = from
        self.to = to
    }

    /// How many days the list below a day looks ahead.
    public static let agendaDays = 14

    /// The weeks around the month of a day, and what the list of its last day needs. All parts of the screen read the same days, so there is one request.
    public init(around day: String, in calendar: MemoCalendar) {
        let weeks = calendar.weeks(ofMonth: day)
        self.init(from: weeks.first ?? day, to: Day.adding(7 + Self.agendaDays - 1, to: weeks.last ?? day))
    }

    func touches(_ other: DayRange) -> Bool { from <= other.to && to >= other.from }

    /// The hub answers for so many days at a time.
    var parts: [DayRange] {
        let last = Day.adding(365, to: from)
        return to <= last ? [self] : [DayRange(from: from, to: last)] + DayRange(from: Day.adding(1, to: last), to: to).parts
    }
}
