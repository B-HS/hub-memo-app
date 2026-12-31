import Foundation

/// The source of the sprints of some tasks, with the properties that make them sprints.
public struct SprintParts: Sendable {
    public let relation: MemoProperty
    public let source: MemoSource
    public let date: MemoProperty
    public let status: MemoProperty
}

public struct Sprint: Hashable, Sendable, Identifiable {
    public let page: MemoPage
    public let from: String?
    public let to: String?
    public let group: StatusGroup
    public var id: String { page.id }

    public static let weekChoices = 1...8
    static let standardWeeks = 2

    public var weeks: Int {
        guard let from, let to else { return Self.standardWeeks }
        return min(max(Int((Double(Day.between(from, to) + 1) / 7).rounded()), Self.weekChoices.lowerBound), Self.weekChoices.upperBound)
    }

    /// The last day counts, so two weeks from a Monday end on a Sunday.
    public static func period(from day: String, weeks: Int) -> MemoDate { MemoDate(from: day, to: Day.adding(weeks * 7 - 1, to: day)) }
}

public enum SprintScope: String, CaseIterable, Sendable { case all, current, next, last, backlog }

public struct SprintRun: Sendable {
    public let all: [Sprint]
    public let current: Sprint?
    public let next: Sprint?
    /// The one that was finished last.
    public let last: Sprint?

    public init(_ pages: PageMap, _ parts: SprintParts) {
        let sprints = pages.rows(of: parts.source.id).map { page in
            let date = page.value(of: parts.date)?.date
            return Sprint(
                page: page, from: date.map { MemoDate.day(of: $0.from) }, to: date.map { MemoDate.day(of: $0.to ?? $0.from) },
                group: parts.status.options(of: page.value(of: parts.status)).first?.group ?? .todo)
        }
        // Those without a date come last.
        all = sprints.enumerated().sorted { one, other in
            if one.element.from == other.element.from { return one.offset < other.offset }
            return one.element.from.map { from in other.element.from.map { from < $0 } ?? true } ?? false
        }.map(\.element)
        current = all.first { $0.group == .inProgress }
        next = all.first { $0.group == .todo }
        last = all.last { $0.group == .complete && $0.from != nil }
    }

    private func sprint(_ scope: SprintScope) -> Sprint? {
        switch scope {
        case .current: current
        case .next: next
        case .last: last
        case .all, .backlog: nil
        }
    }

    /// Which rows a scope leaves, or `nil` for all of them.
    public func filter(_ scope: SprintScope, _ relation: MemoProperty) -> MemoFilter? {
        if scope == .backlog { return MemoFilter(conditions: [["propertyId": .string(relation.id), "operator": "empty"]]) }
        return sprint(scope).map { MemoFilter(conditions: [["propertyId": .string(relation.id), "operator": "any_of", "value": [.string($0.id)]]]) }
    }

    /// What a row begins with that is made while only one sprint shows.
    public func values(_ scope: SprintScope, _ relation: MemoProperty) -> [String: JSON] {
        sprint(scope).map { [relation.id: RowValue.relation([$0.id]).json] } ?? [:]
    }

    /// What the next sprint begins with: the day after the last one, as long as that, and with the next number in its name.
    public func plan(today: String, name: String) -> (title: String, from: String, weeks: Int) {
        let before = all.last { $0.to != nil }
        let dayAfter = before?.to.map { Day.adding(1, to: $0) } ?? today
        let former = before?.page.title ?? ""
        let number = former.matches(of: /\d+/).last
        let title = number.map { former.replacingCharacters(in: $0.range, with: String((Int($0.output) ?? 0) + 1)) }
        return (title ?? "\(name) \(all.count + 1)", max(dayAfter, today), before?.weeks ?? Sprint.standardWeeks)
    }
}

extension MemoSource {
    /// The relations that can lead to sprints: to one row each, of a source with a date and a status.
    public func sprintRelations(in sources: SourceMap) -> [MemoProperty] {
        shownProperties.filter { property in
            guard property.type == .relation, property.config["isSingle"].bool == true, let id = property.config["relation"]["sourceId"].string, id != self.id,
                let target = sources[id], target.trashedAt == nil
            else { return false }
            let types = Set(target.shownProperties.map(\.type))
            return types.contains(.date) && types.contains(.status)
        }
    }

    /// `nil` for a source that has no sprints, or whose sprints are gone.
    public func sprintParts(in sources: SourceMap) -> SprintParts? {
        let sprints = settings["sprints"]
        guard let id = sprints["relationId"].string, let relation = sprintRelations(in: sources).first(where: { $0.id == id }),
            let target = relation.config["relation"]["sourceId"].string.flatMap({ sources[$0] }), let date = target.property(sprints["dateId"].string),
            date.type == .date, let status = target.property(sprints["statusId"].string), status.type == .status
        else { return nil }
        return SprintParts(relation: relation, source: target, date: date, status: status)
    }

    /// The tasks that nothing says are done.
    public func openTasks(_ tasks: [MemoPage]) -> [MemoPage] {
        let properties = shownProperties
        guard let status = property(settings["tasks"]["statusId"].string) ?? properties.first(where: { $0.type == .status }) else { return tasks }
        return tasks.filter { !$0.isDone(status) }
    }
}
