import MemoKit
import SwiftUI

/// The rows of a view in the way that it wants them, or a word on why they are not there.
struct ViewBody: View {
    let shown: ShownView?
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        if let shown {
            if shown.view.type == .form { FormPane(source: shown.source, view: shown.view, isLocked: shown.isLocked).id(shown.view.id) } else { ViewContent(view: shown).id("\(shown.view.id) \(shown.view.type)") }
        } else if store.connection == .online, !store.isComplete {
            RowSkeleton().frame(maxHeight: .infinity, alignment: .top)
        } else {
            EmptyBox(words("database.notHereTitle"), description: words("database.notHereDescription"), icon: .database).frame(maxHeight: .infinity, alignment: .top)
        }
    }
}

struct ViewContent: View {
    private static let step = 100
    /// The rows of a feed are long.
    private static let feedStep = 20

    let view: ShownView
    @State private var folded: Set<GroupKey> = []
    @State private var limits: [String: Int] = [:]
    @State private var drag = RowDrag()
    @Texts private var texts
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        let colors = RowColors(view.view, view.context)
        if view.view.type == .map, session.account.isAdmin {
            GeometryReader { room in DatabaseMap(view: view, colors: colors).environment(\.planeSize, room.size) }
        } else {
            PlaneScroll { Plane { content(colors, width: $0) } }
        }
    }

    /// Reads how large the plane is, which only what stands in it knows.
    private struct Plane<Content: View>: View {
        @ViewBuilder let content: (Double) -> Content
        @Environment(\.planeSize) private var planeSize

        var body: some View { content(planeSize.width) }
    }

    private var label: String { words("database.viewType.\(view.view.type.rawValue)") }

    private func empty(_ title: String, _ description: String, _ icon: IconName, _ width: Double) -> some View {
        EmptyBox(words(title), description: words(description), icon: icon).frame(width: width)
    }

    @ViewBuilder private func content(_ colors: RowColors, width: Double) -> some View {
        switch view.view.type {
        case .board:
            if let grouping = view.grouping, let groups = view.shown.groups {
                DatabaseBoard(view: view, grouping: grouping, groups: groups, drag: drag, colors: colors)
            } else {
                empty("database.boardEmptyTitle", "database.boardEmptyDescription", .columns3, width)
            }
        case .calendar, .timeline:
            if let dates = view.source.dateSource(of: view.view) {
                if view.view.type == .calendar {
                    DatabaseCalendar(view: view, dates: dates, colors: colors, label: label)
                } else {
                    DatabaseTimeline(view: view, dates: dates, colors: colors, label: label, foldedGroups: folded) { AnyView(head($0)) }
                }
            } else {
                empty("database.noDateTitle", "database.noDateDescription", .calendarX2, width)
            }
        default:
            if view.isFiltered, view.shown.rows.isEmpty {
                empty("database.nothingFitsTitle", "database.nothingFitsDescription", .listFilter, width)
            } else if view.view.type == .chart {
                DatabaseChart(view: view)
            } else if let grouping = view.grouping, let groups = view.shown.groups {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(groups) { group in
                        head(group)
                        if !folded.contains(group.key) {
                            rows(group.rows, "\(label), \(texts.name(of: group.key, in: grouping))", group.id, colors, view.values(for: group.key, in: grouping) ?? [:])
                        }
                    }
                }
            } else {
                rows(view.shown.rows, label, "", colors, [:])
            }
        }
    }

    @ViewBuilder private func head(_ group: RowGroup) -> some View {
        if let grouping = view.grouping {
            let isOpen = !folded.contains(group.key)
            let values = view.isReadOnly ? nil : view.values(for: group.key, in: grouping)
            GroupHead(key: group.key, grouping: grouping, count: group.rows.count, isOpen: isOpen, onToggle: { if isOpen { folded.insert(group.key) } else { folded.remove(group.key) } }, onCreate: values.map { values in { view.startRow(values) } })
        }
    }

    @ViewBuilder private func rows(_ rows: [MemoPage], _ label: String, _ key: String, _ colors: RowColors, _ values: [String: JSON]) -> some View {
        let step = view.view.type == .feed ? Self.feedStep : Self.step
        let limit = limits[key] ?? step
        let isTree = view.view.type != .gallery && view.view.type != .feed
        let lines = rowLines(rows, relation: isTree ? view.source.parentProperty : nil, foldedIds: Set(session.foldedRows))
        switch view.view.type {
        case .table: DatabaseTable(label: label, view: view, lines: lines, rows: rows, drag: drag, colors: colors, values: values)
        case .gallery: DatabaseGallery(view: view, shown: Array(rows.prefix(limit)), rows: rows, drag: drag, colors: colors)
        case .feed: DatabaseFeed(view: view, rows: Array(rows.prefix(limit)), colors: colors)
        default: DatabaseList(view: view, lines: Array(lines.prefix(limit)), rows: rows, drag: drag, colors: colors)
        }
        if view.view.type != .table { MoreRowsButton(count: lines.count - limit) { limits[key] = limit + step }.sticksToSide() }
    }
}
