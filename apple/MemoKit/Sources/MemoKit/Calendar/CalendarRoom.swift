import Foundation
import Observation

/// Whether the calendar shows up among the memos. With `ask` the user has never had an event, so the app asks first.
public struct CalendarUse: Codable, Hashable, Sendable {
    public enum State: String, Codable, Sendable { case on, off, ask }

    public var state: State
    /// Where the clocks of the events are.
    public var timeZone: String
}

extension HubClient {
    private static let events = "/api/calendar/events"

    private static func eventPath(_ uid: String) -> String { "\(events)/\(escape(uid))" }

    private static func target(of event: CalendarEvent, _ scope: EventScope) -> [String: String] {
        event.repeats ? ["scope": scope.rawValue, "occurrenceDate": event.occurrenceDate] : [:]
    }

    func readCalendarUse() async throws -> CalendarUse { try await send(.get, "/api/memo/calendar") }
    func readGroups() async throws -> [CalendarGroup] { try await send(.get, "/api/calendar/groups") }

    func readEvents(in range: DayRange) async throws -> [CalendarEvent] {
        var found: [CalendarEvent] = []
        var known: Set<String> = []
        for part in range.parts {
            let answer: [JSON] = try await send(.get, "\(Self.events)/range", query: ["startDate": part.from, "endDate": part.to])
            for event in answer.compactMap(CalendarEvent.init(hub:)) where known.insert(event.id).inserted { found.append(event) }
        }
        return found
    }

    /// Finds events by words. One that repeats comes back once.
    func findEvents(_ words: String, limit: Int) async throws -> [CalendarEvent] {
        let answer: [JSON] = try await send(.get, "\(Self.events)/search", query: ["q": words, "limit": String(limit), "sort": "start", "order": "desc"])
        return answer.compactMap(CalendarEvent.init(hub:))
    }

    private func read(_ json: JSON) throws -> CalendarEvent {
        guard let event = CalendarEvent(hub: json) else { throw HubError.invalidResponse }
        return event
    }

    func readEvent(_ uid: String) async throws -> CalendarEvent { try read(await send(.get, "\(Self.events)/detail/\(Self.escape(uid))")) }
    func addEvent(_ values: [String: JSON]) async throws -> CalendarEvent { try read(await send(.post, "\(Self.events)/create", body: .object(values))) }

    func changeEvent(_ event: CalendarEvent, _ changes: [String: JSON], _ scope: EventScope) async throws -> CalendarEvent {
        let body = changes.merging(Self.target(of: event, scope).mapValues(JSON.string)) { $1 }
        return try read(await send(.patch, Self.eventPath(event.uid), body: .object(body)))
    }

    func removeEvent(_ event: CalendarEvent, _ scope: EventScope) async throws {
        try await perform(.delete, Self.eventPath(event.uid), query: Self.target(of: event, scope).mapValues(Optional.some))
    }
}

/// The events of the user. They belong to the calendar app as well, so changing them needs a connection. What was last shown stays on this device.
@MainActor @Observable public final class CalendarRoom {
    struct Kept: Codable, Hashable, Sendable {
        struct Part: Codable, Hashable, Sendable {
            var range: DayRange
            var events: [CalendarEvent]
        }

        var use: CalendarUse?
        var groups: [CalendarGroup] = []
        /// The ranges that were shown last, the newest first.
        var parts: [Part] = []

        static let maxParts = 12

        mutating func keep(_ events: [CalendarEvent], in range: DayRange) {
            parts = Array(([Part(range: range, events: events)] + parts.filter { $0.range != range }).prefix(Self.maxParts))
        }

        /// `nil` when nothing of the days was ever shown. The newest range tells of an event that is in several.
        func events(in range: DayRange) -> [CalendarEvent]? {
            if let part = parts.first(where: { $0.range == range }) { return part.events }
            let near = parts.filter { $0.range.touches(range) }
            if near.isEmpty { return nil }
            var known: Set<String> = []
            return near.flatMap(\.events).filter { DayRange(from: $0.startDate, to: max($0.startDate, $0.endDate)).touches(range) && known.insert($0.id).inserted }
        }
    }

    /// How long what the hub has said is taken for new.
    private static let freshSeconds = 60.0

    private var kept = Kept()
    /// Counts the changes of the calendar, for whoever has read something of it.
    public private(set) var news = 0
    /// Whether the last question about whether the calendar is here got no answer.
    public private(set) var hasFailed = false
    private var missed: Set<DayRange> = []
    @ObservationIgnored private var readAt: [DayRange: Date] = [:]
    @ObservationIgnored private var useReadAt: Date?
    @ObservationIgnored private var useReading: Task<Void, Never>?
    @ObservationIgnored private var readings: [DayRange: Task<Void, Never>] = [:]
    @ObservationIgnored private var isOpened = false
    @ObservationIgnored private let hub: HubClient
    @ObservationIgnored private let store: MemoStore

    public init(hub: HubClient, store: MemoStore) {
        self.hub = hub
        self.store = store
    }

