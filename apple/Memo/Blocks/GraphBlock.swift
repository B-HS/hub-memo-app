import MemoKit
import SwiftUI

/// The graphs of the formulas in a code. The numbers in it can be moved to see what changes, and the code stays as it is.
struct GraphView: View {
    private static let reach = 10.0

    let code: String
    @State private var moved: [String: Double] = [:]
    @Environment(\.words) private var words

    var body: some View {
        let graph = Graph(code)
        let values = Dictionary(uniqueKeysWithValues: graph.constants.map { ($0.name, moved[$0.name] ?? $0.value) })
        VStack(spacing: 0) {
            if !graph.curves.isEmpty || graph.surfaces.isEmpty { PlaneGraph(curves: graph.curves, constants: values) }
            ForEach(graph.surfaces) { SurfaceGraph(label: $0.text, surface: Surface($0.expression, values)) }
            if !graph.constants.isEmpty {
                Hairline()
                VStack(spacing: 12) {
                    ForEach(graph.constants, id: \.name) { constant in
                        let reach = max(Self.reach, abs(constant.value) * 2)
                        let value = values[constant.name] ?? constant.value
                        LabeledSlider(
                            label: constant.name, value: value, display: value.formatted(.number.precision(.significantDigits(1...6)).grouping(.never)),
                            range: -reach...reach, step: 0.1
                        ) { moved[constant.name] = $0 }
                    }
                }
                .padding(12)
            }
            if graph.curves.count > 1 {
                Hairline()
                FlowLayout(spacing: 16, lineSpacing: 4) {
                    ForEach(Array(graph.curves.enumerated()), id: \.element.id) { index, curve in
                        HStack(spacing: 6) {
                            Rectangle().fill(Tone.chart[index % Tone.chart.count]).frame(width: 12, height: 2)
                            Text(verbatim: curve.text).text(.xxs, .regular, .mono, lineHeight: 16).foregroundStyle(.ink)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            if !graph.mistakes.isEmpty {
                Hairline()
                Text(verbatim: words("graph.mistake", ["formula": .text(graph.mistakes.joined(separator: ", "))])).text(.xxs, lineHeight: 16)
                    .foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 6)
            }
        }
    }
}

/// Curves on a plane that can be moved and zoomed.
private struct PlaneGraph: View {
    private static let height = 280.0
    private static let step = 1.5
    private static let keyStep = 40.0

    let curves: [Graph.Line]
    let constants: Evaluation.Variables
    @State private var view = PlaneView()
    @State private var dragged = CGSize.zero
    @State private var pinched = 1.0
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        Canvas { context, size in draw(context, size) }
            .frame(height: Self.height)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .gesture(
                DragGesture(minimumDistance: Platform.isTouched ? 8 : 0)
                    .onChanged { drag in
                        view = view.moved(drag.translation.width - dragged.width, drag.translation.height - dragged.height)
                        dragged = drag.translation
                    }
                    .onEnded { _ in dragged = .zero }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { pinch in
                        view = view.zoomed(pinch.magnification / pinched)
                        pinched = pinch.magnification
                    }
                    .onEnded { _ in pinched = 1 }
            )
            .focusable(!Platform.isTouched)
            .focused($isFocused)
            .focusEffectDisabled()
            .overlay { if isFocused { Rectangle().strokeBorder(.ring).allowsHitTesting(false) } }
            .onKeyPress(action: press)
            .accessibilityElement()
            .accessibilityLabel(words("graph.plane", ["formulas": .text(curves.map(\.text).joined(separator: ", "))]))
            .overlay(alignment: .topTrailing) {
                VStack(spacing: 0) {
                    IconButton(words("graph.closer"), .plus, size: .sm) { view = view.zoomed(Self.step) }
                    IconButton(words("graph.farther"), .minus, size: .sm) { view = view.zoomed(1 / Self.step) }
                    IconButton(words("graph.reset"), .maximize, size: .sm) { view = PlaneView() }.disabled(view == PlaneView())
                }
                .background(.card)
                .overlay { Rectangle().strokeBorder(.border) }
                .padding(8)
            }
    }

    private func press(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
        switch press.key {
        case .leftArrow: view = view.moved(Self.keyStep, 0)
        case .rightArrow: view = view.moved(-Self.keyStep, 0)
        case .upArrow: view = view.moved(0, Self.keyStep)
        case .downArrow: view = view.moved(0, -Self.keyStep)
        case "+", "=": view = view.zoomed(Self.step)
        case "-": view = view.zoomed(1 / Self.step)
        default: return .ignored
        }
        return .handled
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let (width, height) = (Double(size.width), Double(size.height))
        let axisX = min(height, max(0, view.top(of: 0, in: height)))
        let axisY = min(width, max(0, view.left(of: 0, in: width)))
        func line(_ from: CGPoint, _ to: CGPoint, _ tone: Tone, _ thickness: Double) {
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(tone.color), lineWidth: thickness)
        }
        func label(_ value: Double, _ point: CGPoint) {
            let text = Text(verbatim: value.formatted(.number.precision(.significantDigits(1...12)).grouping(.never))).font(.memo(10, .regular, .mono))
            context.draw(text.foregroundStyle(Tone.mutedInk), at: point, anchor: .bottomLeading)
        }
        for value in view.ticks(isAcross: true, length: width) where value != 0 {
            let left = view.left(of: value, in: width)
            line(CGPoint(x: left, y: 0), CGPoint(x: left, y: height), .border, 0.5)
            label(value, CGPoint(x: left + 4, y: min(height - 2, axisX + 14)))
        }
        for value in view.ticks(isAcross: false, length: height) where value != 0 {
            let top = view.top(of: value, in: height)
            line(CGPoint(x: 0, y: top), CGPoint(x: width, y: top), .border, 0.5)
            label(value, CGPoint(x: min(width - 32, axisY + 4), y: top - 2))
        }
        line(CGPoint(x: 0, y: axisX), CGPoint(x: width, y: axisX), .mutedInk, 1)
        line(CGPoint(x: axisY, y: 0), CGPoint(x: axisY, y: height), .mutedInk, 1)
        for (index, curve) in curves.enumerated() {
            var path = Path()
            for stroke in view.curve(curve.expression, constants, width: width, height: height) {
                path.addLines(stroke.map { CGPoint(x: $0.x, y: $0.y) })
            }
            let tone = Tone.chart[index % Tone.chart.count]
            context.stroke(path, with: .color(tone.color), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
        }
    }
}

/// A surface that can be turned to be seen from all sides, and is darker the higher it is.
private struct SurfaceGraph: View {
    private static let turnPerPoint = 0.01
    private static let keyTurn = 0.15

    let label: String
    let surface: Surface
    @State private var turn = Surface.Turn()
    @State private var dragged = CGSize.zero
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Canvas { context, size in draw(context, size) }
                .frame(height: 320)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
                .gesture(
                    DragGesture(minimumDistance: Platform.isTouched ? 8 : 0)
                        .onChanged { drag in
                            let (right, down) = (drag.translation.width - dragged.width, drag.translation.height - dragged.height)
                            turn = turn.turned(right * Self.turnPerPoint, down * Self.turnPerPoint)
                            dragged = drag.translation
                        }
                        .onEnded { _ in dragged = .zero }
                )
                .focusable(!Platform.isTouched)
                .focused($isFocused)
                .focusEffectDisabled()
                .overlay { if isFocused { Rectangle().strokeBorder(.ring).allowsHitTesting(false) } }
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                    switch press.key {
                    case .leftArrow: turn = turn.turned(-Self.keyTurn, 0)
                    case .rightArrow: turn = turn.turned(Self.keyTurn, 0)
                    case .upArrow: turn = turn.turned(0, Self.keyTurn)
                    default: turn = turn.turned(0, -Self.keyTurn)
                    }
                    return .handled
                }
                .accessibilityElement()
                .accessibilityLabel(words("graph.surface", ["formula": .text(label)]))
            let note = words(
                "graph.surfaceNote",
                ["formula": .text(label), "reach": .count(Int(Surface.reach)), "lowest": .text(Self.write(surface.lowest)), "highest": .text(Self.write(surface.highest))])
            Text(verbatim: note).text(.xxs, .regular, .mono, lineHeight: 16).foregroundStyle(.mutedInk).padding(.horizontal, 12).padding(.bottom, 6)
        }
    }

    private static func write(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(1...4)).grouping(.never)) }

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        let scale = min(size.width / 2.2, size.height / 2)
        for patch in surface.patches(turn) {
            var path = Path()
            path.addLines(patch.corners.map { CGPoint(x: size.width / 2 + $0.x * scale, y: size.height / 2 + $0.y * scale) })
            path.closeSubpath()
            let tone = Tone.ink.mixed(((8 + patch.height * 72) / 100 * 100).rounded() / 100, with: .background)
            context.fill(path, with: .color(tone.color))
            context.stroke(path, with: .color(Tone.ink.faded(0.4).color), lineWidth: 0.004 * scale)
        }
    }
}

