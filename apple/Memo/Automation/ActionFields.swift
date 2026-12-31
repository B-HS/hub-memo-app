import MemoKit
import SwiftUI

/// What an action needs to know.
struct ActionFields: View {
    let action: AutomationAction
    let kind: AutomationKind
    /// Whose rows it is about, for a button or an automation of a database.
    let rowSource: MemoSource?
    let onChange: (AutomationAction) -> Void
    @Texts private var texts
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.people) private var people
    @Environment(\.words) private var words

    private static let (maxTitle, maxText, maxAddress, maxMarkdown) = (500, 2000, 2048, 20_000)

    private func change(_ change: (inout AutomationAction) -> Void) {
        var next = action
        change(&next)
        onChange(next)
    }

    private func bind(_ path: WritableKeyPath<AutomationAction, String>, _ maxLength: Int) -> Binding<String> {
        Binding(get: { action[keyPath: path] }, set: { text in change { $0[keyPath: path] = String(text.prefix(maxLength)) } })
    }

    private var textHint: String { words(kind.trigger == .time ? "automation.textHintTime" : "automation.textHint") }

    var body: some View {
        switch action.kind {
        case .setValues:
            line("rowTitle", hint: words("automation.rowTitleKept"), bind(\.title, Self.maxTitle))
            if let rowSource { values(of: rowSource) }
        case .addRow:
            sourceField
            line("rowTitle", hint: textHint, bind(\.title, Self.maxTitle))
            if let source = store.sources[action.sourceId] { values(of: source) }
        case .editRows:
            sourceField
            if let source = store.sources[action.sourceId] {
                FormField(words("automation.whichRows"), hint: words("automation.whichRowsHint")) {
                    RowFilterEditor(filter: action.filter, properties: source.shownProperties) { filter in change { $0.filter = filter } }
                        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                }
                values(of: source)
            }
        case .addPage:
            let folders = store.pages.folderChoices(words).filter { store.pages[$0.value]?.isEditable == true }
            FormField(words("automation.folder")) {
                OptionBox(
                    label: words("automation.folder"), options: [("", words("automation.folderDefault"))] + folders, value: action.parentId ?? "", none: ""
                ) { id in change { $0.parentId = id.isEmpty ? nil : id } }
            }
            line("pageTitle", hint: textHint, bind(\.title, Self.maxTitle))
            area("pageText")
        case .notify:
            FormField(words("automation.to")) { BadgeChoices(choices: addressees, chosen: action.addressees) { chosen in change { $0.addressees = chosen } } }
            line("notifyText", hint: textHint, bind(\.text, Self.maxText))
        case .webhook:
            let webhooks = session.webhooks.all
            FormField(words("automation.webhook"), hint: webhooks?.isEmpty == true ? words("automation.webhookNone") : nil) {
                OptionBox(
                    label: words("automation.webhook"),
                    options: (webhooks?.contains { $0.id == action.webhookId } == true ? [] : [("", words("automation.webhookChoose"))]) + (webhooks ?? []).map { ($0.id, $0.name) },
                    value: webhooks?.contains { $0.id == action.webhookId } == true ? action.webhookId : "", none: ""
                ) { id in change { $0.webhookId = id } }
                .disabled(webhooks?.isEmpty ?? true)
            }
            .task { try? await session.webhooks.read() }
        case .confirm: line("question", hint: words("automation.questionHint"), bind(\.text, Self.maxText))
        case .open:
            let address = action.address.trimmingCharacters(in: .whitespacesAndNewlines)
            let isWrong = !address.isEmpty && BodyLink.read(address) == nil
            FormField(words("automation.address"), hint: words("automation.addressHint"), error: isWrong ? words("automation.addressWrong") : nil) {
                TextBox(label: words("automation.address"), text: bind(\.address, Self.maxAddress), placeholder: "https://", hasError: isWrong)
            }
        case .insert:
            area("insertText")
            FormField(words("automation.insertPlace")) {
                OptionBox(
                    label: words("automation.insertPlace"), options: AutomationAction.Place.allCases.map { ($0, words("automation.place.\($0.rawValue)")) }, value: action.place
                ) { place in change { $0.place = place } }
            }
        case .archive: Text(verbatim: words("automation.archiveHint")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        }
    }

    private func line(_ key: String, hint: String, _ text: Binding<String>) -> some View {
        FormField(words("automation.\(key)"), hint: hint) { TextBox(label: words("automation.\(key)"), text: text) }
    }

    private func area(_ key: String) -> some View {
        FormField(words("automation.\(key)"), hint: words("automation.markdownHint")) {
            TextArea(label: words("automation.\(key)"), text: bind(\.markdown, Self.maxMarkdown), lines: 3)
        }
    }

    private func values(of source: MemoSource) -> some View {
        GivenValues(source: source, values: action.values, kind: kind, rowSource: rowSource) { values in change { $0.values = values } }
    }

    /// Which rows an action makes or changes. Another source has other properties, so what the first one got is gone.
    private var sourceField: some View {
        let sources = store.pages.values.filter { $0.isDatabase && $0.isListed && $0.takesPages }.sorted { $0.position < $1.position }.flatMap { store.sources.list(of: $0.id) }
        let isKnown = sources.contains { $0.id == action.sourceId }
        return FormField(words("automation.source"), error: sources.isEmpty ? words("automation.sourceNone") : nil) {
            OptionBox(
                label: words("automation.source"), options: (isKnown ? [] : [("", words("automation.sourceChoose"))]) + sources.map { ($0.id, texts.name(of: $0)) },
                value: isKnown ? action.sourceId : "", none: ""
            ) { id in
                guard id != action.sourceId, !id.isEmpty else { return }
                change {
                    $0.sourceId = id
                    $0.values = [:]
                    if $0.kind == .editRows { $0.filter = MemoFilter() }
                }
            }
        }
    }

    private var addressees: [(value: Addressee, name: String)] {
        let askable = kind.hasRow ? rowSource?.shownProperties.filter { $0.type == .person || $0.type == .createdBy } ?? [] : []
        return [(.owner, words("automation.toOwner"))] + (kind.trigger == .time ? [] : [(.actor, words(kind.trigger == .button ? "automation.toPresser" : "automation.toEditor"))])
            + askable.map { (.property($0.id), words("automation.toProperty", ["name": .text($0.name)])) } + people.map { (.user($0.id), $0.name) }
    }
}

