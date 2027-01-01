import MemoKit
import SwiftUI

/// What the user can do with where the views of a dashboard stand.
private struct DashboardCommands {
    let viewId: String
    let tools: DatabaseCommands

    var view: MemoView? { tools.store.views[viewId] }
    var widgets: [MemoView] { view.map { tools.store.views.embedded(in: $0.pageId, $0.id, tools.store.sources) } ?? [] }
    var rows: [Dashboard.Row] { view?.look.dashboard.rows(for: widgets.map(\.id)) ?? [] }

    func save(_ rows: [Dashboard.Row]) { if let view { tools.changeLook(of: view) { $0.dashboard.rows = rows } } }

    func setFilter(_ sourceId: String, _ filter: MemoFilter) {
        let rows = rows
        if let view {
            tools.changeLook(of: view) { look in
                look.dashboard.rows = rows
                look.dashboard.filters[sourceId] = filter
            }
        }
    }
}

/// Several views of a database on one screen, with conditions that hold for all of them.
struct DashboardPane: View {
    private static let gap = 12.0
    private nonisolated static let space = "dashboard"

    let dashboard: MemoView
    /// The tabs of the database.
    let views: [MemoView]
    let isLocked: Bool
    let isReadOnly: Bool
    let openedRowId: String?
    let onSelect: (String) -> Void
    let onRowOpen: (String) -> Void
    let onRowLeave: () -> Void
    @State private var frames: [String: CGRect] = [:]
    @State private var draggedId: String?
    @State private var targetId: String?
    @State private var room = 0.0
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var commands: DashboardCommands { DashboardCommands(viewId: dashboard.id, tools: tools) }

    var body: some View {
        let widgets = commands.widgets
        let ids = widgets.compactMap(\.sourceId)
        let sources = ids.enumerated().filter { ids.firstIndex(of: $1) == $0 }.compactMap { store.sources[$1] }
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                ViewTabs(views: views, selected: dashboard, isLocked: isLocked, onSelect: onSelect)
                if !isLocked { ForEach(sources) { filterMenu($0, isOnly: sources.count == 1) } }
            }
            .frame(height: BarHeight.section - 1)
            .background(.muted.mixed(0.35, with: .background))
            Hairline()
            if !isLocked { ForEach(sources, content: conditions) }
            ThinScroll {
                if widgets.isEmpty {
                    EmptyBox(words("dashboard.emptyTitle"), description: words("dashboard.emptyDescription"), icon: .layoutDashboard) {
                        if !isLocked { BoxButton(words("dashboard.add"), icon: .plus, look: .outline, size: .sm, action: add) }
                    }
                } else {
                    grid(widgets)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !isPhoneScreen { foot(widgets.count) }
        }
        #if os(iOS)
            .overlay(alignment: .bottomTrailing) {
                if isPhoneScreen, !isLocked, widgets.count < Dashboard.maxWidgets {
                    BarButton(words("dashboard.add"), icon: .plus, look: .strong, action: add).environment(\.barPlace, .floating).padding(.horizontal, 20).padding(.bottom, 8)
                }
            }
            .environment(\.floatingRoom, isPhoneScreen ? 84 : 0)
        #endif
    }

    private func add() { navigator.dialog = .addWidget(dashboardId: dashboard.id) }

