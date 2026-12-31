import Foundation

/// What a row has in one property. What the hub writes has one key, which is the type of the property.
public enum RowValue: Hashable, Sendable {
    case text(String), url(String), email(String), phone(String)
    case number(Double)
    case checkbox(Bool)
    case select(String), status(String), multiSelect([String])
    case date(MemoDate)
    case place(RowPlace)
    case verification(RowVerification)
    case person([String]), files([String]), relation([String])
    case rollup(MadeValue), formula(MadeValue)

    public init?(_ json: JSON) {
        guard let (key, value) = json.object?.first else { return nil }
        let found: RowValue? = switch key {
        case "text": value.string.map(RowValue.text)
        case "url": value.string.map(RowValue.url)
        case "email": value.string.map(RowValue.email)
        case "phone": value.string.map(RowValue.phone)
        case "number": value.number.map(RowValue.number)
        case "checkbox": value.bool.map(RowValue.checkbox)
        case "select": value.string.map(RowValue.select)
        case "status": value.string.map(RowValue.status)
        case "multi_select": value.strings.map(RowValue.multiSelect)
        case "date": MemoDate(value).map(RowValue.date)
        case "place": RowPlace(value).map(RowValue.place)
        case "verification": .verification(RowVerification(value))
        case "person": value.strings.map(RowValue.person)
        case "files": value.strings.map(RowValue.files)
        case "relation": value.strings.map(RowValue.relation)
        case "rollup": MadeValue(value).map(RowValue.rollup)
        case "formula": MadeValue(value).map(RowValue.formula)
        default: nil
        }
        guard let found else { return nil }
        self = found
    }

    public var json: JSON {
        func ids(_ ids: [String]) -> JSON { .array(ids.map(JSON.string)) }
        return switch self {
        case .text(let text): ["text": .string(text)]
        case .url(let text): ["url": .string(text)]
        case .email(let text): ["email": .string(text)]
        case .phone(let text): ["phone": .string(text)]
        case .number(let number): ["number": .number(number)]
        case .checkbox(let isOn): ["checkbox": .bool(isOn)]
        case .select(let id): ["select": .string(id)]
        case .status(let id): ["status": .string(id)]
        case .multiSelect(let list): ["multi_select": ids(list)]
        case .date(let date): ["date": date.json]
        case .place(let place): ["place": place.json]
        case .verification(let verification): ["verification": verification.json]
        case .person(let list): ["person": ids(list)]
        case .files(let list): ["files": ids(list)]
        case .relation(let list): ["relation": ids(list)]
        case .rollup(let made): ["rollup": made.json]
        case .formula(let made): ["formula": made.json]
        }
    }

    /// The text of a value that is written as one, or of a list that a rollup or a formula comes to.
    public var text: String {
        switch self {
        case .text(let text), .url(let text), .email(let text), .phone(let text): text
        case .place(let place): place.name
        case .rollup(let made), .formula(let made): made.text
        default: ""
        }
    }

    public var date: MemoDate? { if case .date(let date) = self { date } else { nil } }
    public var number: Double? { if case .number(let number) = self { number } else { nil } }
    public var isChecked: Bool { self == .checkbox(true) }
    /// The ids of the rows that a relation leads to.
    public var related: [String] { if case .relation(let ids) = self { ids } else { [] } }
    public var people: [String] { if case .person(let ids) = self { ids } else { [] } }
    public var files: [String] { if case .files(let ids) = self { ids } else { [] } }

    /// The ids of the options that a row has.
    public var optionIds: [String] {
        switch self {
        case .select(let id), .status(let id): [id]
        case .multiSelect(let ids): ids
        default: []
        }
    }
}

/// `name` is what somebody calls it, and `address` is empty when nobody has written it.
/// Where a row is. A place that was found by its name only has the sign that Apple knows it by.
public struct RowPlace: Hashable, Sendable {
    public var name: String
    public var address: String
    public var spot: MapPlace.Spot

    /// Without a name it is called after its address or where it is.
    public init(name: String, address: String = "", spot: MapPlace.Spot) {
        self.name = name
        self.address = address
        self.spot = spot
        if name.isEmpty, case .position(let position) = spot { self.name = address.isEmpty ? position.text : address }
    }

    init?(_ json: JSON) {
        guard let place = MapPlace(json) else { return nil }
        self.init(name: place.name, address: json["address"].string ?? "", spot: place.spot)
    }

    public var place: MapPlace { MapPlace(spot: spot, name: name) }

    public var json: JSON {
        switch spot {
        case .known(let id): ["name": .string(name), "placeId": .string(id)]
        case .position(let position):
            ["name": .string(name), "address": .string(address), "latitude": .number(position.latitude), "longitude": .number(position.longitude)]
        }
    }
}

/// Somebody has looked at the row and says that it is right, until a day or for good. The hub knows who and when.
public struct RowVerification: Hashable, Sendable {
    public var until: String?
    public var by: String?
    public var at: String?

    public init(until: String? = nil, by: String? = nil, at: String? = nil) {
        self.until = until
        self.by = by
        self.at = at
    }

    init(_ json: JSON) { self.init(until: json["until"].string, by: json["by"].string, at: json["at"].string) }

