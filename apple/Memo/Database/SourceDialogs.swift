import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// The tables behind a database. Each has properties and rows of its own, and a view shows one of them.
struct SourcesDialog: View {
    private enum Step {
        case list, new
        case rename(MemoSource)
        case move(MemoSource)
    }

    let databaseId: String
    @State private var step = Step.list
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        switch step {
        case .list: list
        case .new:
            NameStep(title: words("database.sourceAdd"), label: words("database.sourceName"), submitLabel: words("createFolderSubmit"), text: "", onBack: { step = .list }) { name in
                guard let added = await tools.changeSource({ try await tools.hub.addSource(to: databaseId, title: name) }) else { return false }
                if let view = await tools.addView(.table, to: databaseId, sourceId: added.id, name: name) { navigator.open(.page(PagePlace(pageId: databaseId, viewId: view.id))) }
                dismiss()
                return true
            }
        case .rename(let source):
            NameStep(title: words("database.sourceRename"), label: words("database.sourceName"), submitLabel: words("renameSubmit"), text: source.title, onBack: { step = .list }) { name in
                guard await tools.changeSource({ try await tools.hub.changeSource(source.id, ["title": .string(name)]) }) != nil else { return false }
                step = .list
                return true
            }
        case .move(let source): MoveSourceStep(source: source) { step = .list }
        }
    }

    private var list: some View {
        let shown = store.sources.list(of: databaseId)
        return DialogFrame(words("database.sources"), description: words("database.sourcesDescription")) {
            VStack(spacing: 0) {
                BoundedScroll(396) {
                    VStack(spacing: 0) {
                        ForEach(shown) { source in
                            let name = texts.name(of: source)
                            row(name, words("database.rowCount", ["count": .count(store.pages.rows(of: source.id).count)])) {
                                IconButton(words("database.sourceRenameOf", ["name": .text(name)]), .pencilLine, size: .sm) { step = .rename(source) }
                                IconButton(words("database.sourceMoveOf", ["name": .text(name)]), .folderInput, size: .sm) { step = .move(source) }.disabled(shown.count == 1)
                                IconButton(words("database.sourceRemove", ["name": .text(name)]), .trash2, size: .sm) {
                                    Task { await tools.changeSource { try await tools.hub.trashSource(source.id) } }
                                }
                                .disabled(shown.count == 1)
                            }
                        }
                        ForEach(store.sources.trashed(of: databaseId)) { source in
                            let name = texts.name(of: source)
                            row(name, words("trash"), isGone: true) {
                                IconButton(words("database.sourceRestore", ["name": .text(name)]), .undo2, size: .sm) {
                                    Task { await tools.changeSource { try await tools.hub.restoreSource(source.id) } }
                                }
                            }
                        }
                    }
                }
                FormLine(words("database.sourceAdd"), .plus) { step = .new }
            }
        }
    }

    private func row(_ name: String, _ note: String, isGone: Bool = false, @ViewBuilder end: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text(verbatim: name).text(.xs).foregroundStyle(isGone ? Tone.mutedInk : .ink).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: note).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk).padding(.horizontal, 8).fixedSize()
                end()
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(height: 43)
            Hairline()
        }
    }
}

/// Asks for a name and goes back to where the user came from.
struct NameStep: View {
    let title: String
    let label: String
    let submitLabel: String
    let onBack: () -> Void
    let onSubmit: (String) async -> Bool
    @State private var text: String
    @State private var isBusy = false
    @Environment(\.words) private var words

    init(title: String, label: String, submitLabel: String, text: String, onBack: @escaping () -> Void, onSubmit: @escaping (String) async -> Bool) {
        self.title = title
        self.label = label
        self.submitLabel = submitLabel
        self.onBack = onBack
        self.onSubmit = onSubmit
        _text = State(initialValue: text)
    }

    private var said: String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000)) }

    var body: some View {
        DialogFrame(title) {
            FormField(label) { TextBox(label: label, text: $text, onSubmit: submit) }.padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: onBack)
            BoxButton(submitLabel, isBusy: isBusy, action: submit).disabled(said.isEmpty)
        }
    }

    private func submit() {
        guard !said.isEmpty, !isBusy else { return }
        isBusy = true
        Task {
            _ = await onSubmit(said)
            isBusy = false
        }
    }
}

