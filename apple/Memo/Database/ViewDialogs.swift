import MemoKit
import SwiftUI

/// Colors the rows that fit some conditions.
struct ViewColorsDialog: View {
    private static let maxRules = 20

    private struct Draft: Identifiable {
        let id = UUID()
        var rule: ColorRule
    }

    let view: MemoView
    let properties: [MemoProperty]
    @State private var drafts: [Draft]
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    init(view: MemoView, properties: [MemoProperty]) {
        self.view = view
        self.properties = properties
        _drafts = State(initialValue: view.look.colors.map { Draft(rule: $0) })
    }

    var body: some View {
        SubmitDialog(title: words("database.colors"), description: words("database.colorsDescription"), submitLabel: words("smartFolderSubmit"), width: 512) {
            save()
            return true
        } content: {
            VStack(spacing: 0) {
                ForEach(Array(drafts.enumerated()), id: \.element.id) { index, draft in
                    rule(draft, at: index)
                    Hairline()
                }
                if drafts.count < Self.maxRules {
                    BoxButton(words("database.colorsAdd"), icon: .plus, look: .ghost, size: .sm) {
                        let colors = OptionColor.allCases
                        drafts.append(Draft(rule: ColorRule(filter: MemoFilter(), color: colors[(drafts.count + 1) % colors.count])))
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                }
            }
        }
    }

    private func change(_ id: UUID, _ change: (inout ColorRule) -> Void) { if let index = drafts.firstIndex(where: { $0.id == id }) { change(&drafts[index].rule) } }

    private func rule(_ draft: Draft, at index: Int) -> some View {
        let position: [String: WordValue] = ["position": .count(index + 1)]
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ColorBox(label: words("database.colorsName", position), value: draft.rule.color ?? .gray, width: 112) { color in change(draft.id) { $0.color = color } }
                OptionBox(
                    label: words("database.colorTarget"), options: [("", words("database.colorWholeRow"))] + properties.map { ($0.id, $0.name) }, value: draft.rule.propertyId ?? ""
                ) { id in change(draft.id) { $0.propertyId = id.isEmpty ? nil : id } }
                IconButton(words("database.colorsRemove", position), .trash2, size: .sm) { drafts.removeAll { $0.id == draft.id } }
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .background(.muted.faded(0.3))
            RowFilterEditor(filter: draft.rule.filter, properties: properties) { filter in change(draft.id) { $0.filter = filter } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.colorsName", position))
    }

    /// A rule without a condition would color nothing, so it is left out.
    private func save() {
        let context = RowContext(properties: properties, calendar: MemoCalendar(weekStartsOn: store.settings.weekStartsOn), me: store.userId)
        let colors = drafts.map { draft in
            var rule = draft.rule
            rule.filter = rule.filter.complete(in: context)
            return rule
        }.filter { !$0.filter.conditions.isEmpty }
        tools.changeLook(of: view) { $0.colors = colors }
    }
}

/// How a chart looks: its color, its axis, what is written on it and the lines that it is measured by.
struct ChartStyleDialog: View {
    private static let maxLines = 10
    private static let maxLabel = 100
    private static let maxCaption = 500

    private struct Line: Identifiable {
        let id = UUID()
        var value: Double?
        var label = ""
        var color: OptionColor?
    }

    private enum Flag: String {
        case hasLegend, hasLabels, hasGrid, hidesZero, isCumulative, isSmooth, isFilled

        var path: WritableKeyPath<ChartLook, Bool> {
            switch self {
            case .hasLegend: \.hasLegend
            case .hasLabels: \.hasLabels
            case .hasGrid: \.hasGrid
            case .hidesZero: \.hidesZero
            case .isCumulative: \.isCumulative
            case .isSmooth: \.isSmooth
            case .isFilled: \.isFilled
            }
        }

        static func list(for kind: ChartLook.Kind) -> [Flag] {
            switch kind {
            case .column: [.hasLegend, .hasLabels, .hasGrid, .hidesZero, .isCumulative]
            case .bar: [.hasLegend, .hasGrid, .hidesZero, .isCumulative]
            case .line: [.hasLegend, .hasGrid, .isSmooth, .isFilled, .hidesZero, .isCumulative]
            case .donut, .number: []
            }
        }
    }

    let view: MemoView
    @State private var draft: ChartLook
    @State private var lines: [Line]
    @DatabaseTools private var tools
    @Environment(\.words) private var words

    init(view: MemoView) {
        self.view = view
        let chart = view.look.chart
        _draft = State(initialValue: chart)
        _lines = State(initialValue: chart.lines.map { Line(value: $0.value, label: $0.label, color: $0.color) })
    }

    private var isUpsideDown: Bool { draft.min.flatMap { min in draft.max.map { min >= $0 } } ?? false }

    var body: some View {
        let hasAxis = draft.type == .column || draft.type == .bar || draft.type == .line
        SubmitDialog(title: words("chart.style"), description: words("chart.styleDescription"), submitLabel: words("smartFolderSubmit"), canSubmit: !isUpsideDown) {
            save()
            return true
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                if draft.type != .number {
                    FormField(words("chart.height")) {
                        OptionBox(label: words("chart.height"), options: ViewHeight.allCases.map { ($0, words("database.cardSizeOption.\($0.rawValue)")) }, value: draft.height) { draft.height = $0 }
                    }
                }
                if hasAxis {
                    FormField(words("chart.color"), hint: words("chart.colorHint")) {
                        ColorBox(label: words("chart.color"), value: draft.color, none: (words("chart.colorDefault"), Tone.chart[0])) { draft.color = $0 }
                    }
                }
                ForEach(Flag.list(for: draft.type), id: \.self) { flag in
                    SwitchField(words("chart.flag.\(flag.rawValue)"), isOn: draft[keyPath: flag.path]) { draft[keyPath: flag.path] = $0 }
                }
                if hasAxis {
                    HStack(alignment: .top, spacing: 12) {
                        FormField(words("chart.min"), error: isUpsideDown ? words("chart.boundsWrong") : nil) {
                            NumberBox(label: words("chart.min"), value: draft.min, placeholder: words("chart.auto"), hasError: isUpsideDown) { draft.min = $0 }
                        }
                        FormField(words("chart.max")) { NumberBox(label: words("chart.max"), value: draft.max, placeholder: words("chart.auto")) { draft.max = $0 } }
                    }
                    text("chart.groupLabel", \.groupLabel, Self.maxLabel)
                }
                if draft.type != .donut { text(draft.type == .number ? "chart.numberLabel" : "chart.valueLabel", \.valueLabel, Self.maxLabel) }
                text("chart.caption", \.caption, Self.maxCaption)
                if hasAxis { measures }
            }
            .padding(16)
        }
    }

    private func text(_ key: String, _ path: WritableKeyPath<ChartLook, String>, _ maxLength: Int) -> some View {
        FormField(words(key)) { TextBox(label: words(key), text: Binding(get: { draft[keyPath: path] }, set: { draft[keyPath: path] = String($0.prefix(maxLength)) })) }
    }

    private var measures: some View {
        VStack(alignment: .leading, spacing: 8) {
            Hairline().padding(.bottom, 8)
            Text(verbatim: words("chart.lines")).text(.xs, .medium).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            ForEach($lines) { $line in
                HStack(spacing: 6) {
                    NumberBox(label: words("chart.lineValue"), value: line.value, placeholder: "0") { line.value = $0 }.frame(width: 88)
                    TextBox(label: words("chart.lineLabel"), text: $line.label, placeholder: words("chart.lineLabel"))
                    ColorBox(label: words("chart.lineColor"), value: line.color, none: (words("chart.colorDefault"), .mutedInk), width: 104) { line.color = $0 }
                    IconButton(words("chart.lineRemove", ["position": .count((lines.firstIndex { $0.id == line.id } ?? 0) + 1)]), .trash2, size: .sm) { lines.removeAll { $0.id == line.id } }
                }
            }
            if lines.count < Self.maxLines { BoxButton(words("chart.lineAdd"), icon: .plus, look: .ghost, size: .sm) { lines.append(Line()) } }
        }
    }

    /// A line without a number stands nowhere, so it is left out.
    private func save() {
        var next = draft
        next.lines = lines.compactMap { line in line.value.map { ChartLook.Line(value: $0, label: line.label.trimmingCharacters(in: .whitespaces), color: line.color) } }
        tools.changeLook(of: view) { $0.chart = next }
    }
}

/// How the rows of a source look when they are open as pages.
struct PageLayoutDialog: View {
    let source: MemoSource
    @State private var layout: RowLayout
    @DatabaseTools private var tools
    @Environment(\.words) private var words

