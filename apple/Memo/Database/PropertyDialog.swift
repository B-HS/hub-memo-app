import MemoKit
import SwiftUI

/// Adds a property to a source or changes one. Another type first says how many values it cannot keep.
struct PropertyDialog: View {
    private static let maxName = 100
    private static let maxPrefix = 10
    /// What a property of these types has says nothing in another one.
    private static let connected: Set<PropertyType> = [.title, .relation, .rollup, .formula, .button]

    let source: MemoSource
    /// `nil` for a new one.
    let property: MemoProperty?
    /// Shows a new property from the beginning.
    let viewId: String?
    @State private var name: String
    @State private var type: PropertyType
    @State private var config: JSON
    /// What the property is called on the other side of a relation, if it shows there.
    @State private var mirrorName: String?
    @State private var drafts: [OptionDraft]
    @State private var visibility: RowLayout.Visibility
    @State private var trial: TypeTrial?
    @AutomationTools private var automations
    @Environment(Navigator.self) private var navigator
    private let firstConfig: JSON
    private let otherSide: MemoProperty?
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    init(source: MemoSource, property: MemoProperty?, viewId: String?, sources: SourceMap) {
        self.source = source
        self.property = property
        self.viewId = viewId
        // People write formulas with the names of the properties.
        let config = property?.config ?? [:]
        let named = config["formula"]["expression"].string.map { config.merging(["formula": ["expression": .string(FormulaText.named($0, sources))]]) } ?? config
        firstConfig = named
        otherSide = property.flatMap { $0.type == .relation && $0.mirrorOf == nil ? sources.otherSide(of: $0) : nil }
        _name = State(initialValue: property?.name ?? "")
        _type = State(initialValue: property?.type ?? .text)
        _config = State(initialValue: named)
        _mirrorName = State(initialValue: otherSide?.name)
        _drafts = State(initialValue: (property?.options ?? []).map(OptionDraft.init))
        _visibility = State(initialValue: property.map { source.visibility(of: $0.id) } ?? .shown)
    }

