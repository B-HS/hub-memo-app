import MemoKit
import SwiftUI

// MARK: - What is drawn

/// A chart with everything written out, so that what draws it knows nothing about databases.
struct ChartDrawing {
    struct Series: Identifiable {
        let id, name: String
        let tone: Tone
    }

    /// `spans` and `texts` are in the order of the series.
    struct Group: Identifiable {
        let group: ChartGroup
        let name: String
        /// What the whole group comes to.
        let text: String
        let spans: [(from: Double, to: Double)]
        let texts: [String]
        let tone: Tone
        var id: String { group.id }
    }

    struct Line {
        let value: Double
        let text: String
        let tone: Tone
    }

    static let tones = [
        Tone(0xF54A00, 0x1447E6), Tone(0x009689, 0x00BC7D), Tone(0x104E64, 0xFE9A00), Tone(0xFFB900, 0xAD46FF), Tone(0xFE9A00, 0xFF2056),
    ]

    let label: String
    let chart: ChartLook
    let scale: ChartScale
    let groups: [Group]
    let series: [Series]
    let lines: [Line]
    /// Writes the numbers beside the axis.
    let tick: (Double) -> String

    init(_ data: ChartData, _ chart: ChartLook, _ grouping: ViewGrouping, label: String, _ texts: ValueText) {
        let writer = ChartWriter(data: data, texts: texts)
        let words = texts.words
        let isShare = chart.stack == .percent && data.series.count > 1 && (chart.type == .column || chart.type == .bar)
        let stack = chart.type == .line ? .sideBySide : chart.stack
        let single = chart.color?.paint ?? Self.tones[0]

        // Options keep their own color as long as it tells them apart. Without one, the colors are given out in the order.
        func tone(_ view: ViewGrouping, _ key: GroupKey, _ isRest: Bool, _ index: Int) -> Tone {
            if isRest { return .mutedInk }
            if view.hasOwnColors, let color = view.property.options.first(where: { .text($0.id) == key })?.color { return color.paint }
            return index < Self.tones.count ? Self.tones[index] : .mutedInk
        }
        func name(_ view: ViewGrouping, _ key: GroupKey, _ isRest: Bool) -> String { isRest ? words("chart.rest") : texts.name(of: key, in: view) }

        groups = data.groups.enumerated().map { index, group in
            Group(
                group: group, name: name(grouping, group.key, group.isRest), text: writer.value(group.value), spans: group.spans(stack), texts: group.parts.map { writer.value($0.value) },
                tone: chart.type == .donut ? tone(grouping, group.key, group.isRest, index) : single)
        }
        let said = isShare ? [] : chart.lines
        let values = groups.flatMap { $0.spans.flatMap { [$0.from, $0.to] } } + said.map(\.value)
        let isCount = data.measure.kind == .count || data.measure.kind == .days
        scale = isShare ? ChartScale([0, 1]) : ChartScale(values, min: chart.min, max: chart.max, smallestStep: isCount ? 1 : 0)
        series =
            data.subgrouping.map { by in data.series.map { Series(id: $0.id, name: name(by, $0.key, $0.isRest), tone: tone(by, $0.key, $0.isRest, $0.tone)) } }
            ?? [Series(id: "all", name: writer.name, tone: single)]
        lines = said.map { Line(value: $0.value, text: $0.label.isEmpty ? writer.value($0.value) : "\($0.label) \(writer.value($0.value))", tone: $0.color?.paint ?? .mutedInk) }
        tick = { isShare ? texts.share($0) : writer.value($0) }
        self.label = label
        self.chart = chart
    }

    func tone(_ index: Int, of group: Group) -> Tone { series.count > 1 && index < series.count ? series[index].tone : group.tone }

    /// Everything that a place on a chart shows, in words.
    func describe(_ group: Group) -> String {
        let parts = series.count < 2 ? [] : series.indices.filter { group.group.parts[$0].value != nil }.map { "\(series[$0].name) \(group.texts[$0])" }
        return (["\(group.name) \(group.text)"] + parts).joined(separator: ", ")
    }

    var plotHeight: Double {
        switch chart.height {
        case .small: 160
        case .medium: 256
        case .large: 384
        }
    }

