import Foundation

/// Reads values however they are written.
public enum WrittenValue {
    private static let checkedWords: Set<String> = ["true", "1", "yes", "v", "x", "o", "예", "はい"]

    /// Reads a number, as in `₩12,000` or `45%`.
    public static func number(_ text: String) -> Double? {
        let digits = text.filter { !$0.isWhitespace && !",₩$€¥£%".contains($0) }
        guard let number = Double(digits), number.isFinite else { return nil }
        return text.contains("%") ? number / 100 : number
    }

    /// Reads a day as `2027-02-03`, `2027.2.3` or `2027년 2월 3일`.
    public static func day(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = text.wholeMatch(of: /(\d{4})[-.\/년]\s*(\d{1,2})[-.\/월]\s*(\d{1,2})[일.]?/) else { return nil }
        let day = "\(match.1)-\(Day.pad(Int(match.2) ?? 0, 2))-\(Day.pad(Int(match.3) ?? 0, 2))"
        return Day.isDay(day) ? day : nil
    }

    public enum Result: Equatable, Sendable {
        /// The text says nothing for the property, and the cell stays as it is.
        case unknown
        /// `nil` empties the cell.
        case value(RowValue?)
    }

    /// Reads pasted text as the type of a property.
    public static func read(_ written: String, as property: MemoProperty) -> Result {
        let text = written.trimmingCharacters(in: .whitespacesAndNewlines)
        func orNothing(_ value: RowValue?) -> Result { value.map { .value($0) } ?? (text.isEmpty ? .value(nil) : .unknown) }
        func words(_ make: (String) -> RowValue) -> Result { .value(text.isEmpty ? nil : make(text)) }
        switch property.type {
        case .text: return words(RowValue.text)
        case .url: return words(RowValue.url)
        case .email: return words(RowValue.email)
        case .phone: return words(RowValue.phone)
        case .checkbox: return .value(checkedWords.contains(text.lowercased()) ? .checkbox(true) : nil)
        case .number: return orNothing(number(text).map(RowValue.number))
        case .date: return orNothing((day(text) ?? Moment.read(text).map(Moment.write)).map { .date(MemoDate(from: $0)) })
        case .select, .multiSelect, .status:
            let names = property.type == .multiSelect ? text.split(separator: ",").map(String.init) : [text]
            let options = property.options
            let ids = names.compactMap { name in
                let name = name.trimmingCharacters(in: .whitespaces).lowercased()
                return options.first { $0.name.lowercased() == name }?.id
            }
            return orNothing(property.value(ofOptions: ids))
        default: return .unknown
        }
    }
}
