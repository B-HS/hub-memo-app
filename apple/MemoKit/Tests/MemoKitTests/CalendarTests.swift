import Foundation
import Testing

@testable import MemoKit

@Suite struct CalendarTests {
    private func event(_ more: String = "", from: String = "2026-12-31", to: String = "2027-01-02", isAllDay: Bool = true) throws -> CalendarEvent {
        let text = #"{"uid":"u","title":"회의","startDate":"\#(from)","endDate":"\#(to)","isAllDay":\#(isAllDay),"groupId":null\#(more)}"#
        return try #require(CalendarEvent(hub: try JSON(text: text)))
    }

    @Test func endsOnItsLastDay() throws {
        #expect(try event().endDate == "2027-01-01")
        #expect(try event(to: "2026-12-31").endDate == "2026-12-31")
        #expect(try event(to: "2026-12-31", isAllDay: false).endDate == "2026-12-31")
    }

    @Test func sendsDaysAndTimesTogether() throws {
        let timed = try event(#","startTime":"10:00","endTime":"11:00""#, to: "2026-12-31", isAllDay: false)
        let opened = EventDraft(timed)
        var draft = opened
        draft.title = " 회의 "
        #expect(draft.changes(since: opened).isEmpty)
        draft.endTime = "12:00"
        #expect(draft.changes(since: opened) == ["startDate": "2026-12-31", "endDate": "2026-12-31", "startTime": "10:00", "endTime": "12:00", "isAllDay": false])
        #expect(timed.changes(after: BarChange(.move, days: 1))["startDate"] == "2027-01-01")
        #expect(try event().changes(after: BarChange(.end, days: 1))["endDate"] == "2027-01-03")
    }

    @Test func findsWhatIsWrong() throws {
        var draft = EventDraft(day: "2026-12-31")
        #expect(draft.problems() == [.title: .titleRequired])
        draft.title = "회의"
        draft.isAllDay = false
        draft.endTime = "09:00"
        #expect(draft.problems() == [.endTime: .endTimeBeforeStartTime])
        #expect(draft.problems(since: draft).isEmpty)
        draft.endDate = "2026-12-30"
        #expect(draft.problems()[.endDate] == .endDateBeforeStartDate)
    }

    @Test func knowsHowItRepeats() throws {
        #expect(try event(#","rrule":{"freq":"WEEKLY","until":"2027-03-01"}"#).shownRule.flatMap(MemoReminder.findRepeat) == "weekly")
        #expect(try event(#","rrule":{"freq":"WEEKLY","interval":2}"#).shownRule.flatMap(MemoReminder.findRepeat) == nil)
    }

    @Test func listsTheDaysThatHaveSomething() throws {
        let long = CalendarItem(try event(#","startTime":"10:00","endTime":"11:00""#, isAllDay: false))
        let short = CalendarItem(try event(#","occurrenceDate":"2027-01-01""#, from: "2027-01-01", to: "2027-01-02"))
        let days = [long, short].agenda(from: "2026-12-30", count: 14)
        #expect(days.map(\.day) == ["2026-12-30", "2026-12-31", "2027-01-01", "2027-01-02"])
        #expect(days[1].items.map(\.time) == ["10:00"] && days[2].items.map(\.time) == [nil, nil])
    }

    @Test @MainActor func keepsTheNewestRanges() throws {
        var kept = CalendarRoom.Kept()
        let first = DayRange(from: "2026-12-01", to: "2027-01-10")
        kept.keep([try event()], in: first)
        #expect(kept.events(in: DayRange(from: "2027-01-01", to: "2027-02-10"))?.count == 1)
        #expect(kept.events(in: DayRange(from: "2027-01-02", to: "2027-02-10"))?.isEmpty == true)
        #expect(kept.events(in: DayRange(from: "2027-02-01", to: "2027-02-10")) == nil)
        for month in 1...12 { kept.keep([], in: DayRange(from: Day.adding(months: month, to: "2027-01-01"), to: Day.adding(months: month, to: "2027-01-31"))) }
        #expect(kept.parts.count == 12 && !kept.parts.contains { $0.range == first })
        #expect(try JSON(encoding: kept).read(CalendarRoom.Kept.self) == kept)
    }

    @Test func asksForAYearAtATime() {
        #expect(DayRange(from: "2026-01-01", to: "2027-01-01").parts.count == 1)
        #expect(DayRange(from: "2026-01-01", to: "2027-01-02").parts.last == DayRange(from: "2027-01-02", to: "2027-01-02"))
    }

    @Test func readsMomentsByTheClocksOfTheCalendar() throws {
        let zone = try #require(TimeZone(identifier: "Asia/Seoul"))
        #expect(Moment.split("2026-12-31T15:30:00.000Z", in: zone) == ("2027-01-01", "00:30"))
        #expect(Moment.split("2026-12-31", in: zone) == ("2026-12-31", nil))
    }

    @Test func readsWhatAMemoIsConnectedTo() throws {
        let text = #"{"id":"c","pageId":"p","title":"회의","kind":"event","uid":"u","occurrenceDate":null,"detail":{"startDate":"2026-12-31","endDate":"2027-01-01","isAllDay":true}}"#
        let connection: Connection = try #require(try JSON(text: text).read())
        #expect(connection.target == .event(uid: "u", occurrenceDate: nil) && connection.days == DayRange(from: "2026-12-31", to: "2026-12-31"))
        let unheard: Connection? = try JSON(text: #"{"id":"c","title":"","kind":"moon"}"#).read()
        #expect(unheard == nil)
    }
}
