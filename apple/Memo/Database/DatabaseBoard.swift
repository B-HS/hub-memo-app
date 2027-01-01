import MemoKit
import SwiftUI

/// The rows of a view as cards in columns, and in lanes across them when the view says so. A card that is put somewhere else gets what the column and the
/// lane stand for.
struct DatabaseBoard: View {
    /// A column, or the part of one that is in a lane.
    private struct Place: Hashable {
        var key: GroupKey
        var lane: GroupKey?
        var id: String { "\(key.id) \(lane?.id ?? "")" }
    }

    private static let firstCards = 25

    let view: ShownView
    let grouping: ViewGrouping
    let groups: [RowGroup]
    let drag: RowDrag
    let colors: RowColors
    @State private var limits: [String: Int] = [:]
    @State private var folded: Set<GroupKey> = []
    @Texts private var texts
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    private var card: CardLook { view.view.look.card }
    private var width: Double {
        switch card.size {
        case .small: 224
        case .medium: 272
        case .large: 336
        }
    }

    var body: some View {
        let lanes = view.source.lanes(of: view.view, view.shown.rows, in: view.context.calendar)
        let properties = view.properties.filter { $0.id != grouping.property.id && $0.id != lanes?.view.property.id }
        VStack(alignment: .leading, spacing: 0) {
            if let lanes {
                ForEach(lanes.groups) { lane in
                    let isOpen = !folded.contains(lane.key)
                    GroupHead(key: lane.key, grouping: lanes.view, count: lane.rows.count, isOpen: isOpen) {
                        if isOpen { folded.insert(lane.key) } else { folded.remove(lane.key) }
                    }
                    if isOpen {
                        let own = Set(lane.rows.map(\.id))
                        columns(lanes.view, properties, lane: lane.key) { $0.rows.filter { own.contains($0.id) } }.fixedSize(horizontal: false, vertical: true)
                        Hairline()
                    }
                }
            } else {
                columns(nil, properties, lane: nil, rows: \.rows)
            }
        }
        .padding(.top, BarHeight.section)
        .frame(minHeight: planeSize.height, alignment: .top)
        .overlay(alignment: .topLeading) { heads.frame(maxHeight: .infinity, alignment: .top).sticksToTop(height: BarHeight.section) }
    }

    // MARK: - Heads

