import MemoKit
import SwiftUI

/// Words the conditions of a database, such as "Status: Done".
struct RuleWords {
    let texts: ValueText
    private var words: Words { texts.words }

    private static let keys = [
        "contains": "contains", "not_contains": "notContains", "is": "is", "is_not": "isNot", "starts_with": "startsWith", "ends_with": "endsWith",
        "empty": "empty", "not_empty": "notEmpty", "=": "equals", "!=": "notEquals", ">": "more", "<": "less", ">=": "atLeast", "<=": "atMost",
        "any_of": "anyOf", "all_of": "allOf", "none_of": "noneOf", "group_any_of": "groupAnyOf", "group_none_of": "groupNoneOf", "before": "before",
        "after": "after", "on_or_before": "until", "on_or_after": "since", "between": "between", "within": "within",
    ]

    func name(ofOperator operation: String) -> String { words("database.operator.\(Self.keys[operation] ?? operation)") }

    func label(of span: DateSpan) -> String {
        switch span {
        case .this(let unit): words("database.spanThis", ["unit": .text(unit.rawValue)])
        case .last(let count, let unit): words("database.spanLast", ["count": .count(count), "unit": .text(unit.rawValue)])
        case .next(let count, let unit): words("database.spanNext", ["count": .count(count), "unit": .text(unit.rawValue)])
        }
    }

    private func value(_ rule: RowRule, _ property: MemoProperty) -> String {
        let list = rule.value.strings ?? []
        func day(_ moment: String) -> String { Moment.brief(day: MemoDate.day(of: moment)) }
        switch property.valueKind(of: rule.operation) {
        case .none: return ""
        case .people: return list.map(texts.person).joined(separator: ", ")
        case .flag: return texts.checked(rule.value.bool == true)
        case .options: return property.options.filter { list.contains($0.id) }.map(\.name).joined(separator: ", ")
        case .rows: return list.map(texts.page).joined(separator: ", ")
        case .groups: return StatusGroup.allCases.filter { list.contains($0.rawValue) }.map(texts.group).joined(separator: ", ")
        case .day: return rule.value.string.map(day) ?? ""
        case .days: return list.map(day).joined(separator: " – ")
        case .span: return DateSpan(rule.value).map(label) ?? ""
        case .number: return rule.value.number.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...10))) } ?? ""
        case .text: return rule.value.string ?? ""
        }
    }

    func label(of condition: JSON, _ properties: [MemoProperty]) -> String {
        if let rule = RowRule(condition) {
            guard let property = properties.first(where: { $0.id == rule.propertyId }), property.ruleOperators.contains(rule.operation) else { return words("conditionUnknown") }
            return words("database.rule.\(Self.keys[rule.operation] ?? rule.operation)", ["name": .text(property.name), "value": .text(value(rule, property))])
        }
        if let known = MemoCondition(condition) { return words.label(of: known) }
        guard condition["conditions"].array != nil, let group: MemoFilter = condition.read() else { return words("conditionUnknown") }
        return group.conditions.map { label(of: $0, properties) }.joined(separator: words(group.match == .any ? "database.ruleOr" : "database.ruleAnd"))
    }
}

/// Conditions for the rows of a database, with groups of them inside. The caller decides what to do with those that are not finished yet.
struct RowFilterEditor: View {
    let filter: MemoFilter
    let properties: [MemoProperty]
    var depth = 1
    let onChange: (MemoFilter) -> Void
    @Environment(\.words) private var words

    var body: some View {
        let choices = properties.filter { !$0.ruleOperators.isEmpty }
        VStack(alignment: .leading, spacing: 0) {
            if filter.conditions.count > 1 {
                Segments(
                    label: words("conditionMatch"), options: [(.all, .text(words("conditionMatchAll"))), (.any, .text(words("conditionMatchAny")))], value: filter.match
                ) { onChange(MemoFilter(match: $0, conditions: filter.conditions)) }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                Hairline()
            }
            ForEach(filter.conditions.indices, id: \.self) { index in
                RuleRow(condition: filter.conditions[index], properties: choices, all: properties, depth: depth) { next in
                    onChange(MemoFilter(match: filter.match, conditions: filter.conditions.replacing(index, next)))
                } onRemove: {
                    onChange(MemoFilter(match: filter.match, conditions: filter.conditions.removing(index)))
                }
                Hairline()
            }
            HStack(spacing: 4) {
                BoxMenu(alignsEnd: false) {
                    BoundedScroll(360) { MenuRows(actions: choices.map { property in MenuAction(property.id, property.name, property.icon) { add(property.newRule().raw) } }) }
                } label: { isOpen in
                    AddLabel(text: words("conditionAdd"), icon: .plus, isOpen: isOpen)
                }
                if depth < MemoFilter.maxDepth { BoxButton(words("database.ruleGroupAdd"), icon: .listPlus, look: .ghost, size: .sm) { add(MemoFilter(match: .any, conditions: []).json) } }
            }
            .padding(.horizontal, 6)
            .frame(minHeight: depth > 1 ? 32 : 36)
        }
    }

    private func add(_ condition: JSON) { onChange(MemoFilter(match: filter.match, conditions: filter.conditions + [condition])) }
}

/// The face of a button that opens a list of what can be added.
struct AddLabel: View {
    let text: String
    let icon: IconName
    let isOpen: Bool

