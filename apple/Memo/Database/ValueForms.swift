import MemoKit
import SwiftUI
import UniformTypeIdentifiers

extension MemoProperty {
    /// Whether the value is written as text.
    var isTextEdited: Bool { isWritten && [.title, .text, .number, .url, .email, .phone].contains(type) }

    /// Whether a press opens something to change the value with. A checkbox changes at once, and so does a person where nobody else sees the database.
    func hasEditor(among people: [MemoPerson]) -> Bool { hasEditor || type == .person && isWritten && !people.isEmpty }

    private var hasEditor: Bool {
        isTextEdited || isWritten && [.select, .multiSelect, .status, .date, .files, .relation, .place, .verification].contains(type)
    }
}

extension RowValue {
    /// As the user goes on writing it.
    var written: String { if case .number(let number) = self { number.plain } else { text } }
}

/// What a value is changed with, except for text, which is written in its place. It stands in a box, so it reads by itself what the row has now.
struct ValueForm: View {
    let rowId: String
    let property: MemoProperty
    /// What is typed first, when a letter has opened it.
    var initialText = ""
    let isLocked: Bool
    @DatabaseTools private var tools
    @Environment(\.dismissFloating) private var dismiss

    private var page: MemoPage? { tools.store.pages[rowId] }
    /// With the options that were made meanwhile.
    private var current: MemoProperty { page?.sourceId.flatMap { tools.store.sources[$0] }?.property(property.id) ?? property }
    private var value: RowValue? { page?.value(of: current) }

    var body: some View {
        switch property.type {
        case .select, .multiSelect, .status:
            OptionPicker(
                label: property.name, options: current.options, chosenIds: value?.optionIds ?? [], initialText: initialText, onToggle: choose,
                onCreate: isLocked ? nil : { name in Task { if let id = await tools.addOption(name, to: current) { choose(id) } } })
        case .relation:
            RelationPicker(property: property, chosenIds: value?.related ?? [], initialText: initialText, canCreate: true) { ids in
                save(ids.isEmpty ? nil : .relation(ids))
            } onDone: {
                dismiss()
            }
        case .person: PersonPicker(label: property.name, chosenIds: value?.people ?? [], initialText: initialText) { ids in save(ids.isEmpty ? nil : .person(ids)) }
        case .verification: VerificationForm(value: value, onChange: save)
        case .files: FileListForm(rowId: rowId, ids: value?.files ?? []) { ids in save(ids.isEmpty ? nil : .files(ids)) }
        case .place: RowPlaceForm(place: { if case .place(let place)? = value { place } else { nil } }(), onSave: save)
        default: DateForm(value: value?.date) { save($0.map(RowValue.date)) }
        }
    }

    private func save(_ value: RowValue?) { if let page { tools.changeCell(page, current, value) } }

    private func choose(_ id: String) {
        let chosen = value?.optionIds ?? []
        let isChosen = chosen.contains(id)
        if property.type == .multiSelect { return save(current.value(ofOptions: isChosen ? chosen.filter { $0 != id } : chosen + [id])) }
        save(isChosen ? nil : current.value(ofOptions: [id]))
        dismiss()
    }
}

