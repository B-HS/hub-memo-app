import MemoKit
import SwiftUI

/// One column of the app. Only its content scrolls.
struct MemoPane<Lead: View, Trail: View, End: View, Status: View, Actions: View, Content: View>: View {
    var title: String?
    @ViewBuilder let lead: () -> Lead
    @ViewBuilder let trail: () -> Trail
    @ViewBuilder let end: () -> End
    @ViewBuilder let status: () -> Status
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let content: () -> Content
    @Environment(\.isPhoneScreen) private var isPhoneScreen

    var body: some View {
        #if os(iOS)
            if isPhoneScreen { screen } else { column }
        #else
            column
        #endif
    }

    #if os(iOS)
        private var screen: some View {
            content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .modifier(PhoneFrame(heading: { if let title { PhoneTitle(title) } else { HStack(spacing: 6, content: trail) } }, note: status, end: end, actions: actions))
                .background { Rectangle().fill(Tone.background).ignoresSafeArea() }
        }
    #endif

    private var column: some View {
        VStack(spacing: 0) {
            PageBar(title, lead: lead, content: trail, end: end)
            content().frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 0) {
                Hairline()
                HStack(spacing: 0) {
                    HStack(spacing: 12) { status() }.padding(.horizontal, Hand.side).frame(maxWidth: .infinity, alignment: .leading)
                    actions()
                }
                .frame(height: BarHeight.bar - 1)
            }
            .background { Rectangle().fill(.card).ignoresSafeArea(edges: .bottom) }
        }
        .background(Tone.background)
    }
}

/// Says why changes are not on their way, and otherwise `text`.
struct PaneStatus: View {
    let text: String?
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let waiting = store.waitingCount > 0 ? " · \(words("waiting", ["count": .count(store.waitingCount)]))" : ""
        let trouble: String? = switch store.connection {
        case .online: nil
        case .offline: words("offline") + waiting
        case .unavailable: words("connectionUnavailable") + waiting
        }
        if let text = trouble ?? text { Text(verbatim: text).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk).lineLimit(1) }
    }
}

/// The shape of the rows that are on their way.
struct RowSkeleton: View {
    var count = 8
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                VStack(alignment: .leading, spacing: 8) {
                    Rectangle().fill(.muted).frame(width: index.isMultiple(of: 2) ? 168 : 128, height: 10)
                    Rectangle().fill(.muted.faded(0.6)).frame(width: index.isMultiple(of: 3) ? 232 : 200, height: 8)
                }
                .padding(.horizontal, Hand.side)
                .frame(maxWidth: .infinity, minHeight: BarHeight.row - 1, alignment: .leading)
                Hairline()
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement()
        .accessibilityLabel(words("ui.loading"))
    }
}

/// The memos of a folder or a smart folder, of some tags, of all folders or of the trash.
struct ListPane: View {
    let view: PagesView
    let selectedId: String?

    @State private var choice = RowChoice()
    @State private var swipedId: String?
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    /// Lists of what was put away, published or shared have no order to choose and nothing to write into.
    private var isAside: Bool { [.trash, .archive, .publications, .shared].contains(view) }

    private var folder: MemoPage? {
        guard case .folder(let id) = view, let page = store.pages[id], page.kind != .page, !page.isDatabase, page.isListed else { return nil }
        return page
    }

    private var isUnknownFolder: Bool {
        guard case .folder = view else { return false }
        return folder == nil
    }

