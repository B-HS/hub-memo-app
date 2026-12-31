import CryptoKit
import MemoKit
import SwiftUI

#if os(iOS)
    import AlarmKit
    import AppIntents

    @available(iOS 26.1, *) nonisolated struct ReminderAlarm: AlarmMetadata {}

    /// Lets an alarm ring again in ten minutes.
    nonisolated struct SnoozeAlarmIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "10분 뒤에 다시"
        static let isDiscoverable = false

        @Parameter(title: "Reminder") var scheduleId: String

        init() {}
        init(scheduleId: String) { self.scheduleId = scheduleId }

        func perform() async throws -> some IntentResult {
            await AppModel.current?.perform(.snooze, on: scheduleId)
            return .result()
        }
    }
#endif

/// Alarms that ring until somebody turns them off, also on a silent iPhone. Where the system has none, a notification takes their place.
enum AlarmClock {
    static var isAllowed: Bool {
        #if os(iOS)
            if #available(iOS 26.1, *) { return AlarmManager.shared.authorizationState == .authorized }
        #endif
        return false
    }

    /// Asks the user, which the system does once.
    static func ask() async {
        #if os(iOS)
            if #available(iOS 26.1, *) { _ = try? await AlarmManager.shared.requestAuthorization() }
        #endif
    }

    /// Sets these in place of the ones before.
    static func set(_ alerts: [PlannedAlert], words: Words) async {
        #if os(iOS)
            guard #available(iOS 26.1, *), isAllowed else { return }
            let clock = AlarmManager.shared
            let wanted = Dictionary(alerts.map { (id(of: $0), $0) }) { first, _ in first }
            let set = (try? clock.alarms) ?? []
            for alarm in set where alarm.state == .scheduled { try? clock.cancel(id: alarm.id) }
            for (id, alert) in wanted {
                let name = alert.title.isEmpty ? words("pushApp") : alert.title
                let snooze = AlarmButton(text: "\(words("snooze.minutes"))", textColor: .white, systemImageName: "clock.arrow.circlepath")
                let look = AlarmPresentation.Alert(title: "\(name)", secondaryButton: snooze, secondaryButtonBehavior: .custom)
                let attributes = AlarmAttributes<ReminderAlarm>(presentation: AlarmPresentation(alert: look), metadata: nil, tintColor: .black)
                let configuration = AlarmManager.AlarmConfiguration<ReminderAlarm>.alarm(
                    schedule: .fixed(alert.at), attributes: attributes, stopIntent: nil, secondaryIntent: SnoozeAlarmIntent(scheduleId: alert.scheduleId), sound: .default)
                do { _ = try await clock.schedule(id: id, configuration: configuration) } catch { Log.error("알람을 걸지 못했다", error) }
            }
        #endif
    }

    /// The same alarm always gets the same name.
    private static func id(of alert: PlannedAlert) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(alert.id.utf8)).prefix(16))
        return bytes.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}