/// A row of a list in a box, with a mark when it is chosen.
struct PickRow<Label: View>: View {
    let isChosen: Bool
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    label()
                    Spacer(minLength: 0)
                    if isChosen { Icon(.check, size: 14).foregroundStyle(.signal) }
                }
                .text(.xs)
                .foregroundStyle(.ink)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: Platform.isTouched ? 40 : 32, alignment: .leading)
                .background(isHovered ? Tone.muted : .clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

/// A list with a box that searches it. What is not there can be made where `onCreate` says so.
struct SearchPicker<Item: Identifiable, Label: View>: View where Item.ID == String {
    private static var maxShown: Int { 50 }

    let label: String
    /// What the search is called, what it says while it is empty, how a new one is offered, and what stands there when nothing is found.
    let texts: (search: String, prompt: String, create: String, none: String)
    let items: [Item]
    let name: (Item) -> String
    let chosenIds: [String]
    var initialText = ""
    let onToggle: (String) -> Void
    var onCreate: ((String) -> Void)?
    @ViewBuilder let row: (Item) -> Label
    @State private var query: String?
    @Environment(\.words) private var words

    var body: some View {
        let text = Binding(get: { query ?? initialText }, set: { query = $0 })
        let written = text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = items.filter { written.isEmpty || name($0).localizedCaseInsensitiveContains(written) }.prefix(Self.maxShown)
        let canCreate = onCreate != nil && !written.isEmpty && !items.contains { name($0).caseInsensitiveCompare(written) == .orderedSame }
        VStack(spacing: 0) {
            PickerSearch(label: words(texts.prompt), text: text)
                .onSubmit {
                    if let first = found.first { onToggle(first.id) } else if canCreate { onCreate?(written) }
                    query = ""
                }
            BoundedScroll(280) {
                VStack(spacing: 0) {
                    ForEach(found) { item in
                        PickRow(isChosen: chosenIds.contains(item.id)) {
                            onToggle(item.id)
                            query = ""
                        } label: {
                            row(item)
                        }
                    }
                    if canCreate {
                        PickRow(isChosen: false) {
                            onCreate?(written)
                            query = ""
                        } label: {
                            Icon(.plus, size: 14).foregroundStyle(.mutedInk)
                            Text(verbatim: words(texts.create, ["name": .text(written)])).lineLimit(1)
                        }
                    } else if found.isEmpty {
                        Text(verbatim: words(texts.none)).text(.xxs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 48)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(width: 256)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// The options of a property, with a box that searches them.
struct OptionPicker: View {
    let label: String
    let options: [PropertyOption]
    let chosenIds: [String]
    var initialText = ""
    let onToggle: (String) -> Void
    var onCreate: ((String) -> Void)?

    var body: some View {
        SearchPicker(
            label: label,
            texts: (
                "database.optionSearch", onCreate == nil ? "database.optionSearch" : "database.optionSearchOrCreate", "database.optionCreate",
                "database.optionNone"
            ), items: options, name: \.name, chosenIds: chosenIds, initialText: initialText, onToggle: onToggle, onCreate: onCreate
        ) { OptionChip($0) }
    }
}

/// Chooses the rows that a relation leads to. The chosen ones come first, and a name that is not there makes a new row.
struct RelationPicker: View {
    let property: MemoProperty
    let chosenIds: [String]
    var initialText = ""
    /// Nothing new is made where rows are only looked for.
    var canCreate = false
    let onChange: ([String]) -> Void
    /// One row was all that there is room for.
    var onDone: () -> Void = {}
    @DatabaseTools private var tools

    var body: some View {
        let store = tools.store
        let target = store.sources[property.config["relation"]["sourceId"].string ?? ""]
        let rows = target.map { store.pages.rows(of: $0.id) } ?? []
        SearchPicker(
            label: property.name,
            texts: ("database.rowSearch", canCreate ? "database.rowSearchOrCreate" : "database.rowSearch", "database.rowCreate", "database.rowNone"),
            items: rows.filter { chosenIds.contains($0.id) } + rows.filter { !chosenIds.contains($0.id) }, name: tools.words.name(of:),
            chosenIds: chosenIds, initialText: initialText, onToggle: toggle,
            onCreate: canCreate ? target.map { target in { toggle(tools.createRow(in: target, title: $0)) } } : nil
        ) { Text(verbatim: tools.words.name(of: $0)).lineLimit(1) }
    }

    private func toggle(_ id: String) {
        let isChosen = chosenIds.contains(id)
        guard property.config["isSingle"].bool == true else { return onChange(isChosen ? chosenIds.filter { $0 != id } : chosenIds + [id]) }
        onChange(isChosen ? [] : [id])
        onDone()
    }
}

/// Chooses people for a row. Somebody who no longer sees the database stays until they are taken out.
struct PersonPicker: View {
    private struct Choice: Identifiable { let id: String }

    let label: String
    let chosenIds: [String]
    var initialText = ""
    let onChange: ([String]) -> Void
    @Texts private var texts

    var body: some View {
        SearchPicker(
            label: label, texts: ("database.personSearch", "database.personSearch", "database.personSearch", "database.personNone"),
            items: texts.people(with: chosenIds).map(Choice.init), name: { texts.person($0.id) }, chosenIds: chosenIds, initialText: initialText,
            onToggle: { id in onChange(chosenIds.contains(id) ? chosenIds.filter { $0 != id } : chosenIds + [id]) }
        ) { PersonChip(name: texts.person($0.id)) }
    }
}

/// Lets the user say that a row is right, and until when. Nobody can say it for somebody else.
private struct VerificationForm: View {
    private static let periods = [7, 30, 90]

    let value: RowValue?
    let onChange: (RowValue?) -> Void
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let said: RowVerification? = if case .verification(let verification)? = value { verification } else { nil }
        let until = said?.until.map(MemoDate.day)
        VStack(spacing: 0) {
            if let by = said?.by, let at = said?.at {
                Text(verbatim: words("database.verifiedBy", ["name": .text(texts.person(by)), "time": .text(Moment.whole(at))])).text(.xxs, lineHeight: 16)
                    .foregroundStyle(.mutedInk).padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                Hairline()
            }
            VStack(spacing: 0) {
                choice(words("database.verifyAlways"), nil, isChosen: said != nil && until == nil)
                ForEach(Self.periods, id: \.self) { count in
                    let day = Day.adding(count, to: Day.today)
                    choice(words("database.verifyDays", ["count": .count(count)]), day, isChosen: until == day)
                }
            }
            .padding(.vertical, 4)
            Hairline()
            VStack(spacing: 8) {
                DayBox(label: words("database.verifyUntil"), day: until) { verify($0) }
                if said != nil {
                    BoxButton(words("database.verifyTakeBack"), look: .outline, size: .sm, isWide: true) {
                        onChange(nil)
                        dismiss()
                    }
                }
            }
            .padding(12)
        }
        .frame(width: 240)
    }

    private func choice(_ label: String, _ day: String?, isChosen: Bool) -> some View {
        PickRow(isChosen: isChosen) {
            verify(day)
            dismiss()
        } label: {
            Text(verbatim: label).lineLimit(1)
        }
    }

    private func verify(_ day: String?) { onChange(.verification(RowVerification(until: day, by: store.userId, at: Moment.now))) }
}

/// The files of a cell. A new one shows up when it has arrived at the hub.
private struct FileListForm: View {
    let rowId: String
    let ids: [String]
    let onChange: ([String]) -> Void
    @State private var isPicking = false
    @State private var isAdding = false
    @FileCommands private var files
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            BoundedScroll(224) {
                VStack(spacing: 0) { ForEach(ids, id: \.self) { id in FileRow(id: id) { onChange(ids.filter { $0 != id }) } } }
            }
            if ids.isEmpty {
                Text(verbatim: words("database.fileNone")).text(.xxs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 48)
            }
            Hairline()
            BarButton(words("database.fileAdd"), icon: .plus, line: .none, isBusy: isAdding) { isPicking = true }.frame(maxWidth: .infinity).frame(height: BarHeight.section - 1)
        }
        .frame(width: 256)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result, !urls.isEmpty else { return }
            isAdding = true
            Task {
                let arrived = await files.add(urls, toRow: rowId)
                if !arrived.isEmpty { onChange(ids + arrived) }
                isAdding = false
            }
        }
    }

    private struct FileRow: View {
        let id: String
        let onRemove: () -> Void
        @State private var file: OpenFile?
        @FileCommands private var files
        @Environment(MemoStore.self) private var store
        @Environment(\.words) private var words

        var body: some View {
            let name = file?.info?.name ?? words("database.fileUnknown")
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    Button { files.download(id, name) } label: {
                        Hovering { Text(verbatim: name).text(.xs).foregroundStyle(.ink).underline($0).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    .buttonStyle(.plain)
                    IconButton(words("database.fileTake", ["name": .text(name)]), .x, size: .sm, action: onRemove)
                }
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(height: BarHeight.section - 1)
                Hairline()
            }
            .onAppear { file = store.files.open(id) }
        }
    }
}

/// A place has several parts, so it is saved once the user is done with all of them.
private struct RowPlaceForm: View {
    let place: RowPlace?
    let onSave: (RowValue?) -> Void
    @State private var draft: PlaceDraft
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(place: RowPlace?, onSave: @escaping (RowValue?) -> Void) {
        self.place = place
        self.onSave = onSave
        _draft = State(initialValue: PlaceDraft(place?.place))
    }

    var body: some View {
        ThinScroll {
            VStack(alignment: .leading, spacing: 12) {
                PlaceFields(draft: $draft)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    if draft.spot != nil { BoxButton(words("map.clear"), look: .outline, size: .sm) { draft = PlaceDraft(nil) } }
                    BoxButton(words("map.done"), size: .sm) { dismiss() }
                }
            }
            .padding(12)
        }
        .frame(width: 320, height: 480)
        .onDisappear(perform: save)
    }

    private func save() {
        guard let spot = draft.spot else {
            if place != nil, draft.savedName.isEmpty { onSave(nil) }
            return
        }
        let next = RowPlace(name: draft.savedName, address: spot == place?.spot ? place?.address ?? "" : "", spot: spot)
        if next != place { onSave(.place(next)) }
    }
}
