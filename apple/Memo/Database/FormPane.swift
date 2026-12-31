import MemoKit
import SwiftUI

/// What the user can do with a form of theirs.
private struct FormCommands {
    let source: MemoSource
    let view: MemoView
    let tools: DatabaseCommands

    var form: FormLook { source.form(of: view) }
    var isOpen: Bool { form.isReceiving() }
    var asked: [OpenQuestion] { source.questions(of: form) }
    var left: [MemoProperty] {
        let ids = Set(asked.map(\.id))
        return source.askedProperties.filter { !ids.contains($0.id) }
    }

    func change(_ change: (inout FormLook) -> Void) {
        var next = form
        change(&next)
        tools.changeLook(of: view) { $0.form = next }
    }

    private func save(_ questions: [FormQuestion]) { change { $0.questions = FormLook.settle(questions) } }

    /// An end that has passed would keep the form closed.
    func toggleOpen() {
        let isOpen = isOpen
        change { form in
            form.isOpen = !isOpen
            if form.isOpen, !form.isReceiving() { form.closesAt = nil }
        }
    }

    var address: URL { MemoRoute.site.appending(path: "form/\(view.id)") }

    func copyAddress() {
        Clipboard.copy(address.absoluteString)
        tools.toasts.show(tools.words(isOpen ? "form.copied" : "form.copiedClosed"))
    }

    func ask(for property: MemoProperty) { save(asked.map(\.question) + [FormQuestion(asking: property)]) }
    func remove(_ id: String) { save(asked.map(\.question).filter { $0.propertyId != id }) }
    func move(_ from: Int, _ to: Int) { save(asked.map(\.question).moving(from, to)) }
    func change(_ id: String, _ change: (inout FormQuestion) -> Void) {
        save(
            asked.map(\.question).map { question in
                var next = question
                if question.propertyId == id { change(&next) }
                return next
            })
    }
}

/// Opens a form for answers, and gives away where they are written.
struct FormBarButtons: View {
    let source: MemoSource
    let view: MemoView
    let isLocked: Bool
    @DatabaseTools private var tools
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        let commands = FormCommands(source: source, view: view, tools: tools)
        let isOpen = commands.isOpen
        if !isLocked { BarBoxFace(label: words(isOpen ? "form.close" : "form.open"), icon: isOpen ? .lock : .radio, hasSelection: false, action: commands.toggleOpen) }
        BarIconButton(words("form.copy"), .link2, action: commands.copyAddress)
        BarIconButton(words("form.visit"), .externalLink) { openURL(commands.address) }
    }
}

/// What a form asks, beside what those see who answer it. Where there is no room for both, the user goes from one to the other.
struct FormPane: View {
    private static let editorWidth = 384.0
    private nonisolated static let minWidthForBoth = 768.0

    let source: MemoSource
    let view: MemoView
    let isLocked: Bool
    @State private var isPreview = false
    @State private var hasBoth = false
    @DatabaseTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        let commands = FormCommands(source: source, view: view, tools: tools)
        let isOpen = commands.isOpen
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Rectangle().fill(isOpen ? Tone.success : .mutedInk.faded(0.4)).frame(width: 8, height: 8)
                Text(verbatim: words(isOpen ? "form.stateOpen" : commands.form.isOpen ? "form.stateOver" : "form.stateClosed")).text(.xxs, lineHeight: 16).foregroundStyle(.ink)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 35)
            Hairline()
            if !isLocked, !hasBoth {
                Segments(label: words("form.side"), options: [(false, .text(words("form.edit"))), (true, .text(words("form.preview")))], value: isPreview) { isPreview = $0 }.padding(8)
                Hairline()
            }
            HStack(alignment: .top, spacing: 0) {
                if !isLocked, hasBoth || !isPreview {
                    ThinScroll { FormEditor(commands: commands) }.frame(maxWidth: hasBoth ? Self.editorWidth : .infinity)
                    if hasBoth { Hairline(isVertical: true) }
                }
                if isLocked || hasBoth || isPreview { ThinScroll { FormPreview(source: source, view: view) }.frame(maxWidth: .infinity) }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width >= Self.minWidthForBoth } action: { hasBoth = $0 }
    }
}

