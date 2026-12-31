import MemoKit
import SwiftUI

/// The days of a month, of which one can be chosen.
struct MonthCalendar: View {
    let selected: String?
    let onSelect: (String) -> Void
    @State private var month: String
    @Environment(\.words) private var words

    init(selected: String?, onSelect: @escaping (String) -> Void) {
        self.selected = selected
        self.onSelect = onSelect
        _month = State(initialValue: Day.monthStart(selected ?? Day.today))
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                step(-1, .chevronLeft, "app.previousMonth")
                Spacer(minLength: 0)
                Text(verbatim: "\(month.prefix(4)).\(month.dropFirst(5).prefix(2))").text(.xs, .semibold).monospacedDigit().foregroundStyle(.ink)
                Spacer(minLength: 0)
                step(1, .chevronRight, "app.nextMonth")
            }
            VStack(spacing: 1) {
                HStack(spacing: 1) {
                    ForEach(weekdays, id: \.self) { name in
                        Text(verbatim: name).text(.xxxs, .medium).foregroundStyle(.mutedInk).frame(maxWidth: .infinity).padding(.vertical, 4)
                    }
                }
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 1) { ForEach(week, id: \.self) { day in cell(day) } }
                }
            }
        }
        .padding(12)
        .frame(width: 256)
        .onChange(of: selected) { if let selected { month = Day.monthStart(selected) } }
    }

    private var weekdays: [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = words.language.locale
        return calendar.shortWeekdaySymbols
    }

    /// Whole weeks from a Sunday on. The days of the months beside it are there without a number.
    private var weeks: [[String]] {
        let first = Day.adding(-Day.weekday(month), to: month)
        let next = Day.adding(months: 1, to: month)
        let count = (Day.between(first, next) + 6) / 7
        return (0..<count).map { week in (0..<7).map { Day.adding(week * 7 + $0, to: first) } }
    }

    private func step(_ step: Int, _ icon: IconName, _ key: String) -> some View {
        Button { month = Day.adding(months: step, to: month) } label: {
            Hovering { isHovered in
                Icon(icon, size: 14).foregroundStyle(.ink).frame(width: 24, height: 24).background(isHovered ? Tone.muted : .clear, in: .rect(cornerRadius: 2))
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }.contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words(key))
    }

    @ViewBuilder private func cell(_ day: String) -> some View {
        if day.prefix(7) == month.prefix(7) {
            let (isSelected, isToday) = (day == selected, day == Day.today)
            Button { onSelect(day) } label: {
                Hovering { isHovered in
                    Text(verbatim: String(Int(day.suffix(2)) ?? 0)).text(.xxs, isToday ? .semibold : .medium).monospacedDigit()
                        .foregroundStyle(isSelected ? Tone.onStrong : .ink)
                        .frame(maxWidth: .infinity).frame(height: 28)
                        .background(isSelected ? Tone.strong : isHovered ? .muted : .clear, in: .rect(cornerRadius: 2))
                        .overlay { if isToday, !isSelected { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) } }
                        .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Day.start(day)?.formatted(.dateTime.locale(words.language.locale).year().month(.wide).day()) ?? day)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            Color.clear.frame(maxWidth: .infinity).frame(height: 28)
        }
    }
}
