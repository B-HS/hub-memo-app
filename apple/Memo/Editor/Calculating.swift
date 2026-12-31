import MemoCore
import MemoKit
import SwiftUI

/// What stands behind the caret in a line that is worked out.
struct CalculationHint: Equatable {
    /// A number that can be dragged.
    struct Number: Equatable {
        var text: String
        var range: Range<Int>
    }

    var key: String
    /// What the line comes to.
    var result: String?
    var number: Number?
    /// The letter that makes room for the handle. The space behind a number does, so that the caret stays beside the number.
    var gap: LineStates.Gap?
}

extension BodyEditor {
    /// Finds what the line of the caret comes to, or the number at the caret.
    func findHint(at range: Range<Int>, in index: Int) -> CalculationHint? {
        guard root.mathResults != .off, isEditable, isFocused, range.isEmpty, view?.isComposing == false, text.lines.indices.contains(index) else { return nil }
        let line = text.lines[index]
        let at = range.lowerBound - text.start(of: index)
        guard !line.isCode, !line.isObject, line.shown.contains("="), !text.marks(at: range.lowerBound).contains(where: { $0.kind == "code" }) else { return nil }
        if at == line.length, let sum = Calculation.sum(line.shown) {
            if let result = Calculation.compute(sum, Calculation.variables(in: text.lines[..<index]), ExchangeRates.shared.known) {
                return CalculationHint(key: line.key, result: result)
            }
            if Calculation.needsRates(sum) { ExchangeRates.shared.load { [weak self] in self?.updateState() } }
        }
        guard let found = Calculation.number(in: line.shown, at: at) else { return nil }
        let letters = Array(line.shown.utf16)
        let end = found.range.upperBound
        let gap = end == letters.count ? nil : LineStates.Gap(key: line.key, at: letters[end] == 32 ? end : end - 1)
        return CalculationHint(key: line.key, number: CalculationHint.Number(text: found.text, range: found.range), gap: gap)
    }

    /// Where the hint stands: at the caret, or behind its number.
    var hintPlace: Int? {
        guard let hint, let index = text.index(of: hint.key) else { return nil }
        return text.start(of: index) + (hint.number?.range.upperBound ?? text.lines[index].length)
    }

    /// Writes the answer into the text.
    @discardableResult
    func acceptResult() -> Bool {
        guard let result = hint?.result, let caret = view?.chosen.location, let point = text.point(at: caret) else { return false }
        let isSpaced = text.index(of: point.key).map { text.lines[$0].shown.hasSuffix(" ") } ?? false
        perform { $0.replace(point: point, removed: 0, text: (isSpaced ? "" : " ") + result, marks: text.marks(at: caret)) }
        return true
    }

    /// Writes another number in the place of the one at the caret.
    func moveNumber(by steps: Int, _ step: Calculation.Step) {
        guard let hint, let number = hint.number, let index = text.index(of: hint.key) else { return }
        let next = step.moved(number.text, by: steps)
        guard next != number.text else { return }
        let start = text.start(of: index) + number.range.lowerBound
        let marks = text.marks(at: start + 1)
        perform {
            $0.replace(point: BodyPoint(key: hint.key, at: UInt32(number.range.lowerBound)), removed: UInt32(number.range.count), text: next, marks: marks)
        }
        choose((start + next.utf16.count)..<(start + next.utf16.count))
    }

    /// An answer that stands in the text follows when its sum or a value above it changes, unless somebody has written over it.
    func followAnswers(isOwn: Bool, hasTypedEquals: Bool = false) {
        guard !isFollowing else { return }
        isFollowing = true
        defer { isFollowing = false }
        let choice = root.mathResults
        if hasTypedEquals, choice == .insert {
            updateState()
            acceptResult()
        }
        var found = Calculation.answers(in: text.lines, ExchangeRates.shared.known)
        if isOwn, isEditable, choice != .off {
            let changed = found.filter { $0.result != nil && $0.result != $0.answer && knownAnswers[$0.key] == $0.answer }
            for line in changed {
                performInPlace {
                    $0.replace(
                        point: BodyPoint(key: line.key, at: UInt32(line.range.lowerBound)), removed: UInt32(line.range.count), text: line.result ?? "", marks: [])
                }
            }
            if !changed.isEmpty { found = Calculation.answers(in: text.lines, ExchangeRates.shared.known) }
        }
        let former = knownAnswers
        knownAnswers = Dictionary(found.filter { $0.result == $0.answer || former[$0.key] == $0.answer }.map { ($0.key, $0.answer) }) { $1 }
    }
}

