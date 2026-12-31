import MemoKit
import SwiftUI

/// What the user does with a view, until another one opens.
@Observable final class ViewState {
    struct FilterOpening: Equatable {
        /// The property for which a condition is added at once.
        var propertyId: String?
    }

    var chosenIds: Set<String> = []
    var isCopying = false
    var filterOpening: FilterOpening?
    /// New rows stay until the user goes to another view, also when they do not fit its conditions yet.
    private var added: (viewId: String, ids: Set<String>)?

    func keptIds(in viewId: String) -> Set<String> { added?.viewId == viewId ? added?.ids ?? [] : [] }
    func keep(_ rowId: String, in viewId: String) { added = (viewId, keptIds(in: viewId).union([rowId])) }
}

/// The rows of a view with everything that can be done with them, for a database that has the screen and for one in a text.
struct ShownView {
    let view: MemoView
    /// As the hub has it.
    let stored: MemoSource
    /// With rollups and formulas as they are.
    let source: MemoSource
    let rows: [MemoPage]
    let shown: ViewRows
    let context: RowContext
    let grouping: ViewGrouping?
    let templates: [MemoPage]
    let state: ViewState
    let tools: DatabaseCommands
    /// Nobody changes how the database is made.
    let isLocked: Bool
    /// Nobody changes anything.
    let isReadOnly: Bool
    /// The row that is open beside the view.
    var openedRowId: String?
    /// What new rows have because of what stands around the view.
    var starts: [String: JSON] = [:]
    let onRowOpen: (String) -> Void
    /// Called when the row that is open beside the view is gone.
    var onRowLeave: () -> Void = {}

    /// `nil` when the source of the view is not here. `also` is what stands around the view says.
    init?(
        _ view: MemoView, state: ViewState, tools: DatabaseCommands, isLocked: Bool, isReadOnly: Bool, openedRowId: String? = nil, also: MemoFilter? = nil,
        starts: [String: JSON] = [:], onRowOpen: @escaping (String) -> Void, onRowLeave: @escaping () -> Void = {}
    ) {
        let store = tools.store
        guard let stored = view.sourceId.flatMap({ store.sources[$0] }), stored.trashedAt == nil else { return nil }
        let reader = tools.memo.session.seen.reader(for: stored.id)
        source = reader.see(stored)
        rows = reader.fill(store.pages.rows(of: stored.id), of: stored)
        context = RowContext(properties: source.shownProperties, calendar: MemoCalendar(weekStartsOn: store.settings.weekStartsOn), me: store.userId)
        shown = listViewRows(rows, source, view, calendar: context.calendar, me: context.me, keptIds: state.keptIds(in: view.id), also: also)
        grouping = source.grouping(of: view)
        templates = store.pages.templates(of: stored.id)
        self.view = view
        self.stored = stored
        self.state = state
        self.tools = tools
        self.isLocked = isLocked
        self.isReadOnly = isReadOnly
        self.openedRowId = openedRowId
        self.starts = starts
        self.onRowOpen = onRowOpen
        self.onRowLeave = onRowLeave
    }

    var words: Words { tools.words }
    var chosenRows: [MemoPage] { shown.rows.filter { state.chosenIds.contains($0.id) } }
    var defaultTemplate: MemoPage? { templates.first { $0.id == stored.settings["defaultTemplateId"].string } }
    var isFiltered: Bool { shown.rows.count < rows.count }
    var isSorted: Bool { !view.sorts.isEmpty }
    /// What the rows show below or beside their titles.
    var properties: [MemoProperty] { source.visibleProperties(in: view).map(\.property).filter { $0.type != .title } }

    // MARK: - New rows

    private func values(with own: [String: JSON]) -> [String: JSON] { source.fittingValues(for: view).merging(starts) { $1 }.merging(own) { $1 } }

    @discardableResult func addRow(_ own: [String: JSON] = [:], title: String = "") -> String {
        let id = tools.createRow(in: source, values(with: own), title: title)
        state.keep(id, in: view.id)
        return id
    }

