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
}

/// The sidebar, the list and the memo side by side, or one of them on a phone.
struct MemoShell: View {
    static let listWidth = 320.0

    @State private var width = ShellWidth.wide
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        content
            .environment(\.shellWidth, width)
            .onGeometryChange(for: ShellWidth.self) { ShellWidth($0.size.width) } action: { width = $0 }
            .foregroundStyle(.ink)
            .modifier(MemoDialogs())
            .focusedSceneValue(\.memoCommands, commands)
            .navigationTitle(title)
    }

    private var title: String {
        if case .page(let place) = navigator.route, let page = store.pages[place.pageId] { return words.name(of: page) }
        return words.title(of: store.pages.view(for: navigator.route), in: store.pages)
    }

    private var pageId: String? {
        guard case .page(let place) = navigator.route else { return nil }
        return place.pageId
    }

    /// What shows of the history of the memo.
    private var history: HistoryPlace? {
        guard case .page(let place) = navigator.route, let page = store.pages[place.pageId], page.kind == .page, !page.isDatabase else { return nil }
        return place.history
    }

    @ViewBuilder private var content: some View {
        let view = store.pages.view(for: navigator.route)
        if width == .phone {
            PhoneShell(view: view, pageId: pageId, history: history)
        } else {
            HStack(spacing: 0) {
                SidebarColumn(isTight: width != .wide)
                VStack(spacing: 0) {
                    HeaderBar()
                    HStack(spacing: 0) {
                        if width.hasList || pageId == nil || history == .list {
                            ListColumn(view: view, selectedId: pageId, history: history).frame(width: width.hasList ? Self.listWidth : nil)
                            if width.hasList { Hairline(isVertical: true) }
                        }
                        if width.hasList || pageId != nil && history != .list { BodyColumn(view: view, pageId: pageId, history: history) }
                    }
                }
            }
            #if os(macOS)
                .ignoresSafeArea(edges: .top)
            #endif
        }
    }
}

struct ListColumn: View {
    let view: ListView
    let selectedId: String?
    var history: HistoryPlace?
    @Environment(MemoStore.self) private var store

    var body: some View {
        if let history, let page = selectedId.flatMap({ store.pages[$0] }) {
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
    @Environment(MemoStore.self) private var store

    var body: some View {
        if case .version(let id)? = history, let page = pageId.flatMap({ store.pages[$0] }) {
            VersionPane(page: page, view: view, versionId: id).id(page.id)
        } else {
            BodyPane(view: view, pageId: pageId).id(pageId)
        }
    }
}

/// One of the three on a phone: the folders, a list or a memo.
private struct PhoneShell: View {
    let view: ListView
    let pageId: String?
    let history: HistoryPlace?
    @Environment(Navigator.self) private var navigator
    @State private var dragged = 0.0

    private var parent: MemoRoute? {
        switch navigator.route {
        case .home: nil
        case .page(let place) where history != nil:
            .page(PagePlace(pageId: place.pageId, view: place.view, history: history == .list ? nil : .list))
        case .page: .list(view)
        default: .home
        }
    }

    var body: some View {
        ZStack {
            if let pageId, history == .list {
                ListColumn(view: view, selectedId: pageId, history: history).transition(.move(edge: .trailing))
            } else if let pageId {
                BodyColumn(view: view, pageId: pageId, history: history).transition(.move(edge: .trailing))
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
        .animation(.easeOut(duration: 0.18), value: navigator.route)
    }
}

private struct PhoneFolders: View {
    @Commands private var commands
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            PageBar(words.brand)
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
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BarIconButton(words("app.back"), .chevronLeft, line: .none) { navigator.goBack() }.disabled(navigator.past.isEmpty)
                BarIconButton(words("app.forward"), .chevronRight, line: .none) { navigator.goForward() }.disabled(navigator.future.isEmpty)
                Hairline(isVertical: true)
                Color.clear.contentShape(.rect).windowDrag()
                BarButton(words("search"), icon: .search, shortcut: "⌘K") { navigator.dialog = .search }
            }
            .frame(height: BarHeight.bar - 1)
            Hairline()
        }
        .background(.card)
    }
}

extension View {
    /// Lets the user move the window by an empty part of its bar.
    @ViewBuilder func windowDrag() -> some View {
        #if os(macOS)
            gesture(WindowDragGesture()).allowsWindowActivationEvents(true)
        #else
            self
        #endif
    }
}

/// The sidebar beside the columns. The user chooses how wide it is, or that only its pictures show.
private struct SidebarColumn: View {
    private static let widths = 200.0...420.0
    private static let standardWidth = 256.0
    private static let railWidth = 48.0
    #if os(macOS)
        /// Where the buttons of the window are.
        private static let windowButtons = 72.0
    #else
        private static let windowButtons = 0.0
    #endif

    /// Starts narrow. What the user chose for wide windows is kept.
    let isTight: Bool
    @AppStorage(DeviceKey.sidebarWidth) private var storedWidth = Self.standardWidth
    @AppStorage(DeviceKey.isSidebarCollapsed) private var isWideCollapsed = false
    @State private var isTightCollapsed = true
    @State private var dragStart: Double?
    @Environment(\.words) private var words

    private var isCollapsed: Bool { isTight ? isTightCollapsed : isWideCollapsed }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    if !isCollapsed || Self.windowButtons == 0 { toggle }
                    if !isCollapsed {
                        Text(verbatim: words.brand.uppercased()).text(.xs, .semibold, .mono).foregroundStyle(.ink).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.leading, isCollapsed ? 0 : Self.windowButtons)
                .frame(maxWidth: .infinity, minHeight: BarHeight.bar - 1, maxHeight: BarHeight.bar - 1)
                .windowDrag()
                Hairline()
                if isCollapsed, Self.windowButtons > 0 {
                    toggle.frame(height: BarHeight.bar - 1)
                    Hairline()
                }
                ThinScroll { SidebarNav(isCollapsed: isCollapsed) }
                Hairline()
                SidebarFooter(isCollapsed: isCollapsed)
            }
            .frame(width: (isCollapsed ? max(Self.railWidth, Self.windowButtons) : storedWidth) - 1)
            Hairline(isVertical: true).overlay { if !isCollapsed { handle } }
        }
        .background { Rectangle().fill(.sidebar).ignoresSafeArea() }
        .animation(dragStart == nil ? .easeOut(duration: 0.18) : nil, value: isCollapsed)
    }

    private var toggle: some View {
        Button {
            if isTight { isTightCollapsed.toggle() } else { isWideCollapsed.toggle() }
        } label: {
            Hovering { isHovered in
                Icon(isCollapsed ? .panelLeftOpen : .panelLeftClose)
                    .foregroundStyle(isHovered ? Tone.onSidebarAccent : .sidebarInk)
                    .frame(width: 32, height: 32)
                    .background(isHovered ? .sidebarAccent : Tone.clear, in: .rect(cornerRadius: 2))
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .keyboardShortcut("b", modifiers: .command)
        .help(words(isCollapsed ? "menuExpand" : "menuCollapse"))
        .accessibilityLabel(words(isCollapsed ? "menuExpand" : "menuCollapse"))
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
