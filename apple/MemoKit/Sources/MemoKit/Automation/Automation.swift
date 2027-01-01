import Foundation
import Observation

/// What an automation waits for. A button waits to be pressed.
public enum AutomationTrigger: Hashable, Sendable {
    case button
    case rows(RowsTrigger)
    case time(TimeTrigger)

    init?(_ json: JSON) {
        switch json["type"].string {
        case "button": self = .button
        case "rows": self = .rows(RowsTrigger(json))
        case "time":
            guard let startsAt = json["startsAt"].string, let zone = json["timeZone"].string else { return nil }
            self = .time(TimeTrigger(startsAt: startsAt, timeZone: zone, repeat: json["repeat"]))
        default: return nil
        }
    }

    public var json: JSON {
        switch self {
        case .button: ["type": "button"]
        case .rows(let rows):
            [
                "type": "rows", "on": .array(RowsTrigger.Event.allCases.filter(rows.events.contains).map { .string($0.rawValue) }),
                "propertyIds": .array(rows.propertyIds.map(JSON.string)), "filter": rows.filter.conditions.isEmpty ? .null : rows.filter.json,
            ]
        case .time(let time): ["type": "time", "startsAt": .string(time.startsAt), "timeZone": .string(time.timeZone), "repeat": time.repeat]
        }
    }

    public var isReady: Bool { if case .rows(let rows) = self { !rows.events.isEmpty } else { true } }
}

/// Changes of rows.
public struct RowsTrigger: Hashable, Sendable {
    public enum Event: String, Sendable, CaseIterable { case added, edited }

    public var events: Set<Event>
    /// Only changes of these count. Without any, all of them do.
    public var propertyIds: [String]
    public var filter: MemoFilter

    public init(events: Set<Event> = [.added], propertyIds: [String] = [], filter: MemoFilter = MemoFilter()) {
        self.events = events
        self.propertyIds = propertyIds
        self.filter = filter
    }

    init(_ json: JSON) {
        self.init(
            events: Set((json["on"].strings ?? []).compactMap(Event.init)), propertyIds: json["propertyIds"].strings ?? [], filter: json["filter"].read() ?? MemoFilter())
    }
}

/// Again and again from a moment on.
public struct TimeTrigger: Hashable, Sendable {
    public var startsAt: String
    public var timeZone: String
    public var `repeat`: JSON

    public init(startsAt: String, timeZone: String, repeat: JSON) {
        self.startsAt = startsAt
        self.timeZone = timeZone
        self.repeat = `repeat`
    }

    /// Every day from tomorrow morning on.
    public static var tomorrow: TimeTrigger {
        TimeTrigger(
            startsAt: MemoDate.make(Day.adding(1, to: Day.today), MemoDate.firstTime), timeZone: TimeZone.current.identifier, repeat: MemoReminder.makeRepeat("daily"))
    }
}

/// What a property gets: always the same, something that is only known then, or what a formula comes to.
public enum GivenValue: Hashable, Sendable {
    public enum Taken: String, Sendable { case today, now, actor, row }

    case empty
    case fixed(RowValue)
    case taken(Taken)
    case formula(String)

    init?(_ json: JSON) {
        if json.isNull { self = .empty } else if let taken = json["take"].string.flatMap(Taken.init) { self = .taken(taken) } else if let formula = json["formula"].string {
            self = .formula(formula)
        } else if let value = RowValue(json) {
            self = .fixed(value)
        } else {
            return nil
        }
    }

    public var json: JSON {
        switch self {
        case .empty: .null
        case .fixed(let value): value.json
        case .taken(let taken): ["take": .string(taken.rawValue)]
        case .formula(let expression): ["formula": .string(expression)]
        }
    }

    /// The hub takes no empty text or list. It means the same as nothing.
    var cleaned: GivenValue {
        switch self {
        case .formula(""): .empty
        case .fixed(let value):
            switch value {
            case .text(""), .url(""), .email(""), .phone(""), .select(""), .status(""): .empty
            case .multiSelect(let ids) where ids.isEmpty: .empty
            case .person(let ids) where ids.isEmpty: .empty
            case .relation(let ids) where ids.isEmpty: .empty
            case .files(let ids) where ids.isEmpty: .empty
            default: self
            }
        default: self
        }
    }
}

/// Who hears of something.
public enum Addressee: Hashable, Sendable {
    case owner, actor
    case user(String)
    /// Everybody whom the row has in this property.
    case property(String)

    init?(_ json: JSON) {
        switch json {
        case "owner": self = .owner
        case "actor": self = .actor
        default:
            if let id = json["user"].string { self = .user(id) } else if let id = json["property"].string { self = .property(id) } else { return nil }
        }
    }