/// Takes a table with all its rows to another database of the same owner.
private struct MoveSourceStep: View {
    let source: MemoSource
    let onBack: () -> Void
    @State private var text = ""
    @State private var isBusy = false
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var found: [MemoPage] {
        let spaceId = store.pages[source.databaseId]?.share?.spaceId
        let written = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.pages.values.filter { page in
            page.isDatabase && page.isListed && page.id != source.databaseId && page.share?.spaceId == spaceId && !page.isReadOnly && page.isEditable
                && (written.isEmpty || words.name(of: page).localizedCaseInsensitiveContains(written))
        }.sorted { words.name(of: $0).localizedCompare(words.name(of: $1)) == .orderedAscending }
    }

    var body: some View {
        let found = found
        DialogFrame(words("database.sourceMoveOf", ["name": .text(texts.name(of: source))]), description: words("database.sourceMoveDescription")) {
            VStack(spacing: 0) {
                PickerSearch(label: words("database.sourceMoveSearch"), text: $text)
                BoundedScroll(320) {
                    VStack(spacing: 0) {
                        ForEach(found) { page in
                            PickRow(isChosen: false) { move(to: page) } label: {
                                PageIconView(icon: page.icon, fallback: .database, size: 14).foregroundStyle(.mutedInk)
                                Text(verbatim: words.name(of: page)).lineLimit(1)
                                Text(verbatim: words("database.sourceCount", ["count": .count(store.sources.list(of: page.id).count)])).text(.xxs).foregroundStyle(.mutedInk)
                            }
                        }
                        if found.isEmpty { Text(verbatim: words("database.sourceMoveNone")).text(.xxs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, minHeight: 64) }
                    }
                    .padding(.vertical, 4)
                }
            }
            .allowsHitTesting(!isBusy)
        } footer: {
            BoxButton(words("cancel"), look: .outline, isBusy: isBusy, action: onBack)
        }
    }

    private func move(to page: MemoPage) {
        isBusy = true
        Task {
            if await tools.moveSource(source.id, to: page.id) != nil {
                tools.toasts.show(words("database.sourceMoved", ["name": .text(texts.name(of: source)), "target": .text(words.name(of: page))]))
                dismiss()
            }
            isBusy = false
        }
    }
}

/// Adds the lines of a file as rows. The first line has the names of the properties.
struct CsvDialog: View {
    private static let previewCount = 5

    let source: MemoSource
    @State private var isPicking = false
    @State private var fileName: String?
    @State private var table: CsvTable?
    @State private var doneCount: Int?
    @State private var result: (rowCount: Int, lostCount: Int, isComplete: Bool)?
    @DatabaseTools private var tools
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var isPending: Bool { doneCount != nil && result == nil }