// MARK: - Editing

/// What a form asks and says, and whom it is for.
private struct FormEditor: View {
    private static let maxTitle = 300
    private static let maxText = 5000
    private static let maxLabel = 50

    let commands: FormCommands
    @State private var openedId: String?
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let form = commands.form
        VStack(alignment: .leading, spacing: 0) {
            part("form.about") {
                VStack(alignment: .leading, spacing: 16) {
                    SavedField(words("form.title"), hint: words("form.titleHint"), value: form.title, maxLength: Self.maxTitle) { title in commands.change { $0.title = title } }
                    SavedField(words("form.description"), value: form.description, maxLength: Self.maxText, isLong: true) { text in commands.change { $0.description = text } }
                }
                .padding(12)
            }
            part("form.questions") { questions }
            part("form.receiving") { ReceivingFields(commands: commands).padding(12) }
            part("form.thanks") {
                VStack(alignment: .leading, spacing: 16) {
                    SavedField(words("form.submitLabel"), value: form.submitLabel, placeholder: words("form.submit"), maxLength: Self.maxLabel) { label in commands.change { $0.submitLabel = label } }
                    SavedField(words("form.doneTitle"), value: form.doneTitle, placeholder: words("form.sent"), maxLength: Self.maxTitle) { title in commands.change { $0.doneTitle = title } }
                    SavedField(words("form.doneText"), value: form.doneText, maxLength: Self.maxText, isLong: true) { text in commands.change { $0.doneText = text } }
                }
                .padding(12)
            }
        }
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: words(title)).text(.xxs, .medium).foregroundStyle(.mutedInk).padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 35, alignment: .leading)
                .background(.muted.faded(0.3)).accessibilityAddTraits(.isHeader)
            Hairline()
            content()
            Hairline()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words(title))
    }

    @ViewBuilder private var questions: some View {
        let asked = commands.asked
        if asked.isEmpty {
            Text(verbatim: words("form.questionsNone")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).padding(12)
            Hairline()
        }
        SortableRows(items: asked) { words("database.drag", ["name": .text($0.text)]) } onMove: { commands.move($0, $1) } content: { open in
            VStack(spacing: 0) {
                head(open)
                if openedId == open.id {
                    Hairline()
                    QuestionFields(open: open, earlier: Array(asked.prefix { $0.id != open.id })) { change in
                        commands.change(open.id, change)
                    } onRemove: {
                        commands.remove(open.id)
                    }
                }
            }
        }
        BoxMenu(alignsEnd: false) {
            BoundedScroll(360) {
                MenuRows(
                    actions: commands.left.map { property in
                        MenuAction(property.id, property.name, property.icon) {
                            commands.ask(for: property)
                            openedId = property.id
                        }
                    } + [MenuAction("new", words("form.questionNew"), .plus) { navigator.dialog = .property(sourceId: commands.source.id, nil, viewId: nil) }])
            }
        } label: { AddLabel(text: words("form.questionAdd"), icon: .plus, isOpen: $0) }
        .padding(.horizontal, 2)
        .frame(height: 36)
    }

    private func head(_ open: OpenQuestion) -> some View {
        let isOpened = openedId == open.id
        return Button { openedId = isOpened ? nil : open.id } label: {
            HStack(spacing: 8) {
                Icon(open.property.icon, size: 14).foregroundStyle(.mutedInk)
                Text(verbatim: open.text).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if open.question.isRequired { Text(verbatim: words("form.required")).text(.xxs).foregroundStyle(.mutedInk).fixedSize() }
                Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk).rotationEffect(.degrees(isOpened ? 180 : 0))
            }
            .padding(.trailing, 12)
            .frame(height: 39)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words("form.questionEdit", ["name": .text(open.text)]))
    }
}

private struct ReceivingFields: View {
    private static let daysToAnswer = 7
    private static let lastTime = "23:55"

