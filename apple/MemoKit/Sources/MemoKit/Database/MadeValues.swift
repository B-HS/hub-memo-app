import Foundation

/// What the hub has worked out for the rows of a source, by their ids.
public typealias HubValues = [String: [String: JSON]]

/// What a rollup can make of the rows that a relation leads to.
public enum RollupFunction: Hashable, Sendable {
    case showOriginal, showUnique
    case calculate(CalculationFunction)

    public init?(rawValue: String) {
        switch rawValue {
        case "show_original": self = .showOriginal
        case "show_unique": self = .showUnique
        default:
            guard let function = CalculationFunction(rawValue: rawValue) else { return nil }
            self = .calculate(function)
        }
    }

    public var rawValue: String {
        switch self {
        case .showOriginal: "show_original"
        case .showUnique: "show_unique"
        case .calculate(let function): function.rawValue
        }
    }

    var isShown: Bool { self == .showOriginal || self == .showUnique }
}

/// Shows rollups and formulas as if they were properties of the type that they come to, so that conditions, sorts, groups and calculations need
/// not know about them. Rollups are worked out here from the rows on this device, and formulas come from the hub. Relations leave out the rows
/// that are in the trash.
public struct MadeReader {
    private struct Place {
        let function: RollupFunction
        let relation: MemoProperty
        let target: MemoSource
        let property: MemoProperty
    }

    /// As many as the hub reads one through the other.
    private static let maxLevels = 15
    private static let percentFormat: JSON = ["unit": "percent", "decimals": 0, "shape": "number"]

    private let pages: PageMap
    private let sources: SourceMap
    private let hubValues: HubValues

    public init(pages: PageMap, sources: SourceMap, hubValues: HubValues = [:]) {
        self.pages = pages
        self.sources = sources
        self.hubValues = hubValues
    }

    // MARK: - What the hub has to work out

    private static func place(_ sources: SourceMap, _ source: MemoSource, _ property: MemoProperty) -> Place? {
        let rollup = property.config["rollup"]
        guard let function = rollup["function"].string.flatMap(RollupFunction.init), let relation = source.property(rollup["relationId"].string),
            let target = relation.config["relation"]["sourceId"].string.flatMap({ sources[$0] }), let found = target.property(rollup["propertyId"].string)
        else { return nil }
        return Place(function: function, relation: relation, target: target, property: found)
    }

    /// Whether only the hub can work it out: formulas, and rollups that read one or the names of files.
    private static func isMadeByHub(_ sources: SourceMap, _ source: MemoSource, _ property: MemoProperty, level: Int = 0) -> Bool {
        if property.type == .formula { return true }
        guard property.type == .rollup, let place = place(sources, source, property) else { return false }
        return level >= maxLevels || place.property.type == .files && place.function.isShown
            || isMadeByHub(sources, place.target, place.property, level: level + 1)
    }

    /// The properties that the app asks the hub about.
    public static func hubProperties(of source: MemoSource, in sources: SourceMap) -> [MemoProperty] {
        source.shownProperties.filter { isMadeByHub(sources, source, $0) }
    }

    private func hubValue(_ page: MemoPage, _ property: MemoProperty) -> RowValue? {
        guard let made = hubValues[page.id]?[property.id].flatMap(RowValue.init) else { return nil }
        return switch made {
        case .rollup(let made): Self.read(made, isRollup: true)
        case .formula(let made): Self.read(made, isRollup: false)
        default: nil
        }
    }

    /// Turns a list of only rows or only people into a relation or people, as the hub sees it, and one result into what a property of its type has.
    private static func read(_ made: MadeValue, isRollup: Bool) -> RowValue? {
        let parts = made.parts
        if parts.isEmpty { return nil }
        let pageIds = parts.compactMap { if case .page(let id) = $0 { id } else { nil } }
        if pageIds.count == parts.count { return .relation(pageIds) }
        let people = parts.compactMap { if case .person(let id) = $0 { id } else { nil } }
        if people.count == parts.count { return .person(people) }
        return switch made {
        case .list: isRollup ? .rollup(made) : .formula(made)
        case .checkbox(let isOn): isOn ? .checkbox(true) : nil
        case .text(let text): text.isEmpty ? nil : .text(text)
        case .number(let number): .number(number)
        case .date(let date): .date(date)
        default: nil
        }
    }

    // MARK: - The properties

    private func inferType(_ property: MemoProperty) -> PropertyType {
        for id in hubValues.keys.sorted() {
            guard let value = pages[id].flatMap({ hubValue($0, property) }) else { continue }
            return switch value {
            case .relation: .relation
            case .person: .person
            case .number: .number
            case .checkbox: .checkbox
            case .date: .date
            default: .text
            }
        }
        return .text
    }

