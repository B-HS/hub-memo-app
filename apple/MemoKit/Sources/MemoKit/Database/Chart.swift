import Foundation

/// The groups of the view are the bars, the points or the slices, and the groups inside of them are the colors.
public struct ChartLook: RawObject {
    public enum Kind: String, Sendable, CaseIterable { case column, bar, line, donut, number }
    public enum Stack: String, Sendable, CaseIterable {
        case normal, percent
        case sideBySide = "side_by_side"
    }
    public enum Sort: String, Sendable, CaseIterable { case group, ascending, descending }
    /// What a chart shows beside its values, such as a goal.
    public struct Line: Hashable, Sendable {
        public var value: Double
        public var label: String
        public var color: OptionColor?

        public init(value: Double, label: String = "", color: OptionColor? = nil) {
            self.value = value
            self.label = label
            self.color = color
        }

        init?(_ json: JSON) {
            guard let value = json["value"].number else { return nil }
            self.init(value: value, label: json["label"].string ?? "", color: json["color"].string.flatMap(OptionColor.init))
        }

        var json: JSON { ["value": .number(value), "label": .string(label), "color": .optional(color?.rawValue)] }
    }

    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var type: Kind { get { raw["type"].string.flatMap(Kind.init) ?? .column } set { raw["type"] = .string(newValue.rawValue) } }
    /// How high something is. Without this it is the number of rows.
    public var value: PropertyCalculation? { get { PropertyCalculation(raw["value"]) } set { raw["value"] = newValue?.json ?? .null } }
    public var stack: Stack { get { raw["stack"].string.flatMap(Stack.init) ?? .normal } set { raw["stack"] = .string(newValue.rawValue) } }
    public var sort: Sort { get { raw["sort"].string.flatMap(Sort.init) ?? .group } set { raw["sort"] = .string(newValue.rawValue) } }
    public var height: ViewHeight { get { raw["height"].string.flatMap(ViewHeight.init) ?? .medium } set { raw["height"] = .string(newValue.rawValue) } }
    /// Whether every group also has what came before it.
    public var isCumulative: Bool { get { flag("isCumulative") } set { raw["isCumulative"] = .bool(newValue) } }
    public var isSmooth: Bool { get { flag("isSmooth") } set { raw["isSmooth"] = .bool(newValue) } }
    public var isFilled: Bool { get { flag("isFilled") } set { raw["isFilled"] = .bool(newValue) } }
    public var hidesZero: Bool { get { flag("hidesZero") } set { raw["hidesZero"] = .bool(newValue) } }
    public var hasLegend: Bool { get { flag("hasLegend", or: true) } set { raw["hasLegend"] = .bool(newValue) } }
    public var hasLabels: Bool { get { flag("hasLabels") } set { raw["hasLabels"] = .bool(newValue) } }
    public var hasGrid: Bool { get { flag("hasGrid", or: true) } set { raw["hasGrid"] = .bool(newValue) } }
    public var color: OptionColor? { get { raw["color"].string.flatMap(OptionColor.init) } set { raw["color"] = .optional(newValue?.rawValue) } }
    public var groupLabel: String { get { raw["groupLabel"].string ?? "" } set { raw["groupLabel"] = .string(newValue) } }
    public var valueLabel: String { get { raw["valueLabel"].string ?? "" } set { raw["valueLabel"] = .string(newValue) } }
    public var min: Double? { get { raw["min"].number } set { raw["min"] = .optional(newValue) } }
    public var max: Double? { get { raw["max"].number } set { raw["max"] = .optional(newValue) } }
    public var lines: [Line] { get { (raw["lines"].array ?? []).compactMap(Line.init) } set { raw["lines"] = .array(newValue.map(\.json)) } }
    public var caption: String { get { raw["caption"].string ?? "" } set { raw["caption"] = .string(newValue) } }

    private func flag(_ name: String, or fallback: Bool = false) -> Bool { raw[name].bool ?? fallback }
}

/// What the height of a bar stands for.
public struct ChartMeasure: Hashable, Sendable {
    public let property: MemoProperty
    public let function: CalculationFunction
    public let kind: CalculationFunction.Kind

    /// A sum of nothing is zero, but an average of nothing is not there.
    fileprivate func callAsFunction(_ rows: [MemoPage]) -> Double? {
        function.calculate(rows, property).map(\.single) ?? (function == .sum ? 0 : nil)
    }
}

/// `isRest` is for everything that has no color of its own any more.
public struct ChartSeries: Hashable, Sendable, Identifiable {
    public let key: GroupKey
    public let isRest: Bool
    public let tone: Int
    public var id: String { isRest ? "rest" : key.id }
}