    /// `nil` until the hub has answered once.
    public var state: CalendarUse.State? { kept.use?.state }
    public var isOn: Bool { state == .on }
    /// Events can be changed only where the calendar app would see it at once.
    public var isReachable: Bool { store.connection == .online }
    public var groups: [CalendarGroup] { kept.groups }
    public var timeZone: TimeZone { isOn ? kept.use.flatMap { TimeZone(identifier: $0.timeZone) } ?? .current : .current }
    public var today: String { Day.of(Date(), in: timeZone) }

    public func events(in range: DayRange) -> [CalendarEvent]? { isOn ? kept.events(in: range) : [] }
    public func hasMissed(_ range: DayRange) -> Bool { isOn && missed.contains(range) && kept.events(in: range) == nil }

    private static func isFresh(_ date: Date?) -> Bool { date.map { Date().timeIntervalSince($0) < freshSeconds } ?? false }

    private func open() async {
        if isOpened { return }
        isOpened = true
        if let stored = (try? await store.database.readCalendar())?.read(Kept.self), kept == Kept() { kept = stored }
    }

    private func write() {
        guard let json = try? JSON(encoding: kept) else { return }
        Task { [database = store.database] in
            do { try await database.writeCalendar(json) } catch { Log.error("캘린더를 기기에 저장하지 못했다", error) }
        }
    }

    /// Asks whether the calendar is here and for its groups, unless that was asked a moment ago.
    public func readUse() async {
        let task = useReading ?? Task { await askForUse() }
        useReading = task
        await task.value
        if useReading == task { useReading = nil }
    }

    private func askForUse() async {
        await open()
        if Self.isFresh(useReadAt) { return }
        useReadAt = Date()
        hasFailed = false
        do {
            let use = try await hub.readCalendarUse()
            let groups = use.state == .on ? try await hub.readGroups() : kept.groups
            guard kept.use != use || kept.groups != groups else { return }
            kept.use = use
            kept.groups = groups
            write()
        } catch {
            useReadAt = nil
            if !Task.isCancelled { hasFailed = true }
        }
    }

    /// Reads the events of some days, unless that was done a moment ago.
    public func read(_ range: DayRange) async {
        // Whoever comes while it is being read waits for the same answer.
        let task = readings[range] ?? Task { await ask(for: range) }
        readings[range] = task
        await task.value
        if readings[range] == task { readings[range] = nil }
    }

    private func ask(for range: DayRange) async {
        await readUse()
        guard isOn, !Self.isFresh(readAt[range]) else { return }
        readAt[range] = Date()
        missed.remove(range)
        do {
            let events = try await hub.readEvents(in: range)
            if events != kept.parts.first?.events || range != kept.parts.first?.range {
                kept.keep(events, in: range)
                write()
            }
        } catch {
            readAt[range] = nil
            if !Task.isCancelled { missed.insert(range) }
        }
    }

    /// Everything on some days, by the clocks of the calendar. Events of hidden groups are left out.
    public func items(in range: DayRange, schedules: [Schedule]) -> [CalendarItem] {
        let hidden = Set(groups.filter { !$0.isVisible }.map(\.id))
        let events = (events(in: range) ?? []).filter { !hidden.contains($0.groupId ?? "") }.map(CalendarItem.init)
        let rows = listRowItems(store.pages, store.sources, store.views, in: timeZone)
        return (events + rows + listReminderItems(schedules, store.pages, beside: rows, in: timeZone)).filter { $0.from <= range.to && $0.to >= range.from }
    }

    /// One time that an event happens. The month around it mostly has it, and otherwise the hub is asked, as for one that lasts for months.
    public func event(_ place: EventPlace, in range: DayRange) async throws -> CalendarEvent? {
        await read(range)
        if let found = events(in: range)?.first(where: { $0.place == place }) { return found }
        guard isOn, let stored = try? await hub.readEvent(place.uid), !stored.repeats, stored.startDate == place.date else { return nil }
        return stored
    }

    public func find(_ words: String, limit: Int) async throws -> [CalendarEvent] { try await hub.findEvents(words, limit: limit) }

    /// Reads everything again, after the calendar was changed here or in another app.
    public func hearNews() async {
        readAt = [:]
        useReadAt = nil
        if let range = kept.parts.first?.range { await read(range) } else { await readUse() }
        news += 1
    }

    public func choose(_ showsCalendar: Bool) async throws {
        try await store.changeSettings(["showsCalendar": .bool(showsCalendar)])
        await hearNews()
    }

    public func add(_ draft: EventDraft) async throws -> CalendarEvent {
        let event = try await hub.addEvent(draft.created)
        await hearNews()
        return event
    }

    /// Returns the event as it is now. One time of an event that repeats becomes an event of its own.
    public func change(_ event: CalendarEvent, _ changes: [String: JSON], _ scope: EventScope = .one) async throws -> CalendarEvent {
        let changed = try await hub.changeEvent(event, changes, scope)
        await hearNews()
        return changed
    }

    public func remove(_ event: CalendarEvent, _ scope: EventScope) async throws {
        try await hub.removeEvent(event, scope)
        await hearNews()
    }
}