    /// Where a bar begins on the axis and how long it is, as parts of the whole.
    func place(_ span: (from: Double, to: Double)) -> (start: Double, length: Double) {
        let (start, end) = (scale.place(min(span.from, span.to)), scale.place(max(span.from, span.to)))
        return (start, end - start)
    }
}

/// Writes out the names and the numbers of a chart.
struct ChartWriter {
    let data: ChartData
    let texts: ValueText

    var name: String {
        let measure = data.measure
        return measure.function == .count
            ? texts.words("chart.rows") : texts.words("chart.valueOf", ["name": .text(measure.property.name), "calculation": .text(texts.name(of: measure.function))])
    }

    func value(_ value: Double?) -> String {
        guard let value else { return texts.words("chart.nothing") }
        let made: Calculated = switch data.measure.kind {
        case .number: .number(value)
        case .days: .days(value)
        case .share: .share(value)
        case .count: .count(value)
        }
        return texts.calculated(made, of: data.measure.property)
    }
}

// MARK: - The view

/// The rows of a view as a picture. The same numbers are there as a table, and each part opens the rows behind it.
struct DatabaseChart: View {
    let view: ShownView
    @State private var isTable = false
    @State private var opened: ChartDrawing.Group?
    @Texts private var texts
    @Environment(\.planeSize) private var planeSize
    @Environment(\.words) private var words

    private var chart: ChartLook { view.view.look.chart }

    var body: some View {
        let data = ChartData(view.source, view.view, view.shown, in: view.context.calendar)
        Group {
            if let data, chart.type == .number {
                number(ChartWriter(data: data, texts: texts), data)
            } else if let data, let grouping = view.grouping {
                if data.groups.isEmpty {
                    EmptyBox(words("chart.emptyTitle"), description: words("chart.emptyDescription"), icon: .chartColumn)
                } else {
                    let writer = ChartWriter(data: data, texts: texts)
                    let title = words("chart.title", ["value": .text(writer.name), "group": .text(grouping.property.name)])
                    shown(ChartDrawing(data, chart, grouping, label: title, texts), title, writer, data, grouping)
                }
            } else {
                EmptyBox(words("chart.noGroupTitle"), description: words("chart.noGroupDescription"), icon: .chartColumn)
            }
        }
        .frame(width: planeSize.width)
        .frame(minHeight: planeSize.height, alignment: .top)
        .dialog(item: $opened) { ChartRows(group: $0, onRowOpen: view.onRowOpen) }
    }

    @ViewBuilder private var caption: some View {
        if !chart.caption.isEmpty { Text(verbatim: chart.caption).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }
    }

    private var padding: Double { planeSize.width < 640 ? 16 : 20 }

    private func number(_ writer: ChartWriter, _ data: ChartData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: chart.valueLabel.isEmpty ? writer.name : chart.valueLabel).text(.xs).foregroundStyle(.mutedInk)
            Text(verbatim: writer.value(data.total)).font(.memo(36, .semibold)).foregroundStyle(.ink).lineLimit(1).minimumScaleFactor(0.4)
            caption
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func shown(_ drawing: ChartDrawing, _ title: String, _ writer: ChartWriter, _ data: ChartData, _ grouping: ViewGrouping) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(verbatim: title).text(.xs, .semibold).lineLimit(1).padding(.horizontal, 14)
                Spacer(minLength: 0)
                BarButton(words(isTable ? "chart.asChart" : "chart.asTable")) { isTable.toggle() }
            }
            .frame(height: BarHeight.section - 1)
            .background(.card)
            Hairline()
            VStack(alignment: .leading, spacing: 16) {
                if chart.hasLegend, !isTable, drawing.series.count > 1 { ChartLegend(drawing: drawing) }
                if isTable {
                    ChartTable(drawing: drawing, groupName: grouping.property.name, valueName: writer.name) { opened = $0 }
                } else {
                    switch chart.type {
                    case .bar: BarChart(drawing: drawing, width: planeSize.width - 2 * padding) { opened = $0 }
                    case .donut:
                        DonutChart(drawing: drawing, total: writer.value(data.total), share: texts.share, isNarrow: planeSize.width < 640) { opened = $0 }
                    default: AxisChart(drawing: drawing) { opened = $0 }
                    }
                }
                caption
            }
            .padding(padding)
        }
    }
}

