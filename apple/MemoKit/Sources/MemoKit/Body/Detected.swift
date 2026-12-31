import Foundation

/// A date or a phone number that somebody has written in a text.
public struct Detected: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case phone(String)
        /// The hour is missing for a whole day.
        case date(day: String, hour: Int?, minute: Int)
    }

    /// Counts letters as text views do.
    public var range: Range<Int>
    public var kind: Kind

    private static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    private static let words = ["오늘": 0, "내일": 1, "모레": 2, "today": 0, "tomorrow": 1, "今日": 0, "明日": 1, "明後日": 2]
    /// A day that has passed longer ago than this and has no year is one of the next year.
    private static let pastDays = 180

    private static let phone = make(#"(?<![\d.-])(?:\+\d{1,3}[ -]?\d{1,4}[ -]\d{3,4}[ -]\d{4}|0\d{1,2}[ -]\d{3,4}[ -]\d{4}|01\d{8,9}|1[5-9]\d{2}-\d{4})(?![\d-])"#)

    private static func time(_ name: String) -> String {
        """
        (?:(?<\(name)half>오전|오후|午前|午後)\\s?(?<\(name)halfHour>\\d{1,2})(?:(?:시|時)(?:\\s?(?<\(name)halfMinute>\\d{1,2})(?:분|分))?|:(?<\(name)halfClock>\\d{2}))\
        |(?<\(name)clockHour>\\d{1,2}):(?<\(name)clockMinute>\\d{2})(?:\\s?(?<\(name)clockHalf>[ap]m))?\
        |(?<\(name)plainHour>\\d{1,2})(?:시|時)(?:\\s?(?<\(name)plainMinute>\\d{1,2})(?:분|分))?\
        |(?<\(name)englishHour>\\d{1,2})\\s?(?<\(name)englishHalf>[ap]m))
        """
    }

    /// A word such as "tomorrow" alone is only a word.
    private static let date = make(
        """
        (?:(?:(?<!\\d)(?<year>\\d{4})(?:[-./]|년\\s?|年)\\s?(?<month>\\d{1,2})(?:[-./]|월\\s?|月)\\s?(?<day>\\d{1,2})(?:일|日)?(?!\\d)\
        |(?<!\\d)(?<shortMonth>\\d{1,2})(?:월\\s?|月)(?<shortDay>\\d{1,2})(?:일|日)\
        |\\b(?<name>jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\\.?\
        \\s(?<nameDay>\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s(?<nameYear>\\d{4}))?\\b)(?:\\s?\\([월화수목금토일月火水木金土]\\))?(?:,?\\s(?:at\\s)?\(time("")))?\
        |(?<word>tomorrow|today|明後日|오늘|내일|모레|今日|明日)\\s?(?:at\\s)?\(time("word")))
        """)

    private static func make(_ pattern: String) -> NSRegularExpression? { try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) }

    /// Finds the dates and phone numbers of a line, with what the dates mean as seen from a day.
    public static func find(in text: String, today: String) -> [Detected] {
        // Nearly every line has no digit at all.
        guard text.utf8.contains(where: { (48...57).contains($0) }) else { return [] }
        let letters = text as NSString
        let whole = NSRange(location: 0, length: letters.length)
        let dates = (date?.matches(in: text, range: whole) ?? []).compactMap { match -> Detected? in
            read(match, letters, today).map { Detected(range: match.range.location..<NSMaxRange(match.range), kind: $0) }
        }
        let phones = (phone?.matches(in: text, range: whole) ?? []).compactMap { match -> Detected? in
            let range = match.range.location..<NSMaxRange(match.range)
            guard !dates.contains(where: { $0.range.overlaps(range) }) else { return nil }
            return Detected(range: range, kind: .phone(letters.substring(with: match.range).filter { $0.isNumber || $0 == "+" }))
        }
        return (dates + phones).sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func read(_ match: NSTextCheckingResult, _ letters: NSString, _ today: String) -> Kind? {
        func get(_ name: String) -> String? {
            let range = match.range(withName: name)
            return range.location == NSNotFound ? nil : letters.substring(with: range)
        }
        func number(_ name: String) -> Int? { get(name).flatMap { Int($0) } }
        func write(_ year: Int, _ month: Int, _ day: Int) -> String? {
            let text = "\(Day.pad(year, 4))-\(Day.pad(month, 2))-\(Day.pad(day, 2))"
            return Day.isDay(text) ? text : nil
        }

        let word = get("word")
        let day: String?
        if let word {
            day = Day.adding(words[word.lowercased()] ?? 0, to: today)
        } else if let year = number("year"), let month = number("month"), let date = number("day") {
            day = write(year, month, date)
        } else {
            let named = get("name").flatMap { name in months.firstIndex { name.lowercased().hasPrefix($0) } }.map { $0 + 1 }
            guard let month = number("shortMonth") ?? named, let date = number("shortDay") ?? number("nameDay"), let year = Int(today.prefix(4)) else { return nil }
            if let named = number("nameYear") {
                day = write(named, month, date)
            } else {
                let near = write(year, month, date)
                day = near.map { Day.between($0, today) > pastDays } == true ? write(year + 1, month, date) : near
            }
        }
        guard let day else { return nil }

        let part = word == nil ? "" : "word"
        guard let hour = number("\(part)halfHour") ?? number("\(part)clockHour") ?? number("\(part)plainHour") ?? number("\(part)englishHour") else {
            return .date(day: day, hour: nil, minute: 0)
        }
        let minute = number("\(part)halfMinute") ?? number("\(part)halfClock") ?? number("\(part)clockMinute") ?? number("\(part)plainMinute") ?? 0
        let half = (get("\(part)half") ?? get("\(part)clockHalf") ?? get("\(part)englishHalf"))?.lowercased()
        let clock = half.map { hour % 12 + (["오후", "午後", "pm"].contains($0) ? 12 : 0) } ?? hour
        return clock < 24 && minute < 60 ? .date(day: day, hour: clock, minute: minute) : .date(day: day, hour: nil, minute: 0)
    }
}
