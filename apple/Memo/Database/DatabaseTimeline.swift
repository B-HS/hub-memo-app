import MemoKit
import SwiftUI

/// The rows of a view as bars along the time.
struct DatabaseTimeline: View {
    private static let headHeight = 48.0
    private static let rowHeight = 36.0
    /// The part of the time that lies before the day in the middle.
    private static let pastShare = 0.25
    /// From here on a bar holds its own words.
    private static let roomyWidth = 160.0

    let view: ShownView
    let dates: DateSource
    let colors: RowColors
    let label: String
    let foldedGroups: Set<GroupKey>
    let groupHead: (RowGroup) -> AnyView
    @State private var center = Day.today
    @State private var drag = BarDrag()
    @State private var finder = DayFinder()
    @Environment(MemoStore.self) private var store
    @Environment(PlaneControl.self) private var plane
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    /// The time that is drawn, and where its days stand.
    private struct Track {
        let firstDay: String
        let length: Int
        let dayWidth: Double
        var width: Double { Double(length) * dayWidth }

        func offset(_ day: String) -> Double { Double(Day.between(firstDay, day)) * dayWidth }
        func contains(_ day: String) -> Bool { day >= firstDay && day < Day.adding(length, to: firstDay) }
    }

    private var scale: TimelineScale { TimelineScale(view.view.look.scale) }
    private var calendar: MemoCalendar { MemoCalendar(weekStartsOn: store.settings.weekStartsOn) }
    /// How wide the column with the titles is.
    private var titleWidth: Double { view.view.look.hasTable ? (planeSize.width < 640 ? 128 : 224) : 0 }

    private var track: Track {
        let first = Day.monthStart(Day.adding(months: -Int((Double(scale.months) * Self.pastShare).rounded()), to: center))
        return Track(firstDay: first, length: Day.between(first, Day.adding(months: scale.months, to: first)), dayWidth: scale.dayWidth)
    }

    /// Every line below the head, those of the groups included.
    private enum Line: Identifiable {
        case group(RowGroup)
        case row(MemoPage, in: String)

        var id: String {
            switch self {
            case .group(let group): "group \(group.id)"
            case .row(let page, let group): "\(group) \(page.id)"
            }
        }
        var pageId: String? { if case .row(let page, _) = self { page.id } else { nil } }
    }

    private var lines: [Line] {
        guard view.grouping != nil, let groups = view.shown.groups else { return view.shown.rows.map { .row($0, in: "") } }
        return groups.flatMap { group in [.group(group)] + (foldedGroups.contains(group.key) ? [] : group.rows.map { .row($0, in: group.id) }) }
    }

