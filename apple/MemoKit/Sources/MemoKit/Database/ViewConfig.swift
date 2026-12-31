import Foundation

public enum ViewType: String, CaseIterable, Sendable {
    case table, board, list, gallery, calendar, timeline, chart, map, feed, form, dashboard

    /// The views that show the rows of a source.
    public static let ofSource = allCases.filter { $0 != .dashboard }
}

public enum GroupWay: String, Sendable, CaseIterable {
    case value
    case statusGroup = "status_group"
    case letter, week, month, year
}

public enum ViewHeight: String, Sendable, CaseIterable { case small, medium, large }

public enum CalculationFunction: String, Sendable, CaseIterable {
    case count
    case countValues = "count_values"
    case countUnique = "count_unique"
    case countEmpty = "count_empty"
    case countNotEmpty = "count_not_empty"
    case percentEmpty = "percent_empty"
    case percentNotEmpty = "percent_not_empty"
    case sum, average, median, min, max, range, earliest, latest
    case dateRange = "date_range"
    case checked, unchecked
    case percentChecked = "percent_checked"
    case countPerGroup = "count_per_group"
    case percentPerGroup = "percent_per_group"
}

/// Something that every page has, or a property.
public struct RowSort: Hashable, Sendable {
    public enum Field: String, Sendable, CaseIterable { case editedAt, createdAt, title }
    public enum By: Hashable, Sendable { case field(Field), property(String) }

    public var by: By
    public var direction: SortDirection

    public init(_ by: By, _ direction: SortDirection = .asc) {
        self.by = by
        self.direction = direction
    }

    init?(_ json: JSON) {
        if let id = json["propertyId"].string {
            by = .property(id)
        } else if let field = json["field"].string.flatMap(Field.init) {
            by = .field(field)
        } else {
            return nil
        }
        direction = json["direction"].string.flatMap(SortDirection.init) ?? .asc
    }

    public var json: JSON {
        switch by {
        case .field(let field): ["field": .string(field.rawValue), "direction": .string(direction.rawValue)]
        case .property(let id): ["propertyId": .string(id), "direction": .string(direction.rawValue)]
        }
    }
}

/// What a group of rows has in common: the option, the person, the first day, the number or the text.
public enum GroupKey: Hashable, Sendable {
    case text(String), number(Double), flag(Bool), nothing

    init(_ json: JSON) {
        switch json {
        case .string(let text): self = .text(text)
        case .number(let number): self = .number(number)
        case .bool(let isOn): self = .flag(isOn)
        default: self = .nothing
        }
    }

    public var json: JSON {
        switch self {
        case .text(let text): .string(text)
        case .number(let number): .number(number)
        case .flag(let isOn): .bool(isOn)
        case .nothing: .null
        }
    }

    public var text: String? { if case .text(let text) = self { text } else { nil } }

    var written: String {
        switch self {
        case .text(let text): text
        case .number(let number): number.plain
        case .flag(let isOn): isOn ? "true" : "false"
        case .nothing: ""
        }
    }

    public var id: String { json.text }
}

public struct Grouping: RawObject {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }
    public init(propertyId: String, by way: GroupWay = .value) {
        raw = ["propertyId": .string(propertyId), "by": .string(way.rawValue), "direction": "asc"]
    }

    public var propertyId: String { raw["propertyId"].string ?? "" }
    public var way: GroupWay { get { raw["by"].string.flatMap(GroupWay.init) ?? .value } set { raw["by"] = .string(newValue.rawValue) } }
    /// How many numbers go into one group.
    public var size: Double? { get { raw["size"].number.flatMap { $0 > 0 ? $0 : nil } } set { raw["size"] = .optional(newValue) } }
    public var direction: SortDirection {
        get { raw["direction"].string.flatMap(SortDirection.init) ?? .asc }
        set { raw["direction"] = .string(newValue.rawValue) }
    }
    /// Leaves out the options that no row has.
    public var hidesEmpty: Bool { get { raw["hidesEmpty"].bool ?? false } set { raw["hidesEmpty"] = .bool(newValue) } }
    public var hidden: [GroupKey] {
        get { (raw["hidden"].array ?? []).map(GroupKey.init) }
        set { raw["hidden"] = .array(newValue.map(\.json)) }
    }
}