    var body: some View {
        let pages = store.pages
        let folder = folder
        let order = ListOrder(folder: folder, settings: store.settings)
        let calendar = MemoCalendar(weekStartsOn: store.settings.weekStartsOn)
        let smart = folder?.filter.map { session.smartLists.list($0, in: store) }
        let found = smart?.pages ?? pages.list(view)
        let memos = isAside ? found : found.sorted(by: order.sort) { words.name(of: $0) }
        let sections = isAside ? [PageSection(key: .others, pages: memos)] : memos.grouped(today: calendar.today, order: order)
        let shown = sections.flatMap(\.pages)
        let chosen = choice.chosen(of: shown)

        MemoPane(title: words.title(of: .pages(view), in: pages)) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
            if choice.isChoosing {
                if isPhoneScreen {
                    BarIconButton(words("choice.all"), .listChecks, isActive: !shown.isEmpty && chosen.count == shown.count) { choice.start(chosen.count == shown.count ? [] : Set(shown.map(\.id))) }
                }
                BarButton(words("choice.finish")) { choice.finish() }
            } else if !isAside, !isUnknownFolder {
                if folder?.isEditable ?? true { ListOrderMenu(folder: folder) }
                if view != .templates { BarMenu(words(folder?.isSmartFolder == true ? "smartFolderActions" : "folderActions"), .ellipsis) { MenuRows(actions: listActions(folder, memos)) } }
            }
        } status: {
            if choice.isChoosing {
                if !isPhoneScreen {
                    Checkbox(label: words("choice.all"), isOn: chosen.isEmpty ? false : chosen.count < shown.count ? nil : true) { isOn in
                        choice.start(isOn ? Set(shown.map(\.id)) : [])
                    }
                }
                Text(verbatim: words("choice.chosen", ["count": .count(chosen.count)])).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk)
            } else {
                PaneStatus(text: store.status == .ready ? words(isAside ? "countItem" : "countMemo", ["count": .count(memos.count)]) : nil)
            }
        } actions: {
            if choice.isChoosing { ChoiceBar(chosen: chosen) } else { barActions(folder, memos) }
        } content: {
            VStack(spacing: 0) {
                if view == .shared { ReceivedInvites() }
                if case .tags(let tags) = view, store.status == .ready { TagFilter(view: tags) { navigator.replace(.list(.pages(.tags($0)))) } }
                if let smart, smart.status != .ready { smartNotice(smart.status) } else { content(folder, memos, sections) }
            }
        }
        .task(id: shown.isEmpty) { if Sample.isChoosing { choice.start(Set(shown.prefix(2).map(\.id))) } }
        .task(id: folder?.filter) { if let filter = folder?.filter { await session.smartLists.refresh(filter, in: store) } }
    }

    @ViewBuilder private func smartNotice(_ status: SmartLists.Status) -> some View {
        if status == .loading { RowSkeleton() } else { notice("smartFolderFailed", .slidersHorizontal) }
    }

    // MARK: - What the bars offer

    private func listActions(_ folder: MemoPage?, _ memos: [MemoPage]) -> [MenuAction] {
        let choose = memos.isEmpty ? [] : [MenuAction("choose", words("choice.start"), .listChecks) { choice.start() }]
        var own = folder.map { $0.isSmartFolder ? commands.smartFolderActions($0) : commands.folderActions($0) } ?? []
        if case .tags(let tags) = view, !(tags.names + tags.excluded).isEmpty {
            own.append(
                MenuAction("save", words("smartFolderSave"), .slidersHorizontal) {
                    navigator.dialog = .smartFolder(nil, draft: SmartFolderDraft(name: words.title(of: tags), filter: tags.filter))
                })
        }
        return choose + [commands.pinAction(.list(.pages(view)))] + own
    }

    @ViewBuilder private func barActions(_ folder: MemoPage?, _ memos: [MemoPage]) -> some View {
        if view == .trash {
            if memos.count + store.pages.expiredCount > 0 { BarButton(words("trashEmptying"), icon: .trash2) { navigator.dialog = .emptyTrash } }
        } else if view == .templates {
            BarButton(words("template.create"), icon: .squarePen, look: .strong, line: .none, minWidth: width == .phone ? 112 : 80) { commands.openNewTemplate() }
        } else if !isAside, !isUnknownFolder, folder?.takesPages ?? true {
            let templates = folder?.isSmartFolder == true ? [] : store.pages.list(.templates)
            if !templates.isEmpty, !isPhoneScreen {
                BoxMenu(place: .above) {
                    MenuRows(
                        actions: templates.map { template in
                            MenuAction(template.id, words.name(of: template), .layoutTemplate) {
                                Task { await commands.createMemo(from: template, in: folder?.id, view: .pages(view)) }
                            }
                        })
                } label: { isOpen in
                    BarIconFace(.layoutTemplate, isOpen: isOpen)
                }
                .accessibilityLabel(words("template.choose"))
                .help(words("template.choose"))
            }
            let own = folder.flatMap { $0.isSmartFolder ? nil : $0 }
            CreateButton(folderId: own?.id, view: own != nil || folder == nil ? .pages(view) : .all, takesTemplates: folder?.isSmartFolder != true)
        }
    }

    // MARK: - Rows

    @ViewBuilder private func content(_ folder: MemoPage?, _ memos: [MemoPage], _ sections: [PageSection]) -> some View {
        if store.status == .loading || (isUnknownFolder && !store.isComplete && store.status != .failed) {
            RowSkeleton()
        } else if store.status == .failed {
            notice("loadFailed", .cloudOff) { BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await store.sync() } } }
        } else if isUnknownFolder {
            notice("folderUnknown", .fileText)
        } else if memos.isEmpty {
            emptyNotice(folder)
        } else {
            ThinScroll {
                LazyVStack(spacing: 0) {
                    if view == .trash, store.pages.expiredCount > 0 {
                        Text(verbatim: words("trashExpired", ["count": .count(store.pages.expiredCount)]))
                            .text(.xxs, lineHeight: 16)
                            .foregroundStyle(.mutedInk)
                            .padding(.horizontal, Hand.side)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.muted.faded(0.3))
                        Hairline()
                    }
                    ForEach(sections) { section in
                        if sections.count > 1 || section.key != .others { SectionBar(title(of: section.key), count: section.pages.count) }
                        rows(section.pages, sections, folder)
                    }
                }
            }
        }
    }

    @ViewBuilder private func rows(_ pages: [MemoPage], _ sections: [PageSection], _ folder: MemoPage?) -> some View {
        if !isAside, store.settings.isGallery(folder) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 144), spacing: 0)], spacing: 0) {
                ForEach(pages) { page in
                    MemoCard(page: page, text: text(of: page), isSelected: page.id == selectedId, isChosen: chosenMark(page)) { press(page, $0, sections) }
                        .actionMenu { choice.isChoosing ? [] : menuActions(page) }
                        .pageDrag(movedIds(page, sections))
                }
            }
        } else {
            ForEach(pages) { page in
                MemoRow(
                    page: page, text: text(of: page), isSelected: page.id == selectedId, isChosen: chosenMark(page),
                    isSwipeOpen: Binding(get: { swipedId == page.id }, set: { swipedId = $0 ? page.id : nil }), swipeActions: swipeActions(page)
                ) { press(page, $0, sections) }
                .actionMenu { choice.isChoosing ? [] : menuActions(page) }
                .pageDrag(movedIds(page, sections))
            }
        }
    }

    private func chosenMark(_ page: MemoPage) -> Bool? { choice.isChoosing ? choice.contains(page.id) : nil }

    private func press(_ page: MemoPage, _ isRange: Bool, _ sections: [PageSection]) {
        if choice.isChoosing { return choice.toggle(page.id, isRange: isRange, in: sections.flatMap(\.pages)) }
        if isRange, !isAside { return choice.startRange(from: selectedId, to: page.id, in: sections.flatMap(\.pages)) }
        if page.kind == .page { navigator.open(.page(page.id, in: .pages(view))) } else if view != .trash, view != .archive { navigator.open(page.route()) }
    }

    private func swipeActions(_ page: MemoPage) -> [MenuAction] {
        switch view {
        case .trash: commands.trashActions(page)
        case .archive: commands.archiveActions(page)
        case .publications, .shared, .templates: []
        default: commands.memoActions(page)
        }
    }

    private func menuActions(_ page: MemoPage) -> [MenuAction] {
        isAside || view == .templates ? swipeActions(page) : commands.openActions(page) + commands.rowMenuActions(page)
    }

    /// A row that is chosen takes the others along.
    private func movedIds(_ page: MemoPage, _ sections: [PageSection]) -> [String] {
        guard !isAside, store.pages.canLeavePlace(page) else { return [] }
        return choice.contains(page.id) ? choice.chosen(of: sections.flatMap(\.pages)).map(\.id) : [page.id]
    }

    // MARK: - Texts

    private func text(of page: MemoPage) -> RowText {
        let order = ListOrder(folder: folder, settings: store.settings)
        return RowText(
            title: words.name(of: page), preview: description(page),
            time: page.trashedAt ?? (view == .archive ? page.archivedAt : nil) ?? page.time(for: isAside ? .editedAt : order.sort.field),
            hasNews: page.id != selectedId && page.hasNews(for: session.account.id))
    }

    private func description(_ page: MemoPage) -> String {
        guard view == .trash, let expiresAt = page.expiresAt else { return preview(page) }
        return "\(words("trashDaysLeft", ["count": .count(Day.between(Day.today, Moment.day(expiresAt)))])) · \(preview(page))"
    }

    private func preview(_ page: MemoPage) -> String {
        if page.isLocked { return words("lock.preview") }
        if view == .shared {
            guard let share = page.share else { return words("share.isShared") }
            return words("share.isOf", ["name": .text(share.owner.name)])
        }
        if page.kind == .page { return page.snippet.flatMap { $0.isEmpty ? nil : $0 } ?? words("bodyEmpty") }
        if page.isSmartFolder { return words("smartFolders") }
        let pages = store.pages
        let count = pages.values.count { other in
            guard other.kind == .page else { return false }
            switch view {
            case .trash: return other.trashRootId == page.id
            case .archive: return other.archivedAt == page.archivedAt && pages.isPage(other, within: page.id)
            default: return other.isMemo && other.isListed && pages.isPage(other, within: page.id)
            }
        }
        return words(page.isDatabase ? "database.rowCount" : "countMemo", ["count": .count(count)])
    }

    private func title(of key: SectionKey) -> String {
        switch key {
        case .pinned: words("pinned")
        case .others: words("sectionOthers")
        case .today: words("sectionToday")
        case .yesterday: words("sectionYesterday")
        case .week: words("sectionWeek")
        case .month: words("sectionMonth")
        case .monthOf(let month): Day.noon("\(month)-01").formatted(.dateTime.month(.wide).locale(words.language.locale))
        case .year(let year): Day.noon("\(year)-01-01").formatted(.dateTime.year().locale(words.language.locale))
        }
    }

    private func notice(_ key: String, _ icon: IconName, @ViewBuilder action: @escaping () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 0) {
            EmptyBox(words("\(key)Title"), description: words("\(key)Description"), icon: icon, action: action)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func emptyNotice(_ folder: MemoPage?) -> some View {
        if folder?.isSmartFolder == true { notice("smartFolderEmpty", .slidersHorizontal) } else {
            switch view {
            case .trash: notice("trashEmpty", .trash2)
            case .archive: notice("archiveEmpty", .archive)
            case .publications: notice("publicationsEmpty", .globe)
            case .shared: notice("share.empty", .users)
            case .templates: notice("template.empty", .layoutTemplate)
            case .tags: notice("tagEmpty", .hash)
            case .all, .folder: notice("empty", .fileText)
            }
        }
    }
}
