import MemoKit
import SwiftUI

/// Everything as one table, worked out from what this device has. What it shows stands in the address, so that a view of it can be pinned.
struct LibraryPane: View {
    /// Which columns there is room for.
    private nonisolated struct Room: Equatable {
        var hasPlace = false
        var hasMore = false

        init() {}
        init(_ width: Double) {
            hasPlace = width >= 640
            hasMore = width >= 900
        }
    }

    let library: Library
    @State private var room = Room()
    @State private var typed: String
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    init(library: Library) {
        self.library = library
        _typed = State(initialValue: library.words)
    }

    var body: some View {
        let rows = store.pages.list(library) { words.name(of: $0) }
        let route = MemoRoute.library(library)
        let isPinned = commands.isPinned(route)
        MemoPane(title: words("library.title")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
            BarIconButton(words(isPinned ? "pinView.take" : "pinView.put"), isPinned ? .pinOff : .pin) { commands.togglePinned(route) }
        } status: {
            PaneStatus(text: words("countItem", ["count": .count(rows.count)]))
        } actions: {
            BarButton(words("createMemo"), icon: .squarePen, look: .strong, line: .none, minWidth: width == .phone ? 112 : 80) { commands.openNewMemo() }
        } content: {
            VStack(spacing: 0) {
                tools
                if store.status == .loading {
                    RowSkeleton()
                } else if rows.isEmpty {
                    EmptyBox(words("library.emptyTitle"), description: words("library.emptyDescription"), icon: .fileText)
                    Spacer(minLength: 0)
                } else {
                    head
                    ThinScroll { LazyVStack(spacing: 0) { ForEach(rows, content: row) } }
                }
            }
            .onGeometryChange(for: Room.self) { Room($0.size.width) } action: { room = $0 }
        }
        .onChange(of: library.words) { if typed != library.words { typed = library.words } }
    }

    private func change(_ next: Library) { navigator.replace(.library(next)) }

    private var tools: some View {
        let layout = width == .phone ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        return VStack(spacing: 0) {
            layout {
                Segments(
                    label: words("library.kindLabel"), options: Library.Kind.allCases.map { ($0, .text(words("library.kind.\($0.rawValue)"))) },
                    value: library.kind, isFlush: true
                ) { kind in
                    var next = library
                    next.kind = kind
                    change(next)
                }
                .frame(maxWidth: width == .phone ? .infinity : nil, maxHeight: 35, alignment: .leading)
                if width == .phone { Hairline() }
                HStack(spacing: 8) {
                    Icon(.search, size: 14).foregroundStyle(.mutedInk)
                    TextField("", text: $typed, prompt: Text(verbatim: words("library.search")).foregroundStyle(.mutedInk))
                        .textFieldStyle(.plain)
                        .text(.xs)
                        .foregroundStyle(.ink)
                        .accessibilityLabel(words("library.search"))
                        .onChange(of: typed) {
                            var next = library
                            next.words = String(typed.prefix(200))
                            if next != library { change(next) }
                        }
                }
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity)
                .frame(height: 35)
            }
            Hairline()
        }
        .background(.card)
    }

    // MARK: - The table

    private func columns(
        @ViewBuilder name: () -> some View, @ViewBuilder place: () -> some View, @ViewBuilder tags: () -> some View, @ViewBuilder created: () -> some View,
        @ViewBuilder edited: () -> some View
    ) -> some View {
        HStack(spacing: 16) {
            name().frame(maxWidth: .infinity, alignment: .leading)
            if room.hasPlace { place().frame(width: 160, alignment: .leading) }
            if room.hasMore {
                tags().frame(width: 176, alignment: .leading)
                created().frame(width: 112, alignment: .leading)
            }
            edited().frame(width: 96, alignment: .leading)
        }
        .padding(.horizontal, 14)
    }

    private var head: some View {
        VStack(spacing: 0) {
            columns {
                sorter(.title, "name")
            } place: {
                sorter(.folder, "folder")
            } tags: {
                Text(verbatim: words("library.tags")).foregroundStyle(.mutedInk)
            } created: {
                sorter(.createdAt, "createdAt")
            } edited: {
                sorter(.editedAt, "editedAt")
            }
            .text(.xxs, .medium)
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.muted.faded(0.35))
    }

    private func sorter(_ sort: Library.Sort, _ key: String) -> some View {
        let isSorted = sort == library.sort
        return Button { change(library.sorted(by: sort)) } label: {
            Hovering { isHovered in
                HStack(spacing: 4) {
                    Text(verbatim: words("library.\(key)")).lineLimit(1)
                    if isSorted { Icon(library.isAscending ? .arrowUp : .arrowDown, size: 12) }
                }
                .foregroundStyle(isSorted || isHovered ? Tone.ink : .mutedInk)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSorted ? .isSelected : [])
    }

    private func row(_ row: LibraryRow) -> some View {
        VStack(spacing: 0) {
            Button { navigator.open(row.page.route()) } label: {
                Hovering { isHovered in
                    columns {
                        HStack(spacing: 8) {
                            PageIconView(icon: row.page.icon, fallback: row.page.fallbackIcon, size: 16).foregroundStyle(.mutedInk)
                            Text(verbatim: row.name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                        }
                    } place: {
                        if let place = row.place {
                            Button { navigator.open(place.route()) } label: { Text(verbatim: row.placeName).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                                .buttonStyle(.plain)
                        }
                    } tags: {
                        Text(verbatim: row.page.tags.map { "#\($0)" }.joined(separator: " ")).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                    } created: {
                        MemoTime(moment: row.page.createdAt)
                    } edited: {
                        MemoTime(moment: row.page.updatedAt)
                    }
                    .frame(height: BarHeight.section - 1)
                    .background(isHovered ? .muted.faded(0.45) : Tone.clear)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            Hairline()
        }
        .actionMenu { row.page.kind == .page ? commands.rowMenuActions(row.page) : commands.placeActions(row.page) }
    }
}