    private var hasOtherType: Bool { property.map { $0.type != type } ?? false }
    /// The hub makes the options of a changed property from what the rows have.
    private var hasDrafts: Bool { type.hasOptions && !hasOtherType }
    private var isFixed: Bool { property?.type.map(Self.connected.contains) ?? false }
    private var saidName: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName)) }
    private var saidMirror: String? { mirrorName.map { String($0.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxName)) } }
    private var saidConfig: JSON { type.cleanDefault(config, optionIds: Set(drafts.filter { !$0.said.isEmpty }.map(\.id))).withoutNulls }

    /// What a press on the button of this property does.
    private var button: Automation? { property?.automationId.flatMap { id in automations.room[source.databaseId]?.first { $0.id == id } } }

    private func open(_ button: Automation) {
        if let database = store.pages[source.databaseId] { navigator.dialog = .automation(button, database, sourceId: source.id, isFromList: false) }
    }

    private var types: [PropertyType] {
        if isFixed { return [type] }
        return PropertyType.allCases.filter { candidate in
            if candidate == .place, candidate != property?.type, !tools.memo.session.account.isAdmin { return false }
            return property == nil ? candidate != .title : !Self.connected.contains(candidate)
        }
    }

    /// Whether everything is there that the type cannot do without.
    private var isComplete: Bool {
        let hasConfig: Bool =
            switch type {
            case .relation: config["relation"]["sourceId"].string != nil
            case .rollup: config["rollup"]["relationId"].string != nil
            case .formula: !(config["formula"]["expression"].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            default: true
            }
        return !saidName.isEmpty && saidMirror != "" && hasConfig && drafts.allSatisfy { $0.isNew || !$0.said.isEmpty }
    }

    var body: some View {
        SubmitDialog(
            title: words(property == nil ? "database.propertyAdd" : "database.propertyEdit"), submitLabel: words(property == nil ? "database.propertyAdd" : "webhookSave"), canSubmit: isComplete
        ) {
            if let property { await change(property) } else { await create() }
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                FormField(words("database.propertyName")) { TextBox(label: words("database.propertyName"), text: $name) }
                if type != .title {
                    FormField(words("database.propertyKind"), hint: typeHint) {
                        OptionBox(label: words("database.propertyKind"), options: types.map { ($0, words("database.propertyType.\($0.rawValue)")) }, value: type, onChange: choose).disabled(isFixed)
                            .opacity(isFixed ? 0.5 : 1)
                    }
                }
                fields
                if hasDrafts { OptionListForm(drafts: $drafts, hasGroups: type == .status) }
                if type.hasDefault, !hasOtherType {
                    FormField(words("database.defaultValue"), hint: words(type == .status ? "database.defaultValueStatusHint" : "database.defaultValueHint")) {
                        FixedValueField(
                            type: type, options: drafts.filter { !$0.said.isEmpty }.map { ($0.id, $0.said, $0.color) }, value: RowValue(saidConfig["default"]) ?? RowValue(config["default"]),
                            label: words("database.defaultValue"), noneLabel: words("database.defaultValueNone")
                        ) { config["default"] = $0?.json ?? .null }
                    }
                }
                if type != .title {
                    FormField(words("database.visibilityLabel")) {
                        OptionBox(
                            label: words("database.visibilityLabel"), options: RowLayout.Visibility.allCases.map { ($0, words("database.visibility.\($0.rawValue)")) }, value: visibility
                        ) { visibility = $0 }
                    }
                }
            }
            .padding(16)
        }
        .task { if property?.type == .button { _ = try? await automations.room.read(source.databaseId) } }
    }

    private var typeHint: String? {
        trial.flatMap { trial in
            trial.valueCount == 0
                ? nil : words(trial.lostCount > 0 ? "database.typeLoses" : "database.typeKeeps", ["valueCount": .count(trial.valueCount), "lostCount": .count(trial.lostCount)])
        }
    }

    @ViewBuilder private var fields: some View {
        switch type {
        case .relation: RelationFields(source: source, property: property, config: $config, mirrorName: $mirrorName)
        case .rollup: RollupFields(source: source, property: property, config: $config)
        case .formula:
            FormulaField(source: source, propertyId: property?.id, expression: Binding(get: { config["formula"]["expression"].string ?? "" }, set: { config["formula"] = ["expression": .string($0)] }))
        case .number: NumberFormatFields(config: $config)
        case .date, .createdTime, .editedTime: DateFormatFields(config: $config)
        case .uniqueId:
            FormField(words("database.prefix"), hint: words("database.prefixHint")) {
                TextBox(
                    label: words("database.prefix"),
                    text: Binding(
                        get: { config["prefix"].string ?? "" },
                        set: { written in
                            let prefix = String(written.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(Self.maxPrefix))
                            config["prefix"] = prefix.isEmpty ? .null : .string(prefix)
                        }))
            }
        case .button:
            if let button { BoxButton(words("automation.buttonEdit"), icon: .circlePlay, look: .outline, size: .sm) { open(button) } }
        default: EmptyView()
        }
    }

    private func choose(_ next: PropertyType) {
        type = next
        trial = nil
        guard let property else {
            config = [:]
            drafts = next == .status ? .status(Dictionary(StatusGroup.allCases.map { ($0, texts.group($0)) }) { $1 }) : []
            return
        }
        config = next == property.type ? firstConfig : [:]
        guard next != property.type else { return }
        Task {
            let found = await tools.ask { try await tools.hub.tryType(next, of: property.id) }
            if type == next { trial = found }
        }
    }

    // MARK: - Saving

    private func setVisibility(_ source: MemoSource, _ id: String) async -> Bool {
        guard visibility != source.visibility(of: id) else { return true }
        return await tools.changeSettings(of: source, ["layout": source.settings["layout"].object.map(JSON.object)?.merging([id: .string(visibility.rawValue)]) ?? [id: .string(visibility.rawValue)]]) != nil
    }

    private func create() async -> Bool {
        let id = UUID().uuidString.lowercased()
        // The button itself comes first, and what it does after the property is there.
        var button: Automation?
        if type == .button {
            button = await automations.add(pageId: nil, sourceId: source.id, name: saidName, trigger: .button, actions: [])
            if button == nil { return false }
        }
        let config = button.map { saidConfig.merging(["automationId": .string($0.id)]) } ?? saidConfig
        var made: [String: JSON] = ["id": .string(id), "name": .string(saidName), "type": .string(type.rawValue), "config": config]
        if type.hasOptions { made["options"] = .array(drafts.new) }
        if type == .relation, let saidMirror { made["mirror"] = ["name": .string(saidMirror)] }
        guard let changed = await tools.changeSource({ try await tools.hub.addProperty(to: source.id, .object(made)) }) else { return false }
        if let view = viewId.flatMap({ store.views[$0] }), !view.look.properties.isEmpty {
            tools.changeLook(of: view) { look in look.properties = source.arranged(in: view).map(\.shown) + [ShownProperty(propertyId: id, isVisible: true)] }
        }
        let isDone = await setVisibility(changed, id)
        if isDone, let button { open(button) }
        return isDone
    }

    private func change(_ property: MemoProperty) async -> Bool {
        if hasOtherType, await tools.changeSource({ try await tools.hub.changeType(of: property.id, to: type) }) == nil { return false }
        // Before the default, which can be one of them.
        for step in hasDrafts ? drafts.steps(from: property.options) : [] {
            let changed = await tools.changeSource {
                switch step {
                case .remove(let id): try await tools.hub.removeOption(id)
                case .change(let id, let changes): try await tools.hub.changeOption(id, changes)
                case .add(let option): try await tools.hub.addOption(to: property.id, option)
                }
            }
            if changed == nil { return false }
        }
        var changes: [String: JSON] = [:]
        if saidName != property.name { changes["name"] = .string(saidName) }
        if saidConfig != firstConfig.withoutNulls { changes["config"] = saidConfig }
        if (otherSide == nil) != (saidMirror == nil) { changes["mirror"] = saidMirror.map { ["name": .string($0)] } ?? .null }
        if !changes.isEmpty, await tools.changeSource({ try await tools.hub.changeProperty(property.id, changes) }) == nil { return false }
        if let otherSide, let saidMirror, saidMirror != otherSide.name,
            await tools.changeSource({ try await tools.hub.changeProperty(otherSide.id, ["name": .string(saidMirror)]) }) == nil
        { return false }
        return await setVisibility(store.sources[source.id] ?? source, property.id)
    }
}

