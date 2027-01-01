import MemoKit
import SwiftUI

/// A database with its views. A row opens beside it.
struct DatabasePane: View {
    let database: MemoPage
    let place: PagePlace
    @State private var state = ViewState()
    @State private var scope = SprintScope.all
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var isTrashed: Bool { database.trashedAt != nil }
    /// Nobody changes how it is made.
    private var isLocked: Bool { isTrashed || database.isReadOnly || !database.isEditable }
    private var isReadOnly: Bool { isTrashed || !database.isFillable }
    private var views: [MemoView] { store.views.tabs(of: database.id, in: store.sources) }
    private var view: MemoView? { views.first { $0.id == place.viewId } ?? views.first }

    private func route(_ viewId: String?, row: String? = nil) -> MemoRoute { .page(PagePlace(pageId: database.id, view: place.view, viewId: viewId, rowId: row)) }

    private struct Sprints {
        let parts: SprintParts
        let run: SprintRun
        let scope: SprintScope
    }

    private var sprints: Sprints? {
        guard let source = view?.sourceId.flatMap({ store.sources[$0] }), let parts = source.sprintParts(in: store.sources) else { return nil }
        let run = SprintRun(store.pages, parts)
        return Sprints(parts: parts, run: run, scope: run.has(scope) ? scope : .all)
    }

    private func shown(_ view: MemoView?, _ sprints: Sprints?) -> ShownView? {
        view.flatMap { view in
            ShownView(
                view, state: state, tools: tools, isLocked: isLocked, isReadOnly: isReadOnly, openedRowId: place.rowId, also: sprints.flatMap { $0.run.filter($0.scope, $0.parts.relation) },
                starts: sprints.map { $0.run.values($0.scope, $0.parts.relation) } ?? [:]
            ) { rowId in
                let next = route(view.id, row: rowId)
                if place.rowId == nil { navigator.open(next) } else { navigator.replace(next) }
            } onRowLeave: {
                navigator.replace(route(view.id))
            }
        }
    }

    var body: some View {
        let (view, sprints) = (view, sprints)
        let shown = shown(view, sprints)
        VStack(spacing: 0) {
            if !isPhoneScreen { bar(view, shown) }
            head
            if let view, view.type == .dashboard {
                DashboardPane(dashboard: view, views: views, isLocked: isLocked, isReadOnly: isReadOnly, openedRowId: place.rowId, onSelect: select, onRowOpen: { navigator.open(route(view.id, row: $0)) }, onRowLeave: { navigator.replace(route(view.id)) })
                    .id(view.id)
            } else {
                if let shown { ViewToolbar(shown: shown, views: views, onSelect: select) }
                if let sprints, let shown, shown.view.type != .form {
                    SprintBar(source: shown.stored, parts: sprints.parts, run: sprints.run, rows: shown.rows, scope: sprints.scope, isReadOnly: isReadOnly) { scope = $0 }
                }
                ViewBody(shown: shown).frame(maxWidth: .infinity, maxHeight: .infinity)
                if !isPhoneScreen { ViewFoot(shown: shown) }
            }
        }
        .background { Rectangle().fill(Tone.background).ignoresSafeArea() }
        #if os(iOS)
            .modifier(DatabaseFrame(isOn: isPhoneScreen, title: heading, shown: view?.type == .dashboard ? nil : shown) { bar(view, shown, isPhone: true) })
        #endif
        .refreshing(shown?.stored)
        .withPeople(of: database)
        .onChange(of: view?.id) {
            state.chosenIds = []
            state.filterOpening = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.label"))
    }

    private func select(_ viewId: String) { navigator.replace(route(viewId)) }

    // MARK: - Head

    private var heading: String {
        isTrashed ? words("trash") : database.parentId.flatMap { store.pages[$0] }.map(words.name(of:)) ?? words("database.label")
    }

    /// On a phone the star is in the menu, as for a memo.
    @ViewBuilder private func bar(_ view: MemoView?, _ shown: ShownView?, isPhone: Bool) -> some View {
        let isFavorite = database.favoritePosition != nil
        if isTrashed {
            BarMenu(words("more"), .ellipsis) { MenuRows(actions: tools.memo.trashActions(database)) }
        } else {
            if database.isShareable { BarIconButton(words("share.title"), .users) { navigator.dialog = .share(database, .people) } }
            BarMenu(words("more"), .ellipsis) {
                MenuRows(
                    actions: [MenuAction("favorite", words(isFavorite ? "favoriteRemove" : "favoriteAdd"), isFavorite ? .starOff : .star) { tools.memo.toggleFavorite(database) }]
                        + (database.isReadOnly && database.isEditable ? [MenuAction("unlock", words("database.unlock"), .lockOpen) { tools.memo.toggleReadOnly(database) }] : [])
                        + csvActions(shown) + sourceActions + tools.memo.databaseActions(database).dropFirst())
            }
        }
    }

    private func bar(_ view: MemoView?, _ shown: ShownView?) -> some View {
        PageBar {
        } content: {
            HStack(spacing: 6) {
                if isTrashed {
                    crumb(words("trash"), .list(.pages(.trash)))
                } else {
                    ForEach(store.pages.wayUp(from: database.parentId).reversed()) { folder in crumb(words.name(of: folder), folder.route()) }
                }
                Text(verbatim: words.name(of: database)).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1).layoutPriority(1)
            }
        } end: {
            if isTrashed {
                BarMenu(words("more"), .ellipsis) { MenuRows(actions: tools.memo.trashActions(database).filter { $0.id != "restore" }) }
                BarButton(words("restore"), icon: .archiveRestore) { tools.memo.restore(database) }
            } else {
                if database.isReadOnly, database.isEditable { BarButton(words("database.unlock")) { tools.memo.toggleReadOnly(database) } }
                let isFavorite = database.favoritePosition != nil
                BarIconButton(words(isFavorite ? "favoriteRemove" : "favoriteAdd"), isFavorite ? .starFilled : .star) { tools.memo.toggleFavorite(database) }
                BarMenu(words("more"), .ellipsis) { MenuRows(actions: csvActions(shown) + sourceActions + tools.memo.databaseActions(database).dropFirst()) }
            }
        }
    }