/// The rows behind a bar, a point or a slice.
private struct ChartRows: View {
    private static let step = 100

    let group: ChartDrawing.Group
    let onRowOpen: (String) -> Void
    @State private var limit = step
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let rows = group.group.rows
        DialogFrame(
            group.name, description: words("chart.rowsOf", ["value": .text(group.text), "rows": .text(words("database.rowCount", ["count": .count(rows.count)]))])
        ) {
            if rows.isEmpty { Text(verbatim: words("chart.noRows")).text(.xs).foregroundStyle(.mutedInk).padding(24).frame(maxWidth: .infinity) }
            BoundedScroll(420) {
                LazyVStack(spacing: 0) {
                    ForEach(rows.prefix(limit)) { row in
                        Button {
                            dismiss()
                            onRowOpen(row.id)
                        } label: {
                            Hovering { isHovered in
                                RowTitle(page: row).text(.xs).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading).background(isHovered ? Tone.muted.faded(0.6) : .clear)
                                    .overlay(alignment: .bottom) { Hairline() }.contentShape(.rect)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    MoreRowsButton(count: rows.count - limit) { limit += Self.step }
                }
            }
        }
    }
}

// MARK: - Parts

/// Says which color stands for what.
private struct ChartLegend: View {
    let drawing: ChartDrawing
    @Environment(\.words) private var words

