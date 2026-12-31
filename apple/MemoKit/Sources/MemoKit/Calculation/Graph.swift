import Foundation

/// The formulas of a code that describes a graph.
public struct Graph: Equatable, Sendable {
    public struct Line: Identifiable, Hashable, Sendable {
        public let id: Int
        public let text: String
        public let expression: String
    }

    public struct Constant: Hashable, Sendable {
        public let name: String
        public let value: Double
    }

    public private(set) var curves: [Line] = []
    public private(set) var surfaces: [Line] = []
    public private(set) var constants: [Constant] = []
    public private(set) var mistakes: [String] = []

    private static let heightNames: Set<String> = ["y", "f", "g", "h"]
    private static let surfaceName = "z"
    /// Numbers that no usual formula is undefined for at once.
    private static let probes = [(0.7, 0.3), (1.9, 2.3), (-1.3, -0.4)]

    /// Reads one formula in each line: `y = a * x^2` is a curve, `z = x * y` a surface, and `a = 2` a number to move.
    public init(_ code: String) {
        let lines = code.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.hasPrefix("//") }
        var values: Evaluation.Variables = [:]
        var formulas: [(line: Line, name: String?)] = []
        for (id, text) in lines.enumerated() {
            let match = text.wholeMatch(of: /(\p{L}[\p{L}\p{N}_]*)\s*(?:\(\s*x\s*(?:,\s*y\s*)?\))?\s*=\s*(.+)/)
            let (name, expression) = (match.map { String($0.1) }, match.map { String($0.2) } ?? text)
            if let name, !Self.heightNames.contains(name), name != Self.surfaceName, let value = Evaluation.evaluate(expression, values) {
                values[name] = value
                constants.removeAll { $0.name == name }
                constants.append(Constant(name: name, value: value))
            } else {
                formulas.append((Line(id: id, text: text, expression: expression), name))
            }
        }
        for (line, name) in formulas {
            let isFormula = Self.probes.contains { Evaluation.evaluate(line.expression, values.merging(["x": $0.0, "y": $0.1]) { $1 }) != nil }
            if !isFormula { mistakes.append(line.text) } else if name == Self.surfaceName { surfaces.append(line) } else { curves.append(line) }
        }
    }
}

/// What a graph shows: its middle, and how many points one is.
public struct PlaneView: Equatable, Sendable {
    public var x = 0.0
    public var y = 0.0
    public var scale = 40.0

    private static let scales = 0.001...100_000.0
    private static let sampleStep = 2.0
    private static let tickRoom = 64.0
    /// A line that jumps farther than this many times the height of the graph has a gap there.
    private static let jump = 4.0

    public init() {}

    public func left(of value: Double, in width: Double) -> Double { width / 2 + (value - x) * scale }
    public func top(of value: Double, in height: Double) -> Double { height / 2 - (value - y) * scale }

    public func moved(_ left: Double, _ up: Double) -> PlaneView {
        var next = self
        next.x -= left / scale
        next.y += up / scale
        return next
    }

    /// Goes in or out. What is under the point, measured from the middle, stays there.
    public func zoomed(_ factor: Double, at point: (x: Double, y: Double) = (0, 0)) -> PlaneView {
        var next = self
        next.scale = min(max(scale * factor, Self.scales.lowerBound), Self.scales.upperBound)
        next.x += point.x / scale - point.x / next.scale
        next.y += point.y / next.scale - point.y / scale
        return next
    }

    /// The numbers beside an axis, round ones that are not too close to each other.
    public func ticks(isAcross: Bool, length: Double) -> [Double] {
        let wanted = Self.tickRoom / scale
        let power = pow(10, floor(log10(wanted)))
        let step = ([1.0, 2, 5, 10].first { $0 * power >= wanted } ?? 10) * power
        let middle = isAcross ? x : y
        let (first, last) = (ceil((middle - length / 2 / scale) / step), floor((middle + length / 2 / scale) / step))
        guard first <= last, last - first < 1000 else { return [] }
        return stride(from: first, through: last, by: 1).map { Self.precise($0 * step) }
    }