// MARK: - Options

/// The options of a property as rows that can be named, colored, moved and removed.
private struct OptionListForm: View {
    @Binding var drafts: [OptionDraft]
    /// Whether the options say how far something has come.
    let hasGroups: Bool
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        FormField(words("database.options")) {
            VStack(spacing: 0) {
                SortableRows(items: drafts) { words("database.drag", ["name": .text(name(of: $0))]) } onMove: { drafts = drafts.placing($0, at: $1) } content: { draft in
                    row(draft)
                }
                FormLine(words("database.optionAdd"), .plus) { drafts = drafts.adding(hasGroups ? .todo : nil) }
            }
            .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        }
    }

    private func name(of draft: OptionDraft) -> String { draft.said.isEmpty ? words("database.optionNameless") : draft.said }

    private func change(_ draft: OptionDraft, _ change: (inout OptionDraft) -> Void) {
        if let index = drafts.firstIndex(where: { $0.id == draft.id }) { change(&drafts[index]) }
    }

    private func row(_ draft: OptionDraft) -> some View {
        let label: [String: WordValue] = ["name": .text(name(of: draft))]
        let isTwice = drafts.firstIndex { $0.id == draft.id }.map(drafts.hasEarlierNamesake) ?? false
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                ColorBox(label: words("database.optionColor", label), value: draft.color ?? .gray, width: 88) { color in change(draft) { $0.color = color } }
                TextBox(label: words("database.optionName"), text: Binding(get: { draft.name }, set: { name in change(draft) { $0.name = String(name.prefix(100)) } }))
                if hasGroups {
                    OptionBox(label: words("database.optionGroup", label), options: StatusGroup.allCases.map { ($0, texts.group($0)) }, value: draft.group ?? .todo, width: 88) { group in
                        change(draft) { $0.group = group }
                    }
                }
                IconButton(words("database.optionRemove", label), .x, size: .sm) { drafts.removeAll { $0.id == draft.id } }
            }
            if isTwice { Text(verbatim: words(draft.isNew ? "database.optionTwice" : "database.optionMerge")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }
        }
        .padding(.trailing, 4)
        .padding(.vertical, 4)
    }
}

