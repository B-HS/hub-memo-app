import Foundation

/// Words that stand for a condition. The user can take one back, and then they are words again.
public struct SearchPhrase: Hashable, Sendable {
    public var text: String
    public var condition: MemoCondition
}

/// What was typed, as words and conditions.
public struct ParsedSearch: Hashable, Sendable {
    public var words: String
    public var phrases: [SearchPhrase]

    /// `keptTexts` are phrases that stay words.
    public init(_ text: String, today: String, keptTexts: Set<String> = []) {
        var (words, phrases) = (text, [SearchPhrase]())
        for rule in SearchRule.all {
            let found = rule.matches(in: words).compactMap { match -> SearchPhrase? in
                guard !keptTexts.contains(match.text), let condition = rule.read(match, today) else { return nil }
                return SearchPhrase(text: match.text, condition: condition)
            }
            for phrase in found {
                if let range = words.range(of: phrase.text) { words.replaceSubrange(range, with: " ") }
            }
            phrases += found
        }
        self.words = words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        self.phrases = phrases
    }
}

private struct SearchMatch {
    var text: String
    /// By the name without the number at its end, which tells apart those of the same name.
    var groups: [String: String]

    var field: MemoCondition.DateField { groups["created"] == nil ? .editedAt : .createdAt }
}

private struct SearchRule: Sendable {
    let expression: NSRegularExpression
    let names: [String]
    let read: @Sendable (SearchMatch, String) -> MemoCondition?