    let commands: FormCommands
    @Environment(\.words) private var words

    /// The end as a day and a time where the user is.
    private var end: (day: String, time: String)? {
        commands.form.closesAt.map { (MemoDate.day(of: $0), MemoDate.time(of: $0)) }
    }

    private func save(_ day: String, _ time: String) { commands.change { $0.closesAt = MemoDate.make(day, time) } }

    var body: some View {
        let form = commands.form
        VStack(alignment: .leading, spacing: 16) {
            FormField(words("form.audience")) {
                OptionBox(label: words("form.audience"), options: FormLook.Audience.allCases.map { ($0, words("form.audienceOption.\($0.rawValue)")) }, value: form.audience) { audience in
                    commands.change { $0.audience = audience }
                }
            }
            SwitchField(words("form.hasEnd"), isOn: end != nil) { isOn in
                if isOn { save(Day.adding(Self.daysToAnswer, to: Day.today), Self.lastTime) } else { commands.change { $0.closesAt = nil } }
            }
            if let end {
                HStack(spacing: 8) {
                    DayBox(label: words("form.endDay"), day: end.day) { save($0, end.time) }
                    TimeBoxes(time: end.time) { save(end.day, $0) }.fixedSize()
                }
            }
            SwitchField(words("form.isAnonymous"), isOn: form.isAnonymous) { isOn in commands.change { $0.isAnonymous = isOn } }
            if !form.isAnonymous {
                FormField(words("form.role"), hint: words("form.roleHint")) {
                    OptionBox(
                        label: words("form.role"), options: [(nil, words("form.roleOption.none"))] + FormLook.Role.allCases.map { (Optional($0), words("form.roleOption.\($0.rawValue)")) },
                        value: form.respondentRole
                    ) { role in commands.change { $0.respondentRole = role } }
                }
            }
        }
    }
}

/// What can be said about one question of a form.
private struct QuestionFields: View {
    private static let maxText = 300
    private static let maxDescription = 5000
    private static let mostChoices = 100

    let open: OpenQuestion
    /// The questions before this one, whose answers can decide whether it is there.
    let earlier: [OpenQuestion]
    let onChange: ((inout FormQuestion) -> Void) -> Void
    let onRemove: () -> Void
    @State private var most: String?
    @Environment(\.words) private var words

    private func firstAnswer(_ propertyId: String) -> [String] {
        guard let property = earlier.first(where: { $0.id == propertyId })?.property else { return [] }
        return property.type == .checkbox ? ["true"] : property.options.prefix(1).map(\.id)
    }

    var body: some View {
        let question = open.question
        VStack(alignment: .leading, spacing: 16) {
            SavedField(
                words("form.questionText"), hint: words("form.questionHint", ["name": .text(open.property.name)]), value: question.text ?? "", placeholder: open.property.name,
                maxLength: Self.maxText
            ) { text in onChange { $0.text = text.isEmpty ? nil : text } }
            SavedField(words("form.questionDescription"), value: question.description ?? "", maxLength: Self.maxDescription, isLong: true) { text in
                onChange { $0.description = text.isEmpty ? nil : text }
            }
            SwitchField(words("form.isRequired"), isOn: question.isRequired) { isOn in onChange { $0.isRequired = isOn } }
            if open.type == .text { SwitchField(words("form.isLong"), isOn: question.isLong) { isOn in onChange { $0.isLong = isOn } } }
            if open.type == .select || open.type == .status { SwitchField(words("form.isDropdown"), isOn: question.isDropdown) { isOn in onChange { $0.isDropdown = isOn } } }
            if open.type == .multiSelect {
                FormField(words("form.maxChoices")) {
                    TextBox(
                        label: words("form.maxChoices"), text: Binding(get: { most ?? question.maxChoices.map(String.init) ?? "" }, set: { most = $0 }), placeholder: words("form.maxChoicesNone"),
                        onSubmit: saveMost, onLeave: saveMost)
                }
            }
            condition
            BoxButton(words("form.questionRemove"), icon: .trash2, look: .outline, size: .sm, action: onRemove)
        }
        .padding(12)
        .padding(.leading, -28)
        .background { Rectangle().fill(.background).padding(.leading, -28) }
    }