    private var heads: some View {
        let hidden = grouping.grouping.hidden
        return HStack(spacing: 0) {
            ForEach(groups) { group in
                let name = texts.name(of: group.key, in: grouping)
                HStack(spacing: 0) {
                    HStack(spacing: 8) {
                        GroupLabel(key: group.key, view: grouping)
                        CountText(group.rows.count)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    if !view.isLocked {
                        BoxMenu {
                            MenuRows(
                                actions: [MenuAction("hide", words("database.groupHide", ["name": .text(name)]), .eyeOff) { saveHidden(hidden + [group.key]) }])
                        } label: { isOpen in
                            Icon(.ellipsis, size: 14).foregroundStyle(isOpen ? Tone.ink : .mutedInk).frame(width: 32).frame(maxHeight: .infinity).contentShape(.rect)
                        }
                        .accessibilityLabel(words("database.groupMenu", ["name": .text(name)]))
                    }
                    if !view.isReadOnly, let values = view.values(for: group.key, in: grouping) {
                        BarIconButton(words("database.groupAdd", ["name": .text(name)]), .plus, line: .none, width: 32) { view.startRow(values) }
                    }
                }
                .frame(width: width, height: BarHeight.section)
                .background(.muted.mixed(0.35, with: .background))
                .modifier(CellLines())
            }
            if !hidden.isEmpty, !view.isLocked {
                Button { saveHidden([]) } label: {
                    HStack(spacing: 6) {
                        Icon(.eyeOff, size: 12)
                        Text(verbatim: words("database.groupsHidden", ["count": .count(hidden.count)])).text(.xxs).fixedSize()
                    }
                    .foregroundStyle(.mutedInk)
                    .padding(.horizontal, 12)
                    .frame(height: BarHeight.section)
                    .background(.background)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func saveHidden(_ keys: [GroupKey]) {
        view.tools.changeLook(of: view.view) { look in
            var next = grouping.grouping
            next.hidden = keys
            look.group = next
        }
    }

    // MARK: - Columns

    private func columns(_ lanes: ViewGrouping?, _ properties: [MemoProperty], lane: GroupKey?, rows: @escaping (RowGroup) -> [MemoPage]) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(groups) { group in column(Place(key: group.key, lane: lane), rows(group), lanes, properties) }
        }
    }

    private func column(_ place: Place, _ rows: [MemoPage], _ lanes: ViewGrouping?, _ properties: [MemoProperty]) -> some View {
        let limit = limits[place.id] ?? Self.firstCards
        let isOver = drag.target?.id == place.id
        return LazyVStack(spacing: 8) {
            ForEach(rows.prefix(limit)) { page in
                RowCard(page: page, properties: properties, card: card, color: colors.color(of: page), isOpened: page.id == view.openedRowId, isReadOnly: view.isReadOnly) { view.onRowOpen(page.id) }
                    .actionMenu { view.actions(for: page, moves: moves(page, place, lanes)) }
                    .rowDrag(drag, page.id, place: place.id, isFixed: view.isReadOnly)
                    .opacity(drag.target != nil && drag.origin == RowDrag.Origin(rowId: page.id, place: place.id) ? 0.4 : 1)
                    .overlay(alignment: .top) {
                        if drag.target?.id == "\(place.id) \(page.id)" { Rectangle().fill(.ink).frame(height: 2).offset(y: -5).allowsHitTesting(false) }
                    }
                    .rowDrop(drag, id: "\(place.id) \(page.id)", accepts: { canTake($0, place, lanes) && $0.rowId != page.id }) { drop($0, place, rows, before: page, lanes) }
            }
            MoreRowsButton(count: rows.count - limit) { limits[place.id] = limit + Self.firstCards }
            if let lanes, let lane = place.lane, !view.isReadOnly, let own = view.values(for: place.key, in: grouping), let others = view.values(for: lane, in: lanes) {
                BoxButton(words("database.addRow"), icon: .plus, look: .ghost, size: .xs, isWide: true) { view.startRow(own.merging(others) { $1 }) }
            }
        }
        .padding(8)
        .frame(width: width, alignment: .top)
        .frame(minHeight: 96, maxHeight: .infinity, alignment: .top)
        .background(isOver ? Tone.muted.faded(0.5) : tone(of: place.key))
        .overlay(alignment: .trailing) { Hairline(isVertical: true) }
        .contentShape(.rect)
        .rowDrop(drag, id: place.id, accepts: { canTake($0, place, lanes) }) { drop($0, place, rows, before: nil, lanes) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(([texts.name(of: place.key, in: grouping)] + (place.lane.flatMap { lane in lanes.map { texts.name(of: lane, in: $0) } }.map { [$0] } ?? [])).joined(separator: ", "))
    }

    private func tone(of key: GroupKey) -> Tone {
        guard card.hasColoredColumns, let option = grouping.property.options.first(where: { .text($0.id) == key }) else { return .clear }
        return (option.color ?? .gray).rowFill
    }

    // MARK: - Moving

    private func find(_ placeId: String, _ lanes: ViewGrouping?) -> Place? {
        for group in groups {
            if lanes == nil, Place(key: group.key).id == placeId { return Place(key: group.key) }
            guard let lanes else { continue }
            for lane in lanes.groups(of: view.shown.rows, in: view.context.calendar) {
                let place = Place(key: group.key, lane: lane.key)
                if place.id == placeId { return place }
            }
        }
        return nil
    }

    private func canTake(_ origin: RowDrag.Origin, _ place: Place, _ lanes: ViewGrouping?) -> Bool {
        guard !view.isReadOnly else { return false }
        if origin.place == place.id { return true }
        guard let from = find(origin.place, lanes) else { return false }
        return (from.key == place.key || grouping.canMove(to: place.key)) && (from.lane == place.lane || place.lane.map { lanes?.canMove(to: $0) ?? false } ?? true)
    }

    private func drop(_ origin: RowDrag.Origin, _ to: Place, _ rows: [MemoPage], before: MemoPage?, _ lanes: ViewGrouping?) {
        guard let page = view.shown.rows.first(where: { $0.id == origin.rowId }), let from = find(origin.place, lanes) else { return }
        move(page, from, to, rows, before: before, lanes)
    }

    private func move(_ page: MemoPage, _ from: Place, _ to: Place, _ rows: [MemoPage], before: MemoPage?, _ lanes: ViewGrouping?) {
        let lane: (view: ViewGrouping, from: GroupKey, to: GroupKey)? = if let lanes, let first = from.lane, let last = to.lane { (lanes, first, last) } else { nil }
        let steps = view.source.cardSteps(
            grouping, CardMove(page: page, from: from.key, to: to.key, rows: rows, before: before), isSorted: view.isSorted, lane: lane)
        if !steps.isEmpty { view.tools.store.change(steps) }
    }

    /// The same as dragging, for those who do not drag.
    private func moves(_ page: MemoPage, _ from: Place, _ lanes: ViewGrouping?) -> [MenuAction] {
        let others = groups.filter { $0.key != from.key && grouping.canMove(to: $0.key) }.map { group in
            MenuAction("move \(group.id)", words("database.boardMoveTo", ["name": .text(texts.name(of: group.key, in: grouping))]), .arrowRight) {
                move(page, from, Place(key: group.key, lane: from.lane), group.rows, before: nil, lanes)
            }
        }
        guard let lanes else { return others }
        let rows = groups.first { $0.key == from.key }?.rows ?? []
        return others
            + lanes.groups(of: view.shown.rows, in: view.context.calendar).filter { $0.key != from.lane && lanes.canMove(to: $0.key) }.map { lane in
                MenuAction("lane \(lane.id)", words("database.boardMoveTo", ["name": .text(texts.name(of: lane.key, in: lanes))]), .rows3) {
                    move(page, from, Place(key: from.key, lane: lane.key), rows, before: nil, lanes)
                }
            }
    }
}
