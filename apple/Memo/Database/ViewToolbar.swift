import MemoKit
import SwiftUI

/// The views of a database side by side, and what can be chosen for the one that is shown.
struct ViewToolbar: View {
    let shown: ShownView
    let views: [MemoView]
    /// Shows another view, or the one that has just been made.
    let onSelect: (String) -> Void
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.words) private var words

    var body: some View {
        let isForm = shown.view.type == .form
        VStack(spacing: 0) {
            Hairline()
            let tabs = ViewTabs(views: views, selected: shown.view, isLocked: shown.isLocked, onSelect: onSelect)
            if isPhoneScreen {
                tabs.frame(height: BarHeight.section - 1)
                Hairline()
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    tools(isForm)
                }
                .frame(height: BarHeight.section - 1)
            } else {
                HStack(spacing: 0) {
                    tabs
                    tools(isForm)
                }
                .frame(height: BarHeight.section - 1)
                .background(.muted.mixed(0.35, with: .background))
            }
            Hairline()
            if !isForm { ViewChoiceBar(shown: shown) }
        }
    }

    @ViewBuilder private func tools(_ isForm: Bool) -> some View {
        if isForm {
            FormBarButtons(source: shown.source, view: shown.view, isLocked: shown.isLocked)
        } else {
            FilterMenu(shown: shown)
            SortMenu(viewId: shown.view.id, properties: shown.context.properties, count: shown.view.sorts.count)
        }
        if !shown.isLocked {
            BarBox(words("database.layout"), .settings2) { ViewSettingsForm(viewId: shown.view.id) }
            BarIconButton(words("automation.title"), .zap, width: 36) {
                if let database = store.pages[shown.source.databaseId] { navigator.dialog = .automations(database) }
            }
            if !isForm { BarBox(words("database.properties"), .slidersHorizontal) { PropertiesForm(viewId: shown.view.id) } }
        }
    }
}

/// A cell of a bar that opens a box. Where there is no room for its name, it shows its picture only.
struct BarBox<Box: View>: View {
    let label: String
    let icon: IconName
    var hasSelection = false
    @ViewBuilder let box: () -> Box
    @State private var isOpen = false

    init(_ label: String, _ icon: IconName, hasSelection: Bool = false, @ViewBuilder box: @escaping () -> Box) {
        self.label = label
        self.icon = icon
        self.hasSelection = hasSelection
        self.box = box
    }

    var body: some View {
        BarBoxFace(label: label, icon: icon, hasSelection: hasSelection || isOpen) { isOpen.toggle() }.box(isPresented: $isOpen, alignsEnd: true) { box() }
    }
}

struct BarBoxFace: View {
    let label: String
    let icon: IconName
    let hasSelection: Bool
    let action: () -> Void
    @Environment(\.shellWidth) private var width

    var body: some View {
        if width == .wide {
            BarButton(label, icon: icon, hasSelection: hasSelection, minWidth: 0, action: action)
        } else {
            BarIconButton(label, icon, hasMark: hasSelection, width: 36, action: action)
        }
    }
}

// MARK: - Tabs

