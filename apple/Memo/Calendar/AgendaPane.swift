import MemoKit
import SwiftUI

/// What is on the chosen day and on the days after it, in the place of the list.
struct AgendaPane: View {
    let day: String
    /// The memo that is open beside the list. The whole month has no room then.
    let selectedPageId: String?
    @CalendarTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    /// An open memo stays open while the days beside it change.
    private func open(_ next: String) {
        let view = ListView.calendar(day: next, event: nil)
        navigator.replace(selectedPageId.map { .page(PagePlace(pageId: $0, view: view)) } ?? .list(view))
    }

    var body: some View {
        let room = tools.room
        let range = DayRange(around: day, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn))
        let items = room.items(in: range, schedules: session.inbox.schedules ?? [])
        let isLoading = room.isOn ? room.events(in: range) == nil : room.state == nil && !room.hasFailed && room.isReachable
        MemoPane(title: words("calendar")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
        } status: {
            CalendarStatus()
        } actions: {
        } content: {
            VStack(spacing: 0) {
                if selectedPageId != nil || width == .phone {
                    MiniMonth(day: day, today: room.today, count: { on in items.count { $0.isOn(on) } }, onDayChange: open)
                }
                ThinScroll {
                    LazyVStack(spacing: 0) {
                        CalendarQuestion()
                        if room.hasMissed(range) {
                            EmptyBox(words("event.loadFailed"), icon: .cloudOff) {
                                BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await room.read(range) } }
                            }
                        } else if isLoading {
                            RowSkeleton(count: 6)
                        } else {
                            ForEach(items.agenda(from: day, count: DayRange.agendaDays)) { section(of: $0, room) }
                        }
                    }
                }
                .id(day)
            }
        }
        .readsCalendar(range)
        .readsMemos(of: items)
    }

    @ViewBuilder private func section(of agenda: AgendaDay, _ room: CalendarRoom) -> some View {
        let name = DayText(words: words).monthDay(agenda.day)
        SectionBar(name, count: agenda.items.isEmpty ? nil : agenda.items.count) {
            if agenda.day == room.today { Text(verbatim: words("event.today")).text(.xxs).foregroundStyle(.mutedInk).padding(.trailing, 12) }
            if room.isOn, room.isReachable {
                BarIconButton(words("event.createOn", ["day": .text(name)]), .plus) { navigator.dialog = .newEvent(day: agenda.day, for: nil) }
            }
        }
        if agenda.items.isEmpty { NothingLine(words("event.empty")) }
        // The same thing can stand in several days, and each of its rows needs a name of its own.
        ForEach(agenda.items.map { (id: "\(agenda.day) \($0.id)", item: $0) }, id: \.id) { _, item in
            AgendaRow(
                item: item, day: agenda.day, hasMemo: item.event.map { !tools.connections.own(of: $0).isEmpty } ?? false,
                isSelected: item.page != nil && item.page?.id == selectedPageId
            ) { navigator.open(tools.route(to: item, day: day)) }
        }
    }
}

/// Says in one line that there is nothing.
struct NothingLine: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        VStack(spacing: 0) {
            Text(verbatim: text).text(.xxs).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
        }
    }
}