/// A value that is the same every time, in the way that goes with the type of its property.
struct FixedValueField: View {
    let type: PropertyType
    var options: [(id: String, name: String, color: OptionColor?)] = []
    let value: RowValue?
    let label: String
    /// Offers to give nothing, for a value that need not be there.
    var noneLabel: String?
    let onChange: (RowValue?) -> Void
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        switch type {
        case .select, .status:
            OptionBox(label: label, options: (noneLabel.map { [("", $0)] } ?? []) + options.map { ($0.id, $0.name) }, value: value?.optionIds.first ?? "", none: "") { id in
                onChange(id.isEmpty ? nil : type == .status ? .status(id) : .select(id))
            }
        case .multiSelect:
            let chosen = value?.optionIds ?? []
            if options.isEmpty {
                Text(verbatim: words("database.optionNone")).text(.xxs).foregroundStyle(.mutedInk)
            } else {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(options, id: \.id) { option in
                        ChoiceBadge(text: option.name, isChosen: chosen.contains(option.id), color: option.color ?? .gray) {
                            onChange(.multiSelect(chosen.contains(option.id) ? chosen.filter { $0 != option.id } : chosen + [option.id]))
                        }
                    }
                }
            }
        case .checkbox:
            OptionBox(label: label, options: [(true, texts.checked(true)), (false, texts.checked(false))], value: value?.isChecked ?? false) { onChange(.checkbox($0)) }
        case .number: NumberBox(label: label, value: value?.number) { onChange($0.map(RowValue.number)) }
        case .date:
            HStack(spacing: 4) {
                DayBox(label: noneLabel ?? label, day: value?.date.map { MemoDate.day(of: $0.from) }) { onChange(.date(MemoDate(from: $0))) }
                if let noneLabel, value != nil { IconButton(noneLabel, .x, size: .sm) { onChange(nil) } }
            }
        case .person:
            let ids = value?.people ?? []
            FlowLayout(spacing: 6, lineSpacing: 6) {
                ForEach(texts.people(with: ids), id: \.self) { id in
                    ChoiceBadge(text: texts.person(id), isChosen: ids.contains(id)) { onChange(.person(ids.contains(id) ? ids.filter { $0 != id } : ids + [id])) }
                }
            }
        default:
            TextBox(
                label: label,
                text: Binding(
                    get: { value?.text ?? "" },
                    set: { text in
                        switch type {
                        case .url: onChange(.url(text))
                        case .email: onChange(.email(text))
                        case .phone: onChange(.phone(text))
                        default: onChange(.text(text))
                        }
                    }))
        }
    }
}

// MARK: - What a type asks for

/// How a property writes its numbers.
private struct NumberFormatFields: View {
    private static let units = ["plain", "with_commas", "percent", "won", "dollar", "euro", "yen", "yuan", "pound"]
    private static let shapes = ["number", "bar", "ring"]
    private static let fullByDefault = 100.0

    @Binding var config: JSON
    @Environment(\.words) private var words

    private func set(_ name: String, _ value: JSON) {
        let format: JSON = config["number"].object == nil ? ["unit": "plain", "shape": "number"] : config["number"]
        config["number"] = format.merging([name: value]).withoutNulls
    }