    init(source: MemoSource) {
        self.source = source
        _layout = State(initialValue: RowLayout(pinned: source.pinnedProperties.map(\.id), place: source.rowLayout.place))
    }

    var body: some View {
        SubmitDialog(title: words("database.pageLayoutTitle"), submitLabel: words("webhookSave")) {
            await tools.changeSettings(of: source, ["page": layout.json]) != nil
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                FormField(words("database.place"), hint: words("database.placeHint")) {
                    OptionBox(label: words("database.place"), options: RowLayout.Place.allCases.map { ($0, words("database.placeOption.\($0.rawValue)")) }, value: layout.place) { layout.place = $0 }
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: words("database.pinned")).text(.xs, .medium).foregroundStyle(.ink)
                    Text(verbatim: words("database.pinnedHint", ["count": .count(RowLayout.maxPinned)])).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
                    ForEach(source.pageProperties) { property in
                        let isPinned = layout.pinned.contains(property.id)
                        let isFull = layout.pinned.count >= RowLayout.maxPinned && !isPinned
                        let toggle = { (isOn: Bool) in layout.pinned = isOn ? layout.pinned + [property.id] : layout.pinned.filter { $0 != property.id } }
                        HStack(spacing: 8) {
                            Checkbox(label: property.name, isOn: isPinned, onChange: toggle)
                            Button { toggle(!isPinned) } label: {
                                HStack(spacing: 8) {
                                    Icon(property.icon, size: 14).foregroundStyle(.mutedInk)
                                    Text(verbatim: property.name).text(.xs).foregroundStyle(.ink).lineLimit(1)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHidden(true)
                        }
                        .disabled(isFull)
                        .opacity(isFull ? 0.4 : 1)
                    }
                }
            }
            .padding(16)
        }
    }
}

/// What new rows can begin with. A press opens one beside the database to change it.
struct TemplatesDialog: View {
    let sourceId: String
    let viewId: String
    @Environment(MemoSession.self) private var session
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if let source = store.sources[sourceId] {
            let templates = store.pages.templates(of: source.id)
            DialogFrame(words("database.templates"), description: words("database.templatesDescription")) {
                VStack(spacing: 0) {
                    BoundedScroll(396) {
                        VStack(spacing: 0) {
                            ForEach(templates) { row($0, source) }
                            if templates.isEmpty {
                                Text(verbatim: words("database.templatesEmpty")).text(.xs).foregroundStyle(.mutedInk).padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                                Hairline()
                            }
                        }
                    }
                    FormLine(words("database.templateAdd"), .plus) { open(tools.createTemplate(in: source), source) }
                }
            }
            .task { await session.inbox.readSchedules() }
        }
    }

