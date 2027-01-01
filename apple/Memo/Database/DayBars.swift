import MemoKit
import SwiftUI

/// The bar that the pointer moves, and by how many days.
@Observable final class BarDrag {
    fileprivate(set) var id: String?
    fileprivate(set) var change: BarChange?

    /// The bar as it would be if the pointer let go now.
    func preview<Bar: DayBar & Identifiable>(_ bar: Bar) -> Bar where Bar.ID == String {
        guard bar.id == id, let change else { return bar }
        return bar.changing(change)
    }
}

/// Tells which day stands at a point, counted from any first one.
final class DayFinder {
    let space = UUID()
    var day: (CGPoint) -> Int? = { _ in nil }
}

extension EnvironmentValues {
    @Entry var dayFinder: DayFinder?
}

/// A bar over the days that something takes. A press opens it, and the ends move the first and the last day.
struct BarFrame<Content: View>: View {
    static var height: Double { 24 }

    let drag: BarDrag
    let id: String
    let isStart: Bool
    let isEnd: Bool
    var isOpened = false
    var fill = Tone.card
    var line = Tone.border
    let actions: () -> [MenuAction]
    let onPress: () -> Void
    /// `nil` when nobody can move it now.
    let onMove: ((BarChange) -> Void)?
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.dayFinder) private var finder

    var body: some View {
        let isDragged = drag.id == id
        Hovering { isHovered in
            content(isHovered)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(fill)
                .overlay { edges }
                .overlay { if isDragged { Rectangle().strokeBorder(.ink) } }
                .contentShape(.rect)
        }
        .onTapGesture(perform: onPress)
        .actionMenu(actions)
        .modifier(dragging(.move))
        .overlay(alignment: .leading) { if isStart { handle(.start) } }
        .overlay(alignment: .trailing) { if isEnd { handle(.end) } }
        .frame(height: Self.height)
        .opacity(isDragged ? 0.7 : 1)
        .zIndex(isDragged ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isOpened ? [.isButton, .isSelected] : .isButton)
    }

    /// A bar that goes on past the edge has no line there.
    private var edges: some View {
        let tone = isOpened ? Tone.ink : line
        return VStack(spacing: 0) {
            Hairline(tone: tone)
            HStack(spacing: 0) {
                if isStart { Hairline(isVertical: true, tone: tone) }
                Spacer(minLength: 0)
                if isEnd { Hairline(isVertical: true, tone: tone) }
            }
            Hairline(tone: tone)
        }
        .allowsHitTesting(false)
    }

    private func dragging(_ kind: BarChange.Kind) -> BarDragging { BarDragging(kind: kind, id: id, drag: drag, finder: finder, onMove: onMove) }

    @ViewBuilder private func handle(_ kind: BarChange.Kind) -> some View {
        if onMove != nil, !Platform.isTouched {
            Hovering { Rectangle().fill($0 ? Tone.ink.faded(0.2) : .clear).contentShape(.rect) }.frame(width: 6).resizePointer().modifier(dragging(kind))
        }
    }
}

/// Moves a bar, or one end of it. Fingers scroll, so they have the menu for this.
private struct BarDragging: ViewModifier {
    let kind: BarChange.Kind
    let id: String
    let drag: BarDrag
    let finder: DayFinder?
    let onMove: ((BarChange) -> Void)?

    func body(content: Content) -> some View {
        if let onMove, let finder, !Platform.isTouched {
            content.highPriorityGesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .named(finder.space))
                    .onChanged { move in
                        guard let from = finder.day(move.startLocation), let to = finder.day(move.location) else { return }
                        (drag.id, drag.change) = (id, BarChange(kind, days: to - from))
                    }
                    .onEnded { _ in
                        let change = drag.change
                        (drag.id, drag.change) = (nil, nil)
                        if let change, change.days != 0 { onMove(change) }
                    })
        } else {
            content
        }
    }
}

