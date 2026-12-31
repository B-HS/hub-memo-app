import Foundation

/// A condition for one property. The type of the property tells which operators there are.
public struct RowRule: RawObject {
    /// Which end of a period in a date counts.
    public enum Side: String, Sendable, CaseIterable { case start, end, any }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public init?(_ json: JSON) {
        guard json["propertyId"].string != nil, json["operator"].string != nil else { return nil }
        raw = json
    }

    public var propertyId: String { raw["propertyId"].string ?? "" }
    public var operation: String { get { raw["operator"].string ?? "" } set { raw["operator"] = .string(newValue) } }
    public var value: JSON { get { raw["value"] } set { raw["value"] = newValue } }
    public var side: Side { get { raw["side"].string.flatMap(Side.init) ?? .start } set { raw["side"] = .string(newValue.rawValue) } }
}

/// What rows are compared with. `me` is the id of the user, who is called `me` in conditions.
public struct RowContext: Sendable {
    public var properties: [MemoProperty]
    public var calendar: MemoCalendar
    public var me: String?

    public init(properties: [MemoProperty], calendar: MemoCalendar, me: String?) {
        self.properties = properties
        self.calendar = calendar
        self.me = me
    }
}

public typealias RowTest = @Sendable (MemoPage) -> Bool
private typealias ValueTest = @Sendable (RowValue?) -> Bool

extension MemoFilter {
    /// Tells for each row whether it fits. Conditions that do not go with their property do not count, as if they were not there.
    /// `nil` means that nothing is asked for, so that every row fits.
    public func rowTest(in context: RowContext) -> RowTest? {
        let tests = conditions.compactMap { Self.test($0, context) }
        if tests.isEmpty { return nil }
        if match == .all { return { page in tests.allSatisfy { $0(page) } } }
        return { page in tests.contains { $0(page) } }
    }

    private static func test(_ json: JSON, _ context: RowContext) -> RowTest? {
        if let rule = RowRule(json) {
            guard let property = context.properties.first(where: { $0.id == rule.propertyId }), let test = rule.test(property, context) else { return nil }
            return { test($0.value(of: property)) }
        }
        if let condition = MemoCondition(json) {
            let calendar = context.calendar
            return { condition.fits($0, in: calendar) ?? true }
        }
        guard json["conditions"].array != nil, let group: MemoFilter = json.read() else { return nil }
        return group.rowTest(in: context)
    }
}

extension RowRule {
    /// Whether the condition says something that its property understands.
    public func isComplete(in context: RowContext) -> Bool {
        context.properties.first { $0.id == propertyId }.map { test($0, context) != nil } ?? false
    }

    fileprivate func test(_ property: MemoProperty, _ context: RowContext) -> (@Sendable (RowValue?) -> Bool)? {
        switch property.type {
        case .title, .text, .url, .email, .phone, .place: return textTest
        case .number, .uniqueId: return numberTest
        case .checkbox:
            guard operation == "is", let wanted = value.bool else { return nil }
            return { ($0?.isChecked ?? false) == wanted }
        case .select, .multiSelect: return setTest { $0?.optionIds ?? [] }
        case .status: return groupTest(property) ?? setTest { $0?.optionIds ?? [] }
        case .person, .createdBy, .editedBy:
            let me = context.me
            return setTest({ $0?.people ?? [] }) { $0 == me ? MemoPage.me : $0 }
        case .date: return dateTest(context.calendar, canBeEmpty: true)
        case .createdTime, .editedTime: return dateTest(context.calendar, canBeEmpty: false)
        case .files, .verification: return presenceTest { $0 == nil }
        case .relation: return setTest { $0?.related ?? [] }
        default: return nil
        }
    }

    private func presenceTest(_ isEmpty: @escaping ValueTest) -> ValueTest? {
        guard operation == "empty" || operation == "not_empty" else { return nil }
        let wanted = operation == "empty"
        return { isEmpty($0) == wanted }
    }

    private var textTest: ValueTest? {
        if let presence = presenceTest({ $0?.text.isEmpty ?? true }) { return presence }
        guard let wanted = value.string?.lowercased(), !wanted.isEmpty else { return nil }
        let test: @Sendable (String) -> Bool
        switch operation {
        case "is": test = { $0 == wanted }
        case "is_not": test = { $0 != wanted }
        case "contains": test = { $0.contains(wanted) }
        case "not_contains": test = { !$0.contains(wanted) }
        case "starts_with": test = { $0.hasPrefix(wanted) }
        case "ends_with": test = { $0.hasSuffix(wanted) }
        default: return nil
        }
        return { test(($0?.text ?? "").lowercased()) }
    }

