import Foundation

/// Works out sums that stand in a text.
public enum Evaluation {
    public typealias Variables = [String: Double]

    /// `isGrouped` says that the answer has commas between its thousands.
    struct Result: Equatable {
        var value: Double
        var isGrouped: Bool
    }

    enum Token: Equatable {
        case number(Double, isGrouped: Bool)
        case name(String)
        case symbol(Character)

        var isOperator: Bool { if case .symbol(let symbol) = self { "+-*/^%()".contains(symbol) } else { false } }
    }

    private static let constants: Variables = ["pi": .pi, "π": .pi, "e": M_E]
    private static let functions: [String: @Sendable (Double) -> Double] = [
        "sqrt": { $0.squareRoot() }, "abs": { abs($0) }, "round": { ($0 + 0.5).rounded(.down) }, "floor": { $0.rounded(.down) },
        "ceil": { $0.rounded(.up) }, "sin": { sin($0) }, "cos": { cos($0) }, "tan": { tan($0) }, "log": { log10($0) }, "ln": { log($0) },
        "exp": { exp($0) },
    ]
    private static let symbols: [Character: Character] = ["×": "*", "·": "*", "∙": "*", "÷": "/", "−": "-", "–": "-"]

    // MARK: - Reading

    static func tokens(_ text: String) -> [Token] {
        let letters = Array(text)
        var tokens: [Token] = []
        var index = 0
        func digit(_ index: Int) -> Bool { letters.indices.contains(index) && letters[index].isASCII && letters[index].isNumber }
        func digits(from start: Int) -> Int {
            var end = start
            while digit(end) { end += 1 }
            return end
        }
        while index < letters.count {
            let letter = letters[index]
            if letter.isWhitespace {
                index += 1
            } else if digit(index) || letter == "." && digit(index + 1) {
                var end = digits(from: index)
                var isGrouped = false
                if (1...3).contains(end - index) {
                    while letters.indices.contains(end), letters[end] == ",", digits(from: end + 1) - end >= 4 {
                        (end, isGrouped) = (end + 4, true)
                        if digit(end) { break }
                    }
                }
                if letters.indices.contains(end), letters[end] == ".", digit(end + 1) { end = digits(from: end + 1) }
                tokens.append(.number(Double(String(letters[index..<end].filter { $0 != "," })) ?? 0, isGrouped: isGrouped))
                index = end
            } else if letter.isLetter {
                var end = index + 1
                while end < letters.count, letters[end].isLetter || letters[end].isNumber || letters[end] == "_" { end += 1 }
                let name = String(letters[index..<end])
                // Between two numbers an `x` is a multiplication.
                if name.lowercased().hasPrefix("x"), isValue(tokens.last), let rest = afterTimes(letters, index) {
                    tokens.append(.symbol("*"))
                    index = rest
                } else {
                    tokens.append(.name(name))
                    index = end
                }
            } else {
                tokens.append(.symbol(symbols[letter] ?? letter))
                index += 1
            }
        }
        return tokens
    }

    private static func isValue(_ token: Token?) -> Bool {
        switch token {
        case .number: true
        case .symbol(let symbol): symbol == ")"
        default: false
        }
    }

    private static func afterTimes(_ letters: [Character], _ index: Int) -> Int? {
        var next = index + 1
        while next < letters.count, letters[next].isWhitespace { next += 1 }
        guard next < letters.count, letters[next].isASCII, letters[next].isNumber || "(.".contains(letters[next]) else { return nil }
        return index + 1
    }

    // MARK: - Working out

    /// A percentage counts as a share of what stands before it: `200 + 10%` is 220.
    private struct Operand {
        var value: Double
        var isPercent = false
    }

    private struct Sum {
        let tokens: ArraySlice<Token>
        let variables: Variables
        var index: Int
        var depth = 0

        init(_ tokens: ArraySlice<Token>, _ variables: Variables) { (self.tokens, self.variables, index) = (tokens, variables, tokens.startIndex) }

        mutating func result() -> Double? {
            guard let sum = sum(), index == tokens.endIndex, sum.value.isFinite else { return nil }
            return sum.value
        }

        private var current: Token? { index < tokens.endIndex ? tokens[index] : nil }

        private mutating func take(_ symbols: String) -> Character? {
            guard case .symbol(let symbol) = current, symbols.contains(symbol) else { return nil }
            index += 1
            return symbol
        }