extension BarChange {
    /// What dragging a bar does, for fingers and the keyboard.
    static func actions(_ words: Words, _ move: @escaping (BarChange) -> Void) -> [MenuAction] {
        [
            MenuAction("sooner", words("database.barSooner"), .arrowLeftToLine) { move(BarChange(.move, days: -1)) },
            MenuAction("later", words("database.barLater"), .arrowRightToLine) { move(BarChange(.move, days: 1)) },
            MenuAction("longer", words("database.barLonger"), .calendarPlus) { move(BarChange(.end, days: 1)) },
            MenuAction("shorter", words("database.barShorter"), .calendarMinus) { move(BarChange(.end, days: -1)) },
        ]
    }
}

/// The days of a month with bars over them. Weeks with more bars than there is room for open on a press.
struct MonthGrid<Bar: DayBar & Identifiable, Content: View>: View where Bar.ID == String {
    private static var lanes: Int { 4 }
    private static var headHeight: Double { 28 }
    private static var dayHeight: Double { 30 }
    private static var laneHeight: Double { 26 }

    private final class WeekPlaces {
        var ranges: [Int: ClosedRange<Double>] = [:]
        var width = 0.0
    }

    let label: String
    /// Any day of it.
    let month: String
    let width: Double
    let bars: [Bar]
    let describeCount: (Int) -> String
    var today = Day.today
    var selectedDay: String?
    var onDaySelect: ((String) -> Void)?
    let addLabel: (String) -> String
    /// `nil` when nothing can be added.
    let onAdd: ((String) -> Void)?
    @ViewBuilder let content: (PlacedBar<Bar>) -> Content
    @State private var openWeeks: Set<String> = []
    @State private var finder = DayFinder()
    @State private var places = WeekPlaces()
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let texts = DayText(words: words)
        let weeks = MemoCalendar(weekStartsOn: store.settings.weekStartsOn).weeks(ofMonth: month)
        let _ = prepare()
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    Text(verbatim: texts.weekday(Day.adding(column, to: weeks[0]))).text(.xxs, .medium).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .overlay(alignment: .trailing) { if column < 6 { Hairline(isVertical: true) } }
                }
            }
            .frame(height: Self.headHeight - 1)
            .background(.muted.mixed(0.35, with: .background))
            Hairline()
            ForEach(Array(weeks.enumerated()), id: \.element) { index, week in
                self.week(week, texts)
                    .onGeometryChange(for: ClosedRange<Double>.self) { [space = finder.space] in
                        let frame = $0.frame(in: .named(space))
                        return Double(frame.minY)...Double(max(frame.minY, frame.maxY))
                    } action: { places.ranges[index] = $0 }
            }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .coordinateSpace(.named(finder.space))
        .environment(\.dayFinder, finder)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }

    private func prepare() {
        places.width = width
        finder.day = { [places] point in
            guard places.width > 0, let week = places.ranges.first(where: { $0.value.contains(point.y) })?.key else { return nil }
            return week * 7 + min(max(Int(point.x / places.width * 7), 0), 6)
        }
    }

    private func week(_ week: String, _ texts: DayText) -> some View {
        let placed = placeBars(bars, from: week, length: 7)
        let isOpen = openWeeks.contains(week)
        let shown = placed.filter { isOpen || $0.lane < Self.lanes }
        let hidden = placed.filter { !isOpen && $0.lane >= Self.lanes }
        let laneCount = max(1, (shown.map(\.lane).max() ?? 0) + 1)
        let height = Self.dayHeight + Double(laneCount) * Self.laneHeight + (hidden.isEmpty ? 4 : 26)
        let step = width / 7
        return ZStack(alignment: .topLeading) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { column in
                    day(Day.adding(column, to: week), placed.count { column >= $0.start && column < $0.start + $0.span }, texts)
                        .overlay(alignment: .trailing) { if column < 6 { Hairline(isVertical: true) } }
                }
            }
            ForEach(shown, id: \.bar.id) { bar in
                let (lead, trail) = (bar.isStart ? 4.0 : 0, bar.isEnd ? 4.0 : 0)
                content(bar).frame(width: max(0, step * Double(bar.span) - lead - trail)).offset(x: step * Double(bar.start) + lead, y: Self.dayHeight + Double(bar.lane) * Self.laneHeight)
            }
            if !hidden.isEmpty {
                ForEach(0..<7, id: \.self) { column in
                    let count = hidden.count { column >= $0.start && column < $0.start + $0.span }
                    if count > 0 {
                        Button { openWeeks.insert(week) } label: {
                            Hovering { isHovered in
                                Text(verbatim: words("database.moreOnDay", ["count": .count(count)])).text(.xxs).underline(isHovered).foregroundStyle(isHovered ? Tone.ink : .mutedInk)
                                    .lineLimit(1).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 20, alignment: .leading).contentShape(.rect)
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(width: step - 8)
                        .offset(x: step * Double(column) + 4, y: Self.dayHeight + Double(laneCount) * Self.laneHeight)
                    }
                }
            }
        }
        .frame(minHeight: max(width < 640 ? 112 : 128, height), maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .bottom) { Hairline() }
    }

    private func day(_ day: String, _ count: Int, _ texts: DayText) -> some View {
        let isOutside = Day.monthStart(day) != Day.monthStart(month)
        let isToday = day == today
        return Hovering { isHovered in
            HStack(alignment: .top, spacing: 0) {
                Text(verbatim: String(Int(day.suffix(2)) ?? 0)).text(.xxs, .regular, .mono).monospacedDigit()
                    .foregroundStyle(isToday ? Tone.background : isOutside ? .mutedInk : .ink)
                    .padding(.horizontal, 4)
                    .frame(minWidth: 20)
                    .frame(height: 20)
                    .background(isToday ? Tone.ink : .clear)
                Spacer(minLength: 0)
                if let onAdd {
                    Button { onAdd(day) } label: { Icon(.plus, size: 14).foregroundStyle(.ink).frame(width: 20, height: 20).contentShape(.rect) }.buttonStyle(.plain)
                        .accessibilityLabel(addLabel(texts.whole(day))).opacity(isHovered ? 1 : Platform.isTouched ? 0.6 : 0)
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(day == selectedDay ? Tone.ink.faded(0.08) : isOutside ? .muted.faded(0.4) : .clear)
            .contentShape(.rect)
        }
        .onTapGesture { onDaySelect?(day) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(texts.whole(day)), \(describeCount(count))")
        .accessibilityAddTraits(day == selectedDay ? .isSelected : [])
    }
}

/// Which time a calendar or a timeline shows, with the way to others.
struct PeriodBar: View {
    private static let undatedLimit = 30

    let title: String
    /// Rows that have no day to stand on.
    let undated: [MemoPage]
    let onRowOpen: (String) -> Void
    let onMove: (Int) -> Void
    let onToday: () -> Void
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                BarIconButton(words("database.periodBack"), .chevronLeft, line: .trailing) { onMove(-1) }
                BarIconButton(words("database.periodOn"), .chevronRight, line: .trailing) { onMove(1) }
                BarButton(words("database.today"), line: .trailing, action: onToday)
                Text(verbatim: title).text(.xs, .semibold).monospacedDigit().lineLimit(1).padding(.horizontal, Hand.side)
                Spacer(minLength: 0)
                if !undated.isEmpty {
                    BoxMenu {
                        BoundedScroll(360) { MenuRows(actions: undated.prefix(Self.undatedLimit).map { page in MenuAction(page.id, words.name(of: page)) { onRowOpen(page.id) } }) }
                    } label: { isOpen in
                        Hovering { isHovered in
                            Text(verbatim: words("database.undated", ["count": .count(undated.count)])).text(.xxs, .medium).fixedSize().foregroundStyle(isHovered || isOpen ? Tone.ink : .mutedInk)
                                .padding(.horizontal, 10).frame(minWidth: 80, maxHeight: .infinity).background(isHovered || isOpen ? Tone.muted.faded(0.6) : .clear)
                                .overlay(alignment: .leading) { Hairline(isVertical: true) }.contentShape(.rect)
                        }
                    }
                }
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .frame(width: planeSize.width)
        .background(.card)
        .sticksToSide()
    }
}

/// A row as a bar over the days that it takes, for calendars and timelines.
struct RowBarView: View {
    let view: ShownView
    let page: MemoPage
    let dates: DateSource
    let drag: BarDrag
    let color: OptionColor?
    let isStart: Bool
    let isEnd: Bool
    /// Puts the words after the bar, for one that is too short to hold them.
    var isBeside = false
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    private var canMove: Bool { !view.isReadOnly && dates.canMove }
    private var fill: Tone { color?.rowFill ?? (isBeside ? Tone.mutedInk.faded(0.4) : Tone.card) }
    private var properties: [MemoProperty] { planeSize.width < 640 ? [] : view.properties.filter { $0.id != dates.start.id && $0.id != dates.end?.id && page.value(of: $0) != nil } }

    var body: some View {
        BarFrame(
            drag: drag, id: page.id, isStart: isStart, isEnd: isEnd, isOpened: page.id == view.openedRowId, fill: fill,
            line: isBeside && color == nil ? Tone.mutedInk : .border, actions: listActions, onPress: { view.onRowOpen(page.id) }, onMove: canMove ? { move($0) } : nil
        ) { isHovered in
            if isBeside {
                Color.clear.overlay(alignment: .leading) { GeometryReader { room in label(isHovered).fixedSize().frame(height: room.size.height).offset(x: room.size.width) } }
            } else {
                label(isHovered).clipped()
            }
        }
    }

    private func label(_ isHovered: Bool) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: words.name(of: page)).text(.xxs, .medium).underline(isHovered).lineLimit(1).layoutPriority(-1)
            ForEach(properties) { ValueView(property: $0, value: page.value(of: $0)).text(.xxs).foregroundStyle(.mutedInk).fixedSize().allowsHitTesting(false) }
        }
        .foregroundStyle(.ink)
        .padding(.horizontal, 6)
    }

    private func listActions() -> [MenuAction] {
        let actions = view.actions(for: page)
        return canMove ? Array(actions.prefix(1)) + BarChange.actions(words, move) + actions.dropFirst() : actions
    }

    private func move(_ change: BarChange) {
        let values = dates.values(of: page, after: change)
        if change.days != 0, !values.isEmpty { view.tools.store.change(.setValues(id: page.id, values: values)) }
    }
}

