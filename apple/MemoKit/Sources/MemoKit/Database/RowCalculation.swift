import Foundation

/// What a calculation comes to.
public enum Calculated: Hashable, Sendable {
    public struct GroupShare: Hashable, Sendable {
        public let group: StatusGroup
        public let value: Double
    }

    case count(Double), share(Double), number(Double), days(Double)
    case date(String)
    case groups([GroupShare], isShare: Bool)

    public var single: Double? {
        switch self {
        case .count(let value), .share(let value), .number(let value), .days(let value): value
        default: nil
        }
    }
}

extension CalculationFunction {
    private static let counts: [CalculationFunction] = [
        .count, .countValues, .countUnique, .countEmpty, .countNotEmpty, .percentEmpty, .percentNotEmpty,
    ]
    private static let numbers: [CalculationFunction] = [.sum, .average, .median, .min, .max, .range]
    private static let dates: [CalculationFunction] = [.earliest, .latest, .dateRange]

    /// The calculations that say something about a property.
    public static func list(for type: PropertyType?) -> [CalculationFunction] {
        switch type {
        case .number: counts + numbers
        case .checkbox: [.count, .checked, .unchecked, .percentChecked]
        case .status: counts + [.countPerGroup, .percentPerGroup]
        case .date, .createdTime, .editedTime: counts + dates
        default: counts
        }
    }

    /// Those that come to a number.
    public static func measures(for type: PropertyType?) -> [CalculationFunction] { list(for: type).filter { $0.kind != nil } }

    public enum Kind: Sendable { case number, days, share, count }

    /// What the number of a calculation stands for, or `nil` when it does not come to one single number.
    public var kind: Kind? {
        switch self {
        case .sum, .average, .median, .min, .max, .range: .number
        case .dateRange: .days
        case .earliest, .latest, .countPerGroup, .percentPerGroup: nil
        case .percentEmpty, .percentNotEmpty, .percentChecked: .share
        default: .count
        }
    }

    /// Works out one number for the rows of a view or of a group. `nil` is for nothing to calculate with.
    public func calculate(_ rows: [MemoPage], _ property: MemoProperty) -> Calculated? {
        let values = rows.compactMap { $0.value(of: property) }
        func share(_ part: Int) -> Calculated? { rows.isEmpty ? nil : .share(Double(part) / Double(rows.count)) }
        func count(_ number: Int) -> Calculated { .count(Double(number)) }
        switch self {
        case .sum, .average, .median, .min, .max, .range: return Self.numbers(self, values.compactMap(\.number).sorted())
        case .earliest, .latest, .dateRange: return Self.dates(self, values.compactMap(\.date))
        case .countPerGroup, .percentPerGroup:
            let groups = values.flatMap { property.options(of: $0) }.compactMap(\.group)
            let isShare = self == .percentPerGroup
            let parts = StatusGroup.allCases.compactMap { group -> Calculated.GroupShare? in
                let count = groups.count { $0 == group }
                return count == 0 ? nil : Calculated.GroupShare(group: group, value: isShare ? Double(count) / Double(rows.count) : Double(count))
            }
            return parts.isEmpty ? nil : .groups(parts, isShare: isShare)
        case .countValues: return count(values.reduce(0) { $0 + $1.parts.count })
        case .countUnique: return count(Set(values.flatMap(\.parts)).count)
        case .countEmpty: return count(rows.count - values.count)
        case .countNotEmpty: return count(values.count)
        case .percentEmpty: return share(rows.count - values.count)
        case .percentNotEmpty: return share(values.count)
        case .checked: return count(values.count(where: \.isChecked))
        case .unchecked: return count(rows.count - values.count(where: \.isChecked))
        case .percentChecked: return share(values.count(where: \.isChecked))
        case .count: return count(rows.count)
        }
    }

    private static func numbers(_ function: CalculationFunction, _ numbers: [Double]) -> Calculated? {
        guard let first = numbers.first, let last = numbers.last else { return nil }
        let sum = numbers.reduce(0, +)
        let middle = numbers.count / 2
        let value: Double =
            switch function {
            case .average: sum / Double(numbers.count)
            case .median: numbers.count.isMultiple(of: 2) ? (numbers[middle - 1] + numbers[middle]) / 2 : numbers[middle]
            case .min: first
            case .max: last
            case .range: last - first
            default: sum
            }
        return .number(value)
    }

    private static func dates(_ function: CalculationFunction, _ dates: [MemoDate]) -> Calculated? {
        func isEarlier(_ one: String, _ other: String) -> Bool { RowPeriod.number(one) < RowPeriod.number(other) }
        guard let first = dates.map(\.from).min(by: isEarlier), let last = dates.map({ $0.to ?? $0.from }).max(by: isEarlier) else { return nil }
        if function == .dateRange { return .days(Double(Day.between(MemoDate.day(of: first), MemoDate.day(of: last)))) }
        return .date(function == .earliest ? first : last)
    }
}

extension RowValue {
    /// What a value is made of. An option or a person counts by itself.
    fileprivate var parts: [JSON] {
        switch self {
        case .multiSelect(let ids), .person(let ids), .files(let ids), .relation(let ids): ids.map(JSON.string)
        case .verification(let verification): [.optional(verification.until)]
        default: [json.object?.first?.value ?? .null]
        }
    }
}
