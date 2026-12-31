import Foundation

public enum DateUnit: String, Codable, Sendable, CaseIterable { case day, week, month, year }

public enum FilterMatch: String, Codable, Sendable { case all, any }

/// A period that has today in it.
public enum DateSpan: Hashable, Sendable {
    case last(Int, DateUnit)
    case next(Int, DateUnit)
    case this(DateUnit)

    public init?(_ json: JSON) {
        if let unit = json["this"].string.flatMap(DateUnit.init) {
            self = .this(unit)
        } else if let unit = json["unit"].string.flatMap(DateUnit.init), let count = json["last"].int {
            self = .last(count, unit)
        } else if let unit = json["unit"].string.flatMap(DateUnit.init), let count = json["next"].int {
            self = .next(count, unit)
        } else {
            return nil
        }
    }

    public var json: JSON {
        switch self {
        case .last(let count, let unit): ["last": .optional(count), "unit": .string(unit.rawValue)]
        case .next(let count, let unit): ["next": .optional(count), "unit": .string(unit.rawValue)]
        case .this(let unit): ["this": .string(unit.rawValue)]
        }
    }

    /// The first day of the period and the one after its last.
    public func days(in calendar: MemoCalendar) -> (first: String, end: String) {
        let tomorrow = Day.adding(1, to: calendar.today)
        switch self {
        case .this(let unit):
            let first = calendar.firstDay(of: unit, with: calendar.today)
            return (first, MemoCalendar.adding(1, unit, to: first))
        case .last(let count, let unit): return (MemoCalendar.adding(-count, unit, to: tomorrow), tomorrow)
        case .next(let count, let unit): return (calendar.today, MemoCalendar.adding(count, unit, to: calendar.today))
        }
    }
}

/// What the periods of a condition count from. `today` is the day where the user is.
public struct MemoCalendar: Hashable, Sendable {
    public var today: String
    public var weekStartsOn: WeekStart

    public init(today: String = Day.today, weekStartsOn: WeekStart) {
        self.today = today
        self.weekStartsOn = weekStartsOn
    }

    static func adding(_ count: Int, _ unit: DateUnit, to day: String) -> String {
        switch unit {
        case .day: Day.adding(count, to: day)
        case .week: Day.adding(count * 7, to: day)
        case .month: Day.adding(months: count, to: day)
        case .year: Day.adding(months: count * 12, to: day)
        }
    }

    /// The first day of the week, month or year that a day is in.
    public func firstDay(of unit: DateUnit, with day: String) -> String {
        switch unit {
        case .day: day
        case .week: Day.adding(-((Day.weekday(day) - (weekStartsOn == .monday ? 1 : 0) + 7) % 7), to: day)
        case .month: Day.monthStart(day)
        case .year: "\(day.prefix(4))-01-01"
        }
    }
}

public enum AttachmentKind: String, CaseIterable, Sendable { case image, video, audio, pdf, scan, drawing, file }

public enum TagOperator: String, CaseIterable, Sendable {
    case all = "all_of"
    case any = "any_of"
    case none = "none_of"
}

public enum ConditionField: String, CaseIterable, Sendable {
    case tag, editedAt, createdAt, checklist, attachment, pinned, favorite, text
}

/// The conditions that the app can show and change. The hub knows more of them.
public enum MemoCondition: Hashable, Sendable {
    case tag(TagOperator, [String])
    case attachment([AttachmentKind])
    case hasAttachment
    case within(DateField, DateSpan)
    case on(DateField, String)
    case checklist(Checklist)
    case pinned(Bool)
    case favorite(Bool)
    case text(String)

    public enum DateField: String, Sendable { case editedAt, createdAt }
    public enum Checklist: String, Sendable, CaseIterable { case unchecked, checked, any }

    public init?(_ json: JSON) {
        let (operation, value) = (json["operator"].string ?? "", json["value"])
        switch json["field"].string {
        case "tag":
            guard let operation = TagOperator(rawValue: operation), let names = value.strings, names.count == value.array?.count else { return nil }
            self = .tag(operation, names)
        case "attachment":
            if operation == "not_empty" { self = .hasAttachment; return }
            guard operation == "any_of", let names = value.strings else { return nil }
            let kinds = names.compactMap(AttachmentKind.init)
            guard kinds.count == names.count else { return nil }
            self = .attachment(kinds)
        case "editedAt", "createdAt":
            guard let field = DateField(rawValue: json["field"].string ?? "") else { return nil }
            if operation == "within", let span = DateSpan(value) {
                self = .within(field, span)
            } else if operation == "is", let day = value.string, Day.isDay(day) {
                self = .on(field, day)
            } else {
                return nil
            }
        case "checklist":
            guard operation == "is", let state = value.string.flatMap(Checklist.init) else { return nil }
            self = .checklist(state)
        case "pinned", "favorite":
            guard operation == "is", let isOn = value.bool else { return nil }
            self = json["field"].string == "pinned" ? .pinned(isOn) : .favorite(isOn)
        case "text":
            guard operation == "contains", let words = value.string else { return nil }
            self = .text(words)
        default: return nil
        }
    }