/// Something on one day, as a row of the list.
struct AgendaRow: View {
    let item: CalendarItem
    let day: String
    var hasMemo = false
    var isSelected = false
    let action: () -> Void
    @CalendarTools private var tools
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        let detail = texts.detail(of: item)
        VStack(spacing: 0) {
            Button(action: action) {
                Hovering { isHovered in
                    HStack(spacing: 12) {
                        Text(verbatim: item.time ?? words(item.from < day ? "event.on" : "event.allDay")).text(.xxs, .regular, item.time == nil ? .sans : .mono).monospacedDigit()
                            .foregroundStyle(.mutedInk).lineLimit(1).frame(width: 40, alignment: .leading)
                        Rectangle().fill(item.event.map { EventColor.tone($0.color(in: tools.room.groups)) } ?? .border).frame(width: 4).padding(.vertical, 8)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: texts.title(of: item)).text(.xs, .medium).foregroundStyle(item.isOver ? Tone.mutedInk : .ink).strikethrough(item.isOver).lineLimit(1)
                            if !detail.isEmpty { Text(verbatim: detail).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if hasMemo { Icon(.fileText, size: 14).foregroundStyle(.mutedInk).accessibilityLabel(words("event.hasMemo")) }
                        if let icon = item.icon { Icon(icon, size: 14).foregroundStyle(.mutedInk) }
                    }
                    .padding(.horizontal, Hand.side)
                    .frame(minHeight: BarHeight.row - 1)
                    .background(isSelected ? Tone.ink.faded(0.08) : isHovered ? .muted.faded(0.4) : .card)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .actionMenu { tools.actions(item) }
            Hairline()
        }
    }
}

extension CalendarItem {
    /// Tells a memo from an event.
    var icon: IconName? {
        switch subject {
        case .event: nil
        case .row: .table2
        case .reminder: .alarmClock
        }
    }
}

/// The month of a day as small numbers, with a mark under those that have something on them.
private struct MiniMonth: View {
    let day: String
    let today: String
    let count: (String) -> Int
    let onDayChange: (String) -> Void
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let weeks = MemoCalendar(weekStartsOn: store.settings.weekStartsOn).weeks(ofMonth: day)
        let texts = DayText(words: words)
        VStack(spacing: 0) {
            SectionBar(texts.month(day)) {
                BarIconButton(words("event.back"), .chevronLeft) { onDayChange(Day.adding(months: -1, to: day)) }
                BarIconButton(words("event.forward"), .chevronRight) { onDayChange(Day.adding(months: 1, to: day)) }
            }
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { column in
                        Text(verbatim: texts.narrowWeekday(Day.adding(column, to: weeks[0]))).text(.xxs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 24)
                    }
                }
                .accessibilityHidden(true)
                ForEach(weeks, id: \.self) { week in
                    HStack(spacing: 0) { ForEach(0..<7, id: \.self) { cell(Day.adding($0, to: week), texts) } }
                }
            }
            .padding(8)
            .background(.card)
            Hairline()
        }
    }

    private func cell(_ on: String, _ texts: DayText) -> some View {
        let (isSelected, isToday, count) = (on == day, on == today, count(on))
        return Button { onDayChange(on) } label: {
            Hovering { isHovered in
                Text(verbatim: String(Int(on.suffix(2)) ?? 0)).text(.xxs, isToday ? .semibold : .regular, .mono).monospacedDigit().underline(isToday)
                    .foregroundStyle(isSelected ? Tone.background : Day.monthStart(on) == Day.monthStart(day) ? .ink : .mutedInk.faded(0.6))
                    .frame(maxWidth: .infinity)
                    .frame(height: Platform.isTouched ? 36 : 32)
                    .overlay(alignment: .bottom) {
                        if count > 0 { Rectangle().fill(isSelected ? Tone.background : .mutedInk).frame(width: 4, height: 4).padding(.bottom, 4) }
                    }
                    .background(isSelected ? Tone.ink : isHovered ? .muted : .clear)
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(texts.whole(on)), \(words("event.count", ["count": .count(count)]))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Says that nothing can be changed without a connection, or where the clocks are when that is not here.
struct CalendarStatus: View {
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        let zone = session.calendar.timeZone
        PaneStatus(text: zone.identifier == TimeZone.current.identifier ? nil : words("event.zone", ["zone": .text(zone.identifier)]))
    }
}

/// Asks somebody without any event whether the calendar should be here. The answer can be changed in the settings.
struct CalendarQuestion: View {
    @State private var isBusy = false
    @CalendarTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        if tools.room.state == .ask {
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: words("event.askTitle")).text(.xs, .semibold).foregroundStyle(.ink)
                        Text(verbatim: words("event.askDescription")).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk)
                    }
                    HStack(spacing: 8) {
                        BoxButton(words("event.askYes"), size: .sm) { answer(true) }
                        BoxButton(words("event.askNo"), look: .ghost, size: .sm) { answer(false) }
                    }
                    .disabled(isBusy)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.card)
                Hairline()
            }
        }
    }

    private func answer(_ showsCalendar: Bool) {
        isBusy = true
        Task {
            await tools.choose(showsCalendar)
            isBusy = false
        }
    }
}