    private func see(_ source: MemoSource, _ property: MemoProperty) -> MemoProperty {
        guard property.type == .rollup || property.type == .formula else { return property }
        var seen = property
        seen.raw["madeBy"] = .optional(property.type?.rawValue)
        func with(_ type: PropertyType) -> MemoProperty {
            var next = seen
            next.raw["type"] = .string(type.rawValue)
            return next
        }
        guard property.type == .rollup, let place = Self.place(sources, source, property), !Self.isMadeByHub(sources, source, property) else {
            return with(inferType(property))
        }
        let target = see(place.target, place.property)
        let number = place.function.rawValue.hasPrefix("percent") ? Self.percentFormat : target.config["number"]
        var config = property.config
        if config["number"].isNull { config["number"] = number }
        if config["date"].isNull { config["date"] = target.config["date"] }
        if case .calculate(let function) = place.function {
            seen.raw["config"] = config
            return with(function == .earliest || function == .latest ? .date : .number)
        }
        if target.type == .relation { config["relation"] = target.config["relation"] }
        seen.raw["config"] = config
        switch target.type {
        case .relation: return with(.relation)
        case .person, .createdBy, .editedBy: return with(.person)
        default: return with(.text)
        }
    }

    public func see(_ source: MemoSource) -> MemoSource {
        guard source.properties.contains(where: { $0.type == .rollup || $0.type == .formula }) else { return source }
        var next = source
        next.raw["properties"] = .array(source.properties.map { see(source, $0).raw })
        return next
    }

    // MARK: - The rows

    private func related(_ page: MemoPage, _ relation: MemoProperty) -> [MemoPage] {
        page.related(by: relation.id).compactMap { pages[$0] }.filter { $0.trashedAt == nil }
    }

    private func parts(_ property: MemoProperty, _ value: RowValue) -> [MadeValue] {
        if property.type == .uniqueId, let number = value.number {
            let prefix = property.config["prefix"].string
            return [.text(prefix.map { "\($0)-\(number.plain)" } ?? number.plain)]
        }
        switch value {
        case .relation(let ids): return ids.map(MadeValue.page)
        case .person(let ids): return ids.map(MadeValue.person)
        case .number(let number): return [.number(number)]
        case .checkbox(let isOn): return [.checkbox(isOn)]
        case .date(let date): return [.date(date)]
        case .rollup(let made), .formula(let made): return made.parts
        default:
            let options = property.options(of: value)
            if !options.isEmpty { return options.map { .text($0.name) } }
            return value.text.isEmpty ? [] : [.text(value.text)]
        }
    }

    private func readRollup(_ page: MemoPage, _ source: MemoSource, _ property: MemoProperty) -> RowValue? {
        guard let place = Self.place(sources, source, property) else { return nil }
        let seen = see(place.target, place.property)
        let isMade = place.property.type == .rollup || place.property.type == .formula || seen.type == .relation
        let rows = related(page, place.relation).map { row in
            guard isMade, let value = read(row, place.target, place.property) else { return row }
            var row = row
            row.values[seen.id] = value.json
            return row
        }
        if case .calculate(let function) = place.function {
            return switch function.calculate(rows, seen) {
            case .date(let day): .date(MemoDate(from: day))
            case .groups, nil: nil
            case let calculated?: calculated.single.map { .number(($0 * 10_000).rounded() / 10_000) }
            }
        }
        let parts = rows.flatMap { row in row.value(of: seen).map { self.parts(seen, $0) } ?? [] }
        var known: Set<MadeValue> = []
        return Self.read(.list(place.function == .showUnique ? parts.filter { known.insert($0).inserted } : parts), isRollup: true)
    }

    private func read(_ page: MemoPage, _ source: MemoSource, _ property: MemoProperty) -> RowValue? {
        if property.type == .relation {
            let ids = related(page, property).map(\.id)
            return ids.isEmpty ? nil : .relation(ids)
        }
        guard property.type == .rollup || property.type == .formula else { return page.values[property.id].flatMap(RowValue.init) }
        return Self.isMadeByHub(sources, source, property) ? hubValue(page, property) : readRollup(page, source, property)
    }

    /// The rows with what their relations, rollups and formulas come to.
    public func fill(_ rows: [MemoPage], of source: MemoSource) -> [MemoPage] {
        let filled = source.shownProperties.filter { $0.type == .relation || $0.type == .rollup || $0.type == .formula }
        guard !filled.isEmpty else { return rows }
        return rows.map { page in
            var page = page
            let values = filled.map { ($0.id, read(page, source, $0)?.json) }
            for (id, value) in values { page.values[id] = value }
            return page
        }
    }
}
