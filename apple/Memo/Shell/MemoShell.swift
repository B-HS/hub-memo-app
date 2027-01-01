import MemoKit
import SwiftUI

/// Which columns a window has room for, at the widths of the web app.
nonisolated enum ShellWidth {
    /// One screen at a time.
    case phone
    /// The narrow sidebar, and either the list or the memo.
    case tight
    /// The narrow sidebar, the list and the memo.
    case medium
    case wide

    init(_ width: Double) {
        switch width {
        case ..<768: self = .phone
        case ..<848: self = .tight
        case ..<1056: self = .medium
        default: self = .wide
        }
    }

    var hasList: Bool { self == .medium || self == .wide }
}

extension EnvironmentValues {
    @Entry var shellWidth = ShellWidth.wide
    /// Whether something can stand beside a memo. It lies over it otherwise.
    @Entry var hasSidePane = true
}

/// The sidebar, the list and the memo side by side, or one of them on a phone.
struct MemoShell: View {
    static let listWidth = 320.0

    @State private var width = ShellWidth.wide
    @State private var hasSidePane = false
    @AppStorage(DeviceKey.isSidebarCollapsed) private var isWideCollapsed = false
    /// A window without room for the whole sidebar starts with the narrow one. What the user chose for wide windows is kept.
    @State private var isTightCollapsed = true
    /// Whether the list can stay when something stands beside the memo.
    @State private var hasRoomForAll = false
    /// Whether a database can stay when a row and what is said about it are beside it.
    @State private var hasRoomForRows = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        content
            .environment(\.shellWidth, width)
            .environment(\.hasSidePane, hasSidePane)
            .onGeometryChange(for: ShellWidth.self) { ShellWidth($0.size.width) } action: { width = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1280 } action: { hasRoomForAll = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width >= 1536 } action: { hasRoomForRows = $0 }
            .onGeometryChange(for: Bool.self) { $0.size.width >= Peek.minWidth } action: { hasSidePane = $0 }
            .foregroundStyle(.ink)
            .modifier(PeekDialogs(page: hasPeekBeside ? nil : peeked, width: width))
            .modifier(MemoDialogs())
            .modifier(TalkSheet(isWanted: !hasSidePane, width: width))
            .modifier(AskSheet(page: hasSidePane ? nil : askedPage, width: width))
            .modifier(ImportNews())
            .modifier(RecordingPanel())
            .overlay { if let page = navigator.presented { Presentation(page: page).environment(\.shellWidth, width) } }
            .task { await session.calendar.readUse() }
            .onAppear { session.asks.localLabel = words("aiLocal") }
            .onChange(of: navigator.route, initial: true) { old, new in handle(new, since: old) }
            .focusedSceneValue(\.memoCommands, commands)
            .navigationTitle(title)
    }

    /// A link to a comment opens it, and one with an invite asks whether to take it.
    private func handle(_ route: MemoRoute, since old: MemoRoute) {
        if case .page(let place) = route, let threadId = place.threadId { navigator.talk.open(threadId) }
        if route == .inbox {
            navigator.isInboxOpen = true
            navigator.replace(old == route || width == .phone ? .home : old)
        }
        if case .invite(let token) = route {
            navigator.dialog = .acceptLink(token: token)
            navigator.replace(old == route ? .home : old)
        }
    }

    /// What people say stands beside the memo.
    private var hasTalkBeside: Bool { navigator.talk.isOpen && hasSidePane }

    /// The memo beside which questions can be asked.
    private var askedPage: MemoPage? {
        guard database == nil, !navigator.talk.isOpen, !(hasPeekBeside && peeked != nil), let page = pageId.flatMap({ store.pages[$0] }), !page.isLocked, page.isOwn else { return nil }
        return page
    }
    private var hasAskBeside: Bool { navigator.sideAskId != nil && hasSidePane && askedPage != nil }

    private var title: String {
        switch navigator.route {
        case .page(let place): if let page = store.pages[place.pageId] { return words.name(of: page) }
        case .start: return words("home.title")
        case .asks: return words("ask")
        case .library: return words("library.title")
        case .settings(let section, _): return section.map { words("settingsPage.name.\($0.rawValue)") } ?? words("settings")
        default: break
        }
        return words.title(of: store.pages.view(for: navigator.route), in: store.pages)
    }

    /// Where the user is in the settings.
    private var settings: SettingsPlace? {
        guard case .settings(let section, let webhookId) = navigator.route else { return nil }
        return SettingsPlace(section: section, webhookId: webhookId)
    }

    /// Which conversation with an AI is open, when the user is there.
    private var asks: AskPlace? { if case .asks(let id) = navigator.route { AskPlace(id: id) } else { nil } }

    private var peeked: MemoPage? {
        guard let peek = navigator.peek, peek.pageId != pageId, let page = store.pages[peek.pageId], page.kind == .page else { return nil }
        return page
    }

    /// The database that is open. It takes the place of the list as well, because tables are wide.
    private var database: DatabasePlace? {
        let place: PagePlace? =
            switch navigator.route {
            case .page(let place): place
            case .list(.pages(.folder(let id))): PagePlace(pageId: id)
            default: nil
            }
        guard let place, let page = store.pages[place.pageId], page.isDatabase else { return nil }
        return DatabasePlace(page: page, place: place, row: place.rowId.flatMap { store.pages[$0] })
    }

    /// The database of a row that was opened by itself. From a list it is like any other memo.
    private var rowDatabaseRoute: MemoRoute? {
        guard case .page(let place) = navigator.route, place.view == nil, let page = store.pages[place.pageId], page.sourceId != nil, page.trashedAt == nil else {
            return nil
        }
        return page.parentId.map { .page(PagePlace(pageId: $0)) }
    }

    private var hasPeekBeside: Bool { navigator.peek?.place == .side && hasSidePane }

    private var pageId: String? {
        guard case .page(let place) = navigator.route else { return nil }
        return place.pageId
    }

    /// The event that is open in the calendar, which shows a month without one. `nil` anywhere else.
    private var calendarEvent: EventPlace?? { if case .list(.calendar(_, let event)) = navigator.route { .some(event) } else { nil } }

    /// What shows of the history of the memo.
    private var history: HistoryPlace? {
        guard case .page(let place) = navigator.route, let page = store.pages[place.pageId], page.kind == .page, !page.isDatabase else { return nil }
        return place.history
    }

    @ViewBuilder private var content: some View {
        let view = store.pages.view(for: navigator.route)
        let hasBody = asks.map { $0.id != nil } ?? calendarEvent.map { $0 == nil } ?? (settings == nil ? pageId != nil && history != .list : settings?.section != nil)
        if width == .phone {
            PhoneShell(view: view, pageId: pageId, history: history, settings: settings, database: database, rowDatabaseRoute: rowDatabaseRoute, asks: asks)
        } else {
            HStack(spacing: 0) {
                let isCollapsed = width == .wide ? $isWideCollapsed : $isTightCollapsed
                SidebarColumn(isCollapsed: isCollapsed)
                VStack(spacing: 0) {
                    HeaderBar(isCollapsed: isCollapsed, canAskBeside: askedPage != nil && hasSidePane || navigator.talk.isOpen)
                    HStack(spacing: 0) {
                        if navigator.route.isWholeScreen {
                            WholeScreen(route: navigator.route)
                        } else if let database {
                            DatabaseColumns(open: database, view: view, hasSidePane: hasSidePane && !hasPeekBeside, hasRoomForTalk: hasRoomForRows)
                        } else if let rowDatabaseRoute, history == nil {
                            BodyColumn(view: view, pageId: pageId, databaseRoute: rowDatabaseRoute)
                        } else {
                            if width.hasList && !((hasPeekBeside && peeked != nil || hasTalkBeside && pageId != nil || hasAskBeside) && !hasRoomForAll) || !hasBody {
                                ListColumn(view: view, selectedId: pageId, history: history, settings: settings, asks: asks)
                                    .frame(width: width.hasList ? Self.listWidth : nil)
                                if width.hasList { Hairline(isVertical: true) }
                            }
                            if width.hasList || hasBody { BodyColumn(view: view, pageId: pageId, history: history, settings: settings, asks: asks) }
                        }
                        if hasPeekBeside, let peeked { PeekColumn(page: peeked) }
                        if hasAskBeside, let askedPage, let askId = navigator.sideAskId {
                            Hairline(isVertical: true)
                            SideAsk(askId: askId, page: askedPage).frame(width: SidePaneWidth.panel)
                        }
                    }
                }
            }
            #if os(macOS)
                .ignoresSafeArea(edges: .top)
            #endif
        }
    }
}