struct ViewTabs: View {
    let views: [MemoView]
    let selected: MemoView
    let isLocked: Bool
    let onSelect: (String) -> Void
    @Texts private var texts
    @DatabaseTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        ThinScroll(.horizontal) {
            HStack(spacing: 0) {
                ForEach(views) { view in tab(view) }
                if !isLocked {
                    BoxMenu(alignsEnd: false) {
                        MenuRows(actions: types.map { type in MenuAction(type.rawValue, words("database.viewType.\(type.rawValue)"), type.icon) { add(type) } })
                    } label: { isOpen in
                        Hovering { isHovered in
                            Icon(.plus, size: 14).foregroundStyle(isHovered || isOpen ? Tone.ink : .mutedInk).frame(width: 40).frame(maxHeight: .infinity)
                                .overlay(alignment: .trailing) { Hairline(isVertical: true) }.contentShape(.rect)
                        }
                    }
                    .accessibilityLabel(words("database.viewAdd"))
                    .help(words("database.viewAdd"))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.views"))
    }

    /// A text shows rows. What stands on its own is in the database, and maps are for administrators only.
    private var types: [ViewType] {
        ViewType.allCases.filter { type in
            if type == .map, !tools.memo.session.account.isAdmin { return false }
            return selected.blockId == nil || type != .form && type != .dashboard
        }
    }

    private func tab(_ view: MemoView) -> some View {
        let isSelected = view.id == selected.id
        return HStack(spacing: 0) {
            Button { onSelect(view.id) } label: {
                Hovering { isHovered in
                    HStack(spacing: 6) {
                        Icon(view.type.icon, size: 14)
                        Text(verbatim: texts.name(of: view)).text(.xs, isSelected ? .semibold : .medium).fixedSize()
                    }
                    .foregroundStyle(isSelected || isHovered ? Tone.ink : .mutedInk)
                    .padding(.leading, 14)
                    .padding(.trailing, isSelected && !isLocked ? 6 : 14)
                    .frame(maxHeight: .infinity)
                    .background(isHovered && !isSelected ? Tone.muted.faded(0.6) : .clear)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            if isSelected, !isLocked {
                BoxMenu(alignsEnd: false) { MenuRows(actions: actions(view)) } label: { isOpen in
                    Icon(.chevronDown, size: 14).foregroundStyle(isOpen ? Tone.ink : .mutedInk).frame(width: 28).frame(maxHeight: .infinity).contentShape(.rect)
                }
                .accessibilityLabel(words("database.viewMenu", ["name": .text(texts.name(of: view))]))
            }
        }
        .background(isSelected ? Tone.card : .clear)
        .overlay(alignment: .trailing) { Hairline(isVertical: true) }
    }

    private func actions(_ view: MemoView) -> [MenuAction] {
        let index = views.firstIndex { $0.id == view.id } ?? 0
        var actions = [
            MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameView(view, name: texts.name(of: view)) },
            MenuAction("duplicate", words("database.viewDuplicate"), .copy) { Task { if let copy = await tools.duplicateView(view) { onSelect(copy.id) } } },
        ]
        if view.blockId == nil { actions.append(tools.memo.pinAction(.page(PagePlace(pageId: view.pageId, viewId: view.id)))) }
        func at(_ index: Int) -> String? { views.indices.contains(index) ? views[index].position : nil }
        if index > 0 { actions.append(MenuAction("back", words("database.columnBack"), .arrowLeft) { move(view, at(index - 2), at(index - 1)) }) }
        if index < views.count - 1 { actions.append(MenuAction("on", words("database.columnOn"), .arrowRight) { move(view, at(index + 1), at(index + 2)) }) }
        if views.count > 1 || view.blockId != nil {
            actions.append(
                MenuAction("remove", words("database.viewRemove"), .trash2, isDestructive: true) {
                    // Goes to a neighbor first, so that the first view does not show in between.
                    if let next = index + 1 < views.count ? views[index + 1] : index > 0 ? views[index - 1] : nil { onSelect(next.id) }
                    Task { await tools.removeView(view) }
                })
        }
        return actions
    }

    private func move(_ view: MemoView, _ after: String?, _ before: String?) { tools.changeView(view, ["position": .string(Position.between(after, before))]) }

    private func add(_ type: ViewType) {
        let sourceId = type == .dashboard ? nil : selected.sourceId ?? tools.store.sources.list(of: selected.pageId).first?.id
        guard type == .dashboard || sourceId != nil else { return }
        Task { if let added = await tools.addView(type, to: selected.pageId, sourceId: sourceId, blockId: selected.blockId) { onSelect(added.id) } }
    }
}

// MARK: - What a view leaves out

/// What a view leaves out and how it sorts, with a way to make a choice of the user a part of the view.
struct ViewChoiceBar: View {
    let shown: ShownView
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        let (view, tools) = (shown.view, shown.tools)
        let (filter, sorts) = (view.filter, view.sorts)
        if !filter.conditions.isEmpty || !sorts.isEmpty {
            HStack(spacing: 12) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(Array(filter.conditions.enumerated()), id: \.offset) { index, condition in
                        RemovableBadge(text: RuleWords(texts: texts).label(of: condition, shown.context.properties)) {
                            tools.choose(view, filter: MemoFilter(match: filter.match, conditions: filter.conditions.removing(index)))
                        }
                    }
                    ForEach(Array(sorts.enumerated()), id: \.offset) { index, sort in
                        RemovableBadge(text: words(sort.direction == .asc ? "database.sortedAsc" : "database.sortedDesc", ["name": .text(texts.name(of: sort, shown.context.properties))])) {
                            tools.choose(view, sorts: sorts.removing(index))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if view.hasOwnChoice {
                    Text(verbatim: words("database.choiceOwn")).text(.xxs).foregroundStyle(.mutedInk).fixedSize()
                    if !shown.isLocked { BoxButton(words("database.choiceShare"), look: .outline, size: .xs) { tools.shareChoice(view) } }
                }
                BoxButton(words(view.hasOwnChoice ? "database.choiceDrop" : "database.choiceClear"), icon: .rotateCcw, look: .ghost, size: .xs) {
                    if view.hasOwnChoice { tools.dropChoice(view) } else { tools.clearChoice(view) }
                }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 8)
            .background(.muted.mixed(0.2, with: .card))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("database.choiceList"))
            Hairline()
        }
    }
}

/// Conditions behind a button of the bar. They hold while the user writes, as far as they are complete.
struct FilterMenu: View {
    let shown: ShownView
    @Environment(\.words) private var words

    var body: some View {
        let count = shown.view.filter.conditions.count
        BarBoxFace(label: words("database.filterLabel", ["count": .count(count)]), icon: .listFilter, hasSelection: count > 0 || shown.state.filterOpening != nil) {
            shown.state.filterOpening = shown.state.filterOpening == nil ? .init() : nil
        }
        .box(isPresented: Binding(get: { shown.state.filterOpening != nil }, set: { if !$0 { shown.state.filterOpening = nil } }), alignsEnd: true) {
            FilterForm(filter: shown.view.filter, context: shown.context, propertyId: shown.state.filterOpening?.propertyId) { shown.tools.choose(shown.view, filter: $0) }
        }
    }
}

/// `onChange` runs while the user writes, with the conditions that are complete.
struct FilterForm: View {
    let context: RowContext
    let onChange: (MemoFilter) -> Void
    @State private var draft: MemoFilter

    init(filter: MemoFilter, context: RowContext, propertyId: String?, onChange: @escaping (MemoFilter) -> Void) {
        self.context = context
        self.onChange = onChange
        let property = propertyId.flatMap { id in context.properties.first { $0.id == id } }
        _draft = State(initialValue: property.map { MemoFilter(match: filter.match, conditions: filter.conditions + [$0.newRule().raw]) } ?? filter)
    }

    var body: some View {
        BoundedScroll(480) {
            RowFilterEditor(filter: draft, properties: context.properties) { next in
                draft = next
                onChange(next.complete(in: context))
            }
        }
        .frame(width: 384)
    }
}

/// In which order a view shows its rows. The first line counts the most.
struct SortMenu: View {
    let viewId: String
    let properties: [MemoProperty]
    let count: Int
    @Environment(\.words) private var words

    var body: some View {
        BarBox(words("database.sortLabel", ["count": .count(count)]), .arrowUpDown, hasSelection: count > 0) { SortForm(viewId: viewId, properties: properties) }
    }
}

private struct SortForm: View {
    private static let maxSorts = 10

    private struct Line: Identifiable {
        let sort: RowSort
        var id: String {
            switch sort.by {
            case .field(let field): field.rawValue
            case .property(let id): id
            }
        }
    }

    let viewId: String
    let properties: [MemoProperty]
    @Texts private var texts
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        if let view = store.views[viewId] {
            let lines = view.sorts.map(Line.init)
            let unused = properties.filter { property in property.type != .relation && !lines.contains { $0.id == property.id } }
            VStack(alignment: .leading, spacing: 0) {
                if lines.isEmpty {
                    Text(verbatim: words("database.sortNone")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).padding(12)
                    Hairline()
                } else {
                    SortableRows(items: lines) { words("database.drag", ["name": .text(texts.name(of: $0.sort, properties))]) } onMove: { from, to in
                        tools.choose(view, sorts: view.sorts.moving(from, to))
                    } content: { line in
                        row(line, view, unused)
                    }
                }
                if !unused.isEmpty, lines.count < Self.maxSorts {
                    BoxMenu(alignsEnd: false) {
                        BoundedScroll(360) {
                            MenuRows(actions: unused.map { property in MenuAction(property.id, property.name, property.icon) { tools.choose(view, sorts: view.sorts + [RowSort(.property(property.id))]) } })
                        }
                    } label: { AddLabel(text: words("database.sortAdd"), icon: .plus, isOpen: $0) }
                    .padding(.horizontal, 6)
                    .frame(height: BarHeight.section)
                }
            }
            .frame(width: 336)
        }
    }

    private func row(_ line: Line, _ view: MemoView, _ unused: [MemoProperty]) -> some View {
        let index = view.sorts.firstIndex(of: line.sort) ?? 0
        let name = texts.name(of: line.sort, properties)
        return HStack(spacing: 6) {
            if case .property(let id) = line.sort.by {
                OptionBox(label: words("database.sortProperty"), options: properties.filter { $0.id == id || unused.contains($0) }.map { ($0.id, $0.name) }, value: id) {
                    tools.choose(view, sorts: view.sorts.replacing(index, RowSort(.property($0), line.sort.direction)))
                }
            } else {
                Text(verbatim: name).text(.xs).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            OptionBox(
                label: words("database.sortDirection"), options: [(SortDirection.asc, words("database.sortAsc")), (.desc, words("database.sortDesc"))], value: line.sort.direction, width: 104
            ) { tools.choose(view, sorts: view.sorts.replacing(index, RowSort(line.sort.by, $0))) }
            IconButton(words("database.sortRemove", ["name": .text(name)]), .x, size: .sm) { tools.choose(view, sorts: view.sorts.removing(index)) }
        }
        .padding(.trailing, 4)
        .padding(.vertical, 6)
    }
}

// MARK: - Properties

/// Which properties a view shows and in which order, with a way to add others and to bring deleted ones back.
struct PropertiesForm: View {
    let viewId: String
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if let view = store.views[viewId], let source = view.sourceId.flatMap({ store.sources[$0] }) {
            let columns = source.arranged(in: view)
            let deleted = source.properties.filter { $0.deletedAt != nil }
            VStack(alignment: .leading, spacing: 0) {
                BoundedScroll(420) {
                    VStack(alignment: .leading, spacing: 0) {
                        SortableRows(items: columns) { words("database.drag", ["name": .text($0.property.name)]) } onMove: { from, to in
                            save(view, columns.moving(from, to))
                        } content: { column in
                            row(column) {
                                save(
                                    view,
                                    columns.map { other in
                                        var next = other
                                        if other.id == column.id { next.shown.isVisible.toggle() }
                                        return next
                                    })
                            } onEdit: {
                                open(column.id, source)
                            }
                        }
                        if !deleted.isEmpty {
                            Text(verbatim: words("database.propertiesDeleted")).text(.xxs, .medium).foregroundStyle(.mutedInk).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 27, alignment: .leading)
                                .background(.muted.faded(0.3))
                            Hairline()
                            ForEach(deleted) { property in
                                HStack(spacing: 8) {
                                    Icon(property.icon, size: 14)
                                    Text(verbatim: property.name).text(.xs).lineLimit(1)
                                    Spacer(minLength: 0)
                                    IconButton(words("database.propertyRestore", ["name": .text(property.name)]), .undo2, size: .sm) {
                                        Task { await tools.changeSource { try await tools.hub.restoreProperty(property.id) } }
                                    }
                                }
                                .foregroundStyle(.mutedInk)
                                .padding(.leading, 12)
                                .padding(.trailing, 4)
                                .frame(height: BarHeight.section - 1)
                                Hairline()
                            }
                        }
                    }
                }
                FormLine(words("database.propertyAdd"), .plus) { open(nil, source) }
            }
            .frame(width: 288)
        }
    }