/// A number that can be moved between two others.
struct LabeledSlider: View {
    let label: String
    let value: Double
    let display: String
    let range: ClosedRange<Double>
    let step: Double
    let onChange: (Double) -> Void
    @State private var width = 0.0
    @FocusState private var isFocused: Bool

    var body: some View {
        let share = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Text(verbatim: label).text(.xs, .medium).foregroundStyle(.ink)
                Spacer(minLength: 0)
                Text(verbatim: display).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(value == 0 ? .mutedInk : .ink)
            }
            ZStack(alignment: .leading) {
                Rectangle().fill(.border).frame(height: 1)
                Rectangle().fill(.signal).frame(width: max(0, share * (width - 10) + 5), height: 1)
                RoundedRectangle(cornerRadius: 1).fill(.signal).strokeBorder(isFocused ? Tone.ring : .signal).frame(width: 10, height: 14)
                    .offset(x: share * max(0, width - 10))
            }
            .frame(height: 16)
            .contentShape(.rect)
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(to: $0.location.x) })
            .focusable(!Platform.isTouched)
            .focused($isFocused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                set(value + (press.key == .leftArrow || press.key == .downArrow ? -step : step))
                return .handled
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(display)
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? step : -step)) }
    }

    private func move(to x: Double) {
        guard width > 10 else { return }
        set(range.lowerBound + min(max((x - 5) / (width - 10), 0), 1) * (range.upperBound - range.lowerBound))
    }

    private func set(_ next: Double) {
        let steps = ((next - range.lowerBound) / step).rounded()
        let places = pow(10, max(0, -floor(log10(step))) + 1)
        onChange(min(max(((range.lowerBound + steps * step) * places).rounded() / places, range.lowerBound), range.upperBound))
    }
}