struct SettingsPlace: Equatable {
    let section: SettingsSection?
    var webhookId: String?
}
struct AskPlace: Equatable { let id: String? }

extension MemoRoute {
    /// Whether the screen needs the room of the list too.
    fileprivate var isWholeScreen: Bool {
        switch self {
        case .start, .library: true
        default: false
        }
    }
}

private struct WholeScreen: View {
    let route: MemoRoute

    var body: some View {
        switch route {
        case .library(let library): LibraryPane(library: library)
        default: StartPane()
        }
    }
}

/// A database with the row that is open in it.
struct DatabasePlace {
    let page: MemoPage
    let place: PagePlace
    let row: MemoPage?
    /// The same without the row.
    var route: MemoRoute { .page(PagePlace(pageId: page.id, view: place.view, viewId: place.viewId)) }
}

/// A database, with the row that is open in it beside it or, where there is no room, in its place.
private struct DatabaseColumns: View {
    let open: DatabasePlace
    let view: ListView
    let hasSidePane: Bool
    var hasRoomForTalk = true
    @Environment(Navigator.self) private var navigator

    var body: some View {
        let isTalkBeside = navigator.talk.isOpen && hasSidePane && open.row != nil
        if open.row == nil || hasSidePane, !isTalkBeside || hasRoomForTalk { DatabasePane(database: open.page, place: open.place).id(open.page.id) }
        if let row = open.row {
            if hasSidePane {
                HStack(spacing: 0) {
                    Hairline(isVertical: true)
                    BodyPane(view: view, pageId: row.id, isBeside: true, onClose: { navigator.goUp(to: open.route) }).id(row.id)
                }
                .frame(maxWidth: isTalkBeside ? hasRoomForTalk ? Peek.maxWidth + SidePaneWidth.panel : .infinity : Peek.maxWidth)
            } else {
                BodyPane(view: view, pageId: row.id, databaseRoute: open.route).id(row.id)
            }
        }
    }
}

