import Foundation
import Testing

@testable import MemoKit

struct AlertPlanTests {
    private let now = Moment.read("2026-12-31T00:00:00.000Z")!

    private func schedule(_ id: String, _ nextAt: String?, _ rule: JSON? = nil, alert: String = "notification") -> Schedule {
        Schedule(id: id, pageId: "p-\(id)", kind: .reminder, startsAt: nextAt ?? "", timeZone: "Asia/Seoul", propertyId: nil, repeat: rule, nextAt: nextAt, alert: alert)
    }

    @Test func whatRepeatsIsSetSeveralTimes() {
        // A Thursday, at nine in the morning in Seoul the next day.
        let plan = AlertPlan(
            [schedule("a", "2027-01-01T00:00:00.000Z", MemoReminder.makeRepeat("weekdays")), schedule("b", "2026-12-31T05:00:00.000Z", alert: "alarm"), schedule("c", nil)], now: now
        ) { "제목 \($0)" }
        #expect(plan.alerts.first == PlannedAlert(scheduleId: "b", pageId: "p-b", title: "제목 p-b", at: Moment.read("2026-12-31T05:00:00.000Z")!, isAlarm: true))
        #expect(plan.alerts.map { Moment.write($0.at).prefix(10) }.prefix(4) == ["2026-12-31", "2027-01-01", "2027-01-04", "2027-01-05"])
        #expect(plan.alerts.count == 15 && plan.until == plan.alerts.last?.at)
    }

    @Test func theNearestOnesAreSet() {
        let many = (0..<70).map { schedule("s\($0)", Moment.write(now.addingTimeInterval(Double($0 + 1) * 3600))) }
        let plan = AlertPlan(many.reversed(), now: now) { _ in "" }
        #expect(plan.alerts.count == 50 && plan.alerts.last?.scheduleId == "s49" && plan.until == plan.alerts.last?.at)
        #expect(AlertPlan([], now: now) { _ in "" }.until > now)
    }

    @Test func aMonthWithoutThatDayIsLeftOut() {
        let plan = AlertPlan([schedule("a", "2027-01-31T00:00:00.000Z", ["freq": "MONTHLY"])], now: now) { _ in "" }
        #expect(plan.alerts.map { Moment.write($0.at).prefix(7) }.prefix(3) == ["2027-01", "2027-03", "2027-05"])
        let other = AlertPlan([schedule("a", "2027-01-31T00:00:00.000Z", ["freq": "WEEKLY", "interval": 2])], now: now) { _ in "" }
        #expect(other.alerts.count == 1 && other.until == other.alerts[0].at)
    }
}