    private func row(_ column: PropertyInView, onToggle: @escaping () -> Void, onEdit: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Button(action: onEdit) {
                Hovering { isHovered in
                    HStack(spacing: 8) {
                        Icon(column.property.icon, size: 14).foregroundStyle(.mutedInk)
                        Text(verbatim: column.property.name).text(.xs).underline(isHovered).lineLimit(1).foregroundStyle(column.shown.isVisible ? Tone.ink : .mutedInk)
                        Spacer(minLength: 0)
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            if column.property.type != .title {
                Button(action: onToggle) { Icon(column.shown.isVisible ? .eye : .eyeOff, size: 14).foregroundStyle(.mutedInk).frame(width: 28, height: 28).contentShape(.rect) }.buttonStyle(.plain)
                    .accessibilityLabel(words("database.columnShow", ["name": .text(column.property.name)])).accessibilityAddTraits(column.shown.isVisible ? .isSelected : [])
            }
        }
        .padding(.trailing, 4)
        .frame(height: BarHeight.section - 1)
    }

    private func save(_ view: MemoView, _ columns: [PropertyInView]) { tools.changeLook(of: view) { $0.properties = columns.map(\.shown) } }

    private func open(_ propertyId: String?, _ source: MemoSource) {
        dismiss()
        navigator.dialog = .property(sourceId: source.id, propertyId, viewId: viewId)
    }
}

/// A wide button at the edge of a box, which leads to more.
struct FormLine: View {
    let text: String
    let icon: IconName
    let action: () -> Void

    init(_ text: String, _ icon: IconName, action: @escaping () -> Void) {
        self.text = text
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    Icon(icon, size: 14)
                    Text(verbatim: text).text(.xs, .medium)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.ink)
                .padding(.horizontal, 12)
                .frame(height: BarHeight.section)
                .background(isHovered ? Tone.muted.faded(0.6) : .clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - How a view looks

/// How a view looks: as a table, a board, a list or a gallery, and what goes together in it.
struct ViewSettingsForm: View {
    let viewId: String
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if let view = store.views[viewId], let stored = view.sourceId.flatMap({ store.sources[$0] }) {
            let source = tools.memo.session.seen.reader(for: stored.id).see(stored)
            let isForm = view.type == .form
            let chart = view.type == .chart ? view.look.chart.type : nil
            let canSplit = chart != nil && chart != .number && chart != .donut
            let (grouping, subgrouping) = (source.grouping(of: view), source.subgrouping(of: view))
            BoundedScroll(560) {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 16) {
                        types(view)
                        if view.type == .board || view.type == .gallery { cardFields(view, source) }
                        if view.type == .calendar || view.type == .timeline, let dates = source.dateSource(of: view) { dateFields(view, source, dates) }
                        if view.type == .chart { chartFields(view, source, isSplit: canSplit && subgrouping != nil) }
                        if view.type == .map { mapFields(view, source) }
                        if !isForm, view.type != .map, view.type != .calendar, chart != .number { GroupFields(view: view, properties: source.shownProperties, grouping: grouping) }
                        if canSplit { GroupFields(view: view, properties: source.shownProperties, grouping: subgrouping, insideLabel: words("chart.split")) }
                        if view.type == .board {
                            GroupFields(view: view, properties: source.shownProperties.filter { $0.id != grouping?.property.id }, grouping: subgrouping, insideLabel: words("database.lanes"))
                        }
                    }
                    .padding(12)
                    Hairline()
                    if chart != nil {
                        FormLine(words("chart.style"), .chartColumn) { open(.chartStyle(viewId: viewId)) }
                        Hairline()
                    }
                    if !isForm {
                        FormLine(words("database.colorsCount", ["count": .count(view.look.colors.count)]), .palette) { open(.viewColors(viewId: viewId)) }
                        Hairline()
                    }
                    FormLine(words("database.pageLayoutTitle"), .layoutPanelTop) { open(.pageLayout(sourceId: stored.id)) }
                    Hairline()
                    FormLine(words("database.rowLinks"), .workflow) { open(.rowLinks(sourceId: stored.id)) }
                }
            }
            .frame(width: 288)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("database.viewSettings"))
        }
    }