    var body: some View {
        FlowLayout(spacing: 16, lineSpacing: 6) {
            ForEach(drawing.series) { one in
                HStack(spacing: 6) {
                    Rectangle().fill(one.tone).frame(width: drawing.chart.type == .line ? 12 : 8, height: drawing.chart.type == .line ? 2 : 8)
                    Text(verbatim: one.name).text(.xxs).lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(words("chart.legend"))
    }
}

/// A place on a chart. All of it can be pressed, because a small bar is hard to hit, and it says what it comes to while the pointer is there.
private struct ChartPlace<Content: View>: View {
    let drawing: ChartDrawing
    let group: ChartDrawing.Group
    let onOpen: (ChartDrawing.Group) -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var id = UUID()
    @State private var frame = CGRect.zero
    @State private var isHovered = false
    @Environment(Floating.self) private var floating

    var body: some View {
        Button { onOpen(group) } label: { content(isHovered).background(isHovered ? Tone.muted.faded(0.6) : .clear).contentShape(.rect) }
            .buttonStyle(.plain)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onHover { isOver in
                isHovered = isOver
                if isOver { floating.show(FloatingItem(id: id, kind: .hint(anchor: frame, place: .above), content: AnyView(BoxFrame { tip }), onDismiss: {})) } else { floating.hide(id) }
            }
            .onDisappear { floating.hide(id) }
            .accessibilityLabel(drawing.describe(group))
    }

    private var tip: some View {
        VStack(alignment: .leading, spacing: 6) {
            line(nil, group.name, group.text)
            if drawing.series.count > 1 {
                ForEach(Array(drawing.series.enumerated()), id: \.element.id) { index, one in
                    if group.group.parts[index].value != nil { line(one.tone, one.name, group.texts[index]) }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: 256)
        .fixedSize()
        .allowsHitTesting(false)
    }

    private func line(_ tone: Tone?, _ name: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            if let tone { Rectangle().fill(tone).frame(width: 12, height: 2) }
            Text(verbatim: name).foregroundStyle(.mutedInk).lineLimit(1)
            Spacer(minLength: 16)
            Text(verbatim: text).fontWeight(.semibold).monospacedDigit().foregroundStyle(.ink)
        }
        .text(.xs)
    }
}

/// Columns or lines over an axis. What does not fit scrolls beside the numbers.
private struct AxisChart: View {
    private static let top = 20.0
    private static let nameHeight = 24.0
    private static let maxNames = 12
    private static let maxDots = 31

    let drawing: ChartDrawing
    let onOpen: (ChartDrawing.Group) -> Void

    private var chart: ChartLook { drawing.chart }
    private var isLine: Bool { chart.type == .line }
    private var isSideBySide: Bool { !isLine && chart.stack == .sideBySide && drawing.series.count > 1 }
    private var height: Double { drawing.plotHeight }
    /// Only one of so many places has its name below.
    private var every: Int { max(1, Int((Double(drawing.groups.count) / Double(Self.maxNames)).rounded(.up))) }
    private var minWidth: Double {
        (max(64 / Double(every), Double((isSideBySide ? drawing.series.count : 1) + 1) * 10) * Double(drawing.groups.count)).rounded(.up)
    }

    private func y(_ value: Double) -> Double { height * (1 - drawing.scale.place(value)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !chart.valueLabel.isEmpty { Text(verbatim: chart.valueLabel).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
            HStack(alignment: .top, spacing: 0) {
                axis
                GeometryReader { room in
                    ThinScroll(.horizontal) { plot(max(room.size.width, minWidth)).padding(.top, Self.top) }
                }
                .frame(height: Self.top + height + Self.nameHeight)
                if !drawing.lines.isEmpty { names }
            }
            if !chart.groupLabel.isEmpty { Text(verbatim: chart.groupLabel).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1).frame(maxWidth: .infinity) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(drawing.label)
    }

    private var axis: some View {
        let texts = drawing.scale.ticks.map(drawing.tick)
        return ZStack(alignment: .topTrailing) {
            Text(verbatim: texts.max { $0.count < $1.count } ?? "").hidden()
            ForEach(Array(drawing.scale.ticks.enumerated()), id: \.offset) { index, tick in
                Text(verbatim: texts[index]).fixedSize().frame(height: 12).offset(y: y(tick) - 6)
            }
        }
        .text(.xxs, .regular, .mono)
        .monospacedDigit()
        .foregroundStyle(.mutedInk)
        .padding(.trailing, 8)
        .padding(.top, Self.top)
        .accessibilityHidden(true)
    }

    private var names: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(drawing.lines.enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.text).text(.xxs).monospacedDigit().lineLimit(2).frame(height: 28).padding(.leading, 8).offset(y: Self.top + y(line.value) - 14)
            }
        }
        .frame(width: 96, alignment: .topLeading)
    }

    private func plot(_ width: Double) -> some View {
        let slot = width / Double(max(drawing.groups.count, 1))
        return ZStack(alignment: .topLeading) {
            ForEach(Array(drawing.scale.ticks.enumerated()), id: \.offset) { _, tick in
                if chart.hasGrid || tick == 0 { Rectangle().fill(tick == 0 ? Tone.mutedInk.faded(0.6) : .border).frame(width: width, height: 1).offset(y: y(tick)) }
            }
            HStack(spacing: 0) {
                ForEach(Array(drawing.groups.enumerated()), id: \.element.id) { index, group in
                    ChartPlace(drawing: drawing, group: group, onOpen: onOpen) { isHovered in place(group, index, slot, isHovered) }.frame(width: slot, height: height + Self.nameHeight)
                }
            }
            if isLine { lines(width).allowsHitTesting(false) }
            ForEach(Array(drawing.lines.enumerated()), id: \.offset) { _, line in
                HorizontalLine().stroke(line.tone, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: width, height: 1).offset(y: y(line.value)).allowsHitTesting(false)
            }
        }
        .frame(width: width, height: height + Self.nameHeight, alignment: .topLeading)
    }

    private func place(_ group: ChartDrawing.Group, _ index: Int, _ slot: Double, _ isHovered: Bool) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Color.clear
                if isLine {
                    if isHovered { Rectangle().fill(.mutedInk.faded(0.6)).frame(width: 1) }
                } else if isSideBySide {
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach(drawing.series.indices, id: \.self) { part in
                            ZStack(alignment: .bottom) {
                                Color.clear
                                mark(group, part, isHovered, isStacked: false)
                            }
                            .frame(maxWidth: 24)
                        }
                    }
                    .padding(.horizontal, 4)
                } else {
                    ZStack(alignment: .bottom) {
                        Color.clear
                        ForEach(group.spans.indices, id: \.self) { mark(group, $0, isHovered, isStacked: true) }
                    }
                    .frame(width: min(24, slot * 0.6))
                    .overlay(alignment: .bottom) { total(group) }
                }
            }
            .frame(height: height)
            Color.clear.frame(height: Self.nameHeight).overlay(alignment: .leading) {
                if index % every == 0 {
                    Text(verbatim: group.name).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1).padding(.horizontal, 2).frame(width: slot * Double(every), alignment: every == 1 ? .center : .leading)
                }
            }
        }
    }

    @ViewBuilder private func mark(_ group: ChartDrawing.Group, _ index: Int, _ isHovered: Bool, isStacked: Bool) -> some View {
        let span = group.spans[index]
        let (start, length) = drawing.place(span)
        if length > 0 {
            let gap = isStacked && span.from != 0 ? 2.0 : 0
            Rectangle().fill(drawing.tone(index, of: group)).opacity(isHovered ? 0.85 : 1).frame(height: max(1, length * height - gap)).offset(y: -(start * height + gap))
        }
    }

    @ViewBuilder private func total(_ group: ChartDrawing.Group) -> some View {
        if chart.hasLabels, every == 1, !(chart.stack == .percent && drawing.series.count > 1) {
            let top = drawing.place((0, group.spans.map(\.to).reduce(0, max)))
            Text(verbatim: group.text).text(.xxs, .medium).monospacedDigit().fixedSize().padding(.horizontal, 2).background(.background).offset(y: -((top.start + top.length) * height + 4))
        }
    }

    // MARK: - Lines

    private func lines(_ width: Double) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(drawing.series.enumerated()), id: \.element.id) { index, one in
                let points = drawing.groups.enumerated().map { place, group in
                    group.group.parts[index].value.map { CGPoint(x: (Double(place) + 0.5) / Double(drawing.groups.count) * width, y: y($0)) }
                }
                ForEach(Array(Self.runs(points).enumerated()), id: \.offset) { _, run in
                    if chart.isFilled { LinePath(points: run, isSmooth: chart.isSmooth, base: y(0)).fill(one.tone.faded(0.1)) }
                    LinePath(points: run, isSmooth: chart.isSmooth).stroke(one.tone, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if points.count <= Self.maxDots {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, point in
                        if let point { Rectangle().fill(one.tone).frame(width: 8, height: 8).padding(2).background(.background).offset(x: point.x - 6, y: point.y - 6) }
                    }
                }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .accessibilityHidden(true)
    }

    /// Points in a row with nothing missing between them. A line does not go over a gap, because nobody knows what is there.
    private static func runs(_ points: [CGPoint?]) -> [[CGPoint]] {
        points.split { $0 == nil }.map { $0.compactMap { $0 } }
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.minX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

private struct LinePath: Shape {
    let points: [CGPoint]
    let isSmooth: Bool
    /// Closes the line down to here.
    var base: Double?

    func path(in rect: CGRect) -> Path {
        Path { path in
            guard let first = points.first, let last = points.last else { return }
            path.move(to: first)
            for (from, to) in zip(points, points.dropFirst()) {
                let middle = (from.x + to.x) / 2
                if isSmooth { path.addCurve(to: to, control1: CGPoint(x: middle, y: from.y), control2: CGPoint(x: middle, y: to.y)) } else { path.addLine(to: to) }
            }
            guard let base else { return }
            path.addLine(to: CGPoint(x: last.x, y: base))
            path.addLine(to: CGPoint(x: first.x, y: base))
            path.closeSubpath()
        }
    }
}

/// Bars that lie below each other, with room for long names.
private struct BarChart: View {
    private static let textWidth = 80.0
    private static let gap = 12.0

    let drawing: ChartDrawing
    let width: Double
    let onOpen: (ChartDrawing.Group) -> Void

    private var chart: ChartLook { drawing.chart }
    private var isSideBySide: Bool { chart.stack == .sideBySide && drawing.series.count > 1 }
    private var nameWidth: Double { width < 600 ? 96 : 144 }
    private var plotWidth: Double { max(1, width - nameWidth - Self.textWidth - 2 * Self.gap) }
    private var rowHeight: Double {
        switch chart.height {
        case .small: 24
        case .medium: 32
        case .large: 44
        }
    }

    private func x(_ value: Double) -> Double { drawing.scale.place(value) * plotWidth }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !chart.groupLabel.isEmpty { Text(verbatim: chart.groupLabel).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
            VStack(spacing: 0) {
                ForEach(drawing.groups) { group in ChartPlace(drawing: drawing, group: group, onOpen: onOpen) { row(group, $0) } }
            }
            .background(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    ForEach(Array(drawing.scale.ticks.enumerated()), id: \.offset) { _, tick in
                        if chart.hasGrid || tick == 0 { Rectangle().fill(tick == 0 ? Tone.mutedInk.faded(0.6) : .border).frame(width: 1).offset(x: x(tick)) }
                    }
                }
                .frame(maxHeight: .infinity)
                .offset(x: nameWidth + Self.gap)
            }
            .overlay(alignment: .topLeading) { ownLines.offset(x: nameWidth + Self.gap).allowsHitTesting(false) }
            .padding(.top, drawing.lines.isEmpty ? 0 : 20)
            ZStack(alignment: .topLeading) {
                Color.clear
                ForEach(Array(drawing.scale.ticks.enumerated()), id: \.offset) { _, tick in
                    Text(verbatim: drawing.tick(tick)).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk).fixedSize().frame(width: 0).offset(x: x(tick))
                }
            }
            .frame(width: plotWidth, height: 16)
            .padding(.leading, nameWidth + Self.gap)
            .accessibilityHidden(true)
            if !chart.valueLabel.isEmpty { Text(verbatim: chart.valueLabel).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1).frame(maxWidth: .infinity) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(drawing.label)
    }

    private var ownLines: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(drawing.lines.enumerated()), id: \.offset) { _, line in
                VerticalLine().stroke(line.tone, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: 1).offset(x: x(line.value))
                Text(verbatim: line.text).text(.xxs).monospacedDigit().fixedSize().padding(.horizontal, 4).background(Tone.background.faded(0.8)).frame(width: 0, alignment: .trailing).offset(x: x(line.value), y: -20)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func row(_ group: ChartDrawing.Group, _ isHovered: Bool) -> some View {
        HStack(spacing: Self.gap) {
            Text(verbatim: group.name).foregroundStyle(.mutedInk).lineLimit(1).frame(width: nameWidth, alignment: .trailing)
            Group {
                if isSideBySide {
                    VStack(alignment: .leading, spacing: 2) { ForEach(group.spans.indices, id: \.self) { mark(group, $0, isHovered).frame(height: 6) } }
                } else {
                    ZStack(alignment: .leading) { ForEach(group.spans.indices, id: \.self) { mark(group, $0, isHovered) } }.frame(height: 16)
                }
            }
            .frame(width: plotWidth, alignment: .leading)
            Text(verbatim: group.text).font(.memo(11, .medium, .mono)).monospacedDigit().lineLimit(1).frame(width: Self.textWidth, alignment: .leading)
        }
        .text(.xxs)
        .foregroundStyle(.ink)
        .padding(.vertical, 4)
        .frame(minHeight: rowHeight)
    }

    @ViewBuilder private func mark(_ group: ChartDrawing.Group, _ index: Int, _ isHovered: Bool) -> some View {
        let span = group.spans[index]
        let (start, length) = drawing.place(span)
        let gap = !isSideBySide && span.from != 0 ? 2.0 : 0
        Rectangle().fill(drawing.tone(index, of: group)).opacity(length > 0 ? isHovered ? 0.85 : 1 : 0).frame(width: max(1, length * plotWidth - gap)).offset(x: start * plotWidth + gap)
    }
}