    private var numberTest: ValueTest? {
        if let presence = presenceTest({ $0 == nil }) { return presence }
        guard let wanted = value.number else { return nil }
        let test: @Sendable (Double) -> Bool
        switch operation {
        case "=": test = { $0 == wanted }
        case "!=": test = { $0 != wanted }
        case ">": test = { $0 > wanted }
        case "<": test = { $0 < wanted }
        case ">=": test = { $0 >= wanted }
        case "<=": test = { $0 <= wanted }
        default: return nil
        }
        // Rows without a number have another one, too.
        let isOther = operation == "!="
        return { $0?.number.map(test) ?? isOther }
    }

    private func setTest(_ read: @escaping @Sendable (RowValue?) -> [String], _ toId: @escaping @Sendable (String) -> String = { $0 }) -> ValueTest? {
        if let presence = presenceTest({ read($0).isEmpty }) { return presence }
        guard ["any_of", "all_of", "none_of"].contains(operation), let ids = value.strings, !ids.isEmpty else { return nil }
        let (wanted, operation) = (ids.map(toId), operation)
        return { value in
            let ids = read(value).map(toId)
            if operation == "all_of" { return wanted.allSatisfy(ids.contains) }
            return wanted.contains(where: ids.contains) == (operation == "any_of")
        }
    }

    private func groupTest(_ property: MemoProperty) -> ValueTest? {
        guard operation == "group_any_of" || operation == "group_none_of", let names = value.strings else { return nil }
        let isAny = operation == "group_any_of"
        let inside = Set(property.options.filter { $0.group.map { names.contains($0.rawValue) } ?? false }.map(\.id))
        return { value in (value?.optionIds.contains(where: inside.contains) ?? false) == isAny }
    }

    private func dateTest(_ calendar: MemoCalendar, canBeEmpty: Bool) -> ValueTest? {
        if canBeEmpty, let presence = presenceTest({ $0 == nil }) { return presence }
        guard let days = period(calendar, hasTime: false), let times = period(calendar, hasTime: true) else { return nil }
        let side = side
        return { value in
            guard let date = value?.date else { return false }
            let period = Day.isDay(date.from) ? days : times
            let (start, end) = (RowPeriod.number(date.from), RowPeriod.number(date.to ?? date.from))
            return switch side {
            case .any: end >= period.from && start < period.to
            case .end: period.contains(end)
            case .start: period.contains(start)
            }
        }
    }

    private func period(_ calendar: MemoCalendar, hasTime: Bool) -> RowPeriod? {
        func isMoment(_ text: String) -> Bool { Day.isDay(text) || Moment.read(text) != nil }
        if operation == "within" {
            guard let (first, end) = DateSpan(value)?.days(in: calendar) else { return nil }
            return RowPeriod(from: RowPeriod.start(of: first, hasTime), to: RowPeriod.start(of: end, hasTime))
        }
        if operation == "between" {
            guard let ends = value.strings, ends.count == 2, ends.allSatisfy(isMoment) else { return nil }
            return RowPeriod(from: RowPeriod(ends[0], hasTime).from, to: RowPeriod(ends[1], hasTime).to)
        }
        guard let moment = value.string, isMoment(moment) else { return nil }
        let period = RowPeriod(moment, hasTime)
        return switch operation {
        case "is": period
        case "before": RowPeriod(from: -.infinity, to: period.from)
        case "after": RowPeriod(from: period.to, to: .infinity)
        case "on_or_before": RowPeriod(from: -.infinity, to: period.to)
        case "on_or_after": RowPeriod(from: period.from, to: .infinity)
        default: nil
        }
    }
}

/// Turns days into numbers to compare. Days without a time are the same everywhere, so they are only compared with each other, and moments with a
/// time are compared with midnight where the user is.
struct RowPeriod: Sendable {
    var from: Double
    var to: Double

    init(from: Double, to: Double) {
        self.from = from
        self.to = to
    }

    /// The time that a moment stands for, which is a whole day when it has no time of its own.
    init(_ moment: String, _ hasTime: Bool) {
        if hasTime, !Day.isDay(moment) {
            from = Self.number(moment)
            to = from + 0.001
        } else {
            let day = MemoDate.day(of: moment)
            from = Self.start(of: day, hasTime)
            to = Self.start(of: Day.adding(1, to: day), hasTime)
        }
    }

    func contains(_ moment: Double) -> Bool { moment >= from && moment < to }