    private func open(_ id: String, _ source: MemoSource) {
        dismiss()
        navigator.open(.page(PagePlace(pageId: source.databaseId, viewId: viewId, rowId: id)))
    }

    private func row(_ template: MemoPage, _ source: MemoSource) -> some View {
        let name = texts.name(ofTemplate: template)
        let isDefault = template.id == source.settings["defaultTemplateId"].string
        let rule = session.inbox.rule(ofTemplate: template.id)
        let notes = [isDefault ? words("database.templateIsDefault") : nil, rule.map { words.repeating($0.repeat) }].compactMap(\.self)
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { open(template.id, source) } label: {
                    Hovering { isHovered in
                        HStack(spacing: 8) {
                            Text(verbatim: name).text(.xs).foregroundStyle(.ink).lineLimit(1)
                            if !notes.isEmpty { Text(verbatim: notes.joined(separator: ", ")).text(.xxs).foregroundStyle(.mutedInk).fixedSize() }
                            Spacer(minLength: 0)
                        }
                        .padding(.leading, 16)
                        .frame(maxHeight: .infinity)
                        .background(isHovered ? Tone.muted.faded(0.4) : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                IconButton(words("database.templateRepeat", ["name": .text(name)]), .repeat, size: .sm) {
                    navigator.dialog = .templateRepeat(template, sourceId: sourceId, viewId: viewId)
                }
                .opacity(rule == nil ? 0.5 : 1)
                IconButton(words("database.templateDefault", ["name": .text(name)]), isDefault ? .starFilled : .star, size: .sm) {
                    Task { await tools.changeSettings(of: source, ["defaultTemplateId": isDefault ? .null : .string(template.id)]) }
                }
                IconButton(words("database.templateRemove", ["name": .text(name)]), .trash2, size: .sm) { tools.removeRows([template]) }
            }
            .padding(.trailing, 8)
            .frame(height: 43)
            Hairline()
        }
    }
}

/// Lets a template make a row by itself from time to time. The hub makes the rows, so changing it needs a connection.
struct TemplateRepeatDialog: View {
    let template: MemoPage
    @State private var rule = JSON.null
    @State private var startsAt = MemoDate.make(Day.adding(1, to: Day.today), MemoDate.firstTime)
    @State private var isReading = true
    @Texts private var texts
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        SubmitDialog(
            title: words("templateRepeatTitle"), description: words("templateRepeatDescription", ["name": .text(texts.name(ofTemplate: template))]), submitLabel: words("templateRepeatSave"),
            canSubmit: !isReading, onSubmit: save
        ) {
            if isReading { RowSkeleton(count: 2) } else {
                VStack(alignment: .leading, spacing: 20) {
                    RepeatField(rule: rule) { rule = $0 }
                    if !rule.isNull { StartField(startsAt: startsAt, hint: words("templateRepeatHint")) { startsAt = $0 } }
                }
                .padding(16)
            }
        }
        .task {
            await session.inbox.readSchedules()
            if let known = session.inbox.rule(ofTemplate: template.id) { (rule, startsAt) = (known.repeat ?? .null, known.startsAt) }
            isReading = false
        }
    }