extension PageMap {
    /// Every folder with the way to it as its name.
    func folderChoices(_ words: Words) -> [(value: String, name: String)] {
        listFolderRows(foldersByParent, isOpen: { _ in true }).map { row in (row.id, wayUp(from: row.id).reversed().map(words.name(of:)).joined(separator: " / ")) }
    }
}

/// The properties that get something, one below the other.
private struct GivenValues: View {
    /// Whose properties get something.
    let source: MemoSource
    let values: [String: GivenValue]
    let kind: AutomationKind
    /// What formulas read.
    let rowSource: MemoSource?
    let onChange: ([String: GivenValue]) -> Void
    @Environment(\.words) private var words

    private func change(_ id: String, _ given: GivenValue?) {
        var next = values
        next[id] = given
        onChange(next)
    }

    var body: some View {
        let properties = source.shownProperties.filter(\.isGiven)
        let free = properties.filter { values[$0.id] == nil }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(properties) { property in
                if let given = values[property.id] {
                    row(property, given)
                    Hairline()
                }
            }
            BoxMenu(alignsEnd: false) {
                BoundedScroll(320) { MenuRows(actions: free.map { property in MenuAction(property.id, property.name, property.icon) { change(property.id, property.given(.fixed)) } }) }
            } label: { isOpen in
                AddLabel(text: words("automation.givenAdd"), icon: .plus, isOpen: isOpen)
            }
            .disabled(free.isEmpty)
            .opacity(free.isEmpty ? 0.4 : 1)
        }
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    private func row(_ property: MemoProperty, _ given: GivenValue) -> some View {
        let name: [String: WordValue] = ["name": .text(property.name)]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Icon(property.icon, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: property.name).text(.xs).foregroundStyle(.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                OptionBox(label: words("automation.givenWay", name), options: property.ways(in: kind).map { ($0, words("automation.way.\($0.rawValue)")) }, value: given.way, width: 144) { way in
                    if way != given.way { change(property.id, property.given(way)) }
                }
                IconButton(words("automation.givenRemove", name), .x, size: .sm) { change(property.id, nil) }
            }
            switch given {
            case .fixed(let value): fixed(property, value)
            case .formula(let expression):
                if let rowSource {
                    FormulaField(source: rowSource, propertyId: nil, expression: Binding(get: { expression }, set: { change(property.id, .formula($0)) }))
                }
            case .empty, .taken: EmptyView()
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
    }

    @ViewBuilder private func fixed(_ property: MemoProperty, _ value: RowValue) -> some View {
        if property.type == .relation {
            RelationPicker(property: property, chosenIds: value.related) { change(property.id, .fixed(.relation($0))) }.frame(maxWidth: .infinity)
                .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        } else if let type = property.type {
            FixedValueField(type: type, options: property.options.map { ($0.id, $0.name, $0.color) }, value: value, label: property.name) { change(property.id, $0.map(GivenValue.fixed) ?? .empty) }
        }
    }
}