    var body: some View {
        Hovering { isHovered in
            ButtonLabel(text: text, icon: icon).text(.xs, .medium).foregroundStyle(.ink).padding(.horizontal, 10).frame(height: 28)
                .background(isHovered || isOpen ? Tone.muted.faded(0.6) : .clear).contentShape(.rect)
        }
    }
}

private struct RuleRow: View {
    let condition: JSON
    let properties: [MemoProperty]
    let all: [MemoProperty]
    let depth: Int
    let onChange: (JSON) -> Void
    let onRemove: () -> Void
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        let rule = RowRule(condition)
        let property = rule.flatMap { rule in properties.first { $0.id == rule.propertyId } }
        let group: MemoFilter? = rule == nil && MemoCondition(condition) == nil && condition["conditions"].array != nil ? condition.read() : nil
        if let group, depth < MemoFilter.maxDepth {
            HStack(alignment: .top, spacing: 4) {
                AnyView(RowFilterEditor(filter: group, properties: all, depth: depth + 1) { onChange($0.json) }).overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                remove
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    if let rule, let property {
                        OptionBox(label: words("database.ruleProperty"), options: properties.map { ($0.id, $0.name) }, value: property.id) { id in
                            if let next = properties.first(where: { $0.id == id }) { onChange(next.newRule().raw) }
                        }
                        OptionBox(
                            label: words("database.ruleOperator"), options: property.ruleOperators.map { ($0, RuleWords(texts: texts).name(ofOperator: $0)) }, value: rule.operation
                        ) { onChange(property.changing(rule, to: $0).raw) }
                    } else {
                        Text(verbatim: RuleWords(texts: texts).label(of: condition, all)).text(.xs).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    remove
                }
                if let rule, let property, property.valueKind(of: rule.operation) != .none {
                    RuleValueField(rule: rule, property: property) { value in
                        var next = rule
                        next.value = value
                        onChange(next.raw)
                    }
                }
            }
            .padding(.leading, 12)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
    }

    private var remove: some View { IconButton(words("conditionRemove"), .x, size: .sm, action: onRemove) }
}

/// What a property is compared with, in the way that goes with its type.
private struct RuleValueField: View {
    let rule: RowRule
    let property: MemoProperty
    let onChange: (JSON) -> Void
    @State private var text: String?
    @Texts private var texts
    @Environment(\.words) private var words

    var body: some View {
        let label = words("database.ruleValue", ["name": .text(property.name)])
        let list = rule.value.strings ?? []
        switch property.valueKind(of: rule.operation) {
        case .none: EmptyView()
        case .people:
            let ids = [MemoPage.me] + texts.people(with: list).filter { $0 != MemoPage.me && $0 != texts.userId }
            chips(label, ids.map { ($0, texts.person($0), nil) }, list)
        case .options: chips(label, property.options.map { ($0.id, $0.name, $0.color ?? .gray) }, list)
        case .groups: chips(label, StatusGroup.allCases.map { ($0.rawValue, texts.group($0), nil) }, list)
        case .text: TextBox(label: label, text: Binding(get: { rule.value.string ?? "" }, set: { onChange(.string($0)) }))
        case .number:
            TextBox(
                label: label,
                text: Binding(
                    get: { text ?? rule.value.number.map { $0.formatted(.number.grouping(.never).precision(.fractionLength(0...10))) } ?? "" },
                    set: {
                        text = $0
                        onChange(Double($0.trimmingCharacters(in: .whitespaces)).map(JSON.number) ?? .null)
                    }))
        case .flag:
            OptionBox(label: label, options: [(true, words("database.checked")), (false, words("database.unchecked"))], value: rule.value.bool ?? false) { onChange(.bool($0)) }
        case .rows:
            RelationPicker(property: several, chosenIds: list) { onChange(.array($0.map(JSON.string))) }.frame(maxWidth: .infinity).overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        case .day: DayBox(label: label, day: rule.value.string.map(MemoDate.day)) { onChange(.string($0)) }
        case .days:
            let (from, to) = (list.first.map(MemoDate.day), list.dropFirst().first.map(MemoDate.day))
            HStack(spacing: 8) {
                DayBox(label: words("database.dateStart"), day: from) { onChange([.string($0), .string(to ?? $0)]) }
                DayBox(label: words("database.dateEnd"), day: to) { onChange([.string(from ?? $0), .string($0)]) }
            }
        case .span:
            let chosen = DateSpan(rule.value)
            let presets = (chosen.map { DateSpan.rowPresets.contains($0) ? [] : [$0] } ?? []) + DateSpan.rowPresets
            OptionBox(label: label, options: presets.map { (Optional($0), RuleWords(texts: texts).label(of: $0)) }, value: chosen) { if let span = $0 { onChange(span.json) } }
        }
    }

    /// Several rows can be looked for, also where a row leads to only one.
    private var several: MemoProperty {
        var next = property
        next.raw["config"] = next.config.merging(["isSingle": .null])
        return next
    }

    @ViewBuilder private func chips(_ label: String, _ choices: [(id: String, name: String, color: OptionColor?)], _ chosen: [String]) -> some View {
        if choices.isEmpty {
            Text(verbatim: words("database.optionNone")).text(.xxs).foregroundStyle(.mutedInk)
        } else {
            BoundedScroll(96) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(choices, id: \.id) { choice in
                        ChoiceBadge(text: choice.name, isChosen: chosen.contains(choice.id), color: choice.color) {
                            onChange(.array((chosen.contains(choice.id) ? chosen.filter { $0 != choice.id } : chosen + [choice.id]).map(JSON.string)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
        }
    }
}