struct ListColumn: View {
    let view: ListView
    let selectedId: String?
    var history: HistoryPlace?
    var settings: SettingsPlace?
    var asks: AskPlace?
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator

    /// The file whose memo is open.
    private var selectedFileId: String? {
        guard case .page(let place) = navigator.route else { return nil }
        return place.fileId
    }

    var body: some View {
        if let settings {
            SettingsList(section: settings.section)
        } else if let asks {
            AsksPane(selectedId: asks.id)
        } else if case .files(let kind) = view {
            FilesPane(kindName: kind, selectedId: selectedFileId).id(view)
        } else if view == .tasks {
            TasksPane(selectedId: selectedId)
        } else if case .calendar(let day, let event) = view {
            if let event { EventPane(place: event).id(event) } else { AgendaPane(day: day ?? Day.today, selectedPageId: selectedId) }
        } else if let history, let page = selectedId.flatMap({ store.pages[$0] }) {
            HistoryPane(page: page, view: view, selected: history).id("history \(page.id)")
        } else if case .pages(let pages) = view {
            ListPane(view: pages, selectedId: selectedId).id(pages)
        } else {
            ListPane(view: .all, selectedId: selectedId)
        }
    }
}

struct BodyColumn: View {
    let view: ListView
    let pageId: String?
    var history: HistoryPlace?
    var settings: SettingsPlace?
    var databaseRoute: MemoRoute?
    var asks: AskPlace?
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator

