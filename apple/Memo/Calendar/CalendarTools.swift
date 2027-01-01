import MemoKit
import SwiftUI

/// What the user can do with the calendar and with what the memos are connected to.
struct CalendarCommands {
    let session: MemoSession
    let navigator: Navigator
    let toasts: Toasts
    let words: Words

    private static let refusals = ["scope", "occurrenceDate", "endDate"]

    var room: CalendarRoom { session.calendar }
    var connections: ConnectionRoom { session.connections }

    // MARK: - The calendar

    private func describe(_ error: any Error) -> String {
        let refused = (error as? HubError)?.details["fields"].array?.compactMap { $0["path"].string } ?? []
        if let field = Self.refusals.first(where: refused.contains) { return words("event.refused.\(field)") }
        return words(room.isReachable ? "event.failed" : "event.failedOffline")
    }

    /// Says why it did not work, and returns `nil` then.
    func carryOut<Answer>(_ task: () async throws -> Answer) async -> Answer? {
        do {
            let answer = try await task()
            connections.hearNews()
            return answer
        } catch {
            toasts.fail(describe(error))
            return nil
        }
    }

    func choose(_ showsCalendar: Bool) async {
        do { try await room.choose(showsCalendar) } catch { toasts.fail(words("settingsFailed")) }
    }

    func route(to item: CalendarItem, day: String) -> MemoRoute {
        switch item.subject {
        case .event(let event): .list(.calendar(day: event.occurrenceDate, event: event.place))
        case .row(let page, _, _, _), .reminder(let page, _): .page(PagePlace(pageId: page.id, view: .calendar(day: day, event: nil)))
        }
    }

    func canMove(_ item: CalendarItem) -> Bool {
        switch item.subject {
        case .event: room.isReachable
        case .row(let page, _, let dates, _): page.isEditable && !page.isReadOnly && dates.canMove
        case .reminder: false
        }
    }

    /// Returns once it stands where it was put. One that repeats asks first how much of it is meant.
    func move(_ item: CalendarItem, _ change: BarChange) async {
        guard change.days != 0 else { return }
        switch item.subject {
        case .reminder: return
        case .row(let page, _, let dates, _):
            let values = dates.values(of: page, after: change)
            if !values.isEmpty { session.store.change(.setValues(id: page.id, values: values)) }
        case .event(let event):
            let changes = event.changes(after: change)
            if event.repeats { navigator.dialog = .moveEvent(event, changes) } else { _ = await carryOut { try await room.change(event, changes) } }
        }
    }

    /// Whether the screen shows this event.
    func isShown(_ event: CalendarEvent) -> Bool {
        if case .list(.calendar(_, let place?)) = navigator.route { place.uid == event.uid } else { false }
    }

    func isShown(_ page: MemoPage) -> Bool { if case .page(let place) = navigator.route { place.pageId == page.id } else { false } }

    // MARK: - Connections

    private func connecting(_ task: () async throws -> Void) async -> Bool {
        do {
            try await task()
            return true
        } catch {
            toasts.fail(words("connection.failed"))
            return false
        }
    }

    func connect(_ pageId: String, to target: ConnectionTarget) async -> Bool { await connecting { try await connections.connect(pageId, to: target) } }
    func disconnect(_ id: String) { Task { _ = await connecting { try await connections.disconnect(id) } } }

    /// A memo about one meeting is called like it, with the day when there are more of them.
    func writeMemo(about event: CalendarEvent) async {
        let name = event.repeats ? "\(event.title) \(Moment.brief(day: event.occurrenceDate))" : event.title
        var made: String?
        _ = await connecting { made = try await connections.make(name, about: .event(uid: event.uid, occurrenceDate: event.repeats ? event.occurrenceDate : nil)) }
        if let made { navigator.open(.page(PagePlace(pageId: made, view: .calendar(day: event.occurrenceDate, event: nil)))) }
    }

    // MARK: - Menus