    private func foot(_ count: Int) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 0) {
                PaneStatus(text: words("dashboard.count", ["count": .count(count)])).padding(.horizontal, Hand.side).frame(maxWidth: .infinity, alignment: .leading)
                if !isLocked, count < Dashboard.maxWidgets { BarButton(words("dashboard.add"), icon: .plus, look: .strong, line: .none, minWidth: 112, action: add) }
            }
            .frame(height: BarHeight.bar - 1)
        }
        .background { Rectangle().fill(.card).ignoresSafeArea(edges: .bottom) }
    }

    // MARK: - Conditions of all views

    private func context(_ source: MemoSource) -> RowContext {
        let seen = tools.memo.session.seen.reader(for: source.id).see(source)
        return RowContext(properties: seen.shownProperties, calendar: MemoCalendar(weekStartsOn: store.settings.weekStartsOn), me: store.userId)
    }

    private func filterMenu(_ source: MemoSource, isOnly: Bool) -> some View {
        let filter = dashboard.look.dashboard.filters[source.id] ?? MemoFilter()
        let label = words("database.filterLabel", ["count": .count(filter.conditions.count)])
        return BarBox(isOnly ? label : "\(texts.name(of: source)): \(label)", .listFilter, hasSelection: !filter.conditions.isEmpty) {
            FilterForm(filter: filter, context: context(source), propertyId: nil) { commands.setFilter(source.id, $0) }
        }
    }

    @ViewBuilder private func conditions(_ source: MemoSource) -> some View {
        let filter = dashboard.look.dashboard.filters[source.id] ?? MemoFilter()
        if !filter.conditions.isEmpty {
            let properties = context(source).properties
            HStack(spacing: 12) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(filter.conditions.enumerated()), id: \.offset) { index, condition in
                        RemovableBadge(text: RuleWords(texts: texts).label(of: condition, properties)) {
                            commands.setFilter(source.id, MemoFilter(match: filter.match, conditions: filter.conditions.removing(index)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BoxButton(words("database.choiceClear"), icon: .rotateCcw, look: .ghost, size: .xs) { commands.setFilter(source.id, MemoFilter()) }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 8)
            .background(.muted.mixed(0.2, with: .card))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("dashboard.conditions"))
            Hairline()
        }
    }

    // MARK: - Widgets

    private var isStacked: Bool { width == .phone }
    private var padding: Double { isStacked ? 12 : 16 }
    private var column: Double { max(0, (room - 2 * padding - Double(Dashboard.columns - 1) * Self.gap) / Double(Dashboard.columns)) }

    private func grid(_ widgets: [MemoView]) -> some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            if room > 0 {
                ForEach(Array(commands.rows.enumerated()), id: \.element.widgets.first?.id) { _, row in
                    let layout = isStacked ? AnyLayout(VStackLayout(spacing: Self.gap)) : AnyLayout(HStackLayout(spacing: Self.gap))
                    layout {
                        ForEach(row.widgets) { widget in
                            if let view = widgets.first(where: { $0.id == widget.viewId }) { self.widget(view, widget.width, row.height) }
                        }
                    }
                }
            }
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { room = $0 }
        .coordinateSpace(.named(Self.space))
    }

    private func widget(_ view: MemoView, _ width: Int, _ height: ViewHeight) -> some View {
        let isTarget = targetId == view.id && draggedId != view.id
        return DashboardWidget(
            dashboard: dashboard, view: view, width: width, height: height, column: isStacked ? nil : column, gap: Self.gap, isLocked: isLocked, isReadOnly: isReadOnly,
            openedRowId: openedRowId, onRowOpen: onRowOpen, onRowLeave: onRowLeave, handle: AnyGesture(drag(view.id).map { _ in () }))
            .opacity(draggedId == view.id ? 0.4 : 1)
            .overlay { if isTarget { Rectangle().strokeBorder(.ink, lineWidth: 2).allowsHitTesting(false) } }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { frames[view.id] = $0 }
    }

    /// Takes a widget by its head to the place of another one.
    private func drag(_ id: String) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.space))
            .onChanged { drag in
                draggedId = id
                targetId = frames.first { $0.value.contains(drag.location) }?.key
            }
            .onEnded { _ in
                let target = targetId
                (draggedId, targetId) = (nil, nil)
                if let target, target != id { commands.save(Dashboard.move(id, to: target, in: commands.rows)) }
            }
    }
}

/// What a view leaves out, with a way to take it back.
struct RemovableBadge: View {
    let text: String
    let onRemove: () -> Void
    @Environment(\.words) private var words

    var body: some View {
        HStack(spacing: 4) {
            Text(verbatim: text).text(.xxs, .medium).lineLimit(1).foregroundStyle(.onSecondaryFill)
            Button(action: onRemove) { Icon(.x, size: 10).foregroundStyle(.mutedInk).frame(width: 14, height: 14).contentShape(.rect.inset(by: Platform.isTouched ? -8 : -2)) }.buttonStyle(.plain)
                .accessibilityLabel(words("database.choiceRemove", ["name": .text(text)]))
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .frame(height: 20)
        .background(.secondaryFill, in: .rect(cornerRadius: 2))
    }
}

/// One view on a dashboard. Its head can be dragged to the place of another one, and its edge makes it wider.
private struct DashboardWidget: View {
    let dashboard: MemoView
    let view: MemoView
    let width: Int
    let height: ViewHeight
    /// How wide one of the parts of the dashboard is, or `nil` where the widgets stand below each other.
    let column: Double?
    let gap: Double
    let isLocked: Bool
    let isReadOnly: Bool
    let openedRowId: String?
    let onRowOpen: (String) -> Void
    let onRowLeave: () -> Void
    let handle: AnyGesture<Void>
    @State private var state = ViewState()
    @State private var isEditing = false
    @State private var pulled: Int?
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private var commands: DashboardCommands { DashboardCommands(viewId: dashboard.id, tools: tools) }

    private var shown: ShownView? {
        let databaseId = view.sourceId.flatMap { store.sources[$0]?.databaseId } ?? view.pageId
        let isOwn = databaseId == dashboard.pageId
        return ShownView(
            view, state: state, tools: tools, isLocked: isLocked, isReadOnly: isReadOnly, openedRowId: isOwn ? openedRowId : nil,
            also: view.sourceId.flatMap { dashboard.look.dashboard.filters[$0] }
        ) { rowId in
            if isOwn { onRowOpen(rowId) } else { navigator.open(.page(PagePlace(pageId: databaseId, rowId: rowId))) }
        } onRowLeave: {
            onRowLeave()
        }
    }

    private var boxHeight: Double {
        switch height {
        case .small: 288
        case .medium: 432
        case .large: 600
        }
    }