    public var json: JSON { JSON.object(["until": .optional(until)]).merging(["by": .optional(by), "at": .optional(at)]) }

    public func isOver(on today: String) -> Bool { until.map { MemoDate.day(of: $0) < today } ?? false }
}

/// What a formula or a rollup comes to.
public indirect enum MadeValue: Hashable, Sendable {
    case text(String), number(Double), checkbox(Bool), date(MemoDate), person(String), page(String)
    case list([MadeValue])

    public init?(_ json: JSON) {
        guard let (key, value) = json.object?.first else { return nil }
        let found: MadeValue? = switch key {
        case "text": value.string.map(MadeValue.text)
        case "number": value.number.map(MadeValue.number)
        case "checkbox": value.bool.map(MadeValue.checkbox)
        case "date": MemoDate(value).map(MadeValue.date)
        case "person": value.string.map(MadeValue.person)
        case "page": value.string.map(MadeValue.page)
        case "list": value.array.map { .list($0.compactMap(MadeValue.init)) }
        default: nil
        }
        guard let found else { return nil }
        self = found
    }

    var json: JSON {
        switch self {
        case .text(let text): ["text": .string(text)]
        case .number(let number): ["number": .number(number)]
        case .checkbox(let isOn): ["checkbox": .bool(isOn)]
        case .date(let date): ["date": date.json]
        case .person(let id): ["person": .string(id)]
        case .page(let id): ["page": .string(id)]
        case .list(let parts): ["list": .array(parts.map(\.json))]
        }
    }

    public var parts: [MadeValue] { if case .list(let parts) = self { parts } else { [self] } }

    var text: String {
        switch self {
        case .list(let parts): parts.map(\.text).filter { !$0.isEmpty }.joined(separator: ", ")
        case .text(let text): text
        case .number(let number): number.plain
        case .date(let date): date.from
        default: ""
        }
    }
}

extension Double {
    /// The number as short as it can be written, as in `12` or `0.5`.
    public var plain: String { Int64(exactly: self).map(String.init) ?? "\(self)" }
}

extension PropertyType {
    /// The page itself knows these, or the hub works them out. Nobody writes them.
    private static let readOnly: Set<PropertyType> = [
        .rollup, .formula, .uniqueId, .createdTime, .createdBy, .editedTime, .editedBy, .button,
    ]

    public var isWritten: Bool { !Self.readOnly.contains(self) }
    public var hasOptions: Bool { self == .select || self == .multiSelect || self == .status }
    public var isDate: Bool { self == .date || self == .createdTime || self == .editedTime }
}

extension MemoProperty {
    /// Whether the user can write into it. The title is one of these, although the page has it and not the values.
    public var isWritten: Bool { madeBy == nil && type?.isWritten == true }
    public var hasOptions: Bool { type?.hasOptions == true }

    /// The options that a value names.
    public func options(of value: RowValue?) -> [PropertyOption] {
        guard let ids = value?.optionIds, !ids.isEmpty else { return [] }
        let options = options
        return ids.compactMap { id in options.first { $0.id == id } }
    }

    /// Puts chosen options into the shape that the property wants. Nothing chosen is empty.
    public func value(ofOptions ids: [String]) -> RowValue? {
        guard let last = ids.last else { return nil }
        return switch type {
        case .multiSelect: .multiSelect(ids)
        case .status: .status(last)
        default: .select(last)
        }
    }

    fileprivate var beginning: RowValue? {
        if let value = RowValue(config["default"]) { return value }
        return type == .status ? options.first { $0.group == .todo }.map { .status($0.id) } : nil
    }
}

extension MemoPage {
    /// Stands for the user in conditions.
    public static let me = "me"

    /// What a row has in a property, also in those that the page knows itself.
    public func value(of property: MemoProperty) -> RowValue? {
        switch property.type {
        case .title: title.isEmpty ? nil : .text(title)
        case .uniqueId: itemNumber.map { .number(Double($0)) }
        case .createdTime: .date(MemoDate(from: createdAt))
        case .editedTime: .date(MemoDate(from: updatedAt))
        case .createdBy: createdBy.map { .person([$0]) }
        case .editedBy: updatedBy.map { .person([$0]) }
        default: values[property.id].flatMap(RowValue.init)
        }
    }
}

extension MemoSource {
    /// What a new row has. The hub would fill it in the same way, but the row shows before the hub knows it.
    public var beginnings: [String: JSON] {
        var values: [String: JSON] = [:]
        for property in shownProperties where property.isWritten { values[property.id] = property.beginning?.json }
        return values
    }

    /// Without those that were deleted.
    public var shownProperties: [MemoProperty] { properties.filter { $0.deletedAt == nil } }
    public var deletedProperties: [MemoProperty] { properties.filter { $0.deletedAt != nil } }
    public func property(_ id: String?) -> MemoProperty? { id.flatMap { id in properties.first { $0.id == id && $0.deletedAt == nil } } }

    /// The name itself, or with the first number that makes it one that no property has yet.
    public func freeName(_ name: String) -> String {
        let taken = Set(shownProperties.map(\.name))
        guard taken.contains(name) else { return name }
        return (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0) } ?? name
    }
}