    static func start(of day: String, _ hasTime: Bool) -> Double {
        hasTime ? Day.start(day)?.timeIntervalSince1970 ?? .nan : number(day)
    }

    static func number(_ moment: String) -> Double {
        Day.number(moment).map { Double($0 * Day.secondsOfDay) } ?? Moment.read(moment)?.timeIntervalSince1970 ?? .nan
    }
}

// MARK: - What the user can choose

/// What a condition compares with, which decides how the user writes it.
public enum RuleValueKind: Sendable { case none, text, number, flag, options, rows, people, groups, day, days, span }

extension MemoProperty {
    private static let textOperators = ["contains", "not_contains", "is", "is_not", "starts_with", "ends_with", "not_empty", "empty"]
    private static let numberOperators = ["=", "!=", ">", "<", ">=", "<=", "not_empty", "empty"]
    private static let severalOperators = ["any_of", "all_of", "none_of", "not_empty", "empty"]
    private static let oneOperators = ["any_of", "none_of", "not_empty", "empty"]
    private static let dateOperators = ["within", "is", "before", "after", "on_or_before", "on_or_after", "between"]
    private static let presenceOperators = ["not_empty", "empty"]

    /// The operators that the app offers for a property, the most common one first.
    public var ruleOperators: [String] {
        switch type {
        case .title, .text, .url, .email, .phone, .place: Self.textOperators
        case .number, .uniqueId: Self.numberOperators
        case .checkbox: ["is"]
        case .select, .person: Self.oneOperators
        case .status: ["any_of", "none_of", "group_any_of", "group_none_of", "not_empty", "empty"]
        case .multiSelect, .relation: Self.severalOperators
        case .date: Self.dateOperators + Self.presenceOperators
        case .createdTime, .editedTime: Self.dateOperators
        case .files, .verification: Self.presenceOperators
        default: []
        }
    }

    public func valueKind(of operation: String) -> RuleValueKind {
        if operation == "empty" || operation == "not_empty" { return .none }
        if type == .person { return .people }
        if operation == "within" { return .span }
        if operation == "between" { return .days }
        if operation.hasPrefix("group_") { return .groups }
        return switch type {
        case .checkbox: .flag
        case .select, .multiSelect, .status: .options
        case .relation: .rows
        case .number, .uniqueId: .number
        case .date, .createdTime, .editedTime: .day
        default: .text
        }
    }

    private func ruleValue(of operation: String, today: String) -> JSON {
        switch valueKind(of: operation) {
        case .none, .number: .null
        case .people: [.string(MemoPage.me)]
        case .text: ""
        case .flag: true
        case .options, .rows, .groups: []
        case .day: .string(today)
        case .days: [.string(today), .string(today)]
        case .span: DateSpan.this(.week).json
        }
    }

    public func newRule(today: String = Day.today) -> RowRule {
        let operation = ruleOperators.first ?? "not_empty"
        return RowRule(raw: JSON.object(["propertyId": .string(id), "operator": .string(operation)]).merging(["value": ruleValue(of: operation, today: today)]))
    }

    /// Keeps what the user has written as long as the new operator compares with the same kind of thing.
    public func changing(_ rule: RowRule, to operation: String, today: String = Day.today) -> RowRule {
        var next = rule
        if valueKind(of: rule.operation) != valueKind(of: operation) { next.value = ruleValue(of: operation, today: today) }
        next.operation = operation
        return next
    }
}

extension DateSpan {
    public static let rowPresets: [DateSpan] = [
        .this(.day), .this(.week), .this(.month), .this(.year), .last(7, .day), .last(30, .day), .next(7, .day), .next(30, .day),
    ]
}

extension MemoFilter {
    /// How deep groups of conditions can be inside of each other.
    public static let maxDepth = 3

    /// Leaves out what the user has begun but not finished. Conditions that the app does not know stay.
    public func complete(in context: RowContext) -> MemoFilter {
        MemoFilter(
            match: match,
            conditions: conditions.compactMap { condition in
                if let rule = RowRule(condition) {
                    guard let property = context.properties.first(where: { $0.id == rule.propertyId }) else { return condition }
                    return property.ruleOperators.isEmpty || rule.isComplete(in: context) ? condition : nil
                }
                guard MemoCondition(condition) == nil, condition["conditions"].array != nil, let group: MemoFilter = condition.read() else { return condition }
                let inside = group.complete(in: context)
                return inside.conditions.isEmpty ? nil : inside.json
            })
    }
}
