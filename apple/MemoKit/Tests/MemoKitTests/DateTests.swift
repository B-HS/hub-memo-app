import MemoKit
import Testing

@Suite struct DateTests {
    @Test(arguments: [
        ("회의 2027년 1월 5일 오후 3시 30분", "2027-01-05", 15, 30), ("내일 14:05", "2027-01-01", 14, 5), ("Jan 5th at 3pm", "2026-01-05", 15, 0),
        ("1월 5일(월) 9시", "2027-01-05", 9, 0), ("2027/2/28", "2027-02-28", nil, 0), ("明日 午前10時", "2027-01-01", 10, 0),
    ] as [(String, String, Int?, Int)]) func datesAreFound(_ text: String, _ day: String, _ hour: Int?, _ minute: Int) {
        let today = text.hasPrefix("Jan") ? "2026-01-02" : "2026-12-31"
        #expect(Detected.find(in: text, today: today).map(\.kind) == [.date(day: day, hour: hour, minute: minute)])
    }

    @Test func phoneNumbersAreFound() {
        let found = Detected.find(in: "전화 010-1234-5678, 대표 1588-1234", today: "2026-12-31")
        #expect(found.map(\.kind) == [.phone("01012345678"), .phone("15881234")])
        #expect(found.first?.range == 3..<16)
    }

    @Test(arguments: ["내일 가자", "13월 40일", "값은 1234567", "2027-02-30"]) func otherTextStays(_ text: String) {
        #expect(Detected.find(in: text, today: "2026-12-31").isEmpty)
    }

    @Test func aReminderIsReadAndWritten() throws {
        let date = try #require(MemoDate(["from": "2027-01-05", "reminder": ["before": "P1D", "repeat": ["freq": "WEEKLY", "byDay": ["MO", "TU", "WE", "TH", "FR"]]]]))
        #expect(date.reminder?.lead(hasTime: false) == "P1D")
        #expect(MemoReminder.findRepeat(date.reminder?.repeat ?? .null) == "weekdays")
        #expect(MemoReminder.findRepeat(["freq": "WEEKLY", "interval": 2]) == nil)
        #expect(MemoReminder("PT60M")?.lead(hasTime: true) == "PT1H")
        #expect(MemoDate(date.json) == date)
    }

    @Test func theEarlierEndComesFirst() {
        let date = MemoDate(from: "2027-01-05").with(from: "2027-01-05", to: "2027-01-02")
        #expect(date.from == "2027-01-02")
        #expect(date.to == "2027-01-05")
        #expect(MemoDate.time(of: MemoDate.make("2027-01-05", "13:20")) == "13:20")
    }
}
