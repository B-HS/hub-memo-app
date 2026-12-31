import Foundation

/// When a date tells the user of itself, and how often.
public struct MemoReminder: Hashable, Sendable {
    /// How long before the date, as `PT15M` or `P1D`.
    public var before: String
    public var alert: String
    /// How it comes again, as iCalendar says it. What the app does not know of a rule stays in it.
    public var `repeat`: JSON

    public init(before: String, alert: String = "notification", repeat: JSON = .null) {
        self.before = before
        self.alert = alert
        self.repeat = `repeat`
    }

    /// A text alone says how long before.
    public init?(_ json: JSON) {
        if let before = json.string { self.init(before: before) } else if json.object != nil {
            self.init(before: json["before"].string ?? "PT0M", alert: json["alert"].string ?? "notification", repeat: json["repeat"])
        } else {
            return nil
        }
    }

    public var json: JSON { ["before": .string(before), "alert": .string(alert), "repeat": `repeat`] }

    /// Before a moment, and before nine in the morning of a day without a time.
    public static let timedLeads = ["PT0M", "PT5M", "PT10M", "PT30M", "PT1H", "P1D"]
    public static let dayLeads = ["PT0M", "P1D", "P2D", "P7D"]
    public static let repeats = ["daily", "weekdays", "weekly", "monthly", "yearly"]
    private static let workdays = ["MO", "TU", "WE", "TH", "FR"]

    /// `nil` for what is no period.
    public static func countMinutes(_ period: String) -> Int? {
        guard let match = period.wholeMatch(of: /P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:0S)?)?/) else { return nil }
        let units = [(match.1, 7 * 24 * 60), (match.2, 24 * 60), (match.3, 60), (match.4, 1)]
        return units.reduce(0) { $0 + ($1.0.flatMap { Int($0) } ?? 0) * $1.1 }
    }

    /// The choice that means the same, however the period is written.
    public func lead(hasTime: Bool) -> String? {
        (hasTime ? Self.timedLeads : Self.dayLeads).first { Self.countMinutes($0) == Self.countMinutes(before) }
    }

    public static func makeRepeat(_ choice: String) -> JSON {
        switch choice {
        case "daily": ["freq": "DAILY"]
        case "weekdays": ["freq": "WEEKLY", "byDay": .array(workdays.map(JSON.string))]
        case "weekly": ["freq": "WEEKLY"]
        case "monthly": ["freq": "MONTHLY"]
        default: ["freq": "YEARLY"]
        }
    }

    /// `nil` for a rule that the app does not offer, such as every second week.
    public static func findRepeat(_ rule: JSON) -> String? {
        guard let values = rule.object, values["interval"]?.int ?? 1 == 1 else { return nil }
        guard values.allSatisfy({ ["freq", "interval", "byDay"].contains($0.key) || $0.value.isNull }) else { return nil }
        let days = Set(rule["byDay"].strings ?? [])
        return repeats.first { choice in
            let own = makeRepeat(choice)
            return own["freq"] == rule["freq"] && Set(own["byDay"].strings ?? []) == days
        }
    }
}

/// `from` and `to` are both days as `2027-02-03`, or both moments as `2027-02-03T04:00:00.000Z`.
public struct MemoDate: Hashable, Sendable {
    /// The time that a day gets when it needs one.
    public static let firstTime = "09:00"

    public var from: String
    public var to: String?
    public var timeZone: String?
    public var reminder: MemoReminder?

    public init(from: String, to: String? = nil, timeZone: String? = nil, reminder: MemoReminder? = nil) {
        self.from = from
        self.to = to
        self.timeZone = timeZone
        self.reminder = reminder
    }

    public init?(_ json: JSON) {
        guard let from = json["from"].string, Day.isDay(from) || Moment.read(from) != nil else { return nil }
        self.init(from: from, to: json["to"].string, timeZone: json["timeZone"].string, reminder: MemoReminder(json["reminder"]))
    }

    public var hasTime: Bool { !Day.isDay(from) }

    public var json: JSON {
        ["from": .string(from), "to": .optional(to), "timeZone": .optional(timeZone), "reminder": reminder?.json ?? .null]
    }

    public static func day(of moment: String) -> String { Day.isDay(moment) ? moment : Moment.read(moment).map { Day.of($0) } ?? moment }

    /// The hour and the minute that a moment has on this device, as `09:05`.
    public static func time(of moment: String) -> String {
        guard !Day.isDay(moment), let date = Moment.read(moment) else { return firstTime }
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return "\(Day.pad(parts.hour ?? 0, 2)):\(Day.pad(parts.minute ?? 0, 2))"
    }

    /// The day alone, or the moment that it has on this device at a time.
    public static func make(_ day: String, _ time: String?) -> String {
        guard let time, let start = Day.start(day) else { return day }
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: start) else { return day }
        return Moment.write(date)
    }

    /// The same date with other ends. The earlier one comes first.
    public func with(from: String, to: String?) -> MemoDate {
        let isTurned = to.map { $0 < from } ?? false
        let start = isTurned ? to ?? from : from
        return MemoDate(
            from: start, to: isTurned ? from : to, timeZone: Day.isDay(start) ? nil : TimeZone.current.identifier, reminder: reminder)
    }

    /// The date in words, as the language of the app writes it.
    public func text(in language: Language) -> String {
        [from, to].compactMap { $0 }.map { moment in
            guard let date = Day.isDay(moment) ? Day.start(moment) : Moment.read(moment) else { return moment }
            let day = date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: language.rawValue)))
            return Day.isDay(moment) ? day : "\(day) \(Self.time(of: moment))"
        }.joined(separator: " – ")
    }
}
