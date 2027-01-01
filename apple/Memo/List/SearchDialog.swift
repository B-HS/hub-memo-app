import MemoKit
import SwiftUI

/// Finds memos and folders, and runs commands. What this device knows shows at once, and what the hub finds in the texts follows.
struct SearchDialog: View {
    private struct Option: Identifiable {
        enum Look {
            case place(MemoPage)
            case memo(Memo)
            case command(IconName, String, shortcut: String?)
        }

        let id: String
        let look: Look
        let run: () -> Void
    }

    private enum Order: Hashable {
        case fit
        case field(SortField)

        var sort: MemoSort? { if case .field(let field) = self { MemoSort(field) } else { nil } }
    }

    private struct Request: Hashable {
        var words: String
        var conditions: [MemoCondition]
        var order: Order

        var isEmpty: Bool { words.isEmpty && conditions.isEmpty }
    }

    private struct Memo {
        var page: MemoPage
        /// The text around the first word, from the hub.
        var excerpt: String?
    }

    private static let delay = Duration.milliseconds(250)

    private static let recentCount = 10
    private static let maxTitle = 1000

    @State private var text = ""
    @State private var keptTexts: Set<String> = []
    @State private var active = 0
    @State private var order = Order.fit
    @State private var answer: (request: Request, pages: [FoundPage])?
    @State private var hasFailed = false
    @FocusState private var isFocused: Bool
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.isPhoneSheet) private var isPhoneSheet
    @Environment(\.words) private var words

    var body: some View {
        let parsed = ParsedSearch(text, today: Day.today, keptTexts: keptTexts)
        let request = Request(words: parsed.words, conditions: parsed.phrases.map(\.condition), order: order)
        let memos = find(request)
        let options = options(parsed, memos)
        let activeIndex = min(active, options.count - 1)

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(.search, size: 14).foregroundStyle(.mutedInk)
                TextField("", text: $text, prompt: Text(verbatim: words("searchPlaceholder")).foregroundStyle(.mutedInk))
                    .textFieldStyle(.plain)
                    .text(.xs)
                    .foregroundStyle(.ink)
                    .focused($isFocused)
                    .submitLabel(.go)
                    .onSubmit { select(options, activeIndex) }
                    .onKeyPress(.downArrow) { move(1, options.count) }
                    .onKeyPress(.upArrow) { move(-1, options.count) }
                    .accessibilityLabel(words("search"))
                #if os(macOS)
                    KeyLabel("ESC")
                #endif
            }
            .padding(.horizontal, Hand.side)
            .frame(height: BarHeight.bar)
            Hairline()
            bar(parsed, request, count: memos.count)
            Hairline()
            ThinScroll {
                LazyVStack(spacing: 0) {
                    let firstCommand = options.firstIndex { if case .command = $0.look { true } else { false } } ?? options.count
                    ForEach(Array(options.prefix(firstCommand).enumerated()), id: \.element.id) { index, option in
                        cell(option, isActive: index == activeIndex) { select(options, index) }.onHover { if $0 { active = index } }
                    }
                    if firstCommand == 0 {
                        Text(verbatim: words("searchNothing")).text(.xs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity).padding(.vertical, 40)
                        Hairline()
                    }
                    VStack(spacing: 0) {
                        MenuHeading(words("searchCommands"))
                        ForEach(Array(options.enumerated().dropFirst(firstCommand)), id: \.element.id) { index, option in
                            cell(option, isActive: index == activeIndex) { select(options, index) }.onHover { if $0 { active = index } }
                        }
                    }
                    .padding(4)
                }
            }
            .frame(maxHeight: isPhoneSheet ? .infinity : 480)
            #if os(macOS)
                Hairline()
                HStack(spacing: 16) {
                    HStack(spacing: 6) {
                        KeyLabel("↑↓")
                        Text(verbatim: words("searchChoose"))
                    }
                    HStack(spacing: 6) {
                        KeyLabel("↵")
                        Text(verbatim: words("searchOpen"))
                    }
                    Spacer(minLength: 0)
                }
                .text(.xxs)
                .foregroundStyle(.mutedInk)
                .padding(.horizontal, Hand.side)
                .frame(height: BarHeight.section)
                .background(.muted.faded(0.35))
            #endif
        }
        .frame(maxWidth: isPhoneSheet ? .infinity : 672)
        .overlay { if !isPhoneSheet { Rectangle().strokeBorder(.border) } }
        .background { if !isPhoneSheet { Rectangle().fill(.popover).shadow(color: .black.opacity(0.24), radius: 16, y: 8) } }
        .frame(idealHeight: isPhoneSheet ? PhoneSheetHeight.whole : nil, maxHeight: .infinity, alignment: .top)
        .padding(.top, isPhoneSheet ? 0 : 56)
        .onAppear { isFocused = true }
        .onChange(of: text) { active = 0 }
        .onChange(of: order) { active = 0 }
        .task(id: request) { await ask(request) }
    }

    // MARK: - What fits

    private func ask(_ request: Request) async {
        hasFailed = false
        guard !request.isEmpty, store.connection == .online else { return }
        try? await Task.sleep(for: Self.delay)
        guard !Task.isCancelled else { return }
        do {
            let pages = try await session.hub.searchPages(request.words, request.conditions, sort: request.order.sort)
            if !Task.isCancelled { answer = (request, pages) }
        } catch {
            if !Task.isCancelled { hasFailed = true }
        }
    }

    private func find(_ request: Request) -> [Memo] {
        let calendar = MemoCalendar(weekStartsOn: store.settings.weekStartsOn)
        let local = store.pages.search(request.words, request.conditions, in: calendar) { words.name(of: $0) }
        if request.isEmpty { return local.prefix(Self.recentCount).map { Memo(page: $0) } }
        let found = answer?.request == request ? answer?.pages ?? [] : []
        let foundIds = Set(found.map(\.page.id))
        let memos = found.map { Memo(page: store.pages[$0.page.id] ?? $0.page, excerpt: $0.excerpt) }
            + local.filter { !foundIds.contains($0.id) }.map { Memo(page: $0) }
        guard let sort = request.order.sort else { return memos }
        let excerpts = Dictionary(memos.map { ($0.page.id, $0.excerpt) }) { $1 }
        return memos.map(\.page).sorted(by: sort) { words.name(of: $0) }.map { Memo(page: $0, excerpt: excerpts[$0.id] ?? nil) }
    }

    private func options(_ parsed: ParsedSearch, _ memos: [Memo]) -> [Option] {
        let places = parsed.phrases.isEmpty ? store.pages.searchPlaces(parsed.words) { words.name(of: $0) } : []
        let title = String(parsed.words.prefix(Self.maxTitle))
        let create = Option(
            id: "create-memo",
            look: .command(.squarePen, title.isEmpty ? words("createMemo") : words("searchCreate", ["words": .text(title)]), shortcut: "⌥N")
        ) { navigator.open(.page(commands.createMemo(title: title), in: .all)) }
        let isEmpty = parsed.words.isEmpty && parsed.phrases.isEmpty
        let typed = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.maxTitle))
        let conditions = parsed.phrases.map(\.condition) + parsed.words.split(separator: " ").map { MemoCondition.text(String($0)) }
        let save = Option(id: "smart-folder", look: .command(.slidersHorizontal, words(isEmpty ? "smartFolderCreate" : "smartFolderSave"), shortcut: nil)) {
            navigator.dialog = .smartFolder(nil, draft: SmartFolderDraft(name: typed, filter: MemoFilter(conditions)))
        }
        let others: [Option] = [
            Option(id: "create-folder", look: .command(.folderPlus, words("createFolder"), shortcut: nil)) {
                navigator.dialog = .createFolder(parentId: nil)
            },
            Option(id: "create-database", look: .command(.table2, words("database.create"), shortcut: nil)) {
                navigator.dialog = .createDatabase(parentId: nil)
            },
            Option(id: "all", look: .command(.fileText, words("allMemos"), shortcut: nil)) { navigator.open(.list(.all)) },
            Option(id: "trash", look: .command(.trash2, words("trash"), shortcut: nil)) { navigator.open(.list(.pages(.trash))) },
        ]
        let fitting = others.filter { option in
            guard case .command(_, let label, _) = option.look else { return false }
            return parsed.words.isEmpty || label.localizedCaseInsensitiveContains(parsed.words)
        }
        return places.map { place in Option(id: place.id, look: .place(place)) { navigator.open(place.route()) } }
            + memos.map { memo in
                Option(id: memo.page.id, look: .memo(memo)) {
                    let folder = store.pages.folder(of: memo.page)
                    navigator.open(memo.page.route(in: folder.map { .pages(.folder($0.id)) } ?? .all))
                }
            } + [create, save] + fitting
    }

    private func select(_ options: [Option], _ index: Int) {
        guard options.indices.contains(index) else { return }
        dismiss()
        options[index].run()
    }

    private func move(_ step: Int, _ count: Int) -> KeyPress.Result {
        active = (min(active, count - 1) + step + count) % count
        return .handled
    }

    // MARK: - Rows

    private func note(_ request: Request) -> String? {
        if hasFailed || store.connection != .online { return words("searchLocalOnly") }
        return answer?.request == request ? nil : words("searching")
    }

    private func bar(_ parsed: ParsedSearch, _ request: Request, count: Int) -> some View {
        let isEmpty = request.isEmpty
        return HStack(spacing: 8) {
            if isEmpty { Text(verbatim: words("searchRecent")).text(.xxs).foregroundStyle(.mutedInk) }
            ForEach(parsed.phrases, id: \.text) { phrase in
                Button { keptTexts.insert(phrase.text) } label: {
                    HStack(spacing: 4) {
                        Text(verbatim: words.label(of: phrase.condition)).text(.xxs, .medium).lineLimit(1)
                        Icon(.x, size: 12)
                    }
                    .foregroundStyle(.onSecondaryFill)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(.secondaryFill, in: .rect(cornerRadius: 2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(words("searchConditionRemove", ["name": .text(words.label(of: phrase.condition))]))
            }
            Spacer(minLength: 0)
            if !isEmpty {
                if let note = note(request) { Text(verbatim: note).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                BoxMenu {
                    MenuRows(
                        actions: ([Order.fit] + SortField.allCases.map(Order.field)).map { value in
                            MenuAction(name(of: value), name(of: value), isOn: value == order) { order = value }
                        })
                } label: { _ in
                    HStack(spacing: 4) {
                        Text(verbatim: name(of: order)).text(.xxs, .medium)
                        Icon(.chevronDown, size: 12)
                    }
                    .foregroundStyle(.ink)
                    .contentShape(.rect)
                }
                .accessibilityLabel(words("searchSort"))
                CountText(count)
            }
        }
        .padding(.horizontal, Hand.side)
        .frame(height: 32)
        .background(.muted.faded(0.2))
    }

    private func name(of order: Order) -> String {
        switch order {
        case .fit: words("searchSortFit")
        case .field(let field): words("sortField.\(field.rawValue)")
        }
    }

    private func cell(_ option: Option, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            switch option.look {
            case .place(let page):
                row(page, icon: page.isDatabase ? .table2 : .folder, place: words(page.isDatabase ? "database.label" : "folders"), isActive: isActive)
            case .memo(let memo):
                let page = memo.page
                row(
                    page, icon: page.isLocked ? .lock : .fileText, place: store.pages.place(of: page).map(words.name(of:)),
                    text: page.isLocked ? words("lock.preview") : memo.excerpt ?? page.snippet.flatMap { $0.isEmpty ? nil : $0 } ?? words("bodyEmpty"),
                    time: page.updatedAt, isActive: isActive)
            case .command(let icon, let label, let shortcut):
                HStack(spacing: 8) {
                    Icon(icon, size: 14).foregroundStyle(.mutedInk)
                    Text(verbatim: label).text(.xs).foregroundStyle(.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if let shortcut { Text(verbatim: shortcut).text(.xxxs, .regular, .mono).foregroundStyle(.mutedInk) }
                }
                .padding(.horizontal, 8)
                .frame(height: MenuRow.height)
                .background(isActive ? .muted : Tone.clear, in: .rect(cornerRadius: 2))
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func row(_ page: MemoPage, icon: IconName, place: String?, text: String? = nil, time: String? = nil, isActive: Bool) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PageIconView(icon: page.isLocked ? nil : page.icon, fallback: icon, size: 16).foregroundStyle(.mutedInk)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(marked(words.name(of: page))).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                        if let place { Text(verbatim: place).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                        Spacer(minLength: 0)
                        if let time { MemoTime(moment: time) }
                    }
                    if let text { Text(marked(text)).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                }
            }
            .padding(.horizontal, Hand.side)
            .frame(height: BarHeight.row - 1)
            Hairline()
        }
        .background(isActive ? Tone.muted : .clear)
        .contentShape(.rect)
    }

    /// Shows where the words of the search are.
    private func marked(_ text: String) -> AttributedString {
        var marked = AttributedString(text)
        for word in ParsedSearch(self.text, today: Day.today, keptTexts: keptTexts).words.split(separator: " ") {
            var start = marked.startIndex
            while let range = marked[start...].range(of: word, options: .caseInsensitive) {
                marked[range].swiftUI.backgroundColor = Color(.sRGB, red: 0.89, green: 0.34, blue: 0.18, opacity: 0.2)
                start = range.upperBound
            }
        }
        return marked
    }
}