public struct ChartPart: Hashable, Sendable {
    public let rows: [MemoPage]
    public var value: Double?
}

/// One place on a chart. `parts` are in the order of the series.
public struct ChartGroup: Hashable, Sendable, Identifiable {
    public let key: GroupKey
    public let isRest: Bool
    public let rows: [MemoPage]
    public var value: Double?
    public var parts: [ChartPart]
    public var id: String { isRest ? "rest" : key.id }

    /// How the parts of a bar stand on each other. What is less than nothing hangs below the line.
    public func spans(_ stack: ChartLook.Stack) -> [(from: Double, to: Double)] {
        if stack == .sideBySide { return parts.map { (0, $0.value ?? 0) } }
        let whole = parts.reduce(0) { $0 + abs($1.value ?? 0) }
        let values = parts.map { stack == .percent && whole > 0 ? ($0.value ?? 0) / whole : $0.value ?? 0 }
        return values.indices.map { index in
            let from = values[..<index].filter { ($0 < 0) == (values[index] < 0) }.reduce(0, +)
            return (from, from + values[index])
        }
    }
}

/// What a chart draws. The app has all rows, so it counts them by itself, and the chart is there without a connection.
public struct ChartData: Sendable {
    /// So many colors can be told apart.
    public static let toneCount = 5
    private static let maxPeriods = 400

    public let measure: ChartMeasure
    /// What all rows come to.
    public let total: Double?
    public let groups: [ChartGroup]
    public let series: [ChartSeries]
    /// How the groups are put into groups once more. `nil` means that there is only one series.
    public let subgrouping: ViewGrouping?

    private struct Tone {
        var key: GroupKey
        var rows: [MemoPage]
        var isRest = false
    }

    public init?(_ source: MemoSource, _ view: MemoView, _ shown: ViewRows, in calendar: MemoCalendar) {
        let chart = view.look.chart
        guard let measure = source.measure(of: view) else { return nil }
        let isDonut = chart.type == .donut
        let subgrouping = isDonut || chart.type == .number ? nil : source.subgrouping(of: view)
        self.measure = measure
        total = measure(shown.rows)
        guard chart.type != .number, let grouping = source.grouping(of: view), let groups = shown.groups else {
            (self.groups, series, self.subgrouping) = ([], [], nil)
            return
        }

        func split(_ rows: [MemoPage], _ by: ViewGrouping) -> [Tone] {
            let hidden = Set(by.grouping.hidden)
            return by.groups(of: rows, in: calendar).filter { !hidden.contains($0.key) }.map { Tone(key: $0.key, rows: $0.rows) }
        }
        let tones = subgrouping.map { by in Self.fold(split(shown.rows, by).filter { !$0.rows.isEmpty }, by) } ?? []
        let kept = Set(tones.filter { !$0.isRest }.map(\.key))
        func parts(_ rows: [MemoPage]) -> [ChartPart] {
            guard let subgrouping else { return [ChartPart(rows: rows, value: measure(rows))] }
            let inside = split(rows, subgrouping)
            return tones.map { tone in
                let members = tone.isRest ? Self.merge(inside.filter { !kept.contains($0.key) }) : inside.first { $0.key == tone.key }?.rows ?? []
                return ChartPart(rows: members, value: measure(members))
            }
        }

        let all = groups.map { Tone(key: $0.key, rows: $0.rows) }
        var placed = (isDonut ? Self.fold(all, grouping) : Self.fillPeriods(all, grouping))
            .map { ChartGroup(key: $0.key, isRest: $0.isRest, rows: $0.rows, value: measure($0.rows), parts: parts($0.rows)) }
            .filter { !(chart.hidesZero || isDonut) || ($0.value ?? 0) != 0 }
        if chart.sort != .group {
            let isDown = chart.sort == .descending
            let indexed = placed.enumerated().sorted { one, other in
                let (left, right) = (one.element.value ?? 0, other.element.value ?? 0)
                return left == right ? one.offset < other.offset : (left < right) != isDown
            }
            placed = indexed.map(\.element)
        }
        if chart.isCumulative, !isDonut {
            for index in placed.indices.dropFirst() {
                placed[index].value = (placed[index - 1].value ?? 0) + (placed[index].value ?? 0)
                for part in placed[index].parts.indices {
                    placed[index].parts[part].value = (placed[index - 1].parts[part].value ?? 0) + (placed[index].parts[part].value ?? 0)
                }
            }
        }
        self.groups = placed
        series = tones.enumerated().map { ChartSeries(key: $1.key, isRest: $1.isRest, tone: $0) }
        self.subgrouping = subgrouping
    }