    private func saveMost() {
        guard let most else { return }
        self.most = nil
        let count = Int(most.trimmingCharacters(in: .whitespaces)).flatMap { $0 >= 1 ? min($0, Self.mostChoices) : nil }
        if count != open.question.maxChoices { onChange { $0.maxChoices = count } }
    }

    @ViewBuilder private var condition: some View {
        let deciding = earlier.filter { FormLook.decidingTypes.contains($0.type) }
        let shownIf = open.question.shownIf
        let decider = deciding.first { $0.id == shownIf?.propertyId }
        if !deciding.isEmpty {
            FormField(words("form.shownIf")) {
                OptionBox(
                    label: words("form.shownIf"),
                    options: [("", words("form.shownAlways"))] + deciding.filter { !firstAnswer($0.id).isEmpty }.map { ($0.id, words("form.shownAfter", ["name": .text($0.text)])) },
                    value: decider?.id ?? ""
                ) { id in onChange { $0.shownIf = id.isEmpty ? nil : .init(propertyId: id, anyOf: firstAnswer(id)) } }
            }
        }
        if let decider {
            let answers = decider.type == .checkbox ? [("true", words("form.yes")), ("false", words("form.no"))] : decider.property.options.map { ($0.id, $0.name) }
            let chosen = shownIf?.anyOf ?? []
            FormField(words("form.shownFor")) {
                FlowLayout(spacing: 6, lineSpacing: 6) {
                    ForEach(answers, id: \.0) { id, name in
                        ChoiceBadge(text: name, isChosen: chosen.contains(id)) {
                            let next = chosen.contains(id) ? chosen.filter { $0 != id } : chosen + [id]
                            if !next.isEmpty { onChange { $0.shownIf = .init(propertyId: decider.id, anyOf: next) } }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - The form itself

/// The form as somebody sees it who answers. What is written here goes nowhere.
private struct FormPreview: View {
    let source: MemoSource
    let view: MemoView
    @State private var answers = FormAnswers()
    @Environment(\.words) private var words

    var body: some View {
        let form = source.form(of: view)
        let shown = source.questions(of: form).shown(with: answers)
        VStack(alignment: .leading, spacing: 20) {
            Text(verbatim: words("form.previewHint")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: form.title.isEmpty ? words("database.viewType.form") : form.title).text(.xl, .semibold).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
                if !form.description.isEmpty { Text(verbatim: form.description).text(.xs, lineHeight: 24).foregroundStyle(.mutedInk) }
            }
            VStack(alignment: .leading, spacing: 0) {
                if shown.isEmpty { Text(verbatim: words("form.noQuestions")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).padding(16) }
                ForEach(shown) { open in
                    QuestionView(open: open, title: $answers.title, value: Binding(get: { answers.values[open.id] }, set: { answers.values[open.id] = $0 }))
                    if open.id != shown.last?.id { Hairline() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.card)
            .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
            BoxButton(form.submitLabel.isEmpty ? words("form.submit") : form.submitLabel, icon: .send) {}.disabled(true).frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
        .frame(maxWidth: 672)
        .frame(maxWidth: .infinity)
    }
}

/// One question with the way to answer it.
private struct QuestionView: View {
    private static let fieldWidth = 240.0

    let open: OpenQuestion
    @Binding var title: String
    @Binding var value: RowValue?
    @State private var place = PlaceDraft(nil)
    @Environment(\.words) private var words

    var body: some View {
        let question = open.question
        let hint = open.type == .multiSelect ? question.maxChoices.map { words("form.mostChoices", ["count": .count($0)]) } : nil
        let notes = [question.description, hint].compactMap { $0 }.filter { !$0.isEmpty }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Text(verbatim: open.text).text(.xs, .medium, lineHeight: 20).foregroundStyle(.ink).frame(maxWidth: .infinity, alignment: .leading)
                if question.isRequired { Text(verbatim: words("form.required")).text(.xxs, lineHeight: 20).foregroundStyle(.mutedInk).fixedSize() }
            }
            if !notes.isEmpty { Text(verbatim: notes.joined(separator: "\n")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }
            control
        }
        .padding(16)
        .accessibilityElement(children: .contain)
    }

    private func written(_ make: @escaping (String) -> RowValue) -> Binding<String> {
        Binding(get: { value?.text ?? "" }, set: { value = $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : make($0) })
    }

    @ViewBuilder private var control: some View {
        let chosen = value?.optionIds ?? []
        switch open.type {
        case .title: TextBox(label: open.text, text: $title)
        case .select, .status: oneOption(chosen)
        case .multiSelect: severalOptions(chosen)
        case .checkbox:
            HStack(spacing: 8) {
                Checkbox(label: open.text, isOn: value?.isChecked ?? false) { value = $0 ? .checkbox(true) : nil }
                Text(verbatim: words("form.yes")).text(.xs).foregroundStyle(.ink).accessibilityHidden(true)
            }
        case .date:
            HStack(spacing: 8) {
                DayBox(label: open.text, day: value?.date?.from) { value = .date(MemoDate(from: $0)) }.frame(maxWidth: Self.fieldWidth)
                if value != nil { IconButton(words("form.clearDate"), .x, size: .sm) { value = nil } }
            }
        case .number: NumberBox(label: open.text, value: value?.number) { value = $0.map(RowValue.number) }.frame(maxWidth: Self.fieldWidth)
        case .place: PlaceFields(draft: $place)
        case .url: TextBox(label: open.text, text: written { .url($0) })
        case .email: TextBox(label: open.text, text: written { .email($0) })
        case .phone: TextBox(label: open.text, text: written { .phone($0) })
        default:
            if open.question.isLong { TextArea(label: open.text, text: written { .text($0) }, lines: 4) } else { TextBox(label: open.text, text: written { .text($0) }) }
        }
    }

    private func name(_ option: PropertyOption) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1).fill((option.color ?? .gray).paint).frame(width: 8, height: 8)
            Text(verbatim: option.name).text(.xs, lineHeight: 20).foregroundStyle(.ink)
        }
    }

    @ViewBuilder private func oneOption(_ chosen: [String]) -> some View {
        let options = open.property.options
        if open.question.isDropdown {
            OptionBox(
                label: open.text, options: [("", words(open.question.isRequired ? "form.choose" : "form.unchosen"))] + options.map { ($0.id, $0.name) }, value: chosen.first ?? "", none: ""
            ) { value = $0.isEmpty ? nil : open.property.value(ofOptions: [$0]) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options) { option in
                    let isOn = chosen.contains(option.id)
                    Button { value = open.property.value(ofOptions: [option.id]) } label: {
                        HStack(spacing: 8) {
                            Circle().strokeBorder(isOn ? Tone.strong : .field).overlay { if isOn { Circle().fill(.strong).padding(4) } }.frame(width: 16, height: 16)
                            name(option)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                if !chosen.isEmpty, !open.question.isRequired {
                    Button { value = nil } label: { Text(verbatim: words("form.clear")).text(.xxs).foregroundStyle(.mutedInk).underline() }.buttonStyle(.plain)
                }
            }
        }
    }

    private func severalOptions(_ chosen: [String]) -> some View {
        let isFull = open.question.maxChoices.map { chosen.count >= $0 } ?? false
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(open.property.options) { option in
                let isOn = chosen.contains(option.id)
                HStack(spacing: 8) {
                    Checkbox(label: option.name, isOn: isOn) { isOn in
                        value = open.property.value(ofOptions: isOn ? chosen + [option.id] : chosen.filter { $0 != option.id })
                    }
                    name(option)
                }
                .disabled(isFull && !isOn)
                .opacity(isFull && !isOn ? 0.4 : 1)
            }
        }
    }
}