    private func moveActions(_ item: CalendarItem) -> [MenuAction] {
        guard canMove(item) else { return [] }
        return [
            MenuAction("sooner", words("event.sooner"), .arrowLeftToLine) { Task { await move(item, BarChange(.move, days: -1)) } },
            MenuAction("later", words("event.later"), .arrowRightToLine) { Task { await move(item, BarChange(.move, days: 1)) } },
        ]
    }

    func actions(_ item: CalendarItem) -> [MenuAction] {
        guard let event = item.event else {
            guard let page = item.page else { return [] }
            return [MenuAction("open", words("connection.open"), .fileText) { navigator.open(.page(PagePlace(pageId: page.id, view: .all))) }] + moveActions(item)
        }
        guard room.isReachable else { return [] }
        return [
            MenuAction("edit", words("event.edit"), .pencilLine) { navigator.dialog = .event(event) },
            MenuAction("write", words("event.writeMemo"), .squarePen) { Task { await writeMemo(about: event) } },
            MenuAction("connect", words("event.pickMemo"), .link2) { navigator.dialog = .connectMemo(event) },
        ] + moveActions(item) + [MenuAction("remove", words("event.remove"), .trash2, isDestructive: true) { navigator.dialog = .removeEvent(event) }]
    }
}

@propertyWrapper struct CalendarTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var wrappedValue: CalendarCommands { CalendarCommands(session: session, navigator: navigator, toasts: toasts, words: words) }
}

extension ValueText {
    func title(of item: CalendarItem) -> String { item.event?.title ?? item.page.map(words.name(of:)) ?? "" }

    /// What stands below its title.
    func detail(of item: CalendarItem) -> String {
        switch item.subject {
        case .event(let event): event.location ?? ""
        case .row(_, let source, _, _): name(of: source)
        case .reminder: words("reminder")
        }
    }
}

extension CalendarEvent {
    /// `10:00 – 11:00`, or that it takes whole days.
    func times(_ words: Words) -> String {
        isAllDay ? words("event.allDay") : [startTime, endTime].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " – ")
    }
}

extension EventColor {
    var tone: Tone {
        switch self {
        case .red: Tone(0xEF4444, 0xEF4444)
        case .orange: Tone(0xF97316, 0xF97316)
        case .amber: Tone(0xF59E0B, 0xF59E0B)
        case .green: Tone(0x22C55E, 0x22C55E)
        case .emerald: Tone(0x10B981, 0x10B981)
        case .blue: Tone(0x3B82F6, 0x3B82F6)
        case .indigo: Tone(0x6366F1, 0x6366F1)
        case .purple: Tone(0xA855F7, 0xA855F7)
        case .pink: Tone(0xEC4899, 0xEC4899)
        }
    }

    /// Without a color of its own or of its group an event is gray.
    static func tone(_ color: EventColor?) -> Tone { color?.tone ?? Tone(0x94A3B8, 0x94A3B8) }
}

/// What a view of the calendar waits for, so that it reads again when one of them changes.
private struct ReadKey: Hashable {
    let range: DayRange
    let news: Int
    let isReachable: Bool
}

private struct ConnectedKey: Hashable {
    let uids: Set<String>
    let news: Int
}

extension View {
    /// Reads the calendar of some days as long as the view shows.
    func readsCalendar(_ range: DayRange) -> some View { modifier(CalendarReading(range: range)) }

    /// Reads which memos are connected to events.
    func readsMemos(of items: [CalendarItem]) -> some View { modifier(ConnectedReading(uids: Set(items.compactMap { $0.event?.uid }))) }
}

private struct CalendarReading: ViewModifier {
    let range: DayRange
    @Environment(MemoSession.self) private var session

    func body(content: Content) -> some View {
        let room = session.calendar
        content
            .task(id: ReadKey(range: range, news: room.news, isReachable: room.isReachable)) { await room.read(range) }
            .task { if session.inbox.schedules == nil { await session.inbox.readSchedules() } }
    }
}

private struct ConnectedReading: ViewModifier {
    let uids: Set<String>
    @Environment(MemoSession.self) private var session

    func body(content: Content) -> some View {
        content.task(id: ConnectedKey(uids: uids, news: session.connections.news)) { await session.connections.readPages(ofEvents: uids) }
    }
}
