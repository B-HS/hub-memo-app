import MemoKit
import SwiftUI

/// Everything that leads to memos: the lists, the favorites, the folders and the tags.
struct SidebarNav: View {
    private static let tagLimit = 6

    var isCollapsed = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.words) private var words

    /// The list that is open, which is none on a screen of its own.
    private var view: ListView? {
        switch navigator.route {
        case .list(let view): view
        case .page: store.pages.view(for: navigator.route)
        case .home: isPhoneScreen ? nil : .all
        default: nil
        }
    }

    /// The database that is open, or the one of the row that is open.
    private var databaseId: String? {
        guard case .page(let place) = navigator.route, let page = store.pages[place.pageId] else { return nil }
        if page.isDatabase { return page.id }
        return page.sourceId != nil && page.trashedAt == nil && place.view == nil ? page.parentId : nil
    }

    var body: some View {
        let pages = store.pages
        let tags = pages.tags
        let favorites = pages.favorites
        let pins = store.settings.pins.compactMap { address in words.title(ofAddress: address, in: pages).map { (address, $0) } }
        let smartFolders = pages.smartFolders

        VStack(spacing: 0) {
            SidebarGroup {
                SidebarRow(words("search"), .search, shortcut: "⌘K", isCollapsed: isCollapsed) { navigator.dialog = .search }
                SidebarRow(words("home.title"), .house, isActive: navigator.route == .start, isCollapsed: isCollapsed) { navigator.open(.start) }
                listRow(.all, words("allMemos"), .fileText)
                SidebarRow(words("library.title"), .libraryBig, isActive: isInLibrary, isCollapsed: isCollapsed) { navigator.open(.library(Library())) }
                if pages.hasTasks(in: store.sources) {
                    SidebarRow(
                        words("tasks"), .listTodo, count: pages.tasks(in: store.sources, userId: store.userId).count, isActive: view == .tasks, isCollapsed: isCollapsed
                    ) { navigator.open(.list(.tasks)) }
                }
                // A phone has no bar over everything for these.
                if isPhoneScreen {
                    SidebarRow(words("calendar"), .calendarDays) { navigator.open(.list(.calendar(day: nil, event: nil))) }
                    SidebarRow(words("files"), .paperclip) { navigator.open(.list(.files(kind: nil))) }
                    SidebarRow(words("ask"), .sparkles) { navigator.open(.asks(id: nil)) }
                }
            }
            if !favorites.isEmpty || !pins.isEmpty {
                SidebarGroup(words("favorites"), isLabelHidden: isCollapsed) {
                    ForEach(favorites) { page in
                        SidebarRow(words.name(of: page), isCollapsed: isCollapsed) {
                            PageIconView(icon: page.icon, fallback: .star, size: 16)
                        } action: {
                            navigator.open(page.route())
                        }
                        .actionMenu { [MenuAction("favorite", words("favoriteRemove"), .starOff) { commands.toggleFavorite(page) }] }
                    }
                    ForEach(pins, id: \.0) { address, label in
                        let route = MemoRoute(address: address) ?? .home
                        SidebarRow(label, .pin, isActive: route == navigator.route, isCollapsed: isCollapsed) { navigator.open(route) }
                            .actionMenu { [commands.pinAction(route)] }
                    }
                }
            }
            SidebarGroup(words("folders"), isLabelHidden: isCollapsed) {
                FolderTree(groups: pages.placesByParent, selectedId: selectedPlace, isCollapsed: isCollapsed)
            } end: {
                BarMenu(words("nav.create"), .plus, line: .none) {
                    MenuRows(actions: [
                        MenuAction("folder", words("createFolder"), .folderPlus) { navigator.dialog = .createFolder(parentId: nil) },
                        MenuAction("database", words("database.create"), .table2) { navigator.dialog = .createDatabase(parentId: nil) },
                    ])
                }
            }
            if !smartFolders.isEmpty {
                SidebarGroup(words("smartFolders"), isLabelHidden: isCollapsed) {
                    ForEach(smartFolders) { folder in
                        SidebarRow(
                            words.name(of: folder), count: folder.filter.flatMap { session.smartLists.count($0, in: store) }, isActive: selectedPlace == folder.id,
                            isCollapsed: isCollapsed
                        ) {
                            PageIconView(icon: folder.icon, fallback: .slidersHorizontal, size: 16)
                        } action: {
                            navigator.open(folder.route())
                        }
                        .actionMenu { commands.smartFolderActions(folder) }
                    }
                }
            }
            if !tags.isEmpty {
                SidebarGroup(words("tags"), isLabelHidden: isCollapsed) {
                    ForEach(tags.prefix(Self.tagLimit)) { tag in
                        let view = ListView.pages(.tags(TagsView(names: [tag.name])))
                        SidebarRow(tag.name, .hash, count: tag.count, isActive: self.view == view, isCollapsed: isCollapsed) {
                            navigator.open(.list(view))
                        }
                        .actionMenu { commands.tagActions(tag.name) }
                    }
                    let all = ListView.pages(.tags(TagsView()))
                    SidebarRow(words("allTags"), .hash, count: pages.taggedCount, isActive: view == all, isCollapsed: isCollapsed) {
                        navigator.open(.list(all))
                    }
                }
            }
            sharedGroup
            SidebarGroup {
                rowUnlessEmpty(.templates, words("templates"), .layoutTemplate)
                rowUnlessEmpty(.publications, words("publications"), .globe)
                rowUnlessEmpty(.archive, words("archive"), .archive)
                listRow(.trash, words("trash"), .trash2)
            }
        }
    }

    private var selectedPlace: String? {
        if let databaseId { return databaseId }
        guard case .pages(.folder(let id))? = view else { return nil }
        return id
    }

    private var isInLibrary: Bool { if case .library = navigator.route { true } else { false } }

    private func listRow(_ list: PagesView, _ label: String, _ icon: IconName) -> some View {
        SidebarRow(label, icon, count: store.pages.list(list).count, isActive: view == .pages(list) && databaseId == nil, isCollapsed: isCollapsed) {
            navigator.open(.list(.pages(list)))
        }
    }

    @ViewBuilder private func rowUnlessEmpty(_ list: PagesView, _ label: String, _ icon: IconName) -> some View {
        if !store.pages.list(list).isEmpty { listRow(list, label, icon) }
    }

    @ViewBuilder private var sharedGroup: some View {
        let received = store.pages.receivedPlaces
        if !store.pages.list(.shared).isEmpty {
            SidebarGroup(words("share.nav"), isLabelHidden: isCollapsed) {
                listRow(.shared, words("shared"), .users)
                if !received.isEmpty { FolderTree(groups: received, selectedId: selectedPlace, isCollapsed: isCollapsed) }
            }
        }
    }
}

