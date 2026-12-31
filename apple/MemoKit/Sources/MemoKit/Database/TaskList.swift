import Foundation

/// What tells about the rows of a source whether they are done, until when, and whose they are.
public struct TaskProperties: Sendable {
    /// A status or a checkbox.
    public let status: MemoProperty
    public let date: MemoProperty?
    public let person: MemoProperty?
}

public struct MemoTask: Hashable, Sendable, Identifiable {
    public let page: MemoPage
    public let source: MemoSource
    public let status: MemoProperty
    public let day: String?
    public var id: String { page.id }
}

public enum TaskPeriod: String, CaseIterable, Sendable {
    case overdue, today, soon, later, undated

    fileprivate init(_ day: String?, today: String) {
        guard let day else { self = .undated; return }
        if day <= today { self = day == today ? .today : .overdue } else { self = day <= Day.adding(7, to: today) ? .soon : .later }
    }
}

extension MemoSource {
    /// `nil` for a source whose rows are not tasks.
    public var taskProperties: TaskProperties? {
        let tasks = settings["tasks"]
        guard let status = property(tasks["statusId"].string), status.type == .status || status.type == .checkbox else { return nil }
        return TaskProperties(
            status: status, date: property(tasks["dateId"].string).flatMap { $0.type == .date ? $0 : nil },
            person: property(tasks["personId"].string).flatMap { $0.type == .person ? $0 : nil })
    }
}

extension MemoPage {
    public func isDone(_ status: MemoProperty) -> Bool {
        let value = value(of: status)
        return value?.isChecked == true || status.options(of: value).first?.group == .complete
    }

    /// Whether a row is a task that is done.
    public func isDone(in source: MemoSource) -> Bool { source.taskProperties.map { isDone($0.status) } ?? false }
}

extension MemoProperty {
    /// What a task has once it is done, or `nil` when its status has no option for that.
    public var doneValue: RowValue? { type == .checkbox ? .checkbox(true) : value(of: .complete) }

    public func value(of group: StatusGroup) -> RowValue? { options.first { $0.group == group }.map { .status($0.id) } }
}

extension PageMap {
    private func sourcesOfUser(_ sources: SourceMap) -> [MemoSource] {
        sources.values.filter { $0.trashedAt == nil && (self[$0.databaseId]?.isOwn ?? true) }
    }

    public func hasTasks(in sources: SourceMap) -> Bool { sourcesOfUser(sources).contains { $0.taskProperties != nil } }

    /// What the user still has to do in all databases of their own, the most urgent first. The hub answers the same to other apps.
    public func tasks(in sources: SourceMap, userId: String?) -> [MemoTask] {
        var known: [String: (source: MemoSource, found: TaskProperties)] = [:]
        for source in sourcesOfUser(sources) { known[source.id] = source.taskProperties.map { (source, $0) } }
        if known.isEmpty { return [] }
        return values.compactMap { page -> MemoTask? in
            guard page.isListed, let (source, found) = page.sourceId.flatMap({ known[$0] }), !page.isDone(found.status) else { return nil }
            if let person = found.person {
                guard page.value(of: person)?.people.contains(where: { $0 == MemoPage.me || $0 == userId }) == true else { return nil }
            }
            let date = found.date.flatMap { page.value(of: $0)?.date }
            return MemoTask(page: page, source: source, status: found.status, day: date.map { MemoDate.day(of: $0.from) })
        }.sorted { one, other in
            if one.day != other.day { return other.day == nil || one.day.map { $0 < other.day ?? "" } ?? false }
            return (one.source.id, one.page.position, one.id) < (other.source.id, other.page.position, other.id)
        }
    }
}

extension [MemoTask] {
    public func grouped(today: String) -> [(period: TaskPeriod, tasks: [MemoTask])] {
        let groups = Dictionary(grouping: self) { TaskPeriod($0.day, today: today) }
        return TaskPeriod.allCases.compactMap { period in groups[period].map { (period, $0) } }
    }
}