    private static func precise(_ value: Double) -> Double {
        guard value != 0 else { return 0 }
        let power = pow(10, 11 - floor(log10(abs(value))))
        return (value * power).rounded() / power
    }

    /// The strokes of a formula. There is a gap wherever the formula has no value or leaps, as `1 / x` does at 0.
    public func curve(_ expression: String, _ constants: Evaluation.Variables, width: Double, height: Double) -> [[(x: Double, y: Double)]] {
        let limit = height * Self.jump
        var strokes: [[(x: Double, y: Double)]] = []
        var former: Double?
        for left in stride(from: 0, through: width, by: Self.sampleStep) {
            let value = Evaluation.evaluate(expression, constants.merging(["x": x + (left - width / 2) / scale]) { $1 })
            guard let value, case let top = self.top(of: value, in: height), top.isFinite else {
                former = nil
                continue
            }
            let shown = min(max(top, -limit * 2), limit * 2)
            if let former, abs(former - shown) <= limit { strokes[strokes.count - 1].append((left, shown)) } else { strokes.append([(left, shown)]) }
            former = shown
        }
        return strokes
    }
}

/// The heights of a formula over a ground from -5 to 5. A formula without a value somewhere has a hole there.
public struct Surface: Sendable {
    public struct Turn: Equatable, Sendable {
        public var around = 0.6
        public var above = 0.5

        public init() {}

        public func turned(_ right: Double, _ down: Double) -> Turn {
            var next = self
            next.around += right
            next.above = min(max(above + down, -.pi / 2), .pi / 2)
            return next
        }
    }

    public struct Patch: Sendable {
        /// The corners in a square of two by two around the middle, `y` downwards.
        public let corners: [(x: Double, y: Double)]
        /// From 0 for the lowest to 1 for the highest.
        public let height: Double
        fileprivate let depth: Double
    }

    public static let reach = 5.0
    private static let cells = 24
    /// How high a surface stands, as a share of its width.
    private static let heightShare = 0.6

    private let heights: [[Double?]]
    public let lowest: Double
    public let highest: Double

    public init(_ expression: String, _ constants: Evaluation.Variables) {
        func place(_ index: Int) -> Double { Double(index) / Double(Self.cells) * 2 * Self.reach - Self.reach }
        heights = (0...Self.cells).map { row in
            (0...Self.cells).map { column in Evaluation.evaluate(expression, constants.merging(["x": place(column), "y": place(row)]) { $1 }) }
        }
        let known = heights.joined().compactMap { $0 }
        (lowest, highest) = (known.min() ?? 0, known.max() ?? 0)
    }

    /// The cells as they are seen, the farthest first.
    public func patches(_ turn: Turn) -> [Patch] {
        let range = highest > lowest ? highest - lowest : 1
        func corner(_ row: Int, _ column: Int) -> (x: Double, y: Double, depth: Double, height: Double)? {
            guard let height = heights[row][column] else { return nil }
            func ground(_ index: Int) -> Double { (Double(index) / Double(Self.cells) * 2 - 1) * 0.5.squareRoot() }
            let share = (height - lowest) / range
            let (x, y, z) = (ground(column), ground(row), (share - 0.5) * Self.heightShare * 2)
            let right = x * cos(turn.around) - y * sin(turn.around)
            let back = x * sin(turn.around) + y * cos(turn.around)
            return (right, -(z * cos(turn.above) + back * sin(turn.above)), back * cos(turn.above) - z * sin(turn.above), share)
        }
        var patches: [Patch] = []
        for row in 0..<Self.cells {
            for column in 0..<Self.cells {
                let corners = [corner(row, column), corner(row, column + 1), corner(row + 1, column + 1), corner(row + 1, column)].compactMap { $0 }
                guard corners.count == 4 else { continue }
                patches.append(
                    Patch(
                        corners: corners.map { ($0.x, $0.y) }, height: corners.reduce(0) { $0 + $1.height } / 4,
                        depth: corners.reduce(0) { $0 + $1.depth }))
            }
        }
        return patches.sorted { $0.depth > $1.depth }
    }
}