    private static func merge(_ groups: [Tone]) -> [MemoPage] {
        var seen: Set<String> = []
        return groups.flatMap(\.rows).filter { seen.insert($0.id).inserted }
    }

    /// Keeps the largest groups and puts the others together, so that no color stands for two of them.
    private static func fold(_ groups: [Tone], _ grouping: ViewGrouping) -> [Tone] {
        if grouping.hasOwnColors || groups.count <= toneCount { return groups }
        let kept = Set(groups.enumerated().sorted { ($1.element.rows.count, $0.offset) < ($0.element.rows.count, $1.offset) }.prefix(toneCount).map(\.element.key))
        return groups.filter { kept.contains($0.key) } + [Tone(key: .nothing, rows: merge(groups.filter { !kept.contains($0.key) }), isRest: true)]
    }

    /// Puts in the days, weeks, months or years that no row has, because a chart without them says that they never were.
    private static func fillPeriods(_ groups: [Tone], _ grouping: ViewGrouping) -> [Tone] {
        let unit: DateUnit? = switch grouping.grouping.way {
        case .value: .day
        case .week: .week
        case .month: .month
        case .year: .year
        default: nil
        }
        let days = groups.compactMap(\.key.text).sorted()
        guard grouping.property.type?.isDate == true, !grouping.grouping.hidesEmpty, let unit, let first = days.first, let last = days.last,
            let periods = MemoCalendar.periods(from: first, to: last, unit, limit: maxPeriods)
        else { return groups }
        let known = Dictionary(groups.map { ($0.key, $0) }) { $1 }
        let hidden = Set(grouping.grouping.hidden)
        let filled = periods.map(GroupKey.text).filter { !hidden.contains($0) }.map { known[$0] ?? Tone(key: $0, rows: []) }
        return (grouping.grouping.direction == .desc ? filled.reversed() : filled) + groups.filter { $0.key.text == nil }
    }
}

extension ViewGrouping {
    /// Whether every option can be told from the others by its own color.
    public var hasOwnColors: Bool {
        guard property.hasOptions, grouping.way != .statusGroup else { return false }
        let options = property.options
        let colors = options.compactMap(\.color)
        return colors.count == options.count && Set(colors).count == colors.count
    }
}

extension MemoSource {
    /// What a chart counts. It is the number of rows, unless the view names something that is there.
    public func measure(of view: MemoView) -> ChartMeasure? {
        if let value = view.look.chart.value, let property = property(value.propertyId), let kind = value.function.kind,
            CalculationFunction.measures(for: property.type).contains(value.function)
        {
            return ChartMeasure(property: property, function: value.function, kind: kind)
        }
        return shownProperties.first { $0.type == .title }.map { ChartMeasure(property: $0, function: .count, kind: .count) }
    }
}

/// What the axis of a chart goes from and to, with the numbers that stand beside it.
public struct ChartScale: Hashable, Sendable {
    public let min: Double
    public let max: Double
    public let ticks: [Double]

    /// Tenths cannot be added up without a rest.
    private static func clean(_ value: Double) -> Double {
        guard value != 0, value.isFinite else { return value }
        let size = pow(10, 11 - floor(log10(abs(value))))
        return (value * size).rounded() / size
    }

    /// A step that is easy to count in, not smaller than wanted.
    private static func step(_ wanted: Double) -> Double {
        let size = pow(10, floor(log10(wanted)))
        return clean(([1.0, 2, 5, 10].first { $0 * size >= wanted * (1 - .ulpOfOne) } ?? 10) * size)
    }

    /// Finds round numbers around the values. Nothing is always a part of it, because bars that begin elsewhere lie about their size, unless
    /// somebody has said where the axis begins or ends. `smallestStep` is one for things that have no halves.
    public init(_ values: [Double], min said: Double? = nil, max wanted: Double? = nil, smallestStep: Double = 0) {
        let lowest = said ?? values.reduce(0, Swift.min)
        let most = wanted ?? values.reduce(0, Swift.max)
        let highest = most > lowest ? most : lowest + 1
        let step = Swift.max(Self.step((highest - lowest) / 4), smallestStep)
        min = said ?? Self.clean((lowest / step).rounded(.down) * step)
        max = wanted.flatMap { $0 > lowest ? $0 : nil } ?? Self.clean((highest / step).rounded(.up) * step)
        let start = Self.clean(min / step).rounded(.up)
        let count = Int(Self.clean(max / step).rounded(.down) - start) + 1
        ticks = (0..<Swift.max(count, 0)).map { Self.clean((start + Double($0)) * step) }
    }

    /// Where a value stands on the axis, from zero to one.
    public func place(_ value: Double) -> Double { Swift.min(1, Swift.max(0, (value - min) / (max - min))) }
}
