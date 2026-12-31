import MemoKit
import SwiftUI

/// Writes what rows have as text, in the way that their property says.
struct ValueText {
    private static let between = " \u{2013} "
    private static let relativeDays = 7
    private static let currencies = ["won": "KRW", "dollar": "USD", "euro": "EUR", "yen": "JPY", "yuan": "CNY", "pound": "GBP"]

    let words: Words
    let pages: PageMap
    let sources: SourceMap
    let userId: String
    /// Everybody who sees the database, where the user is not alone with it.
    var people: [MemoPerson] = []

    private var locale: Locale { words.language.locale }
    private var today: String { Day.today }

    // MARK: - Parts

    func number(_ number: Double, _ format: JSON) -> String {
        let decimals = format["decimals"].int
        let digits = decimals.map { $0...$0 } ?? 0...10
        let unit = format["unit"].string ?? "plain"
        switch unit {
        case "with_commas": return number.formatted(.number.precision(.fractionLength(digits)).locale(locale))
        case "percent": return number.formatted(.percent.precision(.fractionLength(digits)).locale(locale))
        case _ where Self.currencies[unit] != nil:
            let places = decimals.map { $0...$0 } ?? 0...2
            return number.formatted(.currency(code: Self.currencies[unit] ?? "").presentation(.narrow).precision(.fractionLength(places)).locale(locale))
        default: return number.formatted(.number.grouping(.never).precision(.fractionLength(digits)).locale(locale))
        }
    }

    func share(_ share: Double) -> String { share.formatted(.percent.precision(.fractionLength(0...1)).locale(locale)) }

