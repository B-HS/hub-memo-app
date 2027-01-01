import MemoKit
import SwiftUI

/// The month of the chosen day, with the events, the dates of the rows and the reminders on it.
struct MonthPane: View {
    let day: String
    let event: EventPlace?
    @CalendarTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private func open(_ next: String) { navigator.replace(.list(.calendar(day: next, event: nil))) }

    /// The first day of another month, or today in its own.
    private func openMonth(_ step: Int) {
        let first = Day.adding(months: step, to: Day.monthStart(day))
        let today = tools.room.today
        open(first == Day.monthStart(today) ? today : first)
    }

    var body: some View {
        let room = tools.room
        let range = DayRange(around: day, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn))
        let items = room.items(in: range, schedules: session.inbox.schedules ?? [])
        MemoPane(title: DayText(words: words).month(day)) {
        } trail: {
        } end: {
            BarButton(words("event.today")) { open(room.today) }
            BarIconButton(words("event.back"), .chevronLeft) { openMonth(-1) }
            BarIconButton(words("event.forward"), .chevronRight) { openMonth(1) }
            if room.isOn, room.isReachable { BarButton(words("event.new"), icon: .plus, look: .strong) { create(on: day) } }
        } status: {
            CalendarStatus()
        } actions: {
        } content: {
            content(range, items.byTime, onAdd: room.isOn && room.isReachable ? { create(on: $0) } : nil)
        }
        .readsCalendar(range)
        .readsMemos(of: items)
    }

    private func content(_ range: DayRange, _ items: [CalendarItem], onAdd: ((String) -> Void)?) -> some View {
        VStack(spacing: 0) {
            if tools.room.hasMissed(range) {
                EmptyBox(words("event.loadFailed"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await tools.room.read(range) } }
                }
                Hairline()
            }
            PlaneScroll { ItemMonth(day: day, event: event, items: items, onDaySelect: open, onAdd: onAdd) }
        }
    }

    private func create(on day: String) { navigator.dialog = .newEvent(day: day, for: nil) }
}

/// The grid of the month, as wide as there is room.
private struct ItemMonth: View {
    let day: String
    let event: EventPlace?
    let items: [CalendarItem]
    let onDaySelect: (String) -> Void
    let onAdd: ((String) -> Void)?
    /// Where the user has put a bar that the hub does not have there yet.
    @State private var held: (id: String, change: BarChange)? = nil
    @State private var drag = BarDrag()
    @CalendarTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        MonthGrid(
            label: "\(words("calendar")), \(DayText(words: words).month(day))", month: day, width: planeSize.width,
            bars: items.map { item in held?.id == item.id ? item.changing(held!.change) : drag.preview(item) },
            describeCount: { words("event.count", ["count": .count($0)]) }, today: tools.room.today, selectedDay: day, onDaySelect: onDaySelect,
            addLabel: { words("event.createOn", ["day": .text($0)]) }, onAdd: onAdd
        ) { bar in
            let item = bar.bar
            CalendarBar(
                item: item, drag: drag, isStart: bar.isStart, isEnd: bar.isEnd, isOpened: event != nil && item.event?.place == event,
                onPress: { navigator.open(tools.route(to: item, day: item.from)) },
                onMove: tools.canMove(item) ? { change in drop(item, change) } : nil)
        }
        .frame(minHeight: planeSize.height, alignment: .top)
    }

    private func drop(_ item: CalendarItem, _ change: BarChange) {
        guard let item = items.first(where: { $0.id == item.id }) else { return }
        held = (item.id, change)
        Task {
            await tools.move(item, change)
            held = nil
        }
    }
}

/// Something on the calendar as a bar over its days.
private struct CalendarBar: View {
    let item: CalendarItem
    let drag: BarDrag
    let isStart: Bool
    let isEnd: Bool
    let isOpened: Bool
    let onPress: () -> Void
    let onMove: ((BarChange) -> Void)?
    @CalendarTools private var tools
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        BarFrame(drag: drag, id: item.id, isStart: isStart, isEnd: isEnd, isOpened: isOpened, actions: { tools.actions(item) }, onPress: onPress, onMove: onMove) { isHovered in
            HStack(spacing: 0) {
                if let event = item.event { Rectangle().fill(EventColor.tone(event.color(in: tools.room.groups))).frame(width: 4) }
                HStack(spacing: 6) {
                    if let icon = item.icon { Icon(icon, size: 12).foregroundStyle(.mutedInk) }
                    if let time = item.time, isStart { Text(verbatim: time).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk).fixedSize() }
                    Text(verbatim: texts.title(of: item)).text(.xxs, .medium).foregroundStyle(item.isOver ? Tone.mutedInk : .ink).strikethrough(item.isOver).underline(isHovered)
                        .lineLimit(1)
                    if let event = item.event, !tools.connections.own(of: event).isEmpty {
                        Spacer(minLength: 0)
                        Icon(.fileText, size: 12).foregroundStyle(.mutedInk).accessibilityLabel(words("event.hasMemo"))
                    }
                }
                .padding(.horizontal, 6)
            }
            .clipped()
        }
    }
}