    var body: some View {
        if let asks {
            AskPane(askId: asks.id ?? navigator.draftAskId, isDraft: asks.id == nil)
        } else if let settings {
            let section = settings.section ?? SettingsSection.shown[0]
            if section == .webhooks {
                if let id = settings.webhookId { WebhookPane(webhookId: id).id(id) } else { WebhooksPane() }
            } else {
                SettingsPane(section: section).id(section)
            }
        } else if case .version(let id)? = history, let page = pageId.flatMap({ store.pages[$0] }) {
            VersionPane(page: page, view: view, versionId: id).id(page.id)
        } else if pageId == nil, case .calendar(let day, let event) = view {
            MonthPane(day: day ?? Day.today, event: event)
        } else {
            BodyPane(view: view, pageId: pageId, databaseRoute: databaseRoute).id(pageId)
        }
    }
}

/// One of the three on a phone: the folders, a list or a memo.
private struct PhoneShell: View {
    let view: ListView
    let pageId: String?
    let history: HistoryPlace?
    let settings: SettingsPlace?
    let database: DatabasePlace?
    let rowDatabaseRoute: MemoRoute?
    let asks: AskPlace?
    @Environment(Navigator.self) private var navigator
    @State private var dragged = 0.0

    private var parent: MemoRoute? {
        switch navigator.route {
        case .home: nil
        case .page(let place) where history != nil:
            .page(PagePlace(pageId: place.pageId, view: place.view, history: history == .list ? nil : .list))
        case .page where database != nil: database?.row == nil ? .home : database?.route
        case .page: rowDatabaseRoute ?? .list(view)
        case .list(.calendar(let day, _?)): .list(.calendar(day: day, event: nil))
        case .settings(_?, _): .settings(nil, webhookId: nil)
        case .asks(_?): .asks(id: nil)
        default: .home
        }
    }

    var body: some View {
        ZStack {
            if navigator.route.isWholeScreen {
                WholeScreen(route: navigator.route).transition(.move(edge: .trailing))
            } else if let asks {
                if asks.id == nil { ListColumn(view: view, selectedId: nil, asks: asks).transition(.move(edge: .trailing)) } else {
                    BodyColumn(view: view, pageId: nil, asks: asks).transition(.move(edge: .trailing))
                }
            } else if let settings {
                if settings.section == nil {
                    ListColumn(view: view, selectedId: nil, settings: settings).transition(.move(edge: .trailing))
                } else {
                    BodyColumn(view: view, pageId: nil, settings: settings).transition(.move(edge: .trailing))
                }
            } else if let database {
                DatabaseColumns(open: database, view: view, hasSidePane: false).transition(.move(edge: .trailing))
            } else if let pageId, history == .list {
                ListColumn(view: view, selectedId: pageId, history: history).transition(.move(edge: .trailing))
            } else if let pageId {
                BodyColumn(view: view, pageId: pageId, history: history, databaseRoute: rowDatabaseRoute).transition(.move(edge: .trailing))
            } else if navigator.route == .home {
                PhoneFolders()
            } else {
                ListColumn(view: view, selectedId: nil).transition(.move(edge: .trailing))
            }
        }
        .offset(x: dragged)
        .overlay(alignment: .leading) {
            if let parent {
                Color.clear.frame(width: 16).contentShape(.rect).gesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { dragged = max(0, $0.translation.width) }
                        .onEnded { drag in
                            let isFar = drag.predictedEndTranslation.width > 160
                            withAnimation(.easeOut(duration: 0.18)) {
                                dragged = 0
                                if isFar { navigator.goUp(to: parent) }
                            }
                        })
            }
        }
        .animation(.easeOut(duration: 0.18), value: navigator.route.screen)
    }
}