    private func day(_ day: String, _ format: JSON) -> String {
        let noon = Day.noon(day)
        let parts = day.split(separator: "-").map(String.init)
        switch format["day"].string {
        case "full": return noon.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: locale))
        case "short": return noon.formatted(.dateTime.month(.abbreviated).day().locale(locale))
        case "month_day_year" where parts.count == 3: return "\(parts[1])/\(parts[2])/\(parts[0])"
        case "day_month_year" where parts.count == 3: return "\(parts[2])/\(parts[1])/\(parts[0])"
        case "relative":
            let distance = Day.between(today, day)
            guard abs(distance) <= Self.relativeDays else { return Moment.brief(day: day) }
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.dateTimeStyle = .named
            return formatter.localizedString(from: DateComponents(day: distance))
        default: return Moment.brief(day: day)
        }
    }

    private func moment(_ moment: String, _ format: JSON) -> String {
        if Day.isDay(moment) { return day(moment, format) }
        let shown = day(MemoDate.day(of: moment), format)
        if format["time"].string == "hidden" { return shown }
        let time = MemoDate.time(of: moment)
        guard format["time"].string == "twelve_hours", let date = Moment.read(moment) else { return "\(shown) \(time)" }
        return "\(shown) \(date.formatted(.dateTime.hour(.twoDigits(amPM: .abbreviated)).minute(.twoDigits).locale(locale)))"
    }

    func date(from: String, to: String? = nil, _ format: JSON = nil) -> String {
        [from, to].compactMap { $0 }.map { moment($0, format) }.joined(separator: Self.between)
    }

    func page(_ id: String) -> String { pages[id].map(words.name(of:)) ?? words("database.unknownRow") }
    func person(_ id: String) -> String {
        if id == MemoPage.me || id == userId { return words("database.me") }
        return people.first { $0.id == id }?.name ?? words("database.somebody")
    }

    /// The user, everybody else who sees the database, and those who have been chosen before.
    func people(with chosen: [String]) -> [String] {
        ([userId] + people.map(\.id) + chosen).reduce(into: []) { if !$1.isEmpty, !$0.contains($1) { $0.append($1) } }
    }
    func group(_ group: StatusGroup) -> String { words("database.statusGroup.\(group.rawValue)") }
    func checked(_ isChecked: Bool) -> String { words(isChecked ? "database.checked" : "database.unchecked") }

    func made(_ made: MadeValue, _ config: JSON) -> String {
        switch made {
        case .list(let parts): parts.map { self.made($0, config) }.joined(separator: ", ")
        case .text(let text): text
        case .number(let number): self.number(number, config["number"])
        case .checkbox(let isChecked): checked(isChecked)
        case .date(let date): self.date(from: date.from, to: date.to, config["date"])
        case .person(let id): person(id)
        case .page(let id): page(id)
        }
    }

    // MARK: - Values

    func value(_ value: RowValue?, of property: MemoProperty) -> String {
        guard let value else { return "" }
        switch value {
        case .number(let number) where property.type == .uniqueId:
            return property.config["prefix"].string.map { "\($0)-\(number.formatted(.number.grouping(.never)))" } ?? number.formatted(.number.grouping(.never))
        case .number(let number): return self.number(number, property.config["number"])
        case .checkbox(let isChecked): return checked(isChecked)
        case .date(let date): return self.date(from: date.from, to: date.to, property.config["date"])
        case .person(let ids): return ids.map(person).joined(separator: ", ")
        case .verification(let verification):
            guard let until = verification.until else { return words("database.verified") }
            return words(
                verification.isOver(on: today) ? "database.verifiedOver" : "database.verifiedUntil", ["day": .text(moment(until, property.config["date"]))])
        case .files(let ids): return words("database.fileCount", ["count": .count(ids.count)])
        case .relation(let ids): return ids.map(page).joined(separator: ", ")
        case .rollup(let value), .formula(let value): return made(value, property.config)
        default:
            let options = property.options(of: value)
            return options.isEmpty ? value.text : options.map(\.name).joined(separator: ", ")
        }
    }

    func cell(_ page: MemoPage, _ property: MemoProperty) -> String { value(page.value(of: property), of: property) }

    // MARK: - Groups and calculations

    func name(of key: GroupKey, in view: ViewGrouping) -> String {
        let (grouping, property) = (view.grouping, view.property)
        switch key {
        case .nothing: return words("database.groupNothing", ["name": .text(property.name)])
        case .flag(let isChecked): return checked(isChecked)
        case .number(let number):
            let from = self.number(number, property.config["number"])
            return grouping.size.map { "\(from)\(Self.between)\(self.number(number + $0, property.config["number"]))" } ?? from
        case .text(let text):
            if grouping.way == .statusGroup, let group = StatusGroup(rawValue: text) { return self.group(group) }
            if property.hasOptions { return property.options.first { $0.id == text }?.name ?? "" }
            if property.type == .person || property.type == .createdBy || property.type == .editedBy { return person(text) }
            if property.type == .relation { return page(text) }
            guard grouping.way != .letter, Day.isDay(text) else { return text }
            switch grouping.way {
            case .year: return String(text.prefix(4))
            case .month: return Day.noon(text).formatted(.dateTime.year().month(.wide).locale(locale))
            case .week:
                let last = Day.adding(6, to: text)
                return "\(Moment.brief(day: text))\(Self.between)\(Moment.brief(day: last.prefix(4) == text.prefix(4) ? String(last.dropFirst(5)) : last))"
            default: return date(from: text, property.config["date"])
            }
        }
    }

    func name(of function: CalculationFunction) -> String { words("database.calculation.\(function.rawValue)") }

    func calculated(_ calculated: Calculated?, of property: MemoProperty) -> String {
        switch calculated {
        case nil: return words("database.calculationNothing")
        case .count(let count): return count.formatted(.number.locale(locale))
        case .share(let share): return self.share(share)
        case .number(let number):
            // Averages can go on forever. A percentage is kept as a part of one, which has two places more.
            let scale = property.config["number"]["unit"].string == "percent" ? 10_000.0 : 100
            return self.number((number * scale).rounded() / scale, property.config["number"])
        case .days(let days): return words("database.calculationDays", ["count": .count(Int(days))])
        case .date(let date): return self.date(from: date, property.config["date"])
        case .groups(let shares, let isShare):
            return shares.map { "\(group($0.group)) \(isShare ? share($0.value) : $0.value.formatted(.number.grouping(.never)))" }.joined(separator: ", ")
        }
    }

    // MARK: - Names

    func name(of view: MemoView) -> String {
        let name = view.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? words("database.viewType.\(view.type.rawValue)") : name
    }

    /// A source after its database, and after itself too when the database has several.
    func name(of source: MemoSource) -> String {
        let name = pages[source.databaseId].map(words.name(of:)) ?? words("database.nameless")
        return sources.list(of: source.databaseId).count > 1 && !source.title.isEmpty ? "\(name) / \(source.title)" : name
    }

    func name(ofTemplate page: MemoPage) -> String {
        let title = page.title.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? words("database.templateNameless") : title
    }

    func name(of sort: RowSort, _ properties: [MemoProperty]) -> String {
        switch sort.by {
        case .property(let id): properties.first { $0.id == id }?.name ?? words("conditionUnknown")
        case .field(.title): properties.first { $0.type == .title }?.name ?? words("database.propertyType.title")
        case .field(.createdAt): words("database.propertyType.created_time")
        case .field(.editedAt): words("database.propertyType.edited_time")
        }
    }
}

/// Gives a view what it needs to write values.
@propertyWrapper struct Texts: DynamicProperty {
    @Environment(MemoStore.self) private var store
    @Environment(\.people) private var people
    @Environment(\.words) private var words

    var wrappedValue: ValueText { ValueText(words: words, pages: store.pages, sources: store.sources, userId: store.userId, people: people) }
}