    /// Without a template the row is empty. What `own` says counts more than the template.
    func addRow(of template: MemoPage?, _ own: [String: JSON] = [:]) {
        guard let template else { return onRowOpen(addRow(own)) }
        state.isCopying = true
        Task {
            let id = await tools.createRow(of: template, in: stored, values(with: own)) { onRowOpen(addRow(own)) }
            state.isCopying = false
            guard let id else { return }
            state.keep(id, in: view.id)
            onRowOpen(id)
        }
    }

    /// Opens a new row that begins with what the user has chosen for the source.
    func startRow(_ own: [String: JSON] = [:]) { addRow(of: defaultTemplate, own) }

    func removeAll(_ gone: [MemoPage]) {
        tools.removeRows(gone)
        state.chosenIds = []
        if gone.contains(where: { $0.id == openedRowId }) { onRowLeave() }
    }

    // MARK: - What can be done with a row

    private func partActions(_ row: MemoPage) -> [MenuAction] {
        guard let parent = source.parentProperty else { return [] }
        let add = MenuAction("add-part", words("database.partAdd"), .cornerDownRight) {
            tools.memo.session.setRow(row.id, isOpen: true)
            startRow([parent.id: ["relation": [.string(row.id)]]])
        }
        guard row.value(of: parent)?.related.isEmpty == false else { return [add] }
        return [add, MenuAction("leave-parent", words("database.partLeave"), .cornerLeftUp) { tools.changeCell(row, parent, nil) }]
    }

    /// `rows` are those among which the row can go up and down. Without them it stays where it is.
    func actions(for row: MemoPage, among rows: [MemoPage] = [], moves: [MenuAction] = []) -> [MenuAction] {
        let open = MenuAction("open", words("database.openRow"), .panelRight) { onRowOpen(row.id) }
        guard !isReadOnly else { return [open] }
        var steps: [MenuAction] = []
        if let index = rows.firstIndex(where: { $0.id == row.id }) {
            func step(_ id: String, _ key: String, _ icon: IconName, _ other: Int) {
                guard rows.indices.contains(other) else { return }
                steps.append(MenuAction(id, words(key), icon) { tools.store.change(source.rowSteps(rows, row.id, over: rows[other].id)) })
            }
            step("up", "database.rowUp", .arrowUp, index - 1)
            step("down", "database.rowDown", .arrowDown, index + 1)
        }
        let remove = MenuAction("remove", words("remove"), .trash2, isDestructive: true) { removeAll(state.chosenIds.contains(row.id) ? chosenRows : [row]) }
        return [open] + steps + moves + partActions(row) + [remove]
    }

    /// The rows among which one can change its place. The parts of one row stay together.
    func neighbors(of row: MemoPage, in rows: [MemoPage]) -> [MemoPage] {
        guard let parent = source.parentProperty, view.type != .gallery else { return rows }
        let ids = Set(rows.map(\.id))
        func parentId(_ page: MemoPage) -> String? { page.value(of: parent)?.related.first.flatMap { ids.contains($0) ? $0 : nil } }
        let own = parentId(row)
        return rows.filter { parentId($0) == own }
    }

    /// What a row needs to be in a group, or `nil` when nobody can put it there.
    func values(for key: GroupKey, in grouping: ViewGrouping?) -> [String: JSON]? {
        guard let grouping, grouping.canMove(to: key), case .value(let value) = grouping.target(key) else { return nil }
        return [grouping.property.id: value?.json ?? .null]
    }

    func sort(by propertyId: String, _ direction: SortDirection) {
        tools.choose(view, sorts: [RowSort(.property(propertyId), direction)] + view.sorts.filter { $0.by != .property(propertyId) })
    }
}

extension View {
    /// Asks for what only the hub can work out, whenever it can have come to something else.
    func refreshing(_ source: MemoSource?) -> some View { modifier(SourceRefresh(source: source)) }
}

private struct SourceRefresh: ViewModifier {
    private struct Key: Hashable {
        var sourceId: String?
        var version: Int
    }

    let source: MemoSource?
    @Environment(MemoSession.self) private var session

    func body(content: Content) -> some View {
        content.task(id: Key(sourceId: source?.id, version: source.map(session.seen.version) ?? 0)) { if let source { await session.seen.refresh(source) } }
    }
}