    private func crumb(_ name: String, _ route: MemoRoute) -> some View {
        HStack(spacing: 6) {
            Button { navigator.open(route) } label: { Text(verbatim: name).text(.xs).foregroundStyle(.mutedInk).lineLimit(1) }.buttonStyle(.plain)
            Icon(.chevronRight, size: 14).foregroundStyle(.mutedInk)
        }
    }

    private var sourceActions: [MenuAction] {
        database.isEditable && !database.isReadOnly ? [MenuAction("sources", words("database.sources"), .database) { navigator.dialog = .sources(databaseId: database.id) }] : []
    }

    private func csvActions(_ shown: ShownView?) -> [MenuAction] {
        guard let shown else { return [] }
        let save = MenuAction("export-csv", words("database.csvExport"), .fileDown) { Task { await tools.saveCsv(of: shown.stored, shown.view, named: words.name(of: database)) } }
        guard database.isEditable else { return [save] }
        return [save, MenuAction("import-csv", words("database.csvImport"), .fileUp) { navigator.dialog = .importCsv(sourceId: shown.stored.id) }]
    }

    private var head: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isLocked {
                Text(verbatim: words.name(of: database)).text(width == .phone ? .xl : .xxl, .semibold).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            } else {
                TitleField(title: database.title, isNew: false, isNarrow: width == .phone, prompt: words("database.nameless")) { tools.memo.rename(database, $0) } onEnter: {}.id(database.id)
            }
            if !isTrashed { ShareNotice(page: database) }
            if isTrashed { note("trashNotice") } else if database.isReadOnly { note("database.lockedNotice") }
        }
        .padding(.horizontal, width == .phone ? 16 : 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func note(_ key: String) -> some View { Text(verbatim: words(key)).text(.xxs).foregroundStyle(.mutedInk) }
}

/// How many rows a view has, and the button for a new one. Chosen rows have their own buttons there.
struct ViewFoot: View {
    let shown: ShownView?
    var isBounded = true

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                ViewStatus(shown: shown).padding(.horizontal, Hand.side).frame(maxWidth: .infinity, alignment: .leading)
                ViewActions(shown: shown)
            }
            // One inside of a text keeps its own bar on a phone as well.
            .environment(\.isPhoneScreen, false)
            .frame(height: BarHeight.bar - 1)
        }
        .background { Rectangle().fill(.card).ignoresSafeArea(edges: isBounded ? .bottom : []) }
    }

}