    private func save() async -> Bool {
        do {
            try await session.inbox.setRule(ofTemplate: template.id, from: startsAt, timeZone: TimeZone.current.identifier, rule.isNull ? nil : rule)
            return true
        } catch {
            toasts.fail(words("templateRepeatFailed"))
            return false
        }
    }
}

/// Which rows are parts of others, which have to wait for others, whether the rows are tasks, and which sprints they are in.
struct RowLinksDialog: View {
    private static let new = "new"
    private static let shifts = ["never", "when_overlapping", "keep_gaps"]

    let source: MemoSource
    @State private var parentId: String
    @State private var relationId: String
    @State private var dateId: String
    @State private var shift: String
    @State private var skipsWeekends: Bool
    @State private var tasks: JSON
    @State private var sprints: JSON
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    init(source: MemoSource) {
        self.source = source
        let settings = source.settings
        let dependencies = settings["dependencies"]
        _parentId = State(initialValue: settings["parentId"].string ?? "")
        _relationId = State(initialValue: dependencies["relationId"].string ?? "")
        _dateId = State(initialValue: dependencies["dateId"].string ?? "")
        _shift = State(initialValue: dependencies["shift"].string ?? "never")
        _skipsWeekends = State(initialValue: dependencies["skipsWeekends"].bool ?? false)
        _tasks = State(initialValue: settings["tasks"].object == nil ? [:] : settings["tasks"])
        _sprints = State(initialValue: settings["sprints"].object == nil ? [:] : settings["sprints"])
    }

    private func properties(_ types: PropertyType...) -> [MemoProperty] { source.shownProperties.filter { $0.type.map(types.contains) ?? false } }
    /// The relations from the source to itself.
    private var own: [MemoProperty] { properties(.relation).filter { $0.config["relation"]["sourceId"].string == source.id } }
    private var chosenDateId: String {
        let dates = properties(.date)
        return dates.contains { $0.id == dateId } ? dateId : dates.first?.id ?? ""
    }