public struct ShownProperty: RawObject {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }
    public init(propertyId: String, isVisible: Bool) { raw = ["propertyId": .string(propertyId), "isVisible": .bool(isVisible)] }

    public var propertyId: String { raw["propertyId"].string ?? "" }
    public var isVisible: Bool { get { raw["isVisible"].bool ?? true } set { raw["isVisible"] = .bool(newValue) } }
    public var width: Double? { get { raw["width"].number } set { raw["width"] = .optional(newValue) } }
    public var isWrapped: Bool { get { raw["isWrapped"].bool ?? false } set { raw["isWrapped"] = .bool(newValue) } }
}

public struct PropertyCalculation: Hashable, Sendable {
    public var propertyId: String
    public var function: CalculationFunction

    public init(propertyId: String, function: CalculationFunction) {
        self.propertyId = propertyId
        self.function = function
    }

    init?(_ json: JSON) {
        guard let id = json["propertyId"].string, let function = json["function"].string.flatMap(CalculationFunction.init) else { return nil }
        self.init(propertyId: id, function: function)
    }

    public var json: JSON { ["propertyId": .string(propertyId), "function": .string(function.rawValue)] }
}

/// Colors the rows that fit, or only one of their properties.
public struct ColorRule: RawObject {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }
    public init(filter: MemoFilter, color: OptionColor) { raw = ["filter": filter.json, "color": .string(color.rawValue)] }

    public var filter: MemoFilter { get { raw["filter"].read() ?? MemoFilter() } set { raw["filter"] = newValue.json } }
    public var color: OptionColor? { get { raw["color"].string.flatMap(OptionColor.init) } set { raw["color"] = .optional(newValue?.rawValue) } }
    public var propertyId: String? { get { raw["propertyId"].string } set { raw["propertyId"] = .optional(newValue) } }
}

public struct CardLook: RawObject {
    public enum Picture: String, Sendable, CaseIterable { case none, cover, content, property }
    public enum Size: String, Sendable, CaseIterable { case small, medium, large }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var picture: Picture { get { raw["picture"].string.flatMap(Picture.init) ?? .none } set { raw["picture"] = .string(newValue.rawValue) } }
    /// The property with the files, if that is where the picture comes from.
    public var propertyId: String? { get { raw["propertyId"].string } set { raw["propertyId"] = .optional(newValue) } }
    public var size: Size { get { raw["size"].string.flatMap(Size.init) ?? .medium } set { raw["size"] = .string(newValue.rawValue) } }
    /// Shows the whole picture instead of filling the card with it.
    public var isFitted: Bool { get { raw["isFitted"].bool ?? false } set { raw["isFitted"] = .bool(newValue) } }
    /// Whether the columns of a board have the colors of their options.
    public var hasColoredColumns: Bool { get { raw["hasColoredColumns"].bool ?? false } set { raw["hasColoredColumns"] = .bool(newValue) } }
}

public enum MemoScale: String, Sendable, CaseIterable {
    case hours, day, week
    case twoWeeks = "two_weeks"
    case month, quarter, year
}

/// What a view shows and how. A change replaces all of it, so what the app does not know is kept.
public struct ViewConfig: RawObject {
    public var raw: JSON
    public init(raw: JSON = [:]) { self.raw = raw.object == nil ? [:] : raw }