    private func open(_ request: DialogRequest) {
        dismiss()
        navigator.dialog = request
    }

    /// A form stands on its own, and not between the rows of a text or a dashboard.
    private func types(_ view: MemoView) -> some View {
        let types = ViewType.ofSource.filter { type in
            if type == .map, view.type != .map, !tools.memo.session.account.isAdmin { return false }
            return type != .form || view.type == .form || view.blockId == nil
        }
        return ViewTypeGrid(types: types, selected: view.type, columns: 3) { type in tools.changeView(view, ["type": .string(type.rawValue)]) }
    }

    // MARK: - Fields

    @ViewBuilder private func cardFields(_ view: MemoView, _ source: MemoSource) -> some View {
        let card = view.look.card
        let pictures = source.shownProperties.filter { $0.type == .files }
        FormField(words("database.cardSize")) {
            OptionBox(label: words("database.cardSize"), options: CardLook.Size.allCases.map { ($0, words("database.cardSizeOption.\($0.rawValue)")) }, value: card.size) { size in
                tools.changeLook(of: view) { $0.card.size = size }
            }
        }
        FormField(words("database.cardPicture")) {
            OptionBox(
                label: words("database.cardPicture"),
                options: [("none", words("database.cardPictureNone")), ("cover", words("database.cardPictureCover")), ("content", words("database.cardPictureContent"))]
                    + pictures.map { ($0.id, $0.name) }, value: card.picture == .property ? card.propertyId ?? "none" : card.picture.rawValue
            ) { value in
                tools.changeLook(of: view) { look in
                    let picture = CardLook.Picture(rawValue: value) ?? .property
                    look.card.picture = picture
                    look.card.raw = look.card.raw.merging(["propertyId": picture == .property ? .string(value) : .null])
                }
            }
        }
        if card.picture != .none { SwitchField(words("database.cardFitted"), isOn: card.isFitted) { isOn in tools.changeLook(of: view) { $0.card.isFitted = isOn } } }
        if view.type == .board { SwitchField(words("database.cardColored"), isOn: card.hasColoredColumns) { isOn in tools.changeLook(of: view) { $0.card.hasColoredColumns = isOn } } }
    }