private struct VerticalLine: Shape {
    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        }
    }
}

/// The parts of one whole, with their names and numbers beside it.
private struct DonutChart: View {
    let drawing: ChartDrawing
    let total: String
    let share: (Double) -> String
    let isNarrow: Bool
    let onOpen: (ChartDrawing.Group) -> Void

    private struct Slice: Identifiable {
        let group: ChartDrawing.Group
        let from, share: Double
        var id: String { group.id }
    }

    private var slices: [Slice] {
        let groups = drawing.groups.filter { ($0.group.value ?? 0) > 0 }
        let whole = groups.reduce(0) { $0 + ($1.group.value ?? 0) }
        var from = 0.0
        return groups.map { group in
            defer { from += (group.group.value ?? 0) / whole }
            return Slice(group: group, from: from, share: (group.group.value ?? 0) / whole)
        }
    }

    private var size: Double {
        switch drawing.chart.height {
        case .small: 144
        case .medium: 208
        case .large: 288
        }
    }

    var body: some View {
        let slices = slices
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20)) : AnyLayout(HStackLayout(spacing: 32))
        layout {
            ZStack {
                ForEach(slices) { slice in
                    // Six parts of forty-two are as thick as the ring.
                    let line = size * 6 / 42
                    let gap = slices.count == 1 ? 0 : 0.008
                    Circle().trim(from: slice.from, to: slice.from + max(slice.share - gap, gap / 2)).stroke(slice.group.tone, lineWidth: line).rotationEffect(.degrees(-90))
                        .frame(width: size * 31.83 / 42, height: size * 31.83 / 42).onTapGesture { onOpen(slice.group) }
                }
                Text(verbatim: total).font(.memo(drawing.chart.height == .small ? 14 : drawing.chart.height == .medium ? 20 : 24, .semibold)).foregroundStyle(.ink).allowsHitTesting(false)
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
            VStack(spacing: 0) {
                Hairline()
                ForEach(slices) { slice in
                    Button { onOpen(slice.group) } label: {
                        Hovering { isHovered in
                            HStack(spacing: 10) {
                                Rectangle().fill(slice.group.tone).frame(width: 8, height: 8)
                                Text(verbatim: slice.group.name).text(.xs).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: slice.group.text).text(.xs, .medium, .mono).monospacedDigit()
                                Text(verbatim: share(slice.share)).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(.mutedInk).frame(width: 56, alignment: .trailing)
                            }
                            .foregroundStyle(.ink)
                            .padding(.horizontal, 8)
                            .frame(height: 35)
                            .background(isHovered ? Tone.muted.faded(0.6) : .clear)
                            .contentShape(.rect)
                        }
                    }
                    .buttonStyle(.plain)
                    Hairline()
                }
            }
            .frame(maxWidth: 384)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(drawing.label)
    }
}

