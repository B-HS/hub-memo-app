import Foundation

/// Several views at once. Each of them belongs to the dashboard and names it as its block.
public struct Dashboard: Hashable, Sendable {
    public struct Widget: Hashable, Sendable, Identifiable {
        public var viewId: String
        public var width: Int
        public var id: String { viewId }

        public init(viewId: String, width: Int) {
            self.viewId = viewId
            self.width = width
        }
    }

    public struct Row: Hashable, Sendable {
        public var height: ViewHeight
        public var widgets: [Widget]

        public init(height: ViewHeight = .medium, widgets: [Widget]) {
            self.height = height
            self.widgets = widgets
        }

        fileprivate func hasRoom(for widget: Widget) -> Bool {
            widgets.count < Dashboard.columns / Dashboard.minWidth && widgets.reduce(0) { $0 + $1.width } + widget.width <= Dashboard.columns
        }
    }

    public enum Step: Sendable, CaseIterable { case back, on, up, down }

    /// Into how many parts the width of a dashboard is split.
    public static let columns = 12
    public static let maxWidgets = 12
    public static let minWidth = 3
    private static let newWidth = 6

    public var rows: [Row]
    /// What has to be true in every view of a source.
    public var filters: [String: MemoFilter]

    public init(_ json: JSON) {
        rows = (json["rows"].array ?? []).map { row in
            Row(
                height: row["height"].string.flatMap(ViewHeight.init) ?? .medium,
                widgets: (row["widgets"].array ?? []).compactMap { widget in
                    guard let id = widget["viewId"].string, let width = widget["width"].int, width > 0 else { return nil }
                    return Widget(viewId: id, width: width)
                })
        }
        filters = Dictionary(
            (json["filters"].array ?? []).compactMap { shared in
                guard let id = shared["sourceId"].string, let filter: MemoFilter = shared["filter"].read() else { return nil }
                return (id, filter)
            }
        ) { $1 }
    }

    public var json: JSON {
        [
            "rows": .array(
                rows.map { row in
                    [
                        "height": .string(row.height.rawValue),
                        "widgets": .array(row.widgets.map { ["viewId": .string($0.viewId), "width": .optional($0.width)] }),
                    ]
                }),
            "filters": .array(
                filters.sorted { $0.key < $1.key }.filter { !$0.value.conditions.isEmpty }.map { ["sourceId": .string($0.key), "filter": $0.value.json] }),
        ]
    }

    /// Leaves out views that are gone, and puts those that have no place yet at the end.
    public func rows(for viewIds: [String]) -> [Row] {
        let known = rows.map { Row(height: $0.height, widgets: $0.widgets.filter { viewIds.contains($0.viewId) }) }.filter { !$0.widgets.isEmpty }
        let placed = Set(known.flatMap(\.widgets).map(\.viewId))
        var rows = Self.settle(known)
        for id in viewIds where !placed.contains(id) {
            let widget = Widget(viewId: id, width: Self.newWidth)
            if let last = rows.last, last.hasRoom(for: widget) { rows[rows.count - 1].widgets.append(widget) } else { rows.append(Row(widgets: [widget])) }
        }
        return rows
    }

    /// Widgets that a row has no room for go into a new one below, so that no row is wider than the dashboard.
    private static func settle(_ rows: [Row]) -> [Row] {
        rows.flatMap { row in
            row.widgets.reduce(into: [Row]()) { settled, widget in
                if let last = settled.last, last.hasRoom(for: widget) {
                    settled[settled.count - 1].widgets.append(widget)
                } else {
                    settled.append(Row(height: row.height, widgets: [widget]))
                }
            }
        }
    }

    private static func place(_ viewId: String, in rows: [Row]) -> (row: Int, index: Int)? {
        for (row, content) in rows.enumerated() {
            if let index = content.widgets.firstIndex(where: { $0.viewId == viewId }) { return (row, index) }
        }
        return nil
    }

    public static func resize(_ viewId: String, to width: Int, in rows: [Row]) -> [Row] {
        guard let place = place(viewId, in: rows) else { return rows }
        var rows = rows
        rows[place.row].widgets[place.index].width = width
        return settle(rows)
    }

    public static func setHeight(of viewId: String, _ height: ViewHeight, in rows: [Row]) -> [Row] {
        guard let place = place(viewId, in: rows) else { return rows }
        var rows = rows
        rows[place.row].height = height
        return rows
    }

    /// Puts a widget where another one is. That one makes room.
    public static func move(_ viewId: String, to targetId: String, in rows: [Row]) -> [Row] {
        guard viewId != targetId, let from = place(viewId, in: rows), let to = place(targetId, in: rows) else { return rows }
        var rows = rows
        let moved = rows[from.row].widgets.remove(at: from.index)
        rows[to.row].widgets.insert(moved, at: min(to.index, rows[to.row].widgets.count))
        return settle(rows.filter { !$0.widgets.isEmpty })
    }

    /// One step for those who do not drag. `nil` means that there is no way to go.
    public static func step(_ viewId: String, _ step: Step, in rows: [Row]) -> [Row]? {
        guard let place = place(viewId, in: rows) else { return nil }
        if step == .up || step == .down {
            let other = step == .up ? place.row - 1 : place.row + 1
            guard rows.indices.contains(other) else { return nil }
            var rows = rows
            rows.swapAt(place.row, other)
            return rows
        }
        let order = rows.flatMap(\.widgets).map(\.viewId)
        guard let index = order.firstIndex(of: viewId), order.indices.contains(index + (step == .back ? -1 : 1)) else { return nil }
        return move(viewId, to: order[index + (step == .back ? -1 : 1)], in: rows)
    }
}