    @ViewBuilder private func dateFields(_ view: MemoView, _ source: MemoSource, _ dates: DateSource) -> some View {
        let choices = source.dateProperties.map { ($0.id, $0.name) }
        FormField(words("database.dateProperty")) {
            OptionBox(label: words("database.dateProperty"), options: choices, value: dates.start.id) { id in tools.changeLook(of: view) { $0.datePropertyId = id } }
        }
        if choices.count > 1 {
            FormField(words("database.endProperty")) {
                OptionBox(
                    label: words("database.endProperty"), options: [("", words("database.endPropertyNone"))] + choices.filter { $0.0 != dates.start.id }, value: dates.end?.id ?? ""
                ) { id in tools.changeLook(of: view) { $0.endPropertyId = id.isEmpty ? nil : id } }
            }
        }
        if view.type == .timeline {
            FormField(words("database.scale")) {
                OptionBox(
                    label: words("database.scale"), options: TimelineScale.allCases.map { ($0, words("database.scaleOption.\($0.rawValue)")) }, value: TimelineScale(view.look.scale)
                ) { scale in tools.changeLook(of: view) { $0.scale = MemoScale(rawValue: scale.rawValue) } }
            }
            SwitchField(words("database.hasTitles"), isOn: view.look.hasTable) { isOn in tools.changeLook(of: view) { $0.hasTable = isOn } }
        }
    }