    var body: some View {
        let format = config["number"]
        let shape = format["shape"].string ?? "number"
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)], alignment: .leading, spacing: 12) {
            FormField(words("database.numberUnit")) {
                OptionBox(label: words("database.numberUnit"), options: Self.units.map { ($0, words("database.unit.\($0)")) }, value: format["unit"].string ?? "plain") { set("unit", .string($0)) }
            }
            FormField(words("database.numberDecimals")) {
                OptionBox(
                    label: words("database.numberDecimals"),
                    options: [(nil, words("database.numberDecimalsAuto"))] + (0...4).map { (Optional($0), words("database.numberDecimalsCount", ["count": .count($0)])) }, value: format["decimals"].int
                ) { set("decimals", .optional($0)) }
            }
            FormField(words("database.numberShape")) {
                OptionBox(label: words("database.numberShape"), options: Self.shapes.map { ($0, words("database.shape.\($0)")) }, value: shape) { set("shape", .string($0)) }
            }
            if shape != "number" {
                FormField(words("database.numberFull")) {
                    NumberBox(label: words("database.numberFull"), value: format["full"].number ?? Self.fullByDefault) { set("full", .number(max(0, $0 ?? 0))) }
                }
            }
        }
    }
}

/// How a property writes its dates.
private struct DateFormatFields: View {
    private static let days = ["full", "short", "year_month_day", "month_day_year", "day_month_year", "relative"]
    private static let times = ["twelve_hours", "twenty_four_hours", "hidden"]

    @Binding var config: JSON
    @Environment(\.words) private var words

    private func set(_ name: String, _ value: String) {
        let format: JSON = config["date"].object == nil ? ["day": "full", "time": "twelve_hours"] : config["date"]
        config["date"] = format.merging([name: .string(value)])
    }

    var body: some View {
        let format = config["date"]
        HStack(alignment: .top, spacing: 12) {
            FormField(words("database.dateDay")) {
                OptionBox(label: words("database.dateDay"), options: Self.days.map { ($0, words("database.dayFormat.\($0)")) }, value: format["day"].string ?? "full") { set("day", $0) }
            }
            FormField(words("database.dateTime")) {
                OptionBox(label: words("database.dateTime"), options: Self.times.map { ($0, words("database.timeFormat.\($0)")) }, value: format["time"].string ?? "twelve_hours") { set("time", $0) }
            }
        }
    }
}

/// Where a relation leads, how many rows it takes, and whether the other side shows it.
private struct RelationFields: View {
    let source: MemoSource
    /// `nil` for a new relation, which alone can still say where it leads.
    let property: MemoProperty?
    @Binding var config: JSON
    @Binding var mirrorName: String?
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let targets = store.pages.values.filter { $0.isDatabase && $0.trashedAt == nil }.sorted { $0.position < $1.position }.flatMap { store.sources.list(of: $0.id) }
        let targetId = config["relation"]["sourceId"].string ?? ""
        let isMirror = property?.mirrorOf != nil
        FormField(words("database.relationTarget"), hint: property == nil ? nil : words(isMirror ? "database.relationIsMirror" : "database.relationStays")) {
            OptionBox(
                label: words("database.relationTarget"), options: (targetId.isEmpty ? [("", words("database.relationChoose"))] : []) + targets.map { ($0.id, texts.name(of: $0)) }, value: targetId, none: ""
            ) { id in if !id.isEmpty { config["relation"] = ["sourceId": .string(id)] } }
            .disabled(property != nil)
            .opacity(property == nil ? 1 : 0.5)
        }
        SwitchField(words("database.relationSingle"), isOn: config["isSingle"].bool == true) { config["isSingle"] = $0 ? true : .null }
        if !isMirror, !targetId.isEmpty {
            SwitchField(words("database.relationMirror"), hint: words("database.relationMirrorHint"), isOn: mirrorName != nil) { isOn in
                mirrorName = isOn ? words(targetId == source.id ? "database.relationBack" : "database.relationFrom", ["name": .text(texts.name(of: source))]) : nil
            }
        }
        if let name = mirrorName {
            FormField(words("database.relationMirrorName")) { TextBox(label: words("database.relationMirrorName"), text: Binding(get: { name }, set: { mirrorName = $0 })) }
        }
    }
}

/// What of the rows behind a relation a rollup puts together, and how.
private struct RollupFields: View {
    private static let shown = ["show_original", "show_unique"]