    var body: some View {
        DialogFrame(words("database.csvImport"), description: words("database.csvDescription")) {
            VStack(alignment: .leading, spacing: 12) {
                if let result { report(result.rowCount, result.lostCount, isComplete: result.isComplete) } else if let doneCount, let table { progress(doneCount, of: table.lines.count) } else { choice }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        } footer: {
            BoxButton(words(result == nil ? "cancel" : "close"), look: .outline, action: dismiss).disabled(isPending)
            if result == nil { BoxButton(words("database.csvSubmit"), isBusy: isPending, action: add).disabled(table == nil) }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { found in
            guard case .success(let url) = found else { return }
            let isScoped = url.startAccessingSecurityScopedResource()
            defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
            fileName = url.lastPathComponent
            table = (try? Data(contentsOf: url)).flatMap(CsvTable.decode).flatMap(CsvTable.init)
        }
    }

    private func add() {
        guard let table else { return }
        doneCount = 0
        Task { result = await tools.importCsv(table, to: source.id) { doneCount = $0 } }
    }

    @ViewBuilder private var choice: some View {
        Button { isPicking = true } label: {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    Icon(.fileSpreadsheet, size: 16).foregroundStyle(.mutedInk)
                    Text(verbatim: fileName ?? words("database.csvChoose")).text(.xs).foregroundStyle(.ink).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .frame(height: 44)
                .background(isHovered ? Tone.muted.faded(0.4) : .clear)
                .overlay { Rectangle().strokeBorder(.border) }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        if let table {
            preview(table)
            Text(verbatim: words("database.csvCount", ["count": .count(table.lines.count)])).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk)
        } else if fileName != nil {
            Text(verbatim: words("database.csvUnreadable")).text(.xxs, lineHeight: 16).foregroundStyle(.destructive)
        }
    }

    private func preview(_ table: CsvTable) -> some View {
        let lines = [table.cells(table.head)] + table.lines.prefix(Self.previewCount).map(table.cells)
        let count = lines.map(\.count).max() ?? 0
        return ThinScroll(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(lines.indices, id: \.self) { row in
                    GridRow {
                        ForEach(0..<count, id: \.self) { column in
                            Text(verbatim: lines[row].indices.contains(column) ? lines[row][column] : "").text(.xxs, row == 0 ? .medium : .regular, lineHeight: 16).foregroundStyle(.ink).lineLimit(1)
                                .padding(.horizontal, 10).padding(.vertical, 6).frame(minWidth: 72, maxWidth: 192, alignment: .leading)
                                .overlay(alignment: .trailing) { if column < count - 1 { Hairline(isVertical: true) } }
                        }
                    }
                    .background(row == 0 ? Tone.muted.faded(0.4) : .clear)
                    Hairline().gridCellUnsizedAxes(.horizontal)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    private func progress(_ done: Int, of count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: words("database.csvProgress")).text(.xs).foregroundStyle(.ink)
                Spacer(minLength: 0)
                Text(verbatim: "\(done)/\(count)").text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk)
            }
            GeometryReader { room in
                ZStack(alignment: .leading) {
                    Rectangle().fill(.muted)
                    Rectangle().fill(.ink).frame(width: room.size.width * Double(done) / Double(max(count, 1)))
                }
            }
            .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func report(_ rowCount: Int, _ lostCount: Int, isComplete: Bool) -> some View {
        Text(verbatim: words("database.csvDone", ["count": .count(rowCount)])).text(.xs, lineHeight: 20).foregroundStyle(.ink)
        if lostCount > 0 { Text(verbatim: words("database.csvLost", ["count": .count(lostCount)])).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk) }
        if !isComplete { Text(verbatim: words("database.csvStopped")).text(.xs, lineHeight: 20).foregroundStyle(.destructive) }
    }
}

/// Makes a sprint that goes on where the last one ends.
struct NewSprintDialog: View {
    let parts: SprintParts
    /// Only one sprint goes on at a time.
    let canStart: Bool
    @State private var title: String
    @State private var from: String
    @State private var weeks: Int
    @State private var isStarted: Bool
    @DatabaseTools private var tools
    @Environment(\.words) private var words

    init(parts: SprintParts, run: SprintRun, name: String) {
        self.parts = parts
        canStart = run.current == nil
        let plan = run.plan(today: Day.today, name: name)
        _title = State(initialValue: plan.title)
        _from = State(initialValue: plan.from)
        _weeks = State(initialValue: plan.weeks)
        _isStarted = State(initialValue: run.current == nil)
    }

    var body: some View {
        let said = title.trimmingCharacters(in: .whitespacesAndNewlines)
        SubmitDialog(title: words("database.sprintNew"), submitLabel: words("database.sprintMake"), canSubmit: !said.isEmpty) {
            tools.addSprint(parts, title: said, from: from, weeks: weeks, isStarted: isStarted)
            return true
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                FormField(words("database.sprintName")) { TextBox(label: words("database.sprintName"), text: $title) }
                FormField(words("database.sprintFrom")) { DayBox(label: words("database.sprintFrom"), day: from) { from = $0 } }
                FormField(words("database.sprintLength"), hint: words("database.sprintLengthHint", ["day": .text(Moment.brief(day: Sprint.period(from: from, weeks: weeks).to ?? from))])) {
                    OptionBox(label: words("database.sprintLength"), options: Sprint.weekChoices.map { ($0, words("database.sprintWeeks", ["count": .count($0)])) }, value: weeks) { weeks = $0 }
                }
                if canStart { SwitchField(words("database.sprintStartNow"), isOn: isStarted) { isStarted = $0 } }
            }
            .padding(16)
        }
    }
}

/// Ends the sprint that goes on, and asks what becomes of the tasks that are not done.
struct FinishSprintDialog: View {
    private enum Destination: CaseIterable { case next, backlog, stay }

