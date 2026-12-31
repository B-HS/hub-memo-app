import MemoKit
import SwiftUI

/// Names a smart folder and says which memos are in it.
struct SmartFolderDialog: View {
    private struct Rule: Identifiable {
        let id = UUID()
        var json: JSON

        /// `nil` is a condition that the app does not know. It can only be taken away.
        var condition: MemoCondition? { MemoCondition(json) }
        var isComplete: Bool { condition?.isComplete ?? true }
    }

    private static let several = 2
    private static let maxTitle = 1000

    /// The folder to change, or `nil` for a new one.
    let folder: MemoPage?
    @State private var name: String
    @State private var match: FilterMatch
    @State private var rules: [Rule]
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(folder: MemoPage?, draft: SmartFolderDraft) {
        self.folder = folder
        _name = State(initialValue: draft.name)
        _match = State(initialValue: draft.filter.match)
        _rules = State(initialValue: draft.filter.conditions.map { Rule(json: $0) })
    }

    private var filter: MemoFilter { MemoFilter(match: match, conditions: rules.map(\.json)) }
    private var isComplete: Bool { !rules.isEmpty && rules.allSatisfy(\.isComplete) }
    private var title: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DialogFrame(words(folder == nil ? "smartFolderCreate" : "smartFolderEdit"), description: words("smartFolderDescription")) {
            BoundedScroll(440) {
                VStack(spacing: 0) {
                    FormField(words("smartFolderName")) { TextBox(label: words("smartFolderName"), text: $name, onSubmit: submit) }.padding(16)
                    Hairline()
                    if rules.count >= Self.several {
                        Segments(
                            label: words("conditionMatch"),
                            options: [(.all, .text(words("conditionMatchAll"))), (.any, .text(words("conditionMatchAny")))], value: match
                        ) { match = $0 }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        Hairline()
                    }
                    ForEach(rules) { rule in
                        ConditionRow(condition: rule.condition) { changed in
                            rules = rules.map { other in
                                guard other.id == rule.id else { return other }
                                var next = other
                                next.json = changed.json
                                return next
                            }
                        } onRemove: {
                            rules.removeAll { $0.id == rule.id }
                        }
                        Hairline()
                    }
                    HStack(spacing: 12) {
                        BoxButton(words("conditionAdd"), icon: .plus, look: .ghost, size: .sm) { rules.append(Rule(json: MemoCondition.new(.editedAt).json)) }
                        Spacer(minLength: 0)
                        if isComplete { matching }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 40)
                }
            }
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("smartFolderSubmit"), action: submit).disabled(!isComplete || title.isEmpty)
        }
        .onChange(of: name) { if name.count > Self.maxTitle { name = String(name.prefix(Self.maxTitle)) } }
    }

    @ViewBuilder private var matching: some View {
        let found = store.pages.list(filter, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn))
        if found.isCertain {
            HStack(spacing: 4) {
                Text(verbatim: words("smartFolderMatching")).text(.xxs).foregroundStyle(.mutedInk)
                CountText(found.pages.count)
            }
            .padding(.horizontal, 8)
        }
    }

    private func submit() {
        guard isComplete, !title.isEmpty else { return }
        dismiss()
        if let folder {
            commands.changeSmartFolder(folder, title, filter)
        } else {
            navigator.open(.list(.pages(.folder(commands.createSmartFolder(title, filter)))))
        }
    }
}

/// One condition of a smart folder: what it is about, and what must be true of that.
private struct ConditionRow: View {
    let condition: MemoCondition?
    let onChange: (MemoCondition) -> Void
    let onRemove: () -> Void
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                if let condition {
                    OptionBox(
                        label: words("conditionField"), options: ConditionField.allCases.map { ($0, words("condition.field.\($0.rawValue)")) },
                        value: condition.field, width: 128
                    ) { onChange(.new($0)) }
                    value(of: condition)
                } else {
                    Text(verbatim: words("conditionUnknown")).text(.xs).foregroundStyle(.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }
                IconButton(words("conditionRemove"), .x, size: .sm, action: onRemove)
            }
            if case .tag(let operation, let names)? = condition { tagChoice(operation, names) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    @ViewBuilder private func value(of condition: MemoCondition) -> some View {
        switch condition {
        case .tag(let operation, let names):
            OptionBox(
                label: words("conditionTagOperator"), options: TagOperator.allCases.map { ($0, words("condition.tagOperator.\($0.rawValue)")) }, value: operation
            ) { onChange(.tag($0, names)) }
        case .text(let text):
            TextBox(label: words("conditionText"), text: Binding(get: { text }, set: { onChange(.text($0)) }))
        default:
            OptionBox(label: words("conditionValue"), options: condition.choices.map { ($0, words.label(of: $0)) }, value: condition, onChange: onChange)
        }
    }

    @ViewBuilder private func tagChoice(_ operation: TagOperator, _ chosen: [String]) -> some View {
        let known = store.pages.tags.map(\.name)
        let names = chosen.filter { name in !known.contains { TagName.isSame($0, name) } } + known
        if names.isEmpty {
            Text(verbatim: words("conditionNoTags")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        } else {
            BoundedScroll(80) {
                FlowLayout(spacing: 6, lineSpacing: Platform.isTouched ? 12 : 6) {
                    ForEach(names, id: \.self) { name in
                        let isChosen = chosen.contains { TagName.isSame($0, name) }
                        ChoiceBadge(text: "#\(name)", isChosen: isChosen) {
                            onChange(.tag(operation, isChosen ? chosen.filter { !TagName.isSame($0, name) } : chosen + [name]))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("tags"))
        }
    }
}