    let source: MemoSource
    let property: MemoProperty?
    @Binding var config: JSON
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    private var relations: [MemoProperty] { source.shownProperties.filter { $0.type == .relation } }

    private func target(of relationId: String?) -> MemoSource? {
        relations.first { $0.id == relationId }?.config["relation"]["sourceId"].string.flatMap { store.sources[$0] }
    }

    private func functions(for propertyId: String?, in target: MemoSource?) -> [String] {
        guard let target, let chosen = target.property(propertyId) else { return Self.shown }
        let seen = tools.memo.session.seen.reader(for: target.id).see(target).property(chosen.id)
        let calculations = chosen.type == .formula ? CalculationFunction.allCases : CalculationFunction.list(for: seen?.madeBy == nil ? seen?.type : seen?.type)
        return Self.shown + calculations.filter { $0 != .countPerGroup && $0 != .percentPerGroup }.map(\.rawValue)
    }

    private func save(_ relationId: String, _ propertyId: String, _ function: String, _ target: MemoSource?) {
        let known = functions(for: propertyId, in: target).contains(function)
        config["rollup"] = ["relationId": .string(relationId), "propertyId": .string(propertyId), "function": .string(known ? function : Self.shown[0])]
    }

    var body: some View {
        let relations = relations
        if relations.isEmpty {
            Text(verbatim: words("database.rollupNeedsRelation")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        } else {
            let relationId = config["rollup"]["relationId"].string ?? ""
            let target = target(of: relationId)
            FormField(words("database.rollupRelation")) {
                OptionBox(
                    label: words("database.rollupRelation"), options: (relationId.isEmpty ? [("", words("database.rollupRelationChoose"))] : []) + relations.map { ($0.id, $0.name) },
                    value: relationId, none: ""
                ) { id in
                    let next = self.target(of: id)
                    if let title = next?.shownProperties.first(where: { $0.type == .title }) { config = ["rollup": ["relationId": .string(id), "propertyId": .string(title.id), "function": "show_original"]] }
                }
            }
            if let target, let propertyId = config["rollup"]["propertyId"].string {
                let function = config["rollup"]["function"].string ?? Self.shown[0]
                HStack(alignment: .top, spacing: 12) {
                    FormField(words("database.rollupProperty")) {
                        OptionBox(label: words("database.rollupProperty"), options: target.shownProperties.filter { $0.id != property?.id }.map { ($0.id, $0.name) }, value: propertyId) {
                            save(relationId, $0, function, target)
                        }
                    }
                    FormField(words("database.rollupFunction")) {
                        OptionBox(label: words("database.rollupFunction"), options: functions(for: propertyId, in: target).map { ($0, words("database.calculation.\($0)")) }, value: function) {
                            save(relationId, propertyId, $0, target)
                        }
                    }
                }
                if function == "earliest" || function == "latest" { DateFormatFields(config: $config) } else if !Self.shown.contains(function) { NumberFormatFields(config: $config) }
            }
        }
    }
}

/// Writes a formula with the names of the properties. While the user pauses, the hub says what is wrong with it and what it comes to.
struct FormulaField: View {
    private static let maxLength = 10_000
    private static let maxRows = 50

    private struct Asked: Hashable {
        var expression: String
        var rowId: String?
    }