    private var sprintSource: MemoSource? {
        source.sprintRelations(in: store.sources).first { $0.id == sprints["relationId"].string }?.config["relation"]["sourceId"].string.flatMap { store.sources[$0] }
    }

    private func sprintChoice(_ type: PropertyType, _ key: String) -> (choices: [MemoProperty], id: String) {
        let choices = sprintSource?.shownProperties.filter { $0.type == type } ?? []
        let said = sprints[key].string
        return (choices, choices.contains { $0.id == said } ? said ?? "" : choices.first?.id ?? "")
    }

    var body: some View {
        let dates = properties(.date)
        let statuses = properties(.status, .checkbox)
        SubmitDialog(title: words("database.rowLinks"), submitLabel: words("webhookSave"), canSubmit: relationId.isEmpty || !chosenDateId.isEmpty, onSubmit: save) {
            VStack(alignment: .leading, spacing: 20) {
                field("database.parts", hint: "database.partsHint", links(own.filter { $0.config["isSingle"].bool == true }, new: "database.linkNew"), parentId) { parentId = $0 }
                field(
                    "database.dependencies", hint: dates.isEmpty ? "database.dependenciesNeedDate" : "database.dependenciesHint",
                    links(own.filter { $0.config["isSingle"].bool != true }, new: "database.linkNew"), relationId
                ) { relationId = $0 }
                .disabled(dates.isEmpty)
                if !relationId.isEmpty {
                    inner {
                        field("database.dateProperty", hint: nil, choices(dates), chosenDateId) { dateId = $0 }
                        field("database.shift", hint: nil, Self.shifts.map { ($0, words("database.shiftOption.\($0)")) }, shift) { shift = $0 }
                        if shift != "never" { SwitchField(words("database.skipsWeekends"), isOn: skipsWeekends) { skipsWeekends = $0 } }
                    }
                }
                field("tasks", hint: statuses.isEmpty ? "database.tasksNeedStatus" : "database.tasksHint", links(statuses, new: nil), tasks["statusId"].string ?? "") { tasks["statusId"] = .string($0) }
                    .disabled(statuses.isEmpty)
                if tasks["statusId"].string?.isEmpty == false {
                    inner {
                        field("database.taskDate", hint: nil, [("", words("database.taskDateNone"))] + choices(dates), tasks["dateId"].string ?? "") { tasks["dateId"] = $0.isEmpty ? .null : .string($0) }
                        field("database.taskPerson", hint: nil, [("", words("database.taskPersonNone"))] + choices(properties(.person)), tasks["personId"].string ?? "") {
                            tasks["personId"] = $0.isEmpty ? .null : .string($0)
                        }
                    }
                }
                field("database.sprints", hint: "database.sprintsHint", links(source.sprintRelations(in: store.sources), new: "database.sprintsNew"), sprints["relationId"].string ?? "") {
                    sprints["relationId"] = .string($0)
                }
                if sprintSource != nil {
                    let (date, status) = (sprintChoice(.date, "dateId"), sprintChoice(.status, "statusId"))
                    inner {
                        field("database.sprintPeriod", hint: nil, choices(date.choices), date.id) { sprints["dateId"] = .string($0) }
                        field("database.sprintStatus", hint: nil, choices(status.choices), status.id) { sprints["statusId"] = .string($0) }
                    }
                }
            }
            .padding(16)
        }
    }

    private func choices(_ properties: [MemoProperty]) -> [(value: String, name: String)] { properties.map { ($0.id, $0.name) } }

    private func links(_ properties: [MemoProperty], new: String?) -> [(value: String, name: String)] {
        [("", words("database.linkNone"))] + choices(properties) + (new.map { [(Self.new, words($0))] } ?? [])
    }

    private func field(_ key: String, hint: String?, _ options: [(value: String, name: String)], _ value: String, onChange: @escaping (String) -> Void) -> some View {
        FormField(words(key), hint: hint.map { words($0) }) { OptionBox(label: words(key), options: options, value: value, onChange: onChange) }
    }

