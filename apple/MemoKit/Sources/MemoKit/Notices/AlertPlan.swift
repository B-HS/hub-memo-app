import Foundation

/// Something that a device rings by itself, so that it comes in time without a connection.
public struct PlannedAlert: Hashable, Sendable, Identifiable {
    public let scheduleId: String
    public let pageId: String
    public let title: String
    public let at: Date
    /// Rings until somebody turns it off.
    public let isAlarm: Bool

    public var id: String { "\(scheduleId) \(Moment.write(at))" }

    public init(scheduleId: String, pageId: String, title: String, at: Date, isAlarm: Bool) {
        self.scheduleId = scheduleId
        self.pageId = pageId
        self.title = title
        self.at = at
        self.isAlarm = isAlarm
    }
}

/// What comes next, and until when that is everything.
public struct AlertPlan: Hashable, Sendable {
    /// iOS keeps 64 for an app, and some are left for what is put off.
    public static let limit = 50
    private static let repeatCount = 14
    private static let horizon = 365.0 * 24 * 60 * 60

    public private(set) var alerts: [PlannedAlert] = []
    /// The hub tells the device of everything that comes later.
    public private(set) var until: Date

    public init(_ schedules: [Schedule], now: Date = Date(), title: (String) -> String) {
        until = now.addingTimeInterval(Self.horizon)
        var all: [PlannedAlert] = []
        for schedule in schedules where schedule.kind == .reminder {
            guard let first = schedule.nextAt.flatMap(Moment.read) else { continue }
            let (times, isWhole) = Self.times(from: first, schedule)
            if !isWhole, let last = times.last { until = min(until, last) }
            let name = title(schedule.pageId)
            all += times.filter { $0 > now }.map {
                PlannedAlert(scheduleId: schedule.id, pageId: schedule.pageId, title: name, at: $0, isAlarm: schedule.alert == "alarm")
            }
        }
        all.sort { ($0.at, $0.id) < ($1.at, $1.id) }
        if all.count > Self.limit { until = min(until, all[Self.limit - 1].at) }
        alerts = Array(all.prefix { $0.at <= until }.prefix(Self.limit))
    }

    /// The next times of something, and whether there are no more. Of a rule that the app does not know only the first one is there.
    private static func times(from first: Date, _ schedule: Schedule) -> ([Date], isWhole: Bool) {
        guard let rule = schedule.repeat, !rule.isNull else { return ([first], true) }
        guard let choice = MemoReminder.findRepeat(rule) else { return ([first], false) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: schedule.timeZone) ?? .current
        var times = [first]
        var step = 0
        while times.count < repeatCount, step < repeatCount * 3 {
            step += 1
            let next: Date? =
                switch choice {
                case "daily", "weekdays": calendar.date(byAdding: .day, value: step, to: first)
                case "weekly": calendar.date(byAdding: .day, value: step * 7, to: first)
                case "monthly": calendar.date(byAdding: .month, value: step, to: first)
                default: calendar.date(byAdding: .year, value: step, to: first)
                }
            guard let next else { break }
            if choice == "weekdays", [1, 7].contains(calendar.component(.weekday, from: next)) { continue }
            // A month without that day is left out.
            if ["monthly", "yearly"].contains(choice), calendar.component(.day, from: next) != calendar.component(.day, from: first) { continue }
            times.append(next)
        }
        return (times, false)
    }
}

/// A browser or an app that the hub knows of.
public struct MemoDevice: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    /// Whether the hub can tell it something while it is closed.
    public let isReachable: Bool
    public let lastUsedAt: String
}

/// How this device is now.
public struct DeviceNote: Hashable, Sendable {
    /// Where Apple brings what the hub has to tell.
    public struct Address: Hashable, Sendable {
        public var token: String
        public var topic: String
        /// Whether the app came from Xcode.
        public var isSandbox: Bool

        public init(token: String, topic: String, isSandbox: Bool) { (self.token, self.topic, self.isSandbox) = (token, topic, isSandbox) }
    }

    public var platform: String
    public var name: String
    public var apns: Address?
    public var armedSeq: Int
    public var armedUntil: Date?

    public init(platform: String, name: String, apns: Address?, armedSeq: Int, armedUntil: Date?) {
        (self.platform, self.name, self.apns, self.armedSeq, self.armedUntil) = (platform, name, apns, armedSeq, armedUntil)
    }

    var json: JSON {
        [
            "platform": .string(platform), "name": .string(name), "armedSeq": .number(Double(armedSeq)), "armedUntil": .optional(armedUntil.map(Moment.write)),
            "apns": apns.map { ["token": .string($0.token), "topic": .string($0.topic), "isSandbox": .bool($0.isSandbox)] } ?? .null,
        ]
    }
}

extension HubClient {
    private struct DeviceList: Decodable, Sendable { var items: [MemoDevice] }
    private struct Trial: Decodable, Sendable { var isDelivered: Bool }
    private static func devicePath(_ id: String) -> String { "/api/memo/devices/\(escape(id))" }

    public func readDevices() async throws -> [MemoDevice] { (try await send(.get, "/api/memo/devices") as DeviceList).items }
    public func note(_ device: DeviceNote, as id: String) async throws { try await perform(.put, Self.devicePath(id), body: device.json) }
    public func forgetDevice(_ id: String) async throws { try await perform(.delete, Self.devicePath(id)) }
    /// Lets a device show something, so that the user sees whether it arrives.
    public func tryDevice(_ id: String) async throws -> Bool { (try await send(.post, Self.devicePath(id) + "/test") as Trial).isDelivered }
}