    let source: MemoSource
    /// The formula itself, which it cannot read.
    let propertyId: String?
    @Binding var expression: String
    @State private var selection: TextSelection?
    @State private var chosenRowId: String?
    @State private var check: FormulaCheck?
    @State private var hasFailed = false
    @FocusState private var isFocused: Bool
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    private var trimmed: String { expression.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Where the caret is, in the units of the formula.
    private var caret: Int {
        guard case .selection(let range)? = selection?.indices, range.upperBound <= expression.endIndex else { return expression.utf16.count }
        return range.upperBound.utf16Offset(in: expression)
    }

    var body: some View {
        let rows = Array(store.pages.rows(of: source.id).prefix(Self.maxRows))
        let row = rows.first { $0.id == chosenRowId } ?? rows.first
        VStack(alignment: .leading, spacing: 12) {
            FormField(words("database.propertyType.formula")) {
                TextField("", text: $expression, selection: $selection, axis: .vertical)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                    #endif
                    .text(.xs, .regular, .mono, lineHeight: 20)
                    .foregroundStyle(.ink)
                    .lineLimit(4...9)
                    .focused($isFocused)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(hasError ? Tone.destructive : isFocused ? .ring : .field) }
                    .accessibilityLabel(words("database.propertyType.formula"))
                    .onChange(of: expression) { if expression.count > Self.maxLength { expression = String(expression.prefix(Self.maxLength)) } }
                Text(verbatim: describe(row)).text(.xxs, lineHeight: 16).foregroundStyle(hasError ? Tone.destructive : .mutedInk)
            }
            if let row {
                FormField(words("database.formulaRow")) { OptionBox(label: words("database.formulaRow"), options: rows.map { ($0.id, words.name(of: $0)) }, value: row.id) { chosenRowId = $0 } }
            }
            pieces
        }
        .task(id: Asked(expression: trimmed, rowId: row?.id)) {
            guard !trimmed.isEmpty else { return check = nil }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            do { (check, hasFailed) = (try await tools.hub.checkFormula(trimmed, in: source.id, for: row?.id), false) } catch is CancellationError {} catch { hasFailed = !Task.isCancelled }
        }
    }

    private var hasError: Bool { !trimmed.isEmpty && check?.error != nil }

    private func describe(_ row: MemoPage?) -> String {
        if trimmed.isEmpty { return words("database.formulaHint") }
        if hasFailed { return words("database.needsConnection") }
        guard let check else { return words("database.formulaChecking") }
        if let error = check.error { return words("database.formulaError", ["place": .count(error.position + 1), "message": .text(error.message)]) }
        let kind = check.type.map { words("database.madeType.\($0)") } ?? ""
        guard row != nil, let made = MadeValue(check.value) else { return words("database.formulaResultEmpty", ["kind": .text(kind)]) }
        return words("database.formulaResult", ["kind": .text(kind), "value": .text(texts.made(made, [:]))])
    }

    private func insert(_ piece: String, replacesWord: Bool) {
        let next = FormulaText.insert(piece, into: expression, at: caret, replacesWord: replacesWord)
        expression = next.expression
        selection = TextSelection(insertionPoint: String.Index(utf16Offset: next.caret, in: next.expression))
        isFocused = true
    }

    /// The properties and the functions to press. What the user is writing narrows them down.
    private var pieces: some View {
        let properties = source.shownProperties.filter { $0.id != propertyId }
        let word = FormulaText.word(before: caret, in: expression).lowercased()
        let fits = { (name: String) in name.lowercased().contains(word) }
        let isSearching = !word.isEmpty && (properties.contains { fits($0.name) } || FormulaText.functions.contains { $0.names.contains(where: fits) })
        return BoundedScroll(208) {
            VStack(alignment: .leading, spacing: 12) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(properties.filter { !isSearching || fits($0.name) }) { property in
                        piece(property.name, icon: property.icon) { insert(FormulaText.call(property.name), replacesWord: isSearching) }
                    }
                }
                ForEach(FormulaText.functions, id: \.group) { group in
                    let names = group.names.filter { !isSearching || fits($0) }
                    if !names.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: words("database.formulaGroup.\(group.group)")).text(.xxs).foregroundStyle(.mutedInk)
                            FlowLayout(spacing: 6, lineSpacing: 6) { ForEach(names, id: \.self) { name in piece(name, icon: nil) { insert("\(name)()", replacesWord: isSearching) } } }
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(.muted.faded(0.35))
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    private func piece(_ name: String, icon: IconName?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: 6) {
                    if let icon { Icon(icon, size: 12).foregroundStyle(.mutedInk) }
                    Text(verbatim: name).text(.xxs, .regular, icon == nil ? .mono : .sans).lineLimit(1).foregroundStyle(.ink)
                }
                .padding(.horizontal, 8)
                .frame(height: Platform.isTouched ? 36 : 28)
                .background(isHovered ? Tone.muted : .background)
                .overlay { Rectangle().strokeBorder(.border) }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }
}