    @ViewBuilder private func chartFields(_ view: MemoView, _ source: MemoSource, isSplit: Bool) -> some View {
        let chart = view.look.chart
        let properties = source.shownProperties
        let measured = properties.first { $0.id == chart.value?.propertyId }
        FormField(words("chart.type")) {
            OptionBox(label: words("chart.type"), options: ChartLook.Kind.allCases.map { ($0, words("chart.typeOption.\($0.rawValue)")) }, value: chart.type) { type in
                tools.changeLook(of: view) { $0.chart.type = type }
            }
        }
        FormField(words("chart.value")) {
            OptionBox(
                label: words("chart.value"),
                options: [("", words("chart.rows"))] + properties.filter { $0.type != .title && !CalculationFunction.measures(for: $0.type).isEmpty }.map { ($0.id, $0.name) },
                value: measured?.id ?? ""
            ) { id in
                let property = properties.first { $0.id == id }
                let function: CalculationFunction = property?.type == .number ? .sum : property?.type == .checkbox ? .checked : .countNotEmpty
                tools.changeLook(of: view) { $0.chart.value = property.map { PropertyCalculation(propertyId: $0.id, function: function) } }
            }
        }
        if let measured, let value = chart.value {
            FormField(words("chart.calculation")) {
                OptionBox(label: words("chart.calculation"), options: CalculationFunction.measures(for: measured.type).map { ($0, texts.name(of: $0)) }, value: value.function) { function in
                    tools.changeLook(of: view) { $0.chart.value = PropertyCalculation(propertyId: measured.id, function: function) }
                }
            }
        }
        if isSplit, chart.type == .column || chart.type == .bar {
            FormField(words("chart.stack")) {
                OptionBox(label: words("chart.stack"), options: ChartLook.Stack.allCases.map { ($0, words("chart.stackOption.\($0.rawValue)")) }, value: chart.stack) { stack in
                    tools.changeLook(of: view) { $0.chart.stack = stack }
                }
            }
        }
        if chart.type != .number {
            FormField(words("chart.sort")) {
                OptionBox(label: words("chart.sort"), options: ChartLook.Sort.allCases.map { ($0, words("chart.sortOption.\($0.rawValue)")) }, value: chart.sort) { sort in
                    tools.changeLook(of: view) { $0.chart.sort = sort }
                }
            }
        }
    }