    var json: JSON {
        switch self {
        case .owner: "owner"
        case .actor: "actor"
        case .user(let id): ["user": .string(id)]
        case .property(let id): ["property": .string(id)]
        }
    }
}

/// One thing that a button or an automation does.
public struct AutomationAction: RawObject {
    public enum Kind: String, Sendable, CaseIterable {
        case setValues = "set_values"
        case archive
        case addRow = "add_row"
        case editRows = "edit_rows"
        case addPage = "add_page"
        case notify, webhook, confirm, open, insert
    }

    public enum Place: String, Sendable, CaseIterable { case above, below, start, end }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    init?(_ json: JSON) {
        guard json["type"].string.flatMap(Kind.init) != nil, (json["values"].object ?? [:]).values.allSatisfy({ GivenValue($0) != nil }),
            (json["to"].array ?? []).allSatisfy({ Addressee($0) != nil })
        else { return nil }
        raw = json
    }

    /// `sourceId` is where a new row goes until the user says something else.
    public init(_ kind: Kind, sourceId: String? = nil) {
        raw = ["type": .string(kind.rawValue)]
        switch kind {
        case .setValues: values = [:]
        case .addRow, .editRows:
            self.sourceId = sourceId ?? ""
            values = [:]
            if kind == .addRow { title = "" } else { filter = MemoFilter() }
        case .addPage:
            title = ""
            markdown = ""
        case .notify:
            addressees = [.owner]
            text = ""
        case .webhook: webhookId = ""
        case .confirm: text = ""
        case .open: address = ""
        case .insert:
            markdown = ""
            place = .below
        case .archive: break
        }
    }

    public var kind: Kind { raw["type"].string.flatMap(Kind.init) ?? .archive }

    private subscript(text name: String) -> String {
        get { raw[name].string ?? "" }
        set { raw[name] = .string(newValue) }
    }

    /// For the row that something has happened to, an empty title leaves it as it is.
    public var title: String { get { self[text: "title"] } set { self[text: "title"] = newValue } }
    public var text: String { get { self[text: "text"] } set { self[text: "text"] = newValue } }
    public var markdown: String { get { self[text: "markdown"] } set { self[text: "markdown"] = newValue } }
    public var address: String { get { self[text: "address"] } set { self[text: "address"] = newValue } }
    public var sourceId: String { get { self[text: "sourceId"] } set { self[text: "sourceId"] = newValue } }
    public var webhookId: String { get { self[text: "webhookId"] } set { self[text: "webhookId"] = newValue } }
    /// The folder of a new memo. Without one it goes where new memos go.
    public var parentId: String? { get { raw["parentId"].string } set { raw["parentId"] = .optional(newValue) } }
    public var place: Place { get { raw["place"].string.flatMap(Place.init) ?? .below } set { raw["place"] = .string(newValue.rawValue) } }
    public var filter: MemoFilter { get { raw["filter"].read() ?? MemoFilter() } set { raw["filter"] = newValue.json } }

    public var addressees: [Addressee] {
        get { (raw["to"].array ?? []).compactMap(Addressee.init) }
        set { raw["to"] = .array(newValue.map(\.json)) }
    }

    public var values: [String: GivenValue] {
        get { (raw["values"].object ?? [:]).compactMapValues(GivenValue.init) }
        set { raw["values"] = .object(newValue.mapValues(\.json)) }
    }

    private var hasValues: Bool { [.setValues, .addRow, .editRows].contains(kind) }

    /// Changes the formulas of an action, wherever they are.
    public func rewritingFormulas(_ rewrite: (String) -> String) -> AutomationAction {
        guard hasValues else { return self }
        var next = self
        next.values = values.mapValues { if case .formula(let expression) = $0 { .formula(rewrite(expression)) } else { $0 } }
        return next
    }

    /// As the hub takes it.
    public var cleaned: AutomationAction {
        guard hasValues else { return self }
        var next = self
        next.values = values.mapValues(\.cleaned)
        if kind == .setValues, title.isEmpty { next.raw["title"] = nil }
        return next
    }

