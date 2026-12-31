import Foundation

private func byPosition(_ one: (String, String), _ other: (String, String)) -> Bool { one.0 == other.0 ? one.1 < other.1 : one.0 < other.0 }

extension SourceMap {
    /// The sources of a database in their order. Those in the trash are left out.
    public func list(of databaseId: String) -> [MemoSource] {
        values.filter { $0.databaseId == databaseId && $0.trashedAt == nil }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }

    public func trashed(of databaseId: String) -> [MemoSource] {
        values.filter { $0.databaseId == databaseId && $0.trashedAt != nil }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }
}

extension ViewMap {
    /// The tabs of a database. A view whose source is in the trash shows nothing, and a dashboard has no source of its own.
    public func tabs(of databaseId: String, in sources: SourceMap) -> [MemoView] {
        values.filter { view in
            guard view.pageId == databaseId, view.blockId == nil else { return false }
            guard let sourceId = view.sourceId else { return view.type == .dashboard }
            return sources[sourceId].map { $0.trashedAt == nil } ?? false
        }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }

    /// The views that a block in the text of a page shows, or a dashboard.
    public func embedded(in pageId: String, _ blockId: String, _ sources: SourceMap) -> [MemoView] {
        values.filter { view in
            view.pageId == pageId && view.blockId == blockId && view.sourceId.flatMap { sources[$0] }.map { $0.trashedAt == nil } ?? false
        }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }
}

extension PageMap {
    /// The rows of a source in the order that the user has put them in.
    public func rows(of sourceId: String) -> [MemoPage] {
        values.filter { $0.sourceId == sourceId && $0.isListed }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }

    /// What new rows can begin with. Views do not show them.
    public func templates(of sourceId: String) -> [MemoPage] {
        values.filter { $0.sourceId == sourceId && $0.isTemplate && $0.trashedAt == nil }.sorted { byPosition(($0.position, $0.id), ($1.position, $1.id)) }
    }
}

public struct PropertyInView: Hashable, Sendable, Identifiable {
    public let property: MemoProperty
    public var shown: ShownProperty
    public var id: String { property.id }
}

extension MemoSource {
    /// Every property in the order of the view. The title is always there, and at the front unless the view says otherwise.
    public func arranged(in view: MemoView) -> [PropertyInView] {
        let properties = shownProperties
        let said = view.look.properties
        let named = said.compactMap { shown -> PropertyInView? in
            guard let property = properties.first(where: { $0.id == shown.propertyId }) else { return nil }
            var shown = shown
            if property.type == .title { shown.isVisible = true }
            return PropertyInView(property: property, shown: shown)
        }
        let names = Set(named.map(\.id))
        let rest = properties.filter { !names.contains($0.id) }.map {
            PropertyInView(property: $0, shown: ShownProperty(propertyId: $0.id, isVisible: said.isEmpty || $0.type == .title))
        }
        return rest.filter { $0.property.type == .title } + named + rest.filter { $0.property.type != .title }
    }

    public func visibleProperties(in view: MemoView) -> [PropertyInView] { arranged(in: view).filter(\.shown.isVisible) }

    /// The relation by which rows are parts of others.
    public var parentProperty: MemoProperty? { property(settings["parentId"].string).flatMap { $0.type == .relation ? $0 : nil } }
}

// MARK: - Sorting

private enum SortKey {
    case number(Double), text(String)