    private func inner(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16, content: content).padding(.leading, 16).overlay(alignment: .leading) { Hairline(isVertical: true) }
    }

    // MARK: - Saving

    /// Adds a relation to the source itself that both sides show.
    private func addRelation(to source: MemoSource, _ id: String, _ name: String, _ mirror: String, isSingle: Bool) async -> MemoSource? {
        let config: JSON = ["relation": ["sourceId": .string(source.id)]]
        return await tools.changeSource {
            try await tools.hub.addProperty(
                to: source.id,
                [
                    "id": .string(id), "name": .string(source.freeName(words(name))), "type": "relation", "config": isSingle ? config.merging(["isSingle": true]) : config,
                    "mirror": ["name": .string(source.freeName(words(mirror)))],
                ])
        }
    }

    private func save() async -> Bool {
        var changed = source
        var (parentId, relationId) = (parentId, relationId)
        if parentId == Self.new {
            parentId = UUID().uuidString.lowercased()
            guard let next = await addRelation(to: changed, parentId, "database.parentProperty", "database.partsProperty", isSingle: true) else { return false }
            changed = next
            self.parentId = parentId
        }
        if relationId == Self.new {
            relationId = UUID().uuidString.lowercased()
            guard let next = await addRelation(to: changed, relationId, "database.blockerProperty", "database.waitingProperty", isSingle: false) else { return false }
            changed = next
            self.relationId = relationId
        }
        var said: JSON = .null
        if sprints["relationId"].string == Self.new {
            guard let made = await tools.makeSprints(for: changed, texts) else { return false }
            (changed, said) = made
        } else if let id = sprints["relationId"].string, sprintSource != nil {
            said = ["relationId": .string(id), "dateId": .string(sprintChoice(.date, "dateId").id), "statusId": .string(sprintChoice(.status, "statusId").id)]
        }
        let dependencies: JSON = ["relationId": .string(relationId), "dateId": .string(chosenDateId), "shift": .string(shift), "skipsWeekends": .bool(skipsWeekends)]
        return await tools.changeSettings(
            of: changed,
            [
                "parentId": parentId.isEmpty ? .null : .string(parentId), "dependencies": relationId.isEmpty ? .null : dependencies,
                "tasks": tasks["statusId"].string?.isEmpty == false ? tasks.withoutNulls : .null, "sprints": said,
            ]) != nil
    }
}

extension DatabaseCommands {
    /// Makes a source for sprints beside the tasks, and lets the tasks lead to them. Returns the tasks with what is to be said in their settings.
    fileprivate func makeSprints(for tasks: MemoSource, _ texts: ValueText) async -> (MemoSource, JSON)? {
        let (dateId, statusId, relationId) = (UUID().uuidString.lowercased(), UUID().uuidString.lowercased(), UUID().uuidString.lowercased())
        let status = [OptionDraft].status(Dictionary(StatusGroup.allCases.map { ($0, texts.group($0)) }) { $1 })
        guard let source = await changeSource({ try await hub.addSource(to: tasks.databaseId, title: words("database.sprints")) }),
            await changeSource({ try await hub.addProperty(to: source.id, ["id": .string(dateId), "name": .string(words("database.sprintPeriod")), "type": "date"]) }) != nil,
            await changeSource({
                try await hub.addProperty(
                    to: source.id, ["id": .string(statusId), "name": .string(words("database.sprintStatus")), "type": "status", "options": .array(status.new)])
            }) != nil,
            let connected = await changeSource({
                try await hub.addProperty(
                    to: tasks.id,
                    [
                        "id": .string(relationId), "name": .string(tasks.freeName(words("database.sprints"))), "type": "relation",
                        "config": ["relation": ["sourceId": .string(source.id)], "isSingle": true], "mirror": ["name": .string(words("tasks"))],
                    ])
            })
        else { return nil }
        return (connected, ["relationId": .string(relationId), "dateId": .string(dateId), "statusId": .string(statusId)])
    }
}