extension MemoRoute {
    /// The same for changes that stay on the screen, such as what the table of everything is sorted by.
    fileprivate var screen: MemoRoute {
        switch self {
        case .library: .library(Library())
        case .list(.pages(.tags)): .list(.pages(.tags(TagsView())))
        case .list(.files): .list(.files(kind: nil))
        case .list(.calendar(_, let event)): .list(.calendar(day: nil, event: event))
        default: self
        }
    }
}

private struct PhoneFolders: View {
    @Commands private var commands
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                BarIconButton(words("ask"), .sparkles, width: 48) { navigator.open(.asks(id: nil)) }
                BarIconButton(words("calendar"), .calendarDays, width: 48) { navigator.open(.list(.calendar(day: nil, event: nil))) }
                BarIconButton(words("files"), .paperclip, width: 48) { navigator.open(.list(.files(kind: nil))) }
                InboxButton()
            }
            .frame(height: BarHeight.bar - 1)
            Hairline()
            ThinScroll { SidebarNav() }
            Hairline()
            HStack(spacing: 0) {
                SidebarFooter()
                BarButton(words("createMemo"), icon: .squarePen, look: .strong, line: .none, minWidth: 112) { commands.openNewMemo() }
            }
            .frame(height: BarHeight.bar)
        }
        .background { Rectangle().fill(.sidebar).ignoresSafeArea() }
    }
}

extension Words {
    var brand: String { "Memo" }
}

/// The bar over the list and the memo, with what works over all memos at its end.
private struct HeaderBar: View {
    @Binding var isCollapsed: Bool
    /// Whether questions can be asked beside what is open.
    let canAskBeside: Bool
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    private var isAsking: Bool { if case .asks = navigator.route { true } else { canAskBeside && navigator.sideAskId != nil && !navigator.talk.isOpen } }

    private var isInCalendar: Bool {
        switch navigator.route {
        case .list(.calendar): true
        case .page(let place): if case .calendar? = place.view { true } else { false }
        default: false
        }
    }

    private var isInFiles: Bool {
        switch navigator.route {
        case .list(.files): true
        case .page(let place): if case .files? = place.view { true } else { false }
        default: false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if isCollapsed, !SidebarColumn.canHoldToggle {
                    Color.clear.frame(width: SidebarColumn.buttonsBesideRail).contentShape(.rect).windowDrag()
                    SidebarToggle(isCollapsed: $isCollapsed)
                    Hairline(isVertical: true)
                }
                BarIconButton(words("app.back"), .chevronLeft, line: .none) { navigator.goBack() }.disabled(navigator.past.isEmpty)
                BarIconButton(words("app.forward"), .chevronRight, line: .none) { navigator.goForward() }.disabled(navigator.future.isEmpty)
                Hairline(isVertical: true)
                Color.clear.contentShape(.rect).windowDrag()
                BarButton(words("ask"), icon: .sparkles, shortcut: "\u{2318}J", isActive: isAsking) { if canAskBeside { navigator.toggleSideAsk() } else { navigator.open(.asks(id: nil)) } }
                    .keyboardShortcut("j", modifiers: .command)
                BarButton(words("calendar"), icon: .calendarDays, hasSelection: isInCalendar) { navigator.open(.list(.calendar(day: nil, event: nil))) }
                BarButton(words("files"), icon: .paperclip, hasSelection: isInFiles) { navigator.open(.list(.files(kind: nil))) }
                InboxButton()
            }
            .frame(height: BarHeight.bar - 1)
            Hairline()
        }
        .background(.card)
    }
}

extension View {
    /// Lets an empty part of the bar work like the title bar of any other window: it moves the window, and two clicks do what the user chose in the system settings.
    @ViewBuilder func windowDrag() -> some View {
        #if os(macOS)
            gesture(WindowDragGesture())
                .simultaneousGesture(TapGesture(count: 2).onEnded { NSApp.currentEvent?.window?.answerDoubleClick() })
                .allowsWindowActivationEvents(true)
        #else
            self
        #endif
    }
}