private struct ViewStatus: View {
    let shown: ShownView?
    @Environment(\.words) private var words

    var body: some View {
        if let shown, !shown.chosenRows.isEmpty {
            Text(verbatim: words("database.chosenRows", ["count": .count(shown.chosenRows.count)])).text(.xxs).monospacedDigit().foregroundStyle(.ink)
        } else {
            PaneStatus(
                text: shown.map { shown in
                    shown.isFiltered
                        ? words("database.rowCountShown", ["count": .count(shown.shown.rows.count), "total": .count(shown.rows.count)]) : words("database.rowCount", ["count": .count(shown.rows.count)])
                })
        }
    }

}

private struct ViewActions: View {
    let shown: ShownView?
    @Texts private var texts
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.words) private var words

    var body: some View {
        if let shown, !shown.isReadOnly {
            if shown.chosenRows.isEmpty { newRow(shown) } else {
                BarButton(words("database.chooseNone")) { shown.state.chosenIds = [] }
                BarButton(words("remove"), icon: .trash2) { shown.removeAll(shown.chosenRows) }
            }
        }
    }

    private func templates(_ shown: ShownView) -> [MenuAction] {
        let own = shown.templates.map { template in MenuAction(template.id, texts.name(ofTemplate: template), .fileStack) { shown.addRow(of: template) } }
        let manage = MenuAction("manage", words("database.templatesManage"), .pencil) { navigator.dialog = .templates(sourceId: shown.stored.id, viewId: shown.view.id) }
        let empty = MenuAction("empty", words(isPhoneScreen ? "database.addRow" : "database.templateNone"), isPhoneScreen ? .plus : .squareDashed) { shown.addRow(of: nil) }
        return isPhoneScreen ? [manage] + own.reversed() + [empty] : own + [empty, manage]
    }

    @ViewBuilder private func newRow(_ shown: ShownView) -> some View {
        #if os(iOS)
            if isPhoneScreen { FloatingMenu(label: words("database.addRow"), icon: .plus, actions: templates(shown)) } else { cells(shown) }
        #else
            cells(shown)
        #endif
    }

    @ViewBuilder private func cells(_ shown: ShownView) -> some View {
        BoxMenu(place: .above) {
            MenuRows(actions: templates(shown))
        } label: { isOpen in
            BarIconFace(.chevronDown, line: .leading, isOpen: isOpen)
        }
        .accessibilityLabel(words("database.templates"))
        BarButton(words("database.addRow"), icon: .plus, look: .strong, line: .none, isBusy: shown.state.isCopying, minWidth: 112) { shown.startRow() }
    }
}

#if os(iOS)
    /// The bar of the system over a database, for one that stands in the navigation of a phone.
    private struct DatabaseFrame<End: View>: ViewModifier {
        let isOn: Bool
        let title: String
        let shown: ShownView?
        @ViewBuilder let end: () -> End

        func body(content: Content) -> some View {
            if isOn {
                content.modifier(PhoneFrame(heading: { PhoneTitle(title) }, note: { ViewStatus(shown: shown) }, end: end, actions: { ViewActions(shown: shown) }))
            } else {
                content
            }
        }
    }
#endif

extension SprintRun {
    func has(_ scope: SprintScope) -> Bool {
        switch scope {
        case .all, .backlog: true
        case .current: current != nil
        case .next: next != nil
        case .last: last != nil
        }
    }
}

