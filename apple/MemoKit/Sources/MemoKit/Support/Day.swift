import Foundation

/// Days as `2026-12-31` and moments as `2026-12-31T04:00:00.000Z`, which is how the hub writes both. They sort like text.
public enum Day {
    public static let secondsOfDay = 86_400

    /// The day of a moment where the user is.
    public static func of(_ date: Date, in timeZone: TimeZone = .current) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + timeZone.secondsFromGMT(for: date)
        return write(floorDivide(seconds, secondsOfDay))
    }

    public static var today: String { of(Date()) }

    /// Counts the days since 1970, or returns `nil` for what is no day.
    public static func number(_ day: String) -> Int? {
        let parts = day.utf8.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
        guard day.utf8.count == 10, parts.count == 3, parts[0].count == 4, parts[1].count == 2,
            let year = readNumber(parts[0]), let month = readNumber(parts[1]), let date = readNumber(parts[2]), (1...12).contains(month)
        else { return nil }
        let number = count(year: year, month: month, day: date)
        return write(number) == day ? number : nil
    }

    public static func isDay(_ value: String) -> Bool { number(value) != nil }

    public static func adding(_ days: Int, to day: String) -> String {
        number(day).map { write($0 + days) } ?? day
    }

    /// The same day some months away, or the last one of that month.
    public static func adding(months: Int, to day: String) -> String {
        guard let number = number(day) else { return day }
        let (year, month, date) = split(number)
        let total = year * 12 + month - 1 + months
        let (nextYear, nextMonth) = (floorDivide(total, 12), total - floorDivide(total, 12) * 12 + 1)
        let first = count(year: nextYear, month: nextMonth, day: 1)
        let following = nextMonth == 12 ? count(year: nextYear + 1, month: 1, day: 1) : count(year: nextYear, month: nextMonth + 1, day: 1)
        return write(first + min(date, following - first) - 1)
    }

    public static func between(_ from: String, _ to: String) -> Int {
        guard let from = number(from), let to = number(to) else { return 0 }
        return to - from
    }

    public static func monthStart(_ day: String) -> String { "\(day.prefix(7))-01" }

    /// 0 for a Sunday.
    public static func weekday(_ day: String) -> Int {
        let number = (number(day) ?? 0) + 4
        return number - floorDivide(number, 7) * 7
    }

    /// The beginning of the day where the user is.
    public static func start(_ day: String, in timeZone: TimeZone = .current) -> Date? {
        guard let number = number(day) else { return nil }
        let (year, month, date) = split(number)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: year, month: month, day: date))
    }

    /// Middle of the day, for formatters that only look at the date.
    public static func noon(_ day: String) -> Date {
        start(day)?.addingTimeInterval(TimeInterval(secondsOfDay / 2)) ?? Date(timeIntervalSince1970: 0)
    }

    static func write(_ number: Int) -> String {
        let (year, month, day) = split(number)
        return "\(pad(year, 4))-\(pad(month, 2))-\(pad(day, 2))"
    }

    static func pad(_ value: Int, _ length: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, length - text.count)) + text
    }

    static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        value >= 0 ? value / divisor : -((-value + divisor - 1) / divisor)
    }

    static func count(year: Int, month: Int, day: Int) -> Int {
        let year = month <= 2 ? year - 1 : year
        let era = floorDivide(year, 400)
        let yearOfEra = year - era * 400
        let dayOfYear = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        return era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    static func split(_ number: Int) -> (year: Int, month: Int, day: Int) {
        let shifted = number + 719_468
        let era = floorDivide(shifted, 146_097)
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let part = (5 * dayOfYear + 2) / 153
        let month = part < 10 ? part + 3 : part - 9
        return (yearOfEra + era * 400 + (month <= 2 ? 1 : 0), month, dayOfYear - (153 * part + 2) / 5 + 1)
    }

    static func readNumber(_ digits: Substring.UTF8View.SubSequence) -> Int? {
        var value = 0
        for digit in digits {
            guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(digit) else { return nil }
            value = value * 10 + Int(digit - UInt8(ascii: "0"))
        }
        return digits.isEmpty ? nil : value
    }
}

public enum Moment {
    public static func write(_ date: Date) -> String {
        let milliseconds = Int((date.timeIntervalSince1970 * 1000).rounded(.down))
        let seconds = Day.floorDivide(milliseconds, 1000)
        let day = Day.floorDivide(seconds, Day.secondsOfDay)
        let rest = seconds - day * Day.secondsOfDay
        let time = [rest / 3600, rest / 60 % 60, rest % 60].map { Day.pad($0, 2) }.joined(separator: ":")
        return "\(Day.write(day))T\(time).\(Day.pad(milliseconds - seconds * 1000, 3))Z"
    }

    public static var now: String { write(Date()) }

    /// Reads a moment, with a `Z` or an offset at its end.
    public static func read(_ text: String) -> Date? {
        guard text.utf8.count >= 19, let day = Day.number(String(text.prefix(10))) else { return nil }
        let clock = text.dropFirst(11).prefix(8).utf8.split(separator: UInt8(ascii: ":")).compactMap(Day.readNumber)
        guard clock.count == 3 else { return nil }

        var rest = text.dropFirst(19)
        var fraction = 0.0
        if rest.first == "." {
            let digits = rest.dropFirst().prefix(while: \.isNumber)
            fraction = Double("0.\(digits)") ?? 0
            rest = rest.dropFirst(digits.count + 1)
        }
        guard let offset = readOffset(rest) else { return nil }
        let seconds = day * Day.secondsOfDay + clock[0] * 3600 + clock[1] * 60 + clock[2] - offset
        return Date(timeIntervalSince1970: Double(seconds) + fraction)
    }

    private static func readOffset(_ text: Substring) -> Int? {
        if text.isEmpty || text == "Z" || text == "z" { return 0 }
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().filter(\.isNumber)
        guard digits.count == 4, let hours = Int(digits.prefix(2)), let minutes = Int(digits.suffix(2)) else { return nil }
        return (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
    }

    /// The day of a day or a moment, where the user is.
    public static func day(_ moment: String) -> String {
        Day.isDay(moment) ? moment : read(moment).map { Day.of($0) } ?? String(moment.prefix(10))
    }

    /// `2026.12.31 09:16` where the user is.
    public static func whole(_ moment: String) -> String {
        guard let date = read(moment) else { return "" }
        return "\(brief(day: Day.of(date))) \(time(date))"
    }

    /// The time of something today, and the date of something else.
    public static func brief(_ moment: String, today: String) -> String {
        guard let date = read(moment) else { return "" }
        let day = Day.of(date)
        return day == today ? time(date) : brief(day: day)
    }

    public static func brief(day: String) -> String { day.replacingOccurrences(of: "-", with: ".") }

    public static func time(_ date: Date) -> String {
        let seconds = Int(date.timeIntervalSince1970.rounded(.down)) + TimeZone.current.secondsFromGMT(for: date)
        let rest = seconds - Day.floorDivide(seconds, Day.secondsOfDay) * Day.secondsOfDay
        return "\(Day.pad(rest / 3600, 2)):\(Day.pad(rest / 60 % 60, 2))"
    }
}
