import MemoKit
import SwiftUI

/// A day or a moment, or everything between two of them. Every press is saved at once.
struct DateForm: View {
    let value: MemoDate?
    let onChange: (MemoDate?) -> Void
    @State private var isEnd = false
    @Environment(\.words) private var words

    private var hasTime: Bool { value?.hasTime ?? false }
    private var chosen: String? { isEnd ? value?.to : value?.from }

    var body: some View {
        VStack(spacing: 0) {
            if value?.to != nil {
                Segments(
                    label: words("database.dateSide"), options: [(false, .text(words("database.dateStart"))), (true, .text(words("database.dateEnd")))],
                    value: isEnd
                ) { isEnd = $0 }
                .padding(12)
                Hairline()
            }
            MonthCalendar(selected: chosen.map(MemoDate.day)) { day in
                save(MemoDate.make(day, hasTime ? MemoDate.time(of: chosen ?? value?.from ?? "") : nil))
            }
            .id(isEnd)
            Hairline()
            VStack(alignment: .leading, spacing: 12) {
                SwitchField(words("database.dateHasEnd"), isOn: value?.to != nil) { isOn in
                    guard let value else { return }
                    onChange(value.with(from: value.from, to: isOn ? value.from : nil))
                    isEnd = isOn
                }
                SwitchField(words("database.dateHasTime"), isOn: hasTime) { isOn in
                    guard let value else { return }
                    let convert = { (moment: String) in MemoDate.make(MemoDate.day(of: moment), isOn ? MemoDate.firstTime : nil) }
                    onChange(value.with(from: convert(value.from), to: value.to.map(convert)))
                }
                if hasTime, let chosen { TimeBoxes(time: MemoDate.time(of: chosen)) { save(MemoDate.make(MemoDate.day(of: chosen), $0)) } }
                ReminderField(reminder: value?.reminder, hasTime: hasTime) { reminder in
                    guard var value else { return }
                    value.reminder = reminder
                    onChange(value)
                }
            }
            .disabled(value == nil)
            .padding(12)
            Hairline()
            BarButton(words("database.valueClear")) { onChange(nil) }.disabled(value == nil).frame(height: BarHeight.section - 1)
        }
        .frame(width: 256)
    }

    private func save(_ moment: String) {
        let old = value ?? MemoDate(from: moment)
        onChange(isEnd ? old.with(from: old.from, to: moment) : old.with(from: moment, to: old.to))
    }
}

/// An hour and a minute, as `09:05`.
struct TimeBoxes: View {
    private static let minuteStep = 5

    let time: String
    let onChange: (String) -> Void
    @Environment(\.words) private var words

    var body: some View {
        let parts = time.split(separator: ":").map(String.init)
        let (hour, minute) = (parts.first ?? "00", parts.last ?? "00")
        HStack(spacing: 6) {
            box("database.hour", hour, count: 24, step: 1) { onChange("\($0):\(minute)") }
            Text(verbatim: ":").text(.xs, .regular, .mono).foregroundStyle(.mutedInk).accessibilityHidden(true)
            box("database.minute", minute, count: 60, step: Self.minuteStep) { onChange("\(hour):\($0)") }
            Spacer(minLength: 0)
        }
    }

    private func box(_ key: String, _ value: String, count: Int, step: Int, onChange: @escaping (String) -> Void) -> some View {
        let parts = stride(from: 0, to: count, by: step).map { ($0 < 10 ? "0" : "") + String($0) }
        let shown = parts.contains(value) ? parts : (parts + [value]).sorted()
        return OptionBox(label: words(key), options: shown.map { ($0, $0) }, value: value, isMono: true, width: Platform.isPhone ? 84 : 68, onChange: onChange)
    }
}

/// When a date tells the user of itself, and how often.
struct ReminderField: View {
    /// What another app has chosen. It can be kept, but not chosen.
    private static let other = "other"

    let reminder: MemoReminder?
    /// Days without a time ring at nine in the morning.
    let hasTime: Bool
    let onChange: (MemoReminder?) -> Void
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        FormField(words("reminder")) {
            let lead = reminder.map { $0.lead(hasTime: hasTime) ?? Self.other }
            OptionBox(label: words("reminder"), options: leads(lead), value: lead, none: .some(nil)) { next in
                guard next != Self.other else { return }
                guard let next else { return onChange(nil) }
                var reminder = reminder ?? MemoReminder(before: next)
                reminder.before = next
                onChange(reminder)
                Task { await session.alerts.offer() }
            }
        }
        if let reminder {
            FormField(words("app.alerts.kind"), hint: words("app.alerts.kindHint")) {
                Segments(
                    label: words("app.alerts.kind"), options: ["notification", "alarm"].map { ($0, .text(words("app.alerts.kindOf.\($0)"))) }, value: reminder.alert,
                    fillsWidth: true
                ) { alert in
                    var next = reminder
                    next.alert = alert
                    onChange(next)
                    if alert == "alarm" { Task { await AlarmClock.ask() } }
                }
            }
            RepeatField(rule: reminder.repeat) { rule in
                var next = reminder
                next.repeat = rule
                onChange(next)
            }
        }
    }

    private func leads(_ lead: String?) -> [(value: String?, name: String)] {
        let (known, names) = hasTime ? (MemoReminder.timedLeads, "reminderBefore") : (MemoReminder.dayLeads, "reminderMorning")
        return [(nil, words("reminderNone"))] + known.map { ($0, words("\(names).\($0)")) } + (lead == Self.other ? [(Self.other, words("reminderOther"))] : [])
    }
}

extension Words {
    /// How often something comes again.
    func repeating(_ rule: JSON?) -> String { rule.flatMap(MemoReminder.findRepeat).map { self("repeat.\($0)") } ?? self("repeatOther") }
}

/// How often something comes again, or that it does not.
struct RepeatField: View {
    private static let (none, other) = ("none", "other")

    let rule: JSON
    var hasNone = true
    let onChange: (JSON) -> Void
    @Environment(\.words) private var words

    var body: some View {
        let choice = rule.isNull ? Self.none : MemoReminder.findRepeat(rule) ?? Self.other
        let first = hasNone ? [(value: Self.none, name: words("repeatNone"))] : []
        let last = choice == Self.other ? [(value: Self.other, name: words("repeatOther"))] : []
        FormField(words("reminderRepeat")) {
            OptionBox(
                label: words("reminderRepeat"), options: first + MemoReminder.repeats.map { ($0, words("repeat.\($0)")) } + last, value: choice,
                none: hasNone ? Self.none : nil
            ) { next in if next != Self.other { onChange(next == Self.none ? .null : MemoReminder.makeRepeat(next)) } }
        }
    }
}
