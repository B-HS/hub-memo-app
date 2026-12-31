/// Places among neighbors, in the notation of `fractional-indexing` that the hub counts in as well. They sort by their bytes.
public enum Position {
    static let first = "a0"
    private static let digits = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    private static let middle: Character = "V"

    private static func value(_ digit: Character) -> Int { digits.firstIndex(of: digit) ?? 0 }

    private static func shift(_ letter: Character, by step: Int) -> Character {
        Character(UnicodeScalar(UInt8(Int(letter.asciiValue ?? 0) + step)))
    }

    private static func integerLength(_ head: Character) -> Int {
        let value = Int(head.asciiValue ?? 0)
        return (head >= "a" ? value - 97 : 90 - value) + 2
    }

    private static func split(_ position: String) -> (integer: String, fraction: String) {
        let length = position.first.map(integerLength) ?? 0
        return (String(position.prefix(length)), String(position.dropFirst(length)))
    }

    private static func next(_ integer: String) -> String? {
        guard let head = integer.first else { return nil }
        var rest = Array(integer.dropFirst())
        for index in rest.indices.reversed() {
            if rest[index] != digits[digits.count - 1] {
                rest[index] = digits[value(rest[index]) + 1]
                return String(head) + String(rest)
            }
            rest[index] = digits[0]
        }
        if head == "z" { return nil }
        if head == "Z" { return first }
        let shifted = String(shift(head, by: 1))
        return head < "Z" ? shifted + String(rest.dropFirst()) : shifted + String(rest) + String(digits[0])
    }

    private static func former(_ integer: String) -> String? {
        guard let head = integer.first else { return nil }
        var rest = Array(integer.dropFirst())
        for index in rest.indices.reversed() {
            if rest[index] != digits[0] {
                rest[index] = digits[value(rest[index]) - 1]
                return String(head) + String(rest)
            }
            rest[index] = digits[digits.count - 1]
        }
        if head == "a" { return "Zz" }
        if head == "A" { return nil }
        let shifted = String(shift(head, by: -1))
        return head > "Z" ? shifted + String(rest.dropFirst()) : shifted + String(rest) + "z"
    }

    public static func after(_ last: String?) -> String {
        guard let last else { return first }
        return next(split(last).integer) ?? last + String(middle)
    }

    private static func between(_ after: Substring, _ before: Substring?) -> String {
        if let before {
            let left = Array(after)
            let count = Array(before).enumerated().first { ($0.offset < left.count ? left[$0.offset] : digits[0]) != $0.element }?.offset ?? -1
            if count > 0 { return before.prefix(count) + between(after.dropFirst(count), before.dropFirst(count)) }
        }
        let low = after.first.map(value) ?? 0
        let high = before.map { $0.first.map(value) ?? 0 } ?? digits.count
        if high - low > 1 { return String(digits[(low + high + 1) / 2]) }
        if let before, before.count > 1 { return String(before.prefix(1)) }
        return String(digits[low]) + between(after.dropFirst(), nil)
    }

    /// A place between two others, or before the first or after the last one where there is no other.
    public static func between(_ after: String?, _ before: String?) -> String {
        guard let before else { return self.after(after) }
        let (beforeInteger, beforeFraction) = split(before)
        guard let after else {
            let former = beforeFraction.isEmpty ? former(beforeInteger) : beforeInteger
            return former ?? beforeInteger + between("", Substring(beforeFraction))
        }
        let (integer, fraction) = split(after)
        if integer == beforeInteger { return integer + between(Substring(fraction), Substring(beforeFraction)) }
        if let next = next(integer), next.utf8.lexicographicallyPrecedes(before.utf8) { return next }
        return integer + between(Substring(fraction), nil)
    }
}

extension String {
    /// Compares like the hub and the web, which do not look at the language.
    func precedes(_ other: String) -> Bool { utf8.lexicographicallyPrecedes(other.utf8) }
}