    public var filter: MemoFilter? { get { raw["filter"].read() } set { raw["filter"] = newValue?.json ?? .null } }
    public var sorts: [RowSort]? {
        get { raw["sorts"].array.map { $0.compactMap(RowSort.init) } }
        set { raw["sorts"] = newValue.map { .array($0.map(\.json)) } ?? .null }
    }
    /// In their order. Those that are missing here come after them and are hidden, unless none is here.
    public var properties: [ShownProperty] {
        get { (raw["properties"].array ?? []).map(ShownProperty.init) }
        set { raw["properties"] = .array(newValue.map(\.raw)) }
    }
    public var group: Grouping? { get { grouping("group") } set { raw["group"] = newValue?.raw ?? .null } }
    /// The groups inside of the groups.
    public var subgroup: Grouping? { get { grouping("subgroup") } set { raw["subgroup"] = newValue?.raw ?? .null } }
    public var calculations: [PropertyCalculation] {
        get { (raw["calculations"].array ?? []).compactMap(PropertyCalculation.init) }
        set { raw["calculations"] = .array(newValue.map(\.json)) }
    }
    /// The first one that a row fits decides.
    public var colors: [ColorRule] {
        get { (raw["colors"].array ?? []).map(ColorRule.init) }
        set { raw["colors"] = .array(newValue.map(\.raw)) }
    }
    /// Where calendars and timelines put a row.
    public var datePropertyId: String? { get { raw["datePropertyId"].string } set { raw["datePropertyId"] = .optional(newValue) } }
    /// Where a bar ends, if the dates have no end of their own.
    public var endPropertyId: String? { get { raw["endPropertyId"].string } set { raw["endPropertyId"] = .optional(newValue) } }
    public var scale: MemoScale? { get { raw["scale"].string.flatMap(MemoScale.init) } set { raw["scale"] = .optional(newValue?.rawValue) } }
    public var hasTable: Bool { get { raw["hasTable"].bool ?? false } set { raw["hasTable"] = .bool(newValue) } }
    public var card: CardLook { get { CardLook(raw: raw["card"].object == nil ? [:] : raw["card"]) } set { raw["card"] = newValue.raw } }
    public var chart: ChartLook { get { ChartLook(raw: raw["chart"].object == nil ? [:] : raw["chart"]) } set { raw["chart"] = newValue.raw } }
    public var mapPropertyId: String? { raw["map"]["propertyId"].string }
    public var mapHeight: ViewHeight { raw["map"]["height"].string.flatMap(ViewHeight.init) ?? .medium }
    public mutating func setMap(propertyId: String, height: ViewHeight) {
        raw["map"] = ["propertyId": .string(propertyId), "height": .string(height.rawValue)]
    }
    public var dashboard: Dashboard { get { Dashboard(raw["dashboard"]) } set { raw["dashboard"] = newValue.json } }
    public var form: FormLook { get { FormLook(raw: raw["form"].object == nil ? [:] : raw["form"]) } set { raw["form"] = newValue.raw } }

    private func grouping(_ name: String) -> Grouping? { raw[name]["propertyId"].string == nil ? nil : Grouping(raw: raw[name]) }
}

extension MemoView {
    public var type: ViewType { raw["type"].string.flatMap(ViewType.init) ?? .table }
    public var look: ViewConfig { ViewConfig(raw: config) }

    /// What the user has chosen for themselves takes the place of what the view says.
    public var filter: MemoFilter { preference["filter"].read() ?? look.filter ?? MemoFilter() }
    public var sorts: [RowSort] { preference["sorts"].array.map { $0.compactMap(RowSort.init) } ?? look.sorts ?? [] }
    /// Whether the user sees something else than the view says.
    public var hasOwnChoice: Bool { preference["filter"].object != nil || preference["sorts"].array != nil }

    /// What the user keeps for themselves. Nothing is left of it once it says the same as the view.
    public func preferring(filter: MemoFilter? = nil, sorts: [RowSort]? = nil) -> JSON {
        let filter = filter ?? preference["filter"].read()
        let sorts = sorts ?? preference["sorts"].array.map { $0.compactMap(RowSort.init) }
        let said = look
        var next: [String: JSON] = [:]
        if let filter, (filter.conditions.isEmpty ? MemoFilter() : filter) != said.filter ?? MemoFilter() { next["filter"] = filter.json }
        if let sorts, sorts != said.sorts ?? [] { next["sorts"] = .array(sorts.map(\.json)) }
        return next.isEmpty ? .null : .object(next)
    }
}

