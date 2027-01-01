import MemoKit
import SwiftUI

/// One time that an event happens, with the memos about it, in the place of the list.
struct EventPane: View {
    let place: EventPlace
    @State private var event: CalendarEvent?
    @State private var isLoading = true
    @State private var isWriting = false
    @CalendarTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private struct Key: Hashable {
        let place: EventPlace
        let news: Int
        let isReachable: Bool
    }

    private var range: DayRange { DayRange(around: place.date, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn)) }

    var body: some View {
        let isReachable = tools.room.isReachable
        MemoPane(title: words("event.title")) {
            BarIconButton(words("event.backToDay"), .chevronLeft, line: .trailing) { navigator.goUp(to: .list(.calendar(day: place.date, event: nil))) }
        } trail: {
        } end: {
            if let event, isReachable {
                BarIconButton(words("event.edit"), .pencilLine) { navigator.dialog = .event(event) }
                BarMenu(words("event.more"), .ellipsis) { MenuRows(actions: tools.actions(CalendarItem(event))) }
            }
        } status: {
            CalendarStatus()
        } actions: {
            if let event, isReachable { BarButton(words("event.writeMemo"), icon: .squarePen, look: .strong, line: .none, isBusy: isWriting) { write(about: event) } }
        } content: {
            ThinScroll {
                VStack(spacing: 0) {
                    if let event { shown(event, isReachable) } else if isLoading { RowSkeleton(count: 4) } else {
                        EmptyBox(words("event.missingTitle"), description: words("event.missingDescription"), icon: .calendarX2)
                    }
                }
            }
        }
        .task(id: Key(place: place, news: tools.room.news, isReachable: isReachable)) {
            event = (try? await tools.room.event(place, in: range)) ?? nil
            isLoading = false
        }
        .readsMemos(of: event.map { [CalendarItem($0)] } ?? [])
    }

    private func write(about event: CalendarEvent) {
        isWriting = true
        Task {
            await tools.writeMemo(about: event)
            isWriting = false
        }
    }

    @ViewBuilder private func shown(_ event: CalendarEvent, _ isReachable: Bool) -> some View {
        let groups = tools.room.groups
        let (own, others) = (tools.connections.own(of: event), tools.connections.others(of: event))
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1).fill(EventColor.tone(event.color(in: groups))).frame(width: 12, height: 12).padding(.top, 5)
            Text(verbatim: event.title).text(.base, .semibold, lineHeight: 22).foregroundStyle(.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Hand.side)
        .padding(.vertical, 16)
        Hairline()
        VStack(spacing: 0) { ForEach(facts(of: event, groups), id: \.label) { fact in FactLine(label: fact.label, value: fact.value) } }
        if let text = event.description, !text.isEmpty {
            Text(verbatim: text).text(.xs, lineHeight: 19.5).foregroundStyle(.ink).textSelection(.enabled).padding(.horizontal, Hand.side).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
        }
        SectionBar(words("event.memos"), count: own.isEmpty ? nil : own.count) {
            if isReachable { BarIconButton(words("event.pickMemo"), .link2) { navigator.dialog = .connectMemo(event) } }
        }
        if own.isEmpty { NothingLine(words("event.noMemos")) }
        ForEach(own) { row($0, event, hasDate: false, isReachable) }
        if !others.isEmpty {
            SectionBar(words("event.memosOther"), count: others.count)
            ForEach(others) { row($0, event, hasDate: true, isReachable) }
        }
    }

    private func facts(of event: CalendarEvent, _ groups: [CalendarGroup]) -> [(label: String, value: String)] {
        var facts = [(words("event.when"), "\(DayText(words: words).days(event.startDate, event.endDate)), \(event.times(words))")]
        if event.repeats { facts.append((words("event.repeat"), words.repeating(event.shownRule))) }
        if let location = event.location, !location.isEmpty { facts.append((words("event.location"), location)) }
        if let group = groups.first(where: { $0.id == event.groupId }) { facts.append((words("event.group"), group.name)) }
        if let status = event.status, status != .confirmed { facts.append((words("event.status"), words("event.statusName.\(status.rawValue)"))) }
        return facts
    }

    private func row(_ connected: ConnectedPage, _ event: CalendarEvent, hasDate: Bool, _ isReachable: Bool) -> some View {
        let title = store.pages[connected.pageId].map(words.name(of:)) ?? connected.title
        return ListLine(title, background: .card) {
            navigator.open(.page(PagePlace(pageId: connected.pageId, view: .calendar(day: event.startDate, event: nil))))
        } leading: {
            Icon(.fileText, size: 14).foregroundStyle(.mutedInk)
        } trailing: {
            if hasDate, let day = connected.occurrenceDate { Text(verbatim: Moment.brief(day: day)).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk) }
        } side: {
            if isReachable { BarIconButton("\(title): \(words("connection.remove"))", .x) { tools.disconnect(connected.id) } }
        }
    }
}

/// A name with what stands for it.
struct FactLine: View {
    let label: String
    let value: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: label).text(.xxs).foregroundStyle(.mutedInk).frame(width: 56, alignment: .leading)
                Text(verbatim: value).text(.xs, lineHeight: 18).foregroundStyle(.ink).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 8)
            Hairline()
        }
        .accessibilityElement(children: .combine)
    }
}