    init(_ pattern: String, _ read: @escaping @Sendable (SearchMatch, String) -> MemoCondition?) {
        expression = try! NSRegularExpression(pattern: "(?<=^|\\s)(?:\(pattern))(?=\\s|$)", options: [.caseInsensitive, .useUnicodeWordBoundaries])
        names = pattern.matches(of: /\(\?<([a-z]+[0-9]?)>/).map { String($0.output.1) }
        self.read = read
    }

    init(_ pattern: String, _ condition: MemoCondition) { self.init(pattern) { _, _ in condition } }
    init(_ pattern: String, within span: DateSpan) { self.init(pattern) { match, _ in .within(match.field, span) } }
    init(_ pattern: String, on days: Int) { self.init(pattern) { match, today in .on(match.field, Day.adding(days, to: today)) } }

    func matches(in text: String) -> [SearchMatch] {
        expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { result in
            var groups: [String: String] = [:]
            for name in names {
                guard let range = Range(result.range(withName: name), in: text) else { continue }
                groups[name.trimmingCharacters(in: .decimalDigits)] = String(text[range])
            }
            return SearchMatch(text: Range(result.range, in: text).map { String(text[$0]) } ?? "", groups: groups)
        }
    }

    private static let edited = "고친|수정한|바꾼|edited|changed|modified|編集した|変更した"
    private static let created = "만든|쓴|작성한|created|written|made|作った|書いた|作成した"
    private static let maxDays = 3650

    private static func verb(_ number: String = "") -> String { "(?:(?<edited\(number)>\(edited))|(?<created\(number)>\(created)))" }

    /// The languages of the app together, whatever the screen is shown in. `today` and `yesterday` need a verb, because memos are often about
    /// them.
    static let all: [SearchRule] = [
        SearchRule(
            "(?:(?:최근|지난)\\s?(?<count>\\d{1,4})일(?:\\s?(?:동안|안에))?|(?<count1>\\d{1,4})일\\s?(?:안에|이내에?)|(?:last|past)\\s(?<count2>\\d{1,4})\\sdays|過去(?<count3>\\d{1,4})日(?:間に?)?)(?:\\s?\(verb()))?"
        ) { match, _ in
            guard let count = match.groups["count"].flatMap(Int.init), (1...maxDays).contains(count) else { return nil }
            return .within(match.field, .last(count, .day))
        },
        SearchRule("(?:오늘\\s?\(verb())|\(verb("1"))\\stoday|今日\(verb("2")))", on: 0),
        SearchRule("(?:어제\\s?\(verb())|\(verb("1"))\\syesterday|昨日\(verb("2")))", on: -1),
        SearchRule("(?:이번\\s?주에?|this\\sweek|今週)(?:\\s?\(verb()))?", within: .this(.week)),
        SearchRule("(?:지난\\s?주에?|last\\sweek|先週)(?:\\s?\(verb()))?", within: .last(7, .day)),
        SearchRule("(?:이번\\s?달에?|this\\smonth|今月)(?:\\s?\(verb()))?", within: .this(.month)),
        SearchRule("(?:지난\\s?달에?|last\\smonth|先月)(?:\\s?\(verb()))?", within: .last(1, .month)),
        SearchRule("(?:사진|그림|이미지)이?가?\\s?있는|with\\s(?:photos?|images?|pictures?)|(?:写真|画像)の?(?:ある|付き)", .attachment([.image])),
        SearchRule("pdf가?\\s?있는|with\\spdfs?|pdfの?(?:ある|付き)", .attachment([.pdf])),
        SearchRule("(?:파일|첨부)이?가?\\s?있는|with\\s(?:files?|attachments?)|(?:ファイル|添付)の?(?:ある|付き)", .hasAttachment),
        SearchRule("체크\\s?안\\s?한|unchecked|未チェック", .checklist(.unchecked)),
        SearchRule("(?:모두|다)\\s?체크한|all\\schecked|全てチェック済み", .checklist(.checked)),
        SearchRule("체크리스트가?\\s?있는|with\\s(?:a\\s)?checklists?|チェックリストの?ある", .checklist(.any)),
        SearchRule("고정한|pinned|固定した", .pinned(true)),
        SearchRule("즐겨찾기한|즐겨찾기에\\s?넣은|favorited?|お気に入りの?", .favorite(true)),
        SearchRule("#(?<tag>\\S+)") { match, _ in
            guard let name = match.groups["tag"], TagName.isValid(name) else { return nil }
            return .tag(.all, [name])
        },
    ]
}

extension PageMap {
    /// Finds memos on this device by their title, their first words and their tags, those with a fitting title first. The hub also looks
    /// through the text.
    public func search(_ words: String, _ conditions: [MemoCondition], in calendar: MemoCalendar, name: (MemoPage) -> String) -> [MemoPage] {
        let terms = words.lowercased().split(separator: " ")
        var (byTitle, byText) = ([MemoPage](), [MemoPage]())
        for page in list(.all) + rows where conditions.allSatisfy({ $0.fits(page, in: calendar) == true }) {
            let title = name(page).lowercased()
            if terms.allSatisfy({ title.contains($0) }) {
                byTitle.append(page)
            } else {
                let text = ([title, page.snippet ?? ""] + page.tags).joined(separator: " ").lowercased()
                if terms.allSatisfy({ text.contains($0) }) { byText.append(page) }
            }
        }
        func isNewer(_ left: MemoPage, _ right: MemoPage) -> Bool { right.updatedAt.precedes(left.updatedAt) }
        return byTitle.sorted(by: isNewer) + byText.sorted(by: isNewer)
    }

    /// Memos by what they are called, for a word at the caret. Without a word the ones that were edited last come first.
    public func called(_ text: String, limit: Int, except ownId: String, name: (MemoPage) -> String) -> [MemoPage] {
        let words = text.lowercased().split(separator: " ")
        let found = values.filter { page in
            guard page.kind == .page, page.isListed, page.id != ownId else { return false }
            let name = name(page).lowercased()
            return words.allSatisfy { name.contains($0) }
        }
        return Array(found.sorted { $1.updatedAt.precedes($0.updatedAt) }.prefix(limit))
    }

    private var rows: [MemoPage] { values.filter { $0.kind == .page && $0.sourceId != nil && $0.isListed } }

    /// Folders and databases by their name. Without words there are none.
    public func searchPlaces(_ words: String, name: (MemoPage) -> String) -> [MemoPage] {
        let words = words.lowercased()
        return words.isEmpty ? [] : values.filter { $0.isPlace && $0.isListed && name($0).lowercased().contains(words) }.sorted(by: byPosition)
    }
}