#if os(macOS)
    extension NSWindow {
        /// Two clicks on a title bar zoom the window unless the user chose something else.
        fileprivate func answerDoubleClick() {
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "None": break
            case "Minimize": performMiniaturize(nil)
            default: performZoom(nil)
            }
        }
    }
#endif

/// The button that leaves only the pictures of the sidebar.
private struct SidebarToggle: View {
    @Binding var isCollapsed: Bool
    var line = CellLine.leading
    var width = 40.0
    @Environment(\.words) private var words

    var body: some View {
        BarIconButton(words(isCollapsed ? "menuExpand" : "menuCollapse"), isCollapsed ? .panelLeftOpen : .panelLeftClose, line: line, width: width) { isCollapsed.toggle() }
            .keyboardShortcut("b", modifiers: .command)
    }
}

/// The sidebar beside the columns. The user chooses how wide it is, or that only its pictures show.
private struct SidebarColumn: View {
    private static let widths = 200.0...420.0
    private static let standardWidth = 256.0
    private static let railWidth = 48.0
    #if os(macOS)
        /// The room of the buttons of the window, with as much after them as before them. Where they are differs between versions of macOS.
        private static let windowButtons: Double = {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
            guard let first = window.standardWindowButton(.closeButton), let last = window.standardWindowButton(.zoomButton) else { return 72 }
            return first.frame.minX + last.frame.maxX
        }()
    #else
        private static let windowButtons = 0.0
    #endif
    /// The buttons of the window leave no room for another one over the narrow sidebar, so it stands in the bar beside it then.
    static let canHoldToggle = windowButtons == 0
    /// How far the buttons of the window reach over the bar beside the narrow sidebar.
    static let buttonsBesideRail = windowButtons - railWidth

    @Binding var isCollapsed: Bool
    @AppStorage(DeviceKey.sidebarWidth) private var storedWidth = Self.standardWidth
    @State private var dragStart: Double?
    @Environment(\.words) private var words

    /// The bar beside the narrow sidebar goes on over it, below the buttons of the window.
    private var hasBar: Bool { isCollapsed && !Self.canHoldToggle }
    private var shownWidth: Double { (isCollapsed ? Self.railWidth : storedWidth) - 1 }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    Color.clear.contentShape(.rect).windowDrag()
                    if !isCollapsed { SidebarToggle(isCollapsed: $isCollapsed) } else if Self.canHoldToggle {
                        SidebarToggle(isCollapsed: $isCollapsed, line: .none, width: shownWidth)
                    }
                }
                .frame(width: shownWidth, height: BarHeight.bar - 1)
                .clipped()
                Hairline()
                ThinScroll {
                    SidebarNav(isCollapsed: isCollapsed).frame(width: storedWidth - 1).frame(width: shownWidth, alignment: .leading).clipped()
                }
                Hairline()
                SidebarFooter(isCollapsed: isCollapsed)
            }
            .frame(width: shownWidth)
            Hairline(isVertical: true).overlay { if !isCollapsed { handle } }.padding(.top, hasBar ? BarHeight.bar - 1 : 0)
        }
        .background(alignment: .top) { if hasBar { Rectangle().fill(.card).frame(height: BarHeight.bar - 1) } }
        .background { Rectangle().fill(.sidebar).ignoresSafeArea() }
        .animation(dragStart == nil ? .easeOut(duration: 0.18) : nil, value: isCollapsed)
    }

    private var handle: some View {
        Color.clear
            .frame(width: 9)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let start = dragStart ?? storedWidth
                        dragStart = start
                        storedWidth = min(max(start + drag.translation.width, Self.widths.lowerBound), Self.widths.upperBound)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onTapGesture(count: 2) { storedWidth = Self.standardWidth }
            #if os(macOS)
                .pointerStyle(.columnResize)
            #endif
            .accessibilityLabel(words("nav.width"))
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 16.0 : -16.0
                storedWidth = min(max(storedWidth + step, Self.widths.lowerBound), Self.widths.upperBound)
            }
    }
}