    /// Only where a map stands in a text can it be higher or lower.
    @ViewBuilder private func mapFields(_ view: MemoView, _ source: MemoSource) -> some View {
        if let property = source.placeProperty(of: view) {
            let height = view.look.mapHeight
            FormField(words("map.property")) {
                OptionBox(label: words("map.property"), options: source.shownProperties.filter { $0.type == .place }.map { ($0.id, $0.name) }, value: property.id) { id in
                    tools.changeLook(of: view) { $0.setMap(propertyId: id, height: height) }
                }
            }
            if view.blockId != nil {
                FormField(words("map.height")) {
                    OptionBox(label: words("map.height"), options: ViewHeight.allCases.map { ($0, words("database.cardSizeOption.\($0.rawValue)")) }, value: height) { height in
                        tools.changeLook(of: view) { $0.setMap(propertyId: property.id, height: height) }
                    }
                }
            }
        } else {
            Text(verbatim: words("map.noPlaceDescription")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        }
    }
}

private struct GroupFields: View {
    let view: MemoView
    let properties: [MemoProperty]
    let grouping: ViewGrouping?
    /// What the groups inside of the groups are called, if these are them.
    var insideLabel: String?
    @State private var size: String?
    @DatabaseTools private var tools
    @Environment(\.words) private var words

    private func save(_ group: Grouping?) { tools.changeLook(of: view) { if insideLabel == nil { $0.group = group } else { $0.subgroup = group } } }

    private func change(_ change: (inout Grouping) -> Void) {
        guard var next = grouping?.grouping else { return }
        change(&next)
        save(next)
    }

    var body: some View {
        let label = insideLabel ?? words("database.group")
        let none: [(String, String)] = insideLabel == nil && view.needsGroups ? [] : [("", words("database.groupNone"))]
        FormField(label) {
            OptionBox(label: label, options: none + properties.filter { $0.type?.canGroup == true }.map { ($0.id, $0.name) }, value: grouping?.property.id ?? "") { id in
                save(id.isEmpty ? nil : Grouping(propertyId: id))
            }
        }
        if let grouping, let ways = grouping.property.type?.groupWays, ways.count > 1 {
            FormField(words("database.groupWayLabel")) {
                OptionBox(
                    label: words("database.groupWayLabel"), options: ways.map { ($0, words("database.groupWay.\(ways.contains(.month) && $0 == .value ? "day" : $0.rawValue)")) },
                    value: grouping.grouping.way
                ) { way in change { $0.way = way } }
            }
        }
        if let grouping, grouping.property.type == .number {
            FormField(words("database.groupSize")) {
                TextBox(
                    label: words("database.groupSize"),
                    text: Binding(get: { size ?? grouping.grouping.size.map { $0.formatted(.number.grouping(.never)) } ?? "" }, set: { size = $0 })
                ) { saveSize() }
                .onDisappear(perform: saveSize)
            }
        }
        if let grouping, insideLabel == nil || view.type == .board {
            SwitchField(words("database.groupIsReversed"), isOn: grouping.grouping.direction == .desc) { isOn in change { $0.direction = isOn ? .desc : .asc } }
            SwitchField(words("database.groupHidesEmpty"), isOn: grouping.grouping.hidesEmpty) { isOn in change { $0.hidesEmpty = isOn } }
        }
    }

    private func saveSize() {
        guard let size else { return }
        self.size = nil
        change { $0.size = Double(size.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }
    }
}