/// The rates of money, asked for once a day and only when somebody turns money into other money. This device asks, and not the hub.
final class ExchangeRates {
    static let shared = ExchangeRates()
    private static let address = URL(string: "https://api.frankfurter.dev/v2/rates?base=EUR")
    private static let retryDelay = 60.0

    /// What is known by now, however old it is.
    private(set) var known: Calculation.Rates?
    private var day: String?
    private var loading: Task<Void, Never>?
    private var failedAt = Date.distantPast

    private init() {
        guard let stored = UserDefaults.standard.dictionary(forKey: DeviceKey.exchangeRates), let rates = stored["rates"] as? [String: Double] else { return }
        (day, known) = (stored["day"] as? String, rates)
    }

    func load(_ onDone: @escaping () -> Void) {
        guard day != Day.today, loading == nil, Date().timeIntervalSince(failedAt) > Self.retryDelay, let address = Self.address else { return }
        loading = Task {
            defer { loading = nil }
            do {
                var request = URLRequest(url: address, timeoutInterval: 8)
                request.httpShouldHandleCookies = false
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200, let rows = try JSONDecoder().decode(JSON.self, from: data).array else {
                    throw URLError(.badServerResponse)
                }
                var rates = ["EUR": 1.0]
                for row in rows { if let quote = row["quote"].string, let rate = row["rate"].number, rate > 0 { rates[quote] = rate } }
                (day, known) = (Day.today, rates)
                UserDefaults.standard.set(["day": Day.today, "rates": rates], forKey: DeviceKey.exchangeRates)
                onDone()
            } catch {
                failedAt = Date()
            }
        }
    }
}

/// The answer behind a sum with the key that writes it down, or the handle behind a number.
struct HintView: View {
    private static let stepWidth = 6.0

    let hint: CalculationHint
    let editor: BodyEditor
    @State private var step: Calculation.Step?
    @State private var done = 0
    @Environment(\.words) private var words

    var body: some View {
        if let result = hint.result {
            Button { editor.acceptResult() } label: {
                HStack(spacing: 8) {
                    Text(verbatim: result).text(.sm).foregroundStyle(.mutedInk)
                    if !Platform.isTouched {
                        Text(verbatim: "Tab").text(.xxs, .regular, .mono).foregroundStyle(.mutedInk).padding(.horizontal, 6).frame(height: 17)
                            .background(.muted, in: .rect(cornerRadius: 2)).overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.border) }
                    }
                }
                .fixedSize()
                .padding(.leading, 4)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        } else if let number = hint.number {
            Hovering { isHovered in
                Rectangle().fill(.card).overlay { Rectangle().fill(.mutedInk).frame(width: 1, height: 6) }
                    .overlay { Rectangle().strokeBorder(isHovered || step != nil ? Tone.ink : .border) }
                    .frame(width: 20, height: 12)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .contentShape(.rect)
            .resizePointer()
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged(drag).onEnded { _ in (step, done) = (nil, 0) })
            .accessibilityElement()
            .accessibilityLabel(words("moveNumber"))
            .accessibilityValue(number.text)
            .accessibilityAdjustableAction { editor.moveNumber(by: $0 == .increment ? 1 : -1, Calculation.Step(number.text)) }
        }
    }

    private func drag(_ drag: DragGesture.Value) {
        let step = step ?? Calculation.Step(hint.number?.text ?? "0")
        self.step = step
        let steps = Int(drag.translation.width / Self.stepWidth)
        guard steps != done else { return }
        var moved = steps - done
        #if os(macOS)
            if NSEvent.modifierFlags.contains(.shift) { moved *= 10 }
        #endif
        editor.moveNumber(by: moved, step)
        done = steps
    }
}
