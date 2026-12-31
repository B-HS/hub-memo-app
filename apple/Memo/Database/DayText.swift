import MemoKit
import SwiftUI

/// Writes days out in the language of the app.
struct DayText {
    let words: Words

    private func write(_ day: String, _ style: Date.FormatStyle) -> String { Day.noon(day).formatted(style.locale(words.language.locale)) }

    func month(_ day: String) -> String { write(day, .dateTime.year().month(.wide)) }
    func shortMonth(_ day: String) -> String { write(day, .dateTime.month(.abbreviated)) }
    func year(_ day: String) -> String { write(day, .dateTime.year()) }
    func weekday(_ day: String) -> String { write(day, .dateTime.weekday(.abbreviated)) }
    func brief(_ day: String) -> String { write(day, .dateTime.month(.abbreviated).day()) }
    func whole(_ day: String) -> String { write(day, .dateTime.year().month(.wide).day().weekday(.wide)) }

    func narrowWeekday(_ day: String) -> String { write(day, .dateTime.weekday(.narrow)) }
    func monthDay(_ day: String) -> String { write(day, .dateTime.month(.wide).day().weekday(.wide)) }

    /// One day or a few of them, such as `December 25 – 27`.
    func days(_ from: String, _ to: String) -> String {
        if from == to { return write(from, .dateTime.month(.wide).day().weekday(.abbreviated)) }
        return (Day.noon(from)..<Day.noon(to)).formatted(Date.IntervalFormatStyle().month(.wide).day().weekday(.abbreviated).locale(words.language.locale))
    }

    /// A period such as `2026.12.25 – 12.27`. The end keeps its year when the year changes.
    static func period(_ from: String, _ to: String) -> String {
        if from == to { return Moment.brief(day: from) }
        return "\(Moment.brief(day: from)) – \(Moment.brief(day: from.prefix(4) == to.prefix(4) ? String(to.dropFirst(5)) : to))"
    }
}