/// Asks somebody else for a row.
public struct FormLook: RawObject {
    /// Who can answer: whoever has its address, whoever has an account, or those who may see the database anyway.
    public enum Audience: String, Sendable, CaseIterable {
        case anyone
        case signedIn = "signed_in"
        case members
    }
    /// What those who are signed in may do with their answer afterwards.
    public enum Role: String, Sendable, CaseIterable { case viewer, commenter, editor }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var isOpen: Bool { get { raw["isOpen"].bool ?? false } set { raw["isOpen"] = .bool(newValue) } }
    public var closesAt: String? { get { raw["closesAt"].string } set { raw["closesAt"] = .optional(newValue) } }
    public var audience: Audience { get { raw["audience"].string.flatMap(Audience.init) ?? .anyone } set { raw["audience"] = .string(newValue.rawValue) } }
    public var title: String { get { raw["title"].string ?? "" } set { raw["title"] = .string(newValue) } }
    public var description: String { get { raw["description"].string ?? "" } set { raw["description"] = .string(newValue) } }
    public var questions: [FormQuestion] {
        get { (raw["questions"].array ?? []).map(FormQuestion.init) }
        set { raw["questions"] = .array(newValue.map(\.raw)) }
    }
    public var submitLabel: String { get { raw["submitLabel"].string ?? "" } set { raw["submitLabel"] = .string(newValue) } }
    public var doneTitle: String { get { raw["doneTitle"].string ?? "" } set { raw["doneTitle"] = .string(newValue) } }
    public var doneText: String { get { raw["doneText"].string ?? "" } set { raw["doneText"] = .string(newValue) } }
    public var isAnonymous: Bool { get { raw["isAnonymous"].bool ?? false } set { raw["isAnonymous"] = .bool(newValue) } }
    /// Without this they do not see it again.
    public var respondentRole: Role? { get { raw["respondentRole"].string.flatMap(Role.init) } set { raw["respondentRole"] = .optional(newValue?.rawValue) } }
}

public struct FormQuestion: RawObject, Identifiable {
    public struct Condition: Hashable, Sendable {
        public var propertyId: String
        /// The ids of options, or `true` and `false`.
        public var anyOf: [String]

        public init(propertyId: String, anyOf: [String]) {
            self.propertyId = propertyId
            self.anyOf = anyOf
        }
    }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }
    public init(propertyId: String) { raw = ["propertyId": .string(propertyId)] }

    public var id: String { propertyId }
    public var propertyId: String { raw["propertyId"].string ?? "" }
    /// Without a text of its own a question has the name of its property.
    public var text: String? { get { raw["text"].string } set { raw["text"] = .optional(newValue) } }
    public var description: String? { get { raw["description"].string } set { raw["description"] = .optional(newValue) } }
    public var isRequired: Bool { get { raw["isRequired"].bool ?? false } set { raw["isRequired"] = .bool(newValue) } }
    public var isLong: Bool { get { raw["isLong"].bool ?? false } set { raw["isLong"] = .bool(newValue) } }
    public var isDropdown: Bool { get { raw["isDropdown"].bool ?? false } set { raw["isDropdown"] = .bool(newValue) } }
    public var maxChoices: Int? { get { raw["maxChoices"].int } set { raw["maxChoices"] = .optional(newValue) } }
    /// One of these answers to a question before.
    public var shownIf: Condition? {
        get { raw["shownIf"]["propertyId"].string.map { Condition(propertyId: $0, anyOf: raw["shownIf"]["anyOf"].strings ?? []) } }
        set { raw["shownIf"] = newValue.map { ["propertyId": .string($0.propertyId), "anyOf": .array($0.anyOf.map(JSON.string))] } ?? .null }
    }
}