/// Folders and databases as rows of the sidebar.
struct FolderTree: View {
    private static let maxIndent = 6

    let groups: PlaceGroups
    let selectedId: String?
    var isCollapsed = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let rows = listFolderRows(groups) { session.openFolders.contains($0) }
        let counts = store.pages.countsByFolder
        ForEach(rows) { row in
            SidebarRow(
                words.name(of: row.folder), count: counts[row.id] ?? 0, isActive: row.id == selectedId, isCollapsed: isCollapsed, isLight: true,
                indent: Double(min(row.depth, Self.maxIndent)) * (Platform.isPhone ? 22 : 16) - (Platform.isPhone ? 8 : 0)
            ) {
                HStack(spacing: 0) {
                    toggle(row)
                    PageIconView(icon: row.folder.icon, fallback: row.folder.isDatabase ? .table2 : row.isExpanded && !isCollapsed ? .folderOpen : .folder, size: 16)
                }
            } action: {
                navigator.open(row.folder.route())
            }
            .actionMenu { commands.placeActions(row.folder) }
            .pageDrag(isCollapsed || row.folder.isNotesFolder || !store.pages.canLeavePlace(row.folder) ? [] : [row.id])
            .pageDrop(on: row.folder, height: BarHeight.side)
            .accessibilityHint(row.hasChildren ? words(row.isExpanded ? "menuCollapse" : "menuExpand") : "")
            .frame(height: isCollapsed && row.depth > 0 ? 0 : BarHeight.side, alignment: .top)
            .clipped()
            .accessibilityHidden(isCollapsed && row.depth > 0)
        }
    }

    private func toggle(_ row: FolderRow) -> some View {
        Icon(.chevronRight, size: 12)
            .rotationEffect(.degrees(row.isExpanded ? 90 : 0))
            .animation(.easeOut(duration: 0.15), value: row.isExpanded)
            .opacity(row.hasChildren && !isCollapsed ? 1 : 0)
            .frame(width: Platform.isPhone ? 24 : 16, height: BarHeight.side)
            .contentShape(.rect)
            .highPriorityGesture(TapGesture().onEnded { session.toggleFolder(row.id) }, isEnabled: row.hasChildren && !isCollapsed)
    }
}