    let source: MemoSource
    let parts: SprintParts
    let run: SprintRun
    let sprint: Sprint
    @State private var destination = Destination.next
    @State private var startsNext = true
    @DatabaseTools private var tools
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let tasks = store.pages.rows(of: source.id).filter { $0.value(of: parts.relation)?.related.contains(sprint.id) ?? false }
        let openCount = source.openTasks(tasks).count
        let plan = run.plan(today: Day.today, name: words("database.sprints"))
        let nextName: [String: WordValue] = ["name": .text(run.next.map { words.name(of: $0.page) } ?? plan.title)]
        SubmitDialog(title: words("database.sprintFinishTitle", ["name": .text(words.name(of: sprint.page))]), submitLabel: words("database.sprintFinish")) {
            finish(tasks, openCount, plan)
            return true
        } content: {
            VStack(alignment: .leading, spacing: 20) {
                Text(verbatim: words("database.sprintResult", ["done": .count(tasks.count - openCount), "open": .count(openCount)])).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk)
                FormField(words("database.sprintOpenTasks")) {
                    OptionBox(
                        label: words("database.sprintOpenTasks"),
                        options: [
                            (.next, words(run.next == nil ? "database.sprintToNew" : "database.sprintToNext", nextName)), (.backlog, words("database.sprintToBacklog")),
                            (.stay, words("database.sprintToStay")),
                        ], value: destination
                    ) { destination = $0 }
                }
                SwitchField(words("database.sprintStartNext", nextName), isOn: startsNext) { startsNext = $0 }
            }
            .padding(16)
        }
    }

    /// A sprint that is not there yet is only made when something needs it.
    private func finish(_ tasks: [MemoPage], _ openCount: Int, _ plan: (title: String, from: String, weeks: Int)) {
        let isNeeded = startsNext || destination == .next && openCount > 0
        let nextId = run.next?.id ?? (isNeeded ? tools.addSprint(parts, title: plan.title, from: plan.from, weeks: plan.weeks, isStarted: startsNext) : nil)
        let leave: DatabaseCommands.SprintLeave =
            switch destination {
            case .next: nextId.map { .sprint($0) } ?? .stay
            case .backlog: .backlog
            case .stay: .stay
            }
        tools.finishSprint(parts, source, sprint, tasks, leave, started: startsNext ? nextId.flatMap { store.pages[$0] } : nil)
    }
}

/// Asks what a dashboard is to show next: which rows, and in what way.
struct AddWidgetDialog: View {
    let dashboard: MemoView
    let sources: [MemoSource]
    @State private var name = ""
    @State private var type = ViewType.chart
    @State private var sourceId: String
    @DatabaseTools private var tools
    @Texts private var texts
    @Environment(\.words) private var words

    /// The tables of the database itself come first.
    init(dashboard: MemoView, store: MemoStore) {
        self.dashboard = dashboard
        let others = store.pages.values.filter { $0.isDatabase && $0.isListed && $0.id != dashboard.pageId }.sorted { $0.position < $1.position }.flatMap { store.sources.list(of: $0.id) }
        sources = store.sources.list(of: dashboard.pageId) + others
        _sourceId = State(initialValue: sources.first?.id ?? "")
    }

    /// A form asks somebody else, who does not see the dashboard.
    private var types: [ViewType] { ViewType.ofSource.filter { $0 != .form && ($0 != .map || tools.memo.session.account.isAdmin) } }

    var body: some View {
        SubmitDialog(title: words("dashboard.add"), description: words("dashboard.addDescription"), submitLabel: words("dashboard.addSubmit"), canSubmit: !sourceId.isEmpty) {
            await tools.addView(type, to: dashboard.pageId, sourceId: sourceId, blockId: dashboard.id, name: name.trimmingCharacters(in: .whitespacesAndNewlines)) != nil
        } content: {
            VStack(alignment: .leading, spacing: 16) {
                FormField(words("dashboard.name"), hint: words("dashboard.nameHint")) { TextBox(label: words("dashboard.name"), text: $name) }
                ViewTypeGrid(types: types, selected: type, columns: 4) { type = $0 }
                FormField(words("dashboard.source")) { OptionBox(label: words("dashboard.source"), options: sources.map { ($0.id, texts.name(of: $0)) }, value: sourceId) { sourceId = $0 } }
            }
            .padding(16)
        }
    }
}

/// The ways to look at rows, beside each other with their pictures.
struct ViewTypeGrid: View {
    let types: [ViewType]
    let selected: ViewType
    let columns: Int
    let onChange: (ViewType) -> Void
    @Environment(\.words) private var words

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 1), count: columns), spacing: 1) {
            ForEach(types, id: \.self) { type in
                let isOn = type == selected
                Button { onChange(type) } label: {
                    Hovering { isHovered in
                        VStack(spacing: 4) {
                            Icon(type.icon, size: 16)
                            Text(verbatim: words("database.viewType.\(type.rawValue)")).text(.xxs).lineLimit(1)
                        }
                        .foregroundStyle(isOn ? Tone.onStrong : isHovered ? .ink : .mutedInk)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .background(isOn ? Tone.strong : isHovered ? .muted : .card)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(1)
        .background(.border)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("database.layout"))
    }
}
