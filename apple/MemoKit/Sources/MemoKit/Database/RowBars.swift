import Foundation

/// Where calendars and timelines read the days of a row. `end` is a property of its own for the last day.
public struct DateSource: Hashable, Sendable {
    public let start: MemoProperty
    public let end: MemoProperty?

    /// Whether the user can move bars, which writes the dates.
    public var canMove: Bool { start.type == .date && start.madeBy == nil && (end.map { $0.type == .date && $0.madeBy == nil } ?? true) }
}

/// Days from one to another, both included.
public protocol DayBar {
    var from: String { get set }
    var to: String { get set }
}

public struct RowBar: DayBar, Hashable, Sendable, Identifiable {
    public let page: MemoPage
    public var from: String
    public var to: String
    public var id: String { page.id }
}

/// A bar in a part of the calendar. `start` counts days from the first one that is shown.
public struct PlacedBar<Bar: DayBar> {
    public let bar: Bar
    public let start: Int
    public let span: Int
    public let isStart: Bool
    public let isEnd: Bool
    public let lane: Int
}

extension PlacedBar: Sendable where Bar: Sendable {}

/// What a drag does: it moves the whole bar, or one of its ends.
public struct BarChange: Hashable, Sendable {
    public enum Kind: Sendable { case move, start, end }

    public var kind: Kind
    public var days: Int

    public init(_ kind: Kind, days: Int) {
        self.kind = kind
        self.days = days
    }
}

extension DayBar {
    /// Keeps an end from going past the other one.
    public func changing(_ change: BarChange) -> Self {
        var next = self
        if change.kind != .end { next.from = Day.adding(change.days, to: from) }
        if change.kind != .start { next.to = Day.adding(change.days, to: to) }
        if next.from > next.to { if change.kind == .start { next.from = to } else { next.to = from } }
        return next
    }
}

extension MemoSource {
    public var dateProperties: [MemoProperty] { shownProperties.filter { $0.type?.isDate == true } }

    /// The dates that a view goes by. Without a choice it is the first date that the user writes.
    public func dateSource(of view: MemoView) -> DateSource? {
        let dates = dateProperties
        let look = view.look
        guard let start = dates.first(where: { $0.id == look.datePropertyId }) ?? dates.first(where: { $0.type == .date }) else { return nil }
        return DateSource(start: start, end: dates.first { $0.id == look.endPropertyId && $0.id != start.id })
    }
}

extension MemoSource {
    /// Where a map finds its rows.
    public func placeProperty(of view: MemoView) -> MemoProperty? {
        let places = shownProperties.filter { $0.type == .place }
        return places.first { $0.id == view.look.mapPropertyId } ?? places.first
    }
}

extension DateSource {
    public func bar(of page: MemoPage) -> RowBar? {
        guard let date = page.value(of: start)?.date else { return nil }
        let from = MemoDate.day(of: date.from)
        let last = end.map { page.value(of: $0)?.date?.from } ?? date.to
        let to = last.map(MemoDate.day) ?? from
        return RowBar(page: page, from: from, to: max(from, to))
    }

    /// The same time of the day some days away.
    private static func shift(_ moment: String, _ days: Int) -> String {
        if Day.isDay(moment) { return Day.adding(days, to: moment) }
        guard let date = Moment.read(moment), let next = Calendar.current.date(byAdding: .day, value: days, to: date) else { return moment }
        return Moment.write(next)
    }