    var body: some View {
        let track = track
        let lines = lines
        let blocker = view.source.blockerProperty
        let ids = blocker == nil ? [] : lines.map(\.pageId)
        let undated = view.shown.rows.filter { dates.bar(of: $0) == nil }
        let _ = finder.day = { Int(($0.x / track.dayWidth).rounded(.down)) }
        VStack(alignment: .leading, spacing: 0) {
            PeriodBar(title: DayText.period(track.firstDay, Day.adding(track.length - 1, to: track.firstDay)), undated: undated, onRowOpen: view.onRowOpen) {
                center = Day.adding(months: $0 * max(1, scale.months / 2), to: center)
            } onToday: {
                center = Day.today
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    switch line {
                    case .group(let group): groupHead(group)
                    case .row(let page, _): row(page, index, track, blocker, ids)
                    }
                }
            }
            .padding(.top, Self.headHeight)
            .frame(width: titleWidth + track.width, alignment: .topLeading)
            .frame(minHeight: max(0, planeSize.height - BarHeight.section), maxHeight: .infinity, alignment: .topLeading)
            .background(alignment: .topLeading) { ruler(track).padding(.leading, titleWidth).padding(.top, Self.headHeight) }
            .overlay(alignment: .topLeading) { head(track).frame(maxHeight: .infinity, alignment: .top).sticksToTop(height: Self.headHeight + Self.rowHeight) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .task(id: "\(center) \(scale)") {
            try? await Task.sleep(for: .milliseconds(20))
            plane.move(toX: track.offset(center) - planeSize.width * Self.pastShare)
        }
    }

    // MARK: - Head and lines

    private var unitLines: DateUnit { scale.line }
    private var parentUnit: DateUnit { scale.line == .day || scale.line == .week ? .month : .year }

    private func head(_ track: Track) -> some View {
        let texts = DayText(words: words)
        let parents = calendar.periodStarts(from: track.firstDay, length: track.length, parentUnit)
        return HStack(spacing: 0) {
            if titleWidth > 0 { Rectangle().fill(.background).frame(width: titleWidth).overlay(alignment: .trailing) { Hairline(isVertical: true) }.sticksToSide().zIndex(1) }
            ZStack(alignment: .topLeading) {
                ForEach(Array(parents.enumerated()), id: \.element) { index, day in
                    let end = index + 1 < parents.count ? track.offset(parents[index + 1]) : track.width
                    let start = max(0, track.offset(day))
                    Text(verbatim: parentUnit == .year ? texts.year(day) : texts.month(day)).text(.xxs, .medium).fixedSize().padding(.horizontal, 6).frame(height: 24)
                        .modifier(StaysInSight(room: end - start, inset: titleWidth))
                        .offset(x: start)
                }
                ForEach(calendar.periodStarts(from: track.firstDay, length: track.length, unitLines), id: \.self) { day in
                    let isToday = unitLines == .day && day == Day.today
                    if let name = name(of: day, texts), track.offset(day) >= 0 {
                        Text(verbatim: name).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(isToday ? Tone.background : .mutedInk).fixedSize().padding(.horizontal, 6)
                            .frame(minWidth: 24, minHeight: 24, maxHeight: 24, alignment: .leading).background(isToday ? Tone.ink : .clear)
                            .offset(x: track.offset(day), y: 24)
                    }
                }
            }
            .frame(width: track.width, height: Self.headHeight, alignment: .topLeading)
            .clipped()
        }
        .frame(height: Self.headHeight)
        .background(.background)
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityHidden(true)
    }

    private func name(of day: String, _ texts: DayText) -> String? {
        switch unitLines {
        case .day, .week: String(Int(day.suffix(2)) ?? 0)
        case .month: texts.shortMonth(day)
        case .year: nil
        }
    }

    /// The lines behind the bars, and the one for today.
    private func ruler(_ track: Track) -> some View {
        let days = calendar.periodStarts(from: track.firstDay, length: track.length, unitLines).map(track.offset).filter { $0 >= 0 }
        return ZStack(alignment: .topLeading) {
            VerticalLines(places: days).fill(.border.faded(0.6))
            if track.contains(Day.today) { VerticalLines(places: [track.offset(Day.today) + track.dayWidth / 2]).fill(.destructive) }
        }
        .frame(width: track.width)
        .frame(maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Rows

    private func row(_ page: MemoPage, _ index: Int, _ track: Track, _ blocker: MemoProperty?, _ ids: [String?]) -> some View {
        HStack(spacing: 0) {
            if titleWidth > 0 {
                Button { view.onRowOpen(page.id) } label: {
                    Hovering { isHovered in
                        Text(verbatim: words.name(of: page)).text(.xs).underline(isHovered).foregroundStyle(page.title.isEmpty ? Tone.mutedInk : .ink).lineLimit(1)
                            .padding(.horizontal, planeSize.width < 640 ? 12 : 20).frame(width: titleWidth, alignment: .leading).frame(maxHeight: .infinity).background(.background)
                            .overlay(alignment: .trailing) { Hairline(isVertical: true) }.contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .sticksToSide()
                .zIndex(2)
            }
            ZStack(alignment: .topLeading) {
                if let stored = dates.bar(of: page) {
                    let bar = drag.preview(stored)
                    self.bar(bar, track)
                    if let blocker, track.contains(bar.from) { arrows(bar, index, track, blocker, ids) }
                }
            }
            .frame(width: track.width, height: Self.rowHeight, alignment: .topLeading)
            .coordinateSpace(.named(finder.space))
            .environment(\.dayFinder, finder)
        }
        .frame(height: Self.rowHeight)
        .overlay(alignment: .bottom) { Hairline().allowsHitTesting(false) }
    }

    @ViewBuilder private func bar(_ bar: RowBar, _ track: Track) -> some View {
        let isBefore = bar.to < track.firstDay
        if isBefore || bar.from > track.firstDay && !track.contains(bar.from) {
            let day = isBefore ? bar.to : bar.from
            Button { center = day } label: {
                HStack(spacing: 4) {
                    if isBefore { Icon(.chevronLeft, size: 12) }
                    Text(verbatim: Moment.brief(day: day)).text(.xxs, .regular, .mono).monospacedDigit()
                    if !isBefore { Icon(.chevronRight, size: 12) }
                }
                .foregroundStyle(.mutedInk)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words("database.goToDay", ["day": .text(Moment.brief(day: day))]))
            .frame(width: track.width, alignment: isBefore ? .leading : .trailing)
            .offset(y: 6)
        } else {
            let start = max(0, track.offset(bar.from))
            let end = min(track.width, track.offset(bar.to) + track.dayWidth)
            RowBarView(
                view: view, page: bar.page, dates: dates, drag: drag, color: colors.color(of: bar.page), isStart: track.contains(bar.from), isEnd: track.contains(bar.to),
                isBeside: end - start < Self.roomyWidth
            )
            .frame(width: end - start)
            .offset(x: start, y: 6)
        }
    }

    /// Lines to the bar of a row from the ones that have to be done before it. They are drawn from the row, over the lines between.
    @ViewBuilder private func arrows(_ bar: RowBar, _ index: Int, _ track: Track, _ blocker: MemoProperty, _ ids: [String?]) -> some View {
        let sources = (bar.page.value(of: blocker)?.related ?? []).compactMap { id -> DependencyArrow? in
            guard let line = ids.firstIndex(of: id), let page = store.pages[id], let other = dates.bar(of: page).map(drag.preview), track.contains(other.to) else { return nil }
            return DependencyArrow(
                from: CGPoint(x: track.offset(other.to) + track.dayWidth, y: (Double(line - index) + 0.5) * Self.rowHeight),
                to: CGPoint(x: track.offset(bar.from), y: Self.rowHeight / 2), isTooSoon: bar.from <= other.to)
        }
        ForEach(Array(sources.enumerated()), id: \.offset) { _, arrow in
            arrow.stroke(arrow.isTooSoon ? Tone.destructive : .mutedInk, lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// Moves along with the plane as long as there is room in its part of the head.
private struct StaysInSight: ViewModifier {
    let room: Double
    let inset: Double

    func body(content: Content) -> some View {
        content.visualEffect { [room, inset] content, geometry in
            let hidden = (geometry.bounds(of: .scrollView)?.minX ?? 0) + inset
            return content.offset(x: min(max(0, hidden), max(0, room - geometry.size.width)))
        }
    }
}

private nonisolated struct VerticalLines: Shape {
    let places: [Double]

    func path(in rect: CGRect) -> Path {
        Path { path in for place in places { path.addRect(CGRect(x: place, y: rect.minY, width: 1, height: rect.height)) } }
    }
}

/// A line of straight parts from the end of one bar to the start of another. It leaves the bar at its lower or upper edge, because the words of short bars
/// stand behind them. When the other bar begins too early, it goes around between two lines.
private nonisolated struct DependencyArrow: Shape {
    private static let stub = 8.0
    private static let head = 4.0
    private static let rowHeight = 36.0
    private static let barHeight = 24.0

    let from: CGPoint
    let to: CGPoint
    let isTooSoon: Bool

    func path(in rect: CGRect) -> Path {
        let side = from.y < to.y ? 1.0 : -1
        let (out, back) = (from.x - Self.stub / 2, to.x - Self.stub)
        return Path { path in
            path.move(to: CGPoint(x: out, y: from.y + side * Self.barHeight / 2))
            if back < out {
                let middle = to.y - side * Self.rowHeight / 2
                path.addLine(to: CGPoint(x: out, y: middle))
                path.addLine(to: CGPoint(x: back, y: middle))
                path.addLine(to: CGPoint(x: back, y: to.y))
            } else {
                path.addLine(to: CGPoint(x: out, y: to.y))
            }
            path.addLine(to: to)
            path.move(to: CGPoint(x: to.x - Self.head, y: to.y - Self.head))
            path.addLine(to: to)
            path.addLine(to: CGPoint(x: to.x - Self.head, y: to.y + Self.head))
        }
    }
}