/// The same numbers as a table, for those who would rather read them.
private struct ChartTable: View {
    let drawing: ChartDrawing
    let groupName: String
    let valueName: String
    let onOpen: (ChartDrawing.Group) -> Void
    @Environment(\.words) private var words

    var body: some View {
        let hasSeries = drawing.series.count > 1
        ThinScroll(.horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: 24, verticalSpacing: 0) {
                GridRow {
                    head(groupName).gridColumnAlignment(.leading)
                    if hasSeries { ForEach(drawing.series) { head($0.name) } }
                    head(hasSeries ? words("chart.whole") : valueName)
                }
                Hairline().gridCellUnsizedAxes(.horizontal)
                ForEach(drawing.groups) { group in
                    GridRow {
                        Button { onOpen(group) } label: { Hovering { Text(verbatim: group.name).text(.xs, .medium).underline($0).lineLimit(1).frame(maxWidth: 240, alignment: .leading) } }.buttonStyle(.plain)
                        if hasSeries { ForEach(group.texts.indices, id: \.self) { number(group.texts[$0], isStrong: false, isQuiet: (group.group.parts[$0].value ?? 0) == 0) } }
                        number(group.text, isStrong: true, isQuiet: (group.group.value ?? 0) == 0)
                    }
                    .frame(height: 35)
                    Hairline().gridCellUnsizedAxes(.horizontal)
                }
            }
            .foregroundStyle(.ink)
            .padding(.horizontal, 8)
            .frame(minWidth: 320)
        }
        ForEach(Array(drawing.lines.enumerated()), id: \.offset) { _, line in Text(verbatim: line.text).text(.xs).foregroundStyle(.mutedInk) }
    }

    private func head(_ text: String) -> some View { Text(verbatim: text).text(.xxs, .medium).foregroundStyle(.mutedInk).lineLimit(1).frame(height: 32) }

    private func number(_ text: String, isStrong: Bool, isQuiet: Bool) -> some View {
        Text(verbatim: text).text(.xs, isStrong ? .medium : .regular, .mono).monospacedDigit().foregroundStyle(isQuiet ? Tone.mutedInk : .ink)
    }
}