    /// Whether everything is there that the hub needs.
    public var isReady: Bool {
        func isSaid(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return switch kind {
        case .setValues: !values.isEmpty || isSaid(title)
        case .addRow: !sourceId.isEmpty
        case .editRows: !sourceId.isEmpty && !values.isEmpty
        case .notify: !addressees.isEmpty && isSaid(text)
        case .webhook: !webhookId.isEmpty
        case .confirm: isSaid(text)
        case .open: BodyLink.read(address.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        case .insert: isSaid(markdown)
        case .archive, .addPage: true
        }
    }
}

/// A button, or something that happens by itself.
public struct Automation: Hashable, Identifiable, Sendable {
    public let id: String
    /// The memo that a button is in, or the database.
    public let pageId: String
    public let sourceId: String?
    public var name: String
    public var trigger: AutomationTrigger
    public var actions: [AutomationAction]
    public var isActive: Bool
    /// Why it has stopped by itself. Empty when the hub does not say.
    public let failure: String?

    /// `nil` for one that the app cannot read, because saving it would lose what the app does not know.
    public init?(_ json: JSON) {
        guard let id = json["id"].string, let pageId = json["pageId"].string, let name = json["name"].string, let trigger = AutomationTrigger(json["trigger"]),
            let actions = json["actions"].array
        else { return nil }
        let known = actions.compactMap(AutomationAction.init)
        guard known.count == actions.count else { return nil }
        (self.id, self.pageId, self.name, self.trigger) = (id, pageId, name, trigger)
        self.actions = known
        sourceId = json["sourceId"].string
        isActive = json["isActive"].bool ?? true
        failure = json["failure"].isNull ? nil : json["failure"]["error"]["code"].string ?? ""
    }

    public var isButton: Bool { trigger == .button }
    public var hasStopped: Bool { !isActive && failure != nil }

    func actions(_ kind: AutomationAction.Kind) -> [AutomationAction] { actions.filter { $0.kind == kind } }

    /// What a press does here and not at the hub.
    public var questions: [String] { actions(.confirm).map(\.text) }
    public var addresses: [String] { actions(.open).map(\.address) }

    /// Those that go to the same block push the one before down, so the last of them goes in first.
    public var insertions: [AutomationAction] {
        let all = actions(.insert)
        return all.filter { $0.place != .end }.reversed() + all.filter { $0.place == .end }
    }
}

/// What waits, and whether rows are what it is about. That decides what it can do.
public struct AutomationKind: Hashable, Sendable {
    public enum Trigger: Sendable { case button, rows, time }

    public var trigger: Trigger
    /// For the button that every row of a source has, and for what waits for changes of rows.
    public var isOfRows: Bool

    public init(_ trigger: AutomationTrigger, isOfRows: Bool) {
        self.trigger = switch trigger {
        case .button: .button
        case .rows: .rows
        case .time: .time
        }
        self.isOfRows = isOfRows
    }

    /// Whether something has happened to one row, which the actions can then read and change.
    public var hasRow: Bool { isOfRows && trigger != .time }

    /// What can be done, the most common first. Only a button in a text knows where that text is.
    public var actions: [AutomationAction.Kind] {
        let own: [AutomationAction.Kind] = hasRow ? [.setValues, .archive] : []
        let ofPress: [AutomationAction.Kind] = trigger == .button ? [.confirm, .open] + (isOfRows ? [] : [.insert]) : []
        return own + [.addRow, .editRows, .addPage, .notify, .webhook] + ofPress
    }
}

/// Where the value of a property comes from.
public enum GivenWay: String, Sendable { case fixed, today, now, actor, row, formula, empty }

extension GivenValue {
    public var way: GivenWay {
        switch self {
        case .empty: .empty
        case .fixed: .fixed
        case .formula: .formula
        case .taken(let taken): GivenWay(rawValue: taken.rawValue) ?? .fixed
        }
    }
}

extension MemoProperty {
    /// Whether an action can write into it.
    public var isGiven: Bool { isWritten && type != .title && type != .files && type != .verification }

    /// The ways that fit a property. Without a row there is nothing for a formula to read.
    public func ways(in kind: AutomationKind) -> [GivenWay] {
        let taken: [GivenWay] =
            switch type {
            case .date: [.today, .now]
            case .person where kind.trigger != .time: [.actor]
            case .relation where kind.hasRow: [.row]
            default: []
            }
        return [.fixed] + taken + (kind.hasRow ? [.formula] : []) + [.empty]
    }

    public func given(_ way: GivenWay, today: String = Day.today) -> GivenValue {
        switch way {
        case .empty: .empty
        case .formula: .formula("")
        case .fixed: firstFixed(today)
        case .today: .taken(.today)
        case .now: .taken(.now)
        case .actor: .taken(.actor)
        case .row: .taken(.row)
        }
    }

    private func firstFixed(_ today: String) -> GivenValue {
        switch type {
        case .checkbox: .fixed(.checkbox(true))
        case .number: .fixed(.number(0))
        case .date: .fixed(.date(MemoDate(from: today)))
        case .status: options.first.map { .fixed(.status($0.id)) } ?? .empty
        case .select: options.first.map { .fixed(.select($0.id)) } ?? .empty
        case .multiSelect: .fixed(.multiSelect([]))
        case .person: .fixed(.person([]))
        case .relation: .fixed(.relation([]))
        case .url: .fixed(.url(""))
        case .email: .fixed(.email(""))
        case .phone: .fixed(.phone(""))
        default: .fixed(.text(""))
        }
    }
}

// MARK: - The hub

/// Buttons and automations. The hub carries them out, so all of it needs a connection.
extension HubClient {
    private static func automationPath(_ id: String, _ part: String = "") -> String { "/api/memo/automations/\(escape(id))\(part)" }

    private func readOne(_ json: JSON) throws -> Automation {
        guard let automation = Automation(json) else { throw URLError(.cannotParseResponse) }
        return automation
    }

    public func readAutomations(of pageId: String) async throws -> [Automation] {
        let all: [JSON] = try await send(.get, "/api/memo/pages/\(Self.escape(pageId))/automations")
        return all.compactMap(Automation.init)
    }

    /// A button of a memo has a page, and everything else a source.
    public func addAutomation(pageId: String?, sourceId: String?, name: String, trigger: AutomationTrigger, actions: [AutomationAction]) async throws -> Automation {
        var body: [String: JSON] = [
            "id": .string(UUID().uuidString.lowercased()), "name": .string(name), "trigger": trigger.json, "actions": .array(actions.map(\.raw)),
        ]
        body["pageId"] = pageId.map(JSON.string)
        body["sourceId"] = sourceId.map(JSON.string)
        return try readOne(try await send(.post, "/api/memo/automations", body: .object(body)))
    }

    public func changeAutomation(_ id: String, _ changes: [String: JSON]) async throws -> Automation {
        try readOne(try await send(.patch, Self.automationPath(id), body: .object(changes)))
    }

    public func removeAutomation(_ id: String) async throws { try await perform(.delete, Self.automationPath(id)) }

    /// Presses a button, for the row that it belongs to if there is one.
    public func runAutomation(_ id: String, rowId: String?) async throws {
        try await perform(.post, Self.automationPath(id, "/run"), body: .object(rowId.map { ["pageId": .string($0)] } ?? [:]))
    }

    /// Puts something into a text. The hub mixes it with what others write at the same time.
    public func insert(markdown: String, into pageId: String, at position: JSON) async throws {
        try await perform(
            .post, "/api/memo/pages/\(Self.escape(pageId))/blocks",
            body: ["id": .string(UUID().uuidString.lowercased()), "markdown": .string(markdown), "position": position])
    }
}

/// The buttons and automations of the memos and databases that were open.
@MainActor @Observable public final class AutomationRoom {
    private static let freshTime = 300.0

    private struct Shelf {
        var automations: [Automation]
        var readAt: Date
    }

    private var shelves: [String: Shelf] = [:]
    /// The presses that are still at work.
    public private(set) var running: Set<String> = []
    @ObservationIgnored private let hub: HubClient

    public init(hub: HubClient) { self.hub = hub }

    public subscript(pageId: String) -> [Automation]? { shelves[pageId]?.automations }

    /// Asks the hub unless it has just said.
    @discardableResult public func read(_ pageId: String, isForced: Bool = false) async throws -> [Automation] {
        if !isForced, let shelf = shelves[pageId], Date().timeIntervalSince(shelf.readAt) < Self.freshTime { return shelf.automations }
        let found = try await hub.readAutomations(of: pageId)
        shelves[pageId] = Shelf(automations: found, readAt: Date())
        return found
    }

    public func forget(_ pageId: String) { shelves[pageId] = nil }

    private func put(_ automation: Automation) {
        guard var shelf = shelves[automation.pageId] else { return }
        if let index = shelf.automations.firstIndex(where: { $0.id == automation.id }) { shelf.automations[index] = automation } else { shelf.automations.append(automation) }
        shelves[automation.pageId] = shelf
    }

    /// `pageId` is for a button in the text of a memo.
    public func add(pageId: String?, sourceId: String?, name: String, trigger: AutomationTrigger, actions: [AutomationAction]) async throws -> Automation {
        let added = try await hub.addAutomation(pageId: pageId, sourceId: sourceId, name: name, trigger: trigger, actions: actions)
        put(added)
        return added
    }

    public func change(_ id: String, _ changes: [String: JSON]) async throws -> Automation {
        let changed = try await hub.changeAutomation(id, changes)
        put(changed)
        return changed
    }

    public func remove(_ automation: Automation) async throws {
        try await hub.removeAutomation(automation.id)
        shelves[automation.pageId]?.automations.removeAll { $0.id == automation.id }
    }

    public static func key(_ automationId: String, rowId: String?) -> String { "\(automationId):\(rowId ?? "")" }

    /// The buttons in texts that are at work.
    public var runningButtons: Set<String> { Set(running.filter { $0.hasSuffix(":") }.map { String($0.dropLast()) }) }

    /// `false` when the same press is still at work.
    public func begin(_ key: String) -> Bool { running.insert(key).inserted }
    public func end(_ key: String) { running.remove(key) }
}