/// The rows of a view on the days of a month.
struct DatabaseCalendar: View {
    let view: ShownView
    let dates: DateSource
    let colors: RowColors
    let label: String
    @State private var month = Day.today
    @State private var drag = BarDrag()
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    var body: some View {
        let title = DayText(words: words).month(month)
        let bars = view.shown.rows.compactMap(dates.bar)
        let dated = Set(bars.map(\.id))
        VStack(spacing: 0) {
            PeriodBar(title: title, undated: view.shown.rows.filter { !dated.contains($0.id) }, onRowOpen: view.onRowOpen) {
                month = Day.adding(months: $0, to: Day.monthStart(month))
            } onToday: {
                month = Day.today
            }
            MonthGrid(
                label: "\(label), \(title)", month: month, width: planeSize.width, bars: bars.map(drag.preview), describeCount: { words("database.rowCount", ["count": .count($0)]) },
                addLabel: { words("database.addRowOn", ["day": .text($0)]) }, onAdd: view.isReadOnly || !dates.canMove ? nil : { day in view.startRow([dates.start.id: RowValue.date(MemoDate(from: day)).json]) }
            ) { bar in
                RowBarView(view: view, page: bar.bar.page, dates: dates, drag: drag, color: colors.color(of: bar.bar.page), isStart: bar.isStart, isEnd: bar.isEnd)
            }
        }
        .frame(minHeight: planeSize.height, alignment: .top)
    }
}
