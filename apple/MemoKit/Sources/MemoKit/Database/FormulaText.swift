import Foundation

/// The hub keeps the ids of the properties in a formula, so that new names do no harm. People read the names.
public enum FormulaText {
    /// What a formula can call, by what it is for. The names and meanings are those of Notion.
    public static let functions: [(group: String, names: [String])] = [
        ("logic", ["if", "ifs", "and", "or", "not", "empty", "let", "lets"]),
        (
            "text",
            [
                "length", "substring", "contains", "test", "match", "replace", "replaceAll", "lower", "upper", "trim", "repeat", "padStart", "padEnd", "format",
                "formatNumber", "link", "style", "unstyle", "split", "join",
            ]
        ),
        (
            "number",
            [
                "add", "subtract", "multiply", "divide", "mod", "pow", "min", "max", "sum", "median", "mean", "abs", "round", "ceil", "floor", "sqrt", "cbrt",
                "exp", "ln", "log10", "log2", "sign", "pi", "e", "toNumber",
            ]
        ),
        (
            "date",
            [
                "now", "today", "minute", "hour", "day", "date", "week", "month", "year", "dateAdd", "dateSubtract", "dateBetween", "dateRange", "dateStart",
                "dateEnd", "timestamp", "fromTimestamp", "formatDate", "parseDate",
            ]
        ),
        (
            "list",
            [
                "at", "first", "last", "slice", "concat", "sort", "reverse", "unique", "includes", "find", "findIndex", "filter", "some", "every", "map", "flat",
                "count",
            ]
        ),
        ("row", ["name", "email", "id"]),
    ]

    private static func escape(_ name: String) -> String { name.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") }

    private static func replaceNames(_ expression: String, _ find: (String) -> String?) -> String {
        expression.replacing(/(\bprop\(\s*)"((?:[^"\\]|\\.)*)"/) { match in
            find(String(match.2)).map { "\(match.1)\"\(escape($0))\"" } ?? String(match.0)
        }
    }

    public static func call(_ name: String) -> String { "prop(\"\(escape(name))\")" }

    public static func named(_ expression: String, _ sources: SourceMap) -> String {
        let names = Dictionary(sources.values.flatMap(\.properties).map { ($0.id, $0.name) }) { $1 }
        return replaceNames(expression) { names[$0] }
    }

    /// Keeps a formula from breaking once a property gets another name. For what the hub stores just as it comes.
    public static func identified(_ expression: String, _ source: MemoSource) -> String {
        let ids = Dictionary(source.shownProperties.map { ($0.name.lowercased(), $0.id) }) { $1 }
        return replaceNames(expression) { ids[$0.replacing(/\\(.)/) { $0.1 }.lowercased()] }
    }

    /// What the user is writing right before the caret, which counts UTF-16 units.
    public static func word(before caret: Int, in expression: String) -> String {
        let before = expression.utf16.prefix(caret)
        return String((String(before) ?? "").reversed().prefix { $0.isLetter || $0.isNumber || $0 == "_" }.reversed())
    }

    /// Puts something in the place of the word before the caret, and tells where the caret goes. Inside of a call it goes between the brackets.
    public static func insert(_ inserted: String, into expression: String, at caret: Int, replacesWord: Bool) -> (expression: String, caret: Int) {
        let word = replacesWord ? word(before: caret, in: expression) : ""
        let kept = String(expression.utf16.prefix(caret)) ?? ""
        let head = String(kept.dropLast(word.count))
        let rest = String(expression.utf16.dropFirst(caret)) ?? ""
        let place = inserted.hasSuffix("()") ? inserted.utf16.count - 1 : inserted.utf16.count
        return (head + inserted + rest, head.utf16.count + place)
    }
}