    var body: some View {
        let shown = shown
        let name = texts.name(of: view)
        let columns = pulled ?? width
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if !isLocked {
                    Icon(.gripVertical, size: 14).foregroundStyle(.mutedInk).frame(width: 28).frame(maxHeight: .infinity).contentShape(.rect).gesture(handle)
                        .accessibilityLabel(words("dashboard.drag", ["name": .text(name)]))
                }
                HStack(spacing: 8) {
                    Icon(view.type.icon, size: 14).foregroundStyle(.mutedInk)
                    Text(verbatim: name).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                }
                .padding(.leading, isLocked ? 12 : 0)
                if !isLocked {
                    BarIconButton(words("dashboard.edit", ["name": .text(name)]), .slidersHorizontal, isActive: isEditing, width: 36) { isEditing.toggle() }
                    BoxMenu { MenuRows(actions: actions(name)) } label: { BarIconFace(.ellipsis, isOpen: $0, width: 36) }
                        .accessibilityLabel(words("database.viewMenu", ["name": .text(name)]))
                }
            }
            .frame(height: BarHeight.section - 1)
            .background(.card)
            Hairline()
            if isEditing, !isLocked, let shown { tools(shown, name) }
            ViewBody(shown: shown).frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        }
        .environment(\.shellWidth, column == nil ? .phone : .medium)
        .frame(width: column.map { Double(columns) * $0 + Double(columns - 1) * gap }, height: boxHeight)
        .background(.background)
        .overlay { Rectangle().strokeBorder(pulled == nil ? Tone.border : .ring).allowsHitTesting(false) }
        .overlay(alignment: .trailing) { if !isLocked, let column { edge(column + gap) } }
        .refreshing(shown?.stored)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func tools(_ shown: ShownView, _ name: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                FilterMenu(shown: shown)
                SortMenu(viewId: view.id, properties: shown.context.properties, count: view.sorts.count)
                BarBox(words("database.layout"), .settings2) { ViewSettingsForm(viewId: view.id) }
                BarBox(words("database.properties"), .slidersHorizontal) { PropertiesForm(viewId: view.id) }
                BarBox(words("dashboard.size"), .scaling) { SizeForm(commands: commands, viewId: view.id) }
            }
            .frame(height: BarHeight.section - 1)
            .background(.muted.mixed(0.35, with: .background))
            Hairline()
            ViewChoiceBar(shown: shown)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("dashboard.edit", ["name": .text(name)]))
    }

    private func actions(_ name: String) -> [MenuAction] {
        let steps: [(Dashboard.Step, String, IconName)] = [(.back, "back", .arrowLeft), (.on, "on", .arrowRight), (.up, "up", .arrowUp), (.down, "down", .arrowDown)]
        return [
            MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameView(view, name: name) },
            MenuAction("duplicate", words("database.viewDuplicate"), .copy) { Task { _ = await tools.duplicateView(view) } },
        ]
            + steps.compactMap { step, key, icon in
                Dashboard.step(view.id, step, in: commands.rows).map { rows in MenuAction(key, words("dashboard.step.\(key)"), icon) { commands.save(rows) } }
            } + [MenuAction("remove", words("dashboard.remove"), .trash2, isDestructive: true) { Task { await tools.removeView(view) } }]
    }

    /// Pulls the widget wider or narrower, one part at a time. Nothing is saved before the pointer lets go.
    private func edge(_ step: Double) -> some View {
        Color.clear.frame(width: 12).contentShape(.rect).offset(x: 6)
            #if os(macOS)
                .pointerStyle(.columnResize)
            #endif
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in pulled = min(Dashboard.columns, max(Dashboard.minWidth, width + Int((drag.translation.width / step).rounded()))) }
                    .onEnded { _ in
                        if let pulled, pulled != width { commands.save(Dashboard.resize(view.id, to: pulled, in: commands.rows)) }
                        pulled = nil
                    }
            )
            .accessibilityHidden(true)
    }
}

/// How wide a view of a dashboard is, and how high its row.
private struct SizeForm: View {
    private static let widths = [3, 4, 5, 6, 7, 8, 9, 12]

    let commands: DashboardCommands
    let viewId: String
    @Environment(\.words) private var words

    var body: some View {
        let rows = commands.rows
        if let row = rows.first(where: { row in row.widgets.contains(where: { $0.viewId == viewId }) }), let widget = row.widgets.first(where: { $0.viewId == viewId }) {
            let known = Self.widths.contains(widget.width) ? [] : [(widget.width, words("dashboard.widthOther", ["width": .count(widget.width)]))]
            VStack(alignment: .leading, spacing: 16) {
                FormField(words("dashboard.width"), hint: words("dashboard.widthHint")) {
                    OptionBox(label: words("dashboard.width"), options: known + Self.widths.map { ($0, words("dashboard.widthOption.\($0)")) }, value: widget.width) {
                        commands.save(Dashboard.resize(viewId, to: $0, in: rows))
                    }
                }
                FormField(words("dashboard.height")) {
                    OptionBox(label: words("dashboard.height"), options: ViewHeight.allCases.map { ($0, words("database.cardSizeOption.\($0.rawValue)")) }, value: row.height) {
                        commands.save(Dashboard.setHeight(of: viewId, $0, in: rows))
                    }
                }
            }
            .padding(12)
            .frame(width: 240)
        }
    }
}
