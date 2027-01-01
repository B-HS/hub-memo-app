import Foundation
import Testing

@testable import MemoKit

@Suite struct NoticeTests {
    private func read(_ text: String) throws -> Notice { try JSONDecoder().decode(Notice.self, from: Data(text.utf8)) }

    private func write(_ kind: String, data: String, actor: String = #"{"name":"이지우"}"#) throws -> String {
        let notice = try read(
            #"{"id":1,"kind":"\#(kind)","pageId":"p","pageTitle":null,"scheduleId":null,"actor":\#(actor),"data":\#(data),"readAt":null,"createdAt":"2026-12-31T00:00:00.000Z"}"#
        )
        return Words(.ko).detail(of: notice)
    }

    @Test func saysWhatHasHappened() throws {
        #expect(try write("comment", data: #"{"text":"좋아요"}"#) == "이지우님의 댓글: 좋아요")
        #expect(try write("comment", data: #"{"text":"![a.png](/app/f/x1)"}"#) == "이지우님의 댓글: a.png")
        #expect(try write("suggestion", data: #"{"outcome":"accepted"}"#) == "이지우님이 제안을 받아들였습니다")
        #expect(try write("access_request", data: #"{"isGranted":true}"#) == "권한 요청이 받아들여졌습니다")
        #expect(try write("automation", data: #"{"name":"정리","failure":"x"}"#, actor: "null") == "자동화가 멈췄습니다: 정리")
        #expect(try write("something_new", data: "null", actor: "null") == "새 소식이 있습니다")
    }

    @Test func ringsAgainInTheMorning() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Asia/Seoul"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 22, minute: 5)))
        #expect(Snooze.morning.end(from: now, in: calendar) == calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 9)))
        #expect(Snooze.minutes.end(from: now).timeIntervalSince(now) == 600)
    }
}