/// The sprint that goes on with how far it is, and which sprint the view shows.
struct SprintBar: View {
    let source: MemoSource
    let parts: SprintParts
    let run: SprintRun
    /// All rows of the source, whatever the view leaves out.
    let rows: [MemoPage]
    let scope: SprintScope
    let isReadOnly: Bool
    let onScopeChange: (SprintScope) -> Void
    @DatabaseTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        let sprint = run.current ?? run.next
        let tasks = sprint.map { sprint in rows.filter { $0.value(of: parts.relation)?.related.contains(sprint.id) ?? false } } ?? []
        let done = tasks.count - source.openTasks(tasks).count
        VStack(spacing: 0) {
            FlowLayout(spacing: 16, lineSpacing: 8) {
                HStack(spacing: 8) {
                    Icon(.flag, size: 14).foregroundStyle(run.current == nil ? Tone.mutedInk : .ink)
                    Text(verbatim: sprint.map { words.name(of: $0.page) } ?? words("database.sprintNone")).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                    if run.current == nil, run.next != nil { Text(verbatim: words("database.sprintScope.next")).text(.xxs).foregroundStyle(.mutedInk) }
                    if let from = sprint?.from, let to = sprint?.to {
                        Text(verbatim: "\(Moment.brief(day: from)) – \(Moment.brief(day: to))").text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk)
                    }
                }
                .frame(height: 24)
                if !tasks.isEmpty { progress(done, of: tasks.count) }
                if !run.all.isEmpty {
                    Segments(label: words("database.sprintShown"), options: SprintScope.allCases.filter(run.has).map { ($0, .text(words("database.sprintScope.\($0.rawValue)"))) }, value: scope, isWide: false, onChange: onScopeChange)
                        .fixedSize()
                }
                if !isReadOnly {
                    HStack(spacing: 8) {
                        if run.current == nil, let next = run.next { BoxButton(words("database.sprintStart"), icon: .play, size: .xs) { tools.startSprint(parts, next) } }
                        if run.current != nil { BoxButton(words("database.sprintFinish"), look: .outline, size: .xs) { navigator.dialog = .finishSprint(sourceId: source.id) } }
                        BoxButton(words("database.sprintNew"), icon: .plus, look: sprint == nil ? .strong : .ghost, size: .xs) { navigator.dialog = .newSprint(sourceId: source.id) }
                    }
                    .frame(height: 24)
                }
            }
            .padding(.horizontal, width == .phone ? 14 : 20)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
        }
        .background(.card)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.sprints"))
    }

    private func progress(_ done: Int, of count: Int) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: words("database.sprintProgress")).text(.xxs).foregroundStyle(.mutedInk)
            ZStack(alignment: .leading) {
                Rectangle().fill(.muted)
                Rectangle().fill(.ink).frame(width: 96 * Double(done) / Double(count))
            }
            .frame(width: 96, height: 4)
            Text(verbatim: "\(done)/\(count)").text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.ink)
        }
        .frame(height: 24)
        .accessibilityElement(children: .combine)
    }
}

/// What the user can do with sprints. A sprint is a row like others, so all of it works without a connection, besides making the first one.
extension DatabaseCommands {
    private func start(_ parts: SprintParts, _ page: MemoPage) -> [CellChange] {
        parts.status.value(of: .inProgress).map { [CellChange(page: page, property: parts.status, value: $0)] } ?? []
    }

    /// Returns the id of the new sprint.
    @discardableResult func addSprint(_ parts: SprintParts, title: String, from: String, weeks: Int, isStarted: Bool) -> String {
        createRow(
            in: parts.source,
            [parts.date.id: RowValue.date(Sprint.period(from: from, weeks: weeks)).json, parts.status.id: parts.status.value(of: isStarted ? .inProgress : .todo)?.json ?? .null], title: title)
    }

    func startSprint(_ parts: SprintParts, _ sprint: Sprint) {
        changeCells(start(parts, sprint.page), message: words("database.sprintStarted", ["name": .text(words.name(of: sprint.page))]))
    }

    /// Where the open tasks of a sprint go when it ends.
    enum SprintLeave: Hashable {
        case stay, backlog
        case sprint(String)
    }

    func finishSprint(_ parts: SprintParts, _ tasksSource: MemoSource, _ sprint: Sprint, _ tasks: [MemoPage], _ leave: SprintLeave, started: MemoPage?) {
        let moved = leave == .stay ? [] : tasksSource.openTasks(tasks)
        let value: RowValue? = if case .sprint(let id) = leave { .relation([id]) } else { nil }
        changeCells(
            [CellChange(page: sprint.page, property: parts.status, value: parts.status.value(of: .complete) ?? sprint.page.value(of: parts.status))]
                + moved.map { CellChange(page: $0, property: parts.relation, value: value) } + (started.map { start(parts, $0) } ?? []),
            message: words("database.sprintFinished", ["name": .text(words.name(of: sprint.page)), "count": .count(moved.count)]))
    }
}