    public var json: JSON {
        func condition(_ field: String, _ operation: String, _ value: JSON = .null) -> JSON {
            JSON.object(["field": .string(field), "operator": .string(operation)]).merging(["value": value])
        }
        return switch self {
        case .tag(let operation, let names): condition("tag", operation.rawValue, .array(names.map(JSON.string)))
        case .attachment(let kinds): condition("attachment", "any_of", .array(kinds.map { .string($0.rawValue) }))
        case .hasAttachment: condition("attachment", "not_empty")
        case .within(let field, let span): condition(field.rawValue, "within", span.json)
        case .on(let field, let day): condition(field.rawValue, "is", .string(day))
        case .checklist(let state): condition("checklist", "is", .string(state.rawValue))
        case .pinned(let isOn): condition("pinned", "is", .bool(isOn))
        case .favorite(let isOn): condition("favorite", "is", .bool(isOn))
        case .text(let words): condition("text", "contains", .string(words))
        }
    }

    public var field: ConditionField {
        switch self {
        case .tag: .tag
        case .attachment, .hasAttachment: .attachment
        case .within(let field, _), .on(let field, _): field == .editedAt ? .editedAt : .createdAt
        case .checklist: .checklist
        case .pinned: .pinned
        case .favorite: .favorite
        case .text: .text
        }
    }

    /// Whether a condition says anything. Without tags or words it does not.
    public var isComplete: Bool {
        switch self {
        case .tag(_, let names): !names.isEmpty
        case .text(let words): !words.isEmpty
        default: true
        }
    }

    /// What the user can choose for the fields that have a fixed set of values. The first one is where a new condition begins.
    private static func presets(_ field: ConditionField) -> [MemoCondition] {
        func spans(_ field: DateField) -> [MemoCondition] {
            [.last(7, .day), .this(.day), .this(.week), .this(.month), .last(30, .day), .last(365, .day)].map { .within(field, $0) }
        }
        return switch field {
        case .editedAt: spans(.editedAt)
        case .createdAt: spans(.createdAt)
        case .checklist: [.checklist(.unchecked), .checklist(.checked), .checklist(.any)]
        case .attachment: [.hasAttachment, .attachment([.image]), .attachment([.pdf]), .attachment([.video]), .attachment([.audio]), .attachment([.drawing])]
        case .pinned: [.pinned(true), .pinned(false)]
        case .favorite: [.favorite(true), .favorite(false)]
        case .tag, .text: []
        }
    }

    /// The choices for this condition. One that is not among the usual ones is there as well.
    public var choices: [MemoCondition] {
        let presets = Self.presets(field)
        return presets.isEmpty || presets.contains(self) ? presets : presets + [self]
    }

    public static func new(_ field: ConditionField) -> MemoCondition {
        switch field {
        case .tag: .tag(.all, [])
        case .text: .text("")
        default: presets(field)[0]
        }
    }

    /// Whether a page fits, or `nil` when only the hub knows, because it depends on the text or the files.
    public func fits(_ page: MemoPage, in calendar: MemoCalendar) -> Bool? {
        switch self {
        case .tag(.all, let names): names.allSatisfy(page.hasTag)
        case .tag(let operation, let names): names.contains(where: page.hasTag) == (operation == .any)
        case .on(let field, let day): Self.day(page, field) == day
        case .within(let field, let span):
            { let (first, end) = span.days(in: calendar); return (first..<end).contains(Self.day(page, field)) }()
        case .pinned(let isOn): page.isPinned == isOn
        case .favorite(let isOn): (page.favoritePosition != nil) == isOn
        case .attachment, .hasAttachment, .checklist, .text: nil
        }
    }

    private static func day(_ page: MemoPage, _ field: DateField) -> String {
        Moment.day(field == .editedAt ? page.updatedAt : page.createdAt)
    }
}

/// Conditions stay as they came, so that one from another program is not lost when the others change.
public struct MemoFilter: Codable, Hashable, Sendable {
    public var match: FilterMatch
    public var conditions: [JSON]

    public init(match: FilterMatch = .all, conditions: [JSON] = []) {
        self.match = match
        self.conditions = conditions
    }

    public init(match: FilterMatch = .all, _ conditions: [MemoCondition]) {
        self.init(match: match, conditions: conditions.map(\.json))
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        match = container.read(.match, or: .all)
        conditions = try container.decode([JSON].self, forKey: .conditions)
    }

    public var json: JSON { ["match": .string(match.rawValue), "conditions": .array(conditions)] }

    /// Whether a page fits, or `nil` when only the hub knows.
    public func fits(_ page: MemoPage, in calendar: MemoCalendar) -> Bool? {
        let decisive = match == .any
        var isUncertain = false
        for rule in conditions {
            let result = MemoCondition(rule).map { $0.fits(page, in: calendar) } ?? rule.read(MemoFilter.self)?.fits(page, in: calendar) ?? nil
            if result == decisive { return decisive }
            if result == nil { isUncertain = true }
        }
        if isUncertain { return nil }
        return conditions.isEmpty || !decisive
    }
}