        private mutating func group() -> Operand? {
            guard take("(") != nil, let operand = sum(), take(")") != nil else { return nil }
            return operand
        }

        private mutating func value() -> Operand? {
            switch current {
            case nil: return nil
            case .symbol: return group()
            case .number(let number, _):
                index += 1
                return Operand(value: number)
            case .name(let name):
                index += 1
                if let apply = functions[name.lowercased()], current == .symbol("(") { return group().map { Operand(value: apply($0.value)) } }
                return (variables[name] ?? constants[name.lowercased()]).map { Operand(value: $0) }
            }
        }

        private mutating func power() -> Operand? {
            guard let base = value() else { return nil }
            guard take("^") != nil else { return base }
            return signed().map { Operand(value: pow(base.value, $0.value)) }
        }

        private mutating func signed() -> Operand? {
            depth += 1
            defer { depth -= 1 }
            guard depth <= 60 else { return nil }
            let sign = take("+-")
            guard var operand = sign == nil ? power() : signed() else { return nil }
            if sign == "-" { operand.value.negate() }
            return take("%") == nil ? operand : Operand(value: operand.value / 100, isPercent: true)
        }

        private mutating func product() -> Operand? {
            guard var result = signed() else { return nil }
            while let symbol = take("*/") {
                guard let next = signed() else { return nil }
                result = Operand(value: symbol == "*" ? result.value * next.value : result.value / next.value)
            }
            return result
        }

        private mutating func sum() -> Operand? {
            guard var result = product() else { return nil }
            while let symbol = take("+-") {
                guard let next = product() else { return nil }
                let amount = next.isPercent && !result.isPercent ? result.value * next.value : next.value
                result = Operand(value: symbol == "+" ? result.value + amount : result.value - amount, isPercent: result.isPercent && next.isPercent)
            }
            return result
        }
    }

    /// Works out a value that is given to a name, such as `18,000` or `price * 2`.
    public static func evaluate(_ text: String, _ variables: Variables = [:]) -> Double? {
        var sum = Sum(tokens(text)[...], variables)
        return sum.result()
    }

    /// Works out what stands at the end of a text. Words may stand before it.
    private static func end(of text: String, _ variables: Variables, _ isWanted: (ArraySlice<Token>) -> Bool) -> Result? {
        let tokens = tokens(text)
        for index in tokens.indices {
            let rest = tokens[index...]
            if index > 0, tokens[index - 1].isOperator || rest.first?.isOperator == true && rest.first != .symbol("(") { continue }
            guard isWanted(rest) else { continue }
            var sum = Sum(rest, variables)
            if let value = sum.result() { return Result(value: value, isGrouped: isGrouped(rest)) }
        }
        return nil
    }

    /// In a sum without commas a year or a number of a room stays as it is written.
    private static func isGrouped(_ tokens: ArraySlice<Token>) -> Bool {
        let numbers = tokens.compactMap { token -> (Double, Bool)? in if case .number(let value, let isGrouped) = token { (value, isGrouped) } else { nil } }
        return numbers.contains { $0.1 } || !numbers.contains { $0.0 >= 1000 }
    }

    /// Works out the sum at the end of a text, as in `Total 3 + 4`. A number alone is no sum. A name is one, because it stands for a number.
    static func sum(at text: String, _ variables: Variables) -> Result? {
        end(of: text, variables) { tokens in
            if tokens.count > 1 { return true }
            if case .name = tokens.first { return true }
            return false
        }
    }

    /// Works out a sum or takes the number at the end of a text, as in `lunch 12.50`.
    static func amount(at text: String, _ variables: Variables) -> Double? { end(of: text, variables) { _ in true }?.value }

    // MARK: - Writing

    static func format(_ value: Double, isGrouped: Bool = true, fraction: ClosedRange<Int>? = nil, significant: Int = 12) -> String {
        let locale = Locale(identifier: "en_US")
        let style = FloatingPointFormatStyle<Double>(locale: locale).grouping(isGrouped ? .automatic : .never)
        let text = fraction.map { value.formatted(style.precision(.fractionLength($0))) } ?? value.formatted(style.precision(.significantDigits(1...significant)))
        return text == "-0" ? "0" : text
    }

    /// Writes a result without the noise of binary fractions.
    static func format(_ result: Result) -> String { format(result.value, isGrouped: result.isGrouped) }
}