    /// What a row has to have after a drag.
    public func values(of page: MemoPage, after change: BarChange) -> [String: JSON] {
        guard let date = page.value(of: start)?.date, let bar = bar(of: page) else { return [:] }
        let next = bar.changing(change)
        var moved = date
        moved.from = Self.shift(date.from, Day.between(bar.from, next.from))
        let toDays = Day.between(bar.to, next.to)
        guard let end else {
            moved.to = next.from == next.to && (date.to == nil || change.kind != .move) ? nil : Self.shift(date.to ?? date.from, toDays)
            return [start.id: RowValue.date(moved).json]
        }
        var values: [String: JSON] = next.from == bar.from ? [:] : [start.id: RowValue.date(moved).json]
        if toDays != 0 {
            let last = page.value(of: end)?.date
            values[end.id] = RowValue.date(MemoDate(from: Self.shift(last?.from ?? date.from, toDays), timeZone: last?.timeZone ?? date.timeZone)).json
        }
        return values
    }
}

/// Puts bars side by side into the days from `firstDay` on. Bars on the same day get different lanes, the longest one the first.
public func placeBars<Bar: DayBar>(_ bars: [Bar], from firstDay: String, length: Int) -> [PlacedBar<Bar>] {
    var placed: [PlacedBar<Bar>] = []
    for bar in bars.sorted(by: { $0.from == $1.from ? $0.to > $1.to : $0.from < $1.from }) {
        let (first, last) = (Day.between(firstDay, bar.from), Day.between(firstDay, bar.to))
        if last < 0 || first >= length { continue }
        let start = max(0, first)
        let span = min(last, length - 1) - start + 1
        let taken = Set(placed.filter { start < $0.start + $0.span && $0.start < start + span }.map(\.lane))
        let lane = (0...).first { !taken.contains($0) } ?? 0
        placed.append(PlacedBar(bar: bar, start: start, span: span, isStart: first >= 0, isEnd: last < length, lane: lane))
    }
    return placed
}

extension MemoCalendar {
    /// The weeks that a month touches, as their first days.
    public func weeks(ofMonth day: String) -> [String] {
        let month = Day.monthStart(day)
        let first = firstDay(of: .week, with: month)
        let end = Day.adding(months: 1, to: month)
        return stride(from: 0, to: Day.between(first, end), by: 7).map { Day.adding($0, to: first) }
    }

    /// The first days of the periods in a range, the one that the range begins with included.
    public func periodStarts(from firstDay: String, length: Int, _ unit: DateUnit) -> [String] {
        let first = self.firstDay(of: unit, with: firstDay)
        let end = Day.adding(length, to: firstDay)
        var starts: [String] = []
        for index in 0... {
            let day = Self.adding(index, unit, to: first)
            if day >= end { break }
            starts.append(day)
        }
        return starts
    }

    /// The first days of all periods from one up to another one, or `nil` when there are more than `limit`.
    static func periods(from first: String, to last: String, _ unit: DateUnit, limit: Int) -> [String]? {
        var days: [String] = []
        for index in 0...limit {
            let day = adding(index, unit, to: first)
            if day > last { return days }
            days.append(day)
        }
        return nil
    }
}

/// How a timeline draws a scale: how wide a day is, how many months are there at once, and what its lines stand for.
public enum TimelineScale: String, CaseIterable, Sendable {
    case day, week, month, quarter, year

    /// Hours and two weeks look like the scale next to them.
    public init(_ scale: MemoScale?) {
        self = switch scale {
        case .hours, .day: .day
        case .month: .month
        case .quarter: .quarter
        case .year: .year
        case .week, .twoWeeks, nil: .week
        }
    }

    public var dayWidth: Double {
        switch self {
        case .day: 44
        case .week: 20
        case .month: 8
        case .quarter: 4
        case .year: 1.5
        }
    }

    public var months: Int {
        switch self {
        case .day: 2
        case .week: 4
        case .month: 12
        case .quarter: 24
        case .year: 60
        }
    }

    public var line: DateUnit {
        switch self {
        case .day: .day
        case .week: .week
        case .month, .quarter: .month
        case .year: .year
        }
    }
}

extension MemoSource {
    /// The relation that leads to the rows that have to be done before a row.
    public var blockerProperty: MemoProperty? { property(settings["dependencies"]["relationId"].string).flatMap { $0.type == .relation ? $0 : nil } }
}