    func compare(_ other: SortKey) -> ComparisonResult {
        if case .number(let one) = self, case .number(let two) = other { return one < two ? .orderedAscending : one > two ? .orderedDescending : .orderedSame }
        return text.compare(other.text, options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private var text: String {
        switch self {
        case .number(let number): number.plain
        case .text(let text): text
        }
    }

    init?(_ page: MemoPage, _ property: MemoProperty, _ optionIds: [String]) {
        let value = page.value(of: property)
        if property.type == .checkbox { self = .number(value?.isChecked == true ? 1 : 0); return }
        switch value {
        case nil: return nil
        case .number(let number): self = .number(number)
        case .date(let date): self = .number(RowPeriod.number(date.from))
        case .verification(let verification):
            guard let at = verification.at else { return nil }
            self = .number(RowPeriod.number(at))
        case .person(let ids):
            guard let id = ids.first else { return nil }
            self = .text(id)
        case let value?:
            if let index = value.optionIds.lazy.compactMap(optionIds.firstIndex).first { self = .number(Double(index)); return }
            if value.text.isEmpty { return nil }
            self = .text(value.text)
        }
    }
}

/// Rows without anything come last in both directions, and rows that are the same keep the order that the user has put them in.
public func sortRows(_ rows: [MemoPage], by sorts: [RowSort], _ properties: [MemoProperty]) -> [MemoPage] {
    let readers: [(isDown: Bool, read: (MemoPage) -> SortKey?)] = sorts.compactMap { sort in
        let isDown = sort.direction == .desc
        switch sort.by {
        case .field(.title): return (isDown, { $0.title.isEmpty ? nil : .text($0.title) })
        case .field(.createdAt): return (isDown, { .text($0.createdAt) })
        case .field(.editedAt): return (isDown, { .text($0.updatedAt) })
        case .property(let id):
            guard let property = properties.first(where: { $0.id == id }) else { return nil }
            let optionIds = property.options.map(\.id)
            return (isDown, { SortKey($0, property, optionIds) })
        }
    }
    let keyed = rows.map { page in (page, readers.map { $0.read(page) }) }
    return keyed.sorted { one, other in
        for (index, reader) in readers.enumerated() {
            switch (one.1[index], other.1[index]) {
            case (nil, nil): continue
            case (nil, _): return false
            case (_, nil): return true
            case (let left?, let right?):
                let order = left.compare(right)
                if order != .orderedSame { return (order == .orderedAscending) != reader.isDown }
            }
        }
        return byPosition((one.0.position, one.0.id), (other.0.position, other.0.id))
    }.map(\.0)
}

// MARK: - Groups

public struct RowGroup: Hashable, Sendable, Identifiable {
    public let key: GroupKey
    public var rows: [MemoPage]
    public var id: String { key.id }

    public init(key: GroupKey, rows: [MemoPage]) {
        self.key = key
        self.rows = rows
    }
}

public struct ViewGrouping: Hashable, Sendable {
    public var grouping: Grouping
    public var property: MemoProperty

    public init(grouping: Grouping, property: MemoProperty) {
        self.grouping = grouping
        self.property = property
    }
}

extension PropertyType {
    public var canGroup: Bool { ![.files, .rollup, .formula, .button, .verification].contains(self) }

    /// The ways in which the values of a property can be put together.
    public var groupWays: [GroupWay] {
        switch self {
        case .status: [.value, .statusGroup]
        case .date, .createdTime, .editedTime: [.value, .week, .month, .year]
        case .title, .text, .url, .email, .phone: [.value, .letter]
        default: [.value]
        }
    }
}

extension ViewGrouping {
    private func keys(_ page: MemoPage, _ options: [String: PropertyOption], _ calendar: MemoCalendar) -> [GroupKey] {
        let value = page.value(of: property)
        if property.type == .checkbox { return [.flag(value?.isChecked == true)] }
        guard let value else { return [.nothing] }
        switch value {
        case .number(let number): return [.number(grouping.size.map { (number / $0).rounded(.down) * $0 } ?? number)]
        case .date(let date):
            let unit: DateUnit = switch grouping.way {
            case .week: .week
            case .month: .month
            case .year: .year
            default: .day
            }
            return [.text(calendar.firstDay(of: unit, with: MemoDate.day(of: date.from)))]
        case .person(let ids), .relation(let ids): return ids.isEmpty ? [.nothing] : ids.map(GroupKey.text)
        default:
            if property.hasOptions {
                let found = value.optionIds.compactMap { options[$0] }
                if found.isEmpty { return [.nothing] }
                return found.map { option in grouping.way == .statusGroup ? option.group.map { .text($0.rawValue) } ?? .nothing : .text(option.id) }
            }
            let text = grouping.way == .letter ? value.text.first.map { String($0).uppercased() } ?? "" : value.text
            return [text.isEmpty ? .nothing : .text(text)]
        }
    }

    /// The groups that are there without any row.
    private var fixedKeys: [GroupKey] {
        if property.type == .checkbox { return [.flag(false), .flag(true)] }
        if grouping.way == .statusGroup { return StatusGroup.allCases.map { .text($0.rawValue) } }
        if !property.hasOptions { return [] }
        return property.options.map { .text($0.id) } + (property.type == .status ? [] : [.nothing])
    }

    /// Puts rows into groups. A row with several options is in several groups, and the group without anything is the last one in both directions.
    public func groups(of rows: [MemoPage], in calendar: MemoCalendar) -> [RowGroup] {
        let fixed = fixedKeys
        let options = Dictionary(property.options.map { ($0.id, $0) }) { $1 }
        var groups: [GroupKey: [MemoPage]] = [:]
        if !grouping.hidesEmpty { for key in fixed { groups[key] = [] } }
        for page in rows {
            var seen: Set<GroupKey> = []
            for key in keys(page, options, calendar) where seen.insert(key).inserted { groups[key, default: []].append(page) }
        }
        let places = Dictionary(fixed.enumerated().map { ($1, $0) }) { $1 }
        let isDown = grouping.direction == .desc
        let keys = groups.keys.filter { $0 != .nothing }.sorted { one, other in
            let isBefore: Bool
            if !fixed.isEmpty {
                isBefore = places[one] ?? -1 < places[other] ?? -1
            } else if case .number(let left) = one, case .number(let right) = other {
                isBefore = left < right
            } else {
                isBefore = one.written < other.written
            }
            return isBefore != isDown
        }
        return (keys + (groups[.nothing] == nil ? [] : [.nothing])).map { RowGroup(key: $0, rows: groups[$0] ?? []) }
    }

    /// What somebody can put a row into.
    public enum Target: Equatable, Sendable {
        /// Nobody can put it there.
        case closed
        /// `nil` empties the property.
        case value(RowValue?)
    }

    /// What a row has to have to be in a group.
    public func target(_ key: GroupKey, from former: (value: RowValue?, key: GroupKey)? = nil) -> Target {
        guard property.madeBy == nil else { return .closed }
        if property.type == .checkbox { return .value(key == .flag(true) ? .checkbox(true) : nil) }
        if property.type == .relation {
            let others = (former?.value?.related ?? []).filter { $0 != former?.key.text && $0 != key.text }
            guard let id = key.text else { return .value(others.isEmpty ? nil : .relation(others)) }
            return .value(.relation(property.config["isSingle"].bool == true ? [id] : others + [id]))
        }
        if property.type == .multiSelect, let former {
            let others = (former.value?.optionIds ?? []).filter { $0 != former.key.text && $0 != key.text }
            return .value(property.value(ofOptions: others + [key.text].compactMap { $0 }))
        }
        switch key {
        case .nothing: return property.type == .title ? .closed : .value(nil)
        case .number(let number): return property.type == .number ? .value(.number(number)) : .closed
        case .flag: return .closed
        case .text(let text):
            if grouping.way == .statusGroup { return .value(property.options.first { $0.group?.rawValue == text }.map { .status($0.id) }) }
            if property.hasOptions { return .value(property.value(ofOptions: [text])) }
            if property.type == .date { return .value(.date(MemoDate(from: text))) }
            if property.type == .person { return .value(.person([text])) }
            return property.type == .text && grouping.way == .value ? .value(.text(text)) : .closed
        }
    }

    /// Whether a row can be put into a group at all.
    public func canMove(to key: GroupKey) -> Bool { property.isWritten && target(key) != .closed }
}

// MARK: - The rows of a view

extension MemoSource {
    /// What a board has its columns by when nobody has said it, the best one first.
    private static let columnTypes: [PropertyType] = [.status, .select, .multiSelect, .checkbox]

    private func readGrouping(_ grouping: Grouping?) -> ViewGrouping? {
        guard let grouping, let property = property(grouping.propertyId), property.type?.canGroup == true else { return nil }
        return ViewGrouping(grouping: grouping, property: property)
    }

    /// How the rows are put into groups. A board has no other way to show them, so it finds one by itself, and so does a chart.
    public func grouping(of view: MemoView) -> ViewGrouping? {
        if let said = readGrouping(view.look.group) { return said }
        guard view.needsGroups else { return nil }
        let properties = shownProperties
        return Self.columnTypes.lazy.compactMap { wanted in properties.first { $0.type == wanted } }.first
            .map { ViewGrouping(grouping: Grouping(propertyId: $0.id), property: $0) }
    }

    /// How the rows of a group are put into groups once more.
    public func subgrouping(of view: MemoView) -> ViewGrouping? { readGrouping(view.look.subgroup) }

    /// The rows of a board one below the other as well. `nil` when the view does not ask for it, or asks for the same as its columns.
    public func lanes(of view: MemoView, _ rows: [MemoPage], in calendar: MemoCalendar) -> (view: ViewGrouping, groups: [RowGroup])? {
        guard let found = subgrouping(of: view), found.property.id != grouping(of: view)?.property.id else { return nil }
        return (found, found.groups(of: rows, in: calendar))
    }
}

extension MemoView {
    /// Whether a view has nothing to show without groups.
    public var needsGroups: Bool { type == .board || type == .chart && look.chart.type != .number }
}

public struct ViewRows: Sendable {
    public var rows: [MemoPage]
    public var groups: [RowGroup]?
}

/// The rows that a view shows, in its order, and in its groups when it has them.
///
/// `also` is what a dashboard says for all of its views. `keptIds` are rows that stay whatever the conditions say, so that a new one is not gone
/// before the user has written anything.
public func listViewRows(
    _ rows: [MemoPage], _ source: MemoSource, _ view: MemoView, calendar: MemoCalendar, me: String?, keptIds: Set<String> = [], also: MemoFilter? = nil
) -> ViewRows {
    let properties = source.shownProperties
    let context = RowContext(properties: properties, calendar: calendar, me: me)
    let tests = [view.filter, also].compactMap { $0?.rowTest(in: context) }
    let fitting = tests.isEmpty ? rows : rows.filter { page in keptIds.contains(page.id) || tests.allSatisfy { $0(page) } }
    let shown = sortRows(fitting, by: view.sorts, properties)
    guard let found = source.grouping(of: view) else { return ViewRows(rows: shown, groups: nil) }
    let hidden = Set(found.grouping.hidden)
    return ViewRows(rows: shown, groups: found.groups(of: shown, in: calendar).filter { !hidden.contains($0.key) })
}

extension MemoSource {
    /// What a new row needs so that the view goes on showing it, as far as the conditions name one single value.
    public func fittingValues(for view: MemoView) -> [String: JSON] {
        let filter = view.filter
        guard filter.match == .all || filter.conditions.count <= 1 else { return [:] }
        var values: [String: JSON] = [:]
        for condition in filter.conditions {
            guard let rule = RowRule(condition), let property = property(rule.propertyId), property.isWritten else { continue }
            values[property.id] = Self.wanted(property, rule)?.json
        }
        return values
    }

    private static func wanted(_ property: MemoProperty, _ rule: RowRule) -> RowValue? {
        switch (property.type, rule.operation) {
        case (.checkbox, "is"): return rule.value.bool == true ? .checkbox(true) : nil
        case (.date, "is"): return rule.value.string.map { .date(MemoDate(from: $0)) }
        case (.number, "="): return rule.value.number.map(RowValue.number)
        case (_, "any_of"):
            guard let ids = rule.value.strings, ids.count == 1 else { return nil }
            if property.hasOptions { return property.value(ofOptions: ids) }
            return property.type == .person ? .person(ids) : nil
        default: return nil
        }
    }
}

/// The color of a row, or of one of its cells. The first rule that the row fits decides.
public struct RowColors: Sendable {
    private let rules: [(test: RowTest, color: OptionColor, propertyId: String?)]

    public init(_ view: MemoView, _ context: RowContext) {
        rules = view.look.colors.compactMap { rule in
            guard let color = rule.color, let test = rule.filter.rowTest(in: context) else { return nil }
            return (test, color, rule.propertyId)
        }
    }

    public var isEmpty: Bool { rules.isEmpty }

    public func color(of page: MemoPage, _ propertyId: String? = nil) -> OptionColor? {
        rules.first { $0.propertyId == propertyId && $0.test(page) }?.color
    }
}

// MARK: - Rows in rows

/// A row among the rows that it is a part of. `isOpen` is `nil` for one that has no parts.
public struct RowLine: Hashable, Sendable, Identifiable {
    public let page: MemoPage
    public let depth: Int
    public let isOpen: Bool?
    public var id: String { page.id }
}

/// Puts the parts of a row below it, and leaves out those of folded ones. The order stays the same among the parts of one row. A part whose whole
/// is not among the rows stands by itself, and so do rows that are parts of each other.
public func rowLines(_ rows: [MemoPage], relation: MemoProperty?, foldedIds: Set<String>) -> [RowLine] {
    guard let relation else { return rows.map { RowLine(page: $0, depth: 0, isOpen: nil) } }
    let known = Set(rows.map(\.id))
    let parents = Dictionary(
        rows.compactMap { page in page.value(of: relation)?.related.first.flatMap { known.contains($0) ? (page.id, $0) : nil } }
    ) { $1 }
    func isInCircle(_ id: String) -> Bool {
        var seen: Set<String> = []
        var parent = parents[id]
        while let current = parent, seen.insert(current).inserted {
            if current == id { return true }
            parent = parents[current]
        }
        return false
    }
    let parts = Dictionary(grouping: rows) { page in isInCircle(page.id) ? nil : parents[page.id] }
    func lines(_ parentId: String?, _ depth: Int) -> [RowLine] {
        (parts[parentId] ?? []).flatMap { page in
            let isOpen = parts[page.id] == nil ? nil : !foldedIds.contains(page.id)
            return [RowLine(page: page, depth: depth, isOpen: isOpen)] + (isOpen == true ? lines(page.id, depth + 1) : [])
        }
    }
    return lines(nil, 0)
}

// MARK: - Moving rows

/// Another place for a row, or none when there is none.
private func placeSteps(_ databaseId: String, _ page: MemoPage, _ rows: [MemoPage], before: MemoPage?) -> [MemoOperation] {
    let others = rows.filter { $0.id != page.id }
    let index = before.map { before in others.firstIndex { $0.id == before.id } ?? -1 } ?? others.count
    let after = index > 0 ? others[index - 1].position : nil
    if before == nil, after == nil { return [] }
    guard let before else { return [.movePage(id: page.id, parentId: databaseId, position: Position.after(after))] }
    // Rows can have the same place, and then there is nothing in between.
    let isApart = after.map { $0 < before.position } ?? true
    return [.movePage(id: page.id, parentId: databaseId, position: Position.between(isApart ? after : nil, before.position))]
}

public struct CardMove: Sendable {
    public var page: MemoPage
    public var from: GroupKey
    public var to: GroupKey
    /// The rows of the group that it goes to.
    public var rows: [MemoPage]
    /// The row that it is put before. `nil` is for the end.
    public var before: MemoPage?

    public init(page: MemoPage, from: GroupKey, to: GroupKey, rows: [MemoPage], before: MemoPage?) {
        self.page = page
        self.from = from
        self.to = to
        self.rows = rows
        self.before = before
    }
}

extension MemoSource {
    /// What the row gets for another group, or `nil` when nobody can put it there.
    private func changes(_ view: ViewGrouping, _ page: MemoPage, from: GroupKey, to: GroupKey) -> [String: JSON]? {
        if from == to { return [:] }
        guard view.property.isWritten, case .value(let value) = view.target(to, from: (page.value(of: view.property), from)) else { return nil }
        return [view.property.id: value?.json ?? .null]
    }

    /// Puts a row into another group, which changes what it has, and to another place there unless the view sorts its rows. With lanes it can go to
    /// another one at the same time.
    public func cardSteps(
        _ view: ViewGrouping, _ move: CardMove, isSorted: Bool, lane: (view: ViewGrouping, from: GroupKey, to: GroupKey)? = nil
    ) -> [MemoOperation] {
        guard let own = changes(view, move.page, from: move.from, to: move.to) else { return [] }
        var values = own
        if let lane {
            guard let others = changes(lane.view, move.page, from: lane.from, to: lane.to) else { return [] }
            values.merge(others) { $1 }
        }
        return (values.isEmpty ? [] : [.setValues(id: move.page.id, values: values)])
            + (isSorted ? [] : placeSteps(databaseId, move.page, move.rows, before: move.before))
    }

    /// Puts a row where another one is, and moves that one out of the way: down when the row comes from below, and up when it comes from above.
    public func rowSteps(_ rows: [MemoPage], _ rowId: String, over overId: String) -> [MemoOperation] {
        guard let from = rows.firstIndex(where: { $0.id == rowId }), let to = rows.firstIndex(where: { $0.id == overId }), from != to else { return [] }
        let place = from < to ? to + 1 : to
        return placeSteps(databaseId, rows[from], rows, before: place < rows.count ? rows[place] : nil)
    }
}
