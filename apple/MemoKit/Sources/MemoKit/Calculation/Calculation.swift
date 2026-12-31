import Foundation
import MemoCore

/// Answers what a line comes to that ends with `=`, and follows the answers that stand in a text.
public enum Calculation {
    /// How much of each currency one euro is.
    public typealias Rates = [String: Double]

    /// A line in which an answer stands behind the `=` of its sum.
    public struct Answer: Equatable, Sendable {
        public var key: String
        public var answer: String
        /// Where in the line the answer stands.
        public var range: Range<Int>
        public var result: String?
    }

    struct Conversion: Equatable {
        var amount: String
        var from: String
        var to: String
    }

    // MARK: - Units

    private static let unit = #"[°$€£¥₩]?\p{L}*(?:/\p{L}+)?[²2]?"#
    /// The same as short as it can be, so that what a language puts behind it is left out.
    private static let shortUnit = #"[°$€£¥₩]?\p{L}*?(?:/\p{L}+?)?[²2]?"#
    private static let afterAmount = [
        #"^(.*[\d)])\s*(\#(unit))\s*(?:in|to|as|->|→|=>|は)\s*(\#(unit))$"#,
        #"^(.*[\d)])\s*(\#(shortUnit))(?:를|을|는|은)\s*(\#(shortUnit))(?:으로|로)?$"#,
        #"^(.*[\d)])\s*(\#(shortUnit))を\s*(\#(shortUnit))(?:に|で)?$"#,
    ].map(expression)
    /// `$20 in krw`, with the sign before the number.
    private static let beforeAmount = expression(
        #"^(.*?)([$€£¥₩])\s*([\d.,]+)\s*(?:(?:in|to|as|->|→|=>)\s*(\#(unit))|(?:를|을|는|은)\s*(\#(shortUnit))(?:으로|로)?|を\s*(\#(shortUnit))(?:に|で)?)$"#)

    private static func expression(_ pattern: String) -> NSRegularExpression {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { preconditionFailure("a wrong pattern: \(pattern)") }
        return expression
    }

    static func groups(_ expression: NSRegularExpression, in text: String) -> [String?]? {
        let whole = NSRange(location: 0, length: text.utf16.count)
        return expression.firstMatch(in: text, range: whole).map { match in
            (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
        }
    }

    private static func isKnown(_ from: String, _ to: String) -> Bool {
        if Currency.find(from) != nil, Currency.find(to) != nil { return true }
        guard let from = Unit.find(from), let to = Unit.find(to) else { return false }
        return from.kind == to.kind
    }

    /// What a line asks to be turned into another unit, such as `3 + 4 km in miles` or `20달러를 원으로`.
    static func conversion(_ text: String) -> Conversion? {
        if let found = groups(beforeAmount, in: text), let sign = found[2], let amount = found[3],
            let target = found[4...].compactMap(\.self).first(where: { !$0.isEmpty }), isKnown(sign, target)
        {
            return Conversion(amount: amount, from: sign, to: target)
        }
        for pattern in afterAmount {
            if let found = groups(pattern, in: text), let amount = found[1], let from = found[2], let to = found[3], !from.isEmpty, !to.isEmpty, isKnown(from, to) {
                return Conversion(amount: amount, from: from, to: to)
            }
        }
        return nil
    }

    // MARK: - Answers

    /// Whether the answer has to wait for the exchange rates.
    public static func needsRates(_ text: String) -> Bool { conversion(text).flatMap { Currency.find($0.from) } != nil }

    /// Korean and Japanese units stand right behind the number.
    private static func isJoined(_ name: String) -> Bool {
        name.unicodeScalars.first.map { letter in [0x30a0...0x30ff, 0x3400...0x9fff, 0xac00...0xd7af].contains { $0.contains(Int(letter.value)) } } ?? false
    }

    private static func join(_ amount: String, _ name: String) -> String { isJoined(name) ? "\(amount)\(name)" : "\(amount) \(name)" }

    private static func money(_ value: Double, _ currency: String, _ name: String) -> String {
        let digits = ["KRW", "JPY", "VND", "IDR", "HUF", "ISK"].contains(currency) ? 0 : 2
        let amount = Evaluation.format(value, fraction: digits...digits)
        if ["$", "€", "£", "¥", "₩"].contains(name) { return "\(name)\(amount)" }
        return join(amount, name.count == currency.count && !isJoined(name) ? currency : name)
    }

    /// What a sum or a change of units comes to, as it is written down.
    public static func compute(_ text: String, _ variables: Evaluation.Variables = [:], _ rates: Rates? = nil) -> String? {
        guard let found = conversion(text) else { return Evaluation.sum(at: text, variables).map(Evaluation.format) }
        guard let value = Evaluation.amount(at: found.amount, variables) else { return nil }
        if let currency = Currency.find(found.from), let target = Currency.find(found.to) {
            guard let rate = rates?[currency], let targetRate = rates?[target] else { return nil }
            return money(value / rate * targetRate, target, found.to)
        }
        guard let unit = Unit.find(found.from), let target = Unit.find(found.to), let converted = Unit.convert(value, from: unit, to: target) else { return nil }
        return join(Evaluation.format(converted, significant: 6), isJoined(found.to) ? found.to : target.label)
    }

    private static let namedValue = expression(#"^\s*(\p{L}[\p{L}\p{N}_]*)\s*=\s*(.+?)\s*$"#)
    private static let answered = expression(#"^(.*[^\s=<>!:]\s*=\s*)([^=]*\d[^=]*?)\s*$"#)
    private static let asked = expression(#"^(.*[^\s=<>!:])\s*=\s*$"#)

    /// Notes a value that gets a name. Returns whether the line gives one.
    private static func assign(_ line: String, to variables: inout Evaluation.Variables) -> Bool {
        guard let found = groups(namedValue, in: line), let name = found[1], let text = found[2] else { return false }
        if let value = Evaluation.evaluate(text, variables) { variables[name] = value }
        return true
    }

    /// The sum of a line that ends with `=`.
    public static func sum(_ line: String) -> String? { groups(asked, in: line)?[1] }

    /// The names that got a number in the lines. A later line wins.
    public static func variables(in lines: some Sequence<BodyLine>) -> Evaluation.Variables {
        var variables: Evaluation.Variables = [:]
        for line in lines where !line.isObject && !line.isCode && line.shown.contains("=") { _ = assign(line.shown, to: &variables) }
        return variables
    }

    /// The lines with an answer, and what each of them comes to by now.
    public static func answers(in lines: some Sequence<BodyLine>, _ rates: Rates?) -> [Answer] {
        var variables: Evaluation.Variables = [:]
        return lines.compactMap { line in
            guard !line.isObject, !line.isCode, line.shown.contains("="), !assign(line.shown, to: &variables), let found = groups(answered, in: line.shown),
                let sum = found[1], let answer = found[2], !answer.isEmpty
            else { return nil }
            let words = sum.trimmingCharacters(in: .whitespaces).dropLast().trimmingCharacters(in: .whitespaces)
            return Answer(
                key: line.key, answer: answer, range: sum.utf16.count..<sum.utf16.count + answer.utf16.count, result: compute(words, variables, rates))
        }
    }

    // MARK: - Numbers that are dragged

    /// How far one step of a drag goes: `18,000` goes by thousands, `12` by one and `0.25` by hundredths.
    public struct Step: Equatable, Sendable {
        var step: Double
        var decimals: Int

        public init(_ text: String) {
            let digits = text.filter { $0 != "," }
            decimals = digits.split(separator: ".").dropFirst().first?.count ?? 0
            let zeros = digits.reversed().prefix { $0 == "0" }.count
            step = decimals > 0 ? pow(10, Double(-decimals)) : Double(digits) != 0 && zeros >= 2 ? pow(10, Double(zeros)) : 1
        }

        /// It does not go below zero, because a minus would belong to the sum.
        public func moved(_ text: String, by steps: Int) -> String {
            let value = max(0, (Double(text.filter { $0 != "," }) ?? 0) + Double(steps) * step)
            return Evaluation.format(value, isGrouped: text.contains(","), fraction: decimals...decimals)
        }
    }

    private static let number = expression(#"(?<![\p{L}\p{N}_.,])(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?(?![\p{N}_])"#)
    /// A line that is worked out: a value with a name, or a sum with its answer.
    private static let calculated = expression(#"[^\s=<>!:]\s*=\s*\S"#)

    /// The number at a place of a line. The answer of a sum is none, because it follows the others.
    public static func number(in line: String, at place: Int) -> (text: String, range: Range<Int>)? {
        guard line.contains("="), groups(calculated, in: line) != nil else { return nil }
        let letters = line as NSString
        let isNamed = groups(namedValue, in: line) != nil
        let end = isNamed ? letters.length : letters.range(of: "=", options: .backwards).location
        return number.matches(in: line, range: NSRange(location: 0, length: letters.length)).lazy.map(\.range)
            .first { $0.location <= place && place <= $0.upperBound && $0.location < end }
            .map { (letters.substring(with: $0), $0.location..<$0.upperBound) }
    }
}
