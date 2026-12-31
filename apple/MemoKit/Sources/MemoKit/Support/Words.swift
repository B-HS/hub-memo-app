import Foundation
import Observation

public enum Language: String, CaseIterable, Sendable, Codable {
    case ko, ja, en

    /// The first language of the user that the app has.
    public static var preferred: Language {
        Locale.preferredLanguages.lazy.compactMap { Language(rawValue: String($0.prefix(2))) }.first ?? .en
    }

    public var name: String {
        switch self {
        case .ko: "한국어"
        case .ja: "日本語"
        case .en: "English"
        }
    }

    public var locale: Locale { Locale(identifier: rawValue) }
}

/// What goes into a text of the app.
public enum WordValue: Sendable, ExpressibleByStringLiteral, ExpressibleByIntegerLiteral {
    case text(String)
    case number(Double)

    public init(stringLiteral value: String) { self = .text(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public static func count(_ value: Int) -> WordValue { .number(Double(value)) }
}

/// The texts of the web app in one language. The files are the same as those of the web.
public struct Words: Sendable {
    public let language: Language
    private let texts: [String: String]

    public init(_ language: Language) {
        self.language = language
        texts = Self.all[language] ?? [:]
    }

    private static let all: [Language: [String: String]] = Dictionary(
        uniqueKeysWithValues: Language.allCases.map { ($0, load($0)) }
    )

    private static func read(_ name: String) -> JSON {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { return .null }
        return (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
    }

    /// The texts of the web app, and below `app` those that only the app needs.
    private static func load(_ language: Language) -> [String: String] {
        let root = read(language.rawValue)
        var texts: [String: String] = [:]
        func collect(_ value: JSON, _ path: String) {
            switch value {
            case .string(let text): texts[path] = text
            case .object(let values): for (name, value) in values { collect(value, path.isEmpty ? name : "\(path).\(name)") }
            default: break
            }
        }
        collect(root["memo"], "")
        collect(root["ui"], "ui")
        collect(root["articlePicker"], "articlePicker")
        collect(read("app-\(language.rawValue)"), "app")
        return texts
    }

    /// The text of a name, as `t` finds it on the web. Without one the name itself shows what is missing.
    public func callAsFunction(_ key: String, _ values: [String: WordValue] = [:]) -> String {
        guard let text = texts[key] else { return key }
        guard text.contains("{") || text.contains("'") else { return text }
        var reader = MessageReader(text: Array(text), values: values, language: language)
        return reader.read()
    }

    public func has(_ key: String) -> Bool { texts[key] != nil }

    /// The names below a path, in no order.
    public var keys: some Collection<String> { texts.keys }
}

/// Reads the part of the message format of ICU that the texts use: values, numbers, plurals and choices.
private struct MessageReader {
    let text: [Character]
    let values: [String: WordValue]
    let language: Language
    var place = 0
    var counts: [Double] = []

    mutating func read(isInside: Bool = false) -> String {
        var result = ""
        while place < text.count {
            let letter = text[place]
            switch letter {
            case "}" where isInside:
                return result
            case "{":
                place += 1
                result += readValue()
            case "#" where !counts.isEmpty:
                result += write(counts[counts.count - 1])
                place += 1
            case "'":
                readQuoted(into: &result, isInside: isInside)
            default:
                result.append(letter)
                place += 1
            }
        }
        return result
    }

    private mutating func readQuoted(into result: inout String, isInside: Bool) {
        place += 1
        guard place < text.count else { return result.append("'") }
        if text[place] == "'" {
            place += 1
            return result.append("'")
        }
        guard "{}#".contains(text[place]) else { return result.append("'") }
        while place < text.count, text[place] != "'" {
            result.append(text[place])
            place += 1
        }
        place += 1
    }

    private mutating func readName() -> String {
        skipSpace()
        var name = ""
        while place < text.count, !",{} \n".contains(text[place]) {
            name.append(text[place])
            place += 1
        }
        skipSpace()
        return name
    }

    private mutating func skipSpace() {
        while place < text.count, text[place].isWhitespace { place += 1 }
    }

    private mutating func readValue() -> String {
        let name = readName()
        guard place < text.count, text[place] == "," else {
            place += 1
            return write(values[name])
        }
        place += 1
        let kind = readName()
        guard place < text.count, text[place] == "," else {
            place += 1
            return write(values[name])
        }
        place += 1

        var choices: [(name: String, start: Int)] = []
        skipSpace()
        while place < text.count, text[place] != "}" {
            let choice = readName()
            place += 1
            choices.append((choice, place))
            counts.append(0)
            _ = read(isInside: true)
            counts.removeLast()
            place += 1
            skipSpace()
        }
        place += 1
        let end = place
        defer { place = end }

        let wanted = listWanted(kind: kind, value: values[name])
        guard let chosen = wanted.lazy.compactMap({ name in choices.first { $0.name == name } }).first else { return "" }
        place = chosen.start
        if kind == "plural", case .number(let count) = values[name] {
            counts.append(count)
            defer { counts.removeLast() }
            return read(isInside: true)
        }
        return read(isInside: true)
    }

    private func listWanted(kind: String, value: WordValue?) -> [String] {
        switch value {
        case .number(let count) where kind == "plural":
            ["=\(write(count))", language == .en && count == 1 ? "one" : "other", "other"]
        case .text(let text): [text, "other"]
        case .number(let number): [write(number), "other"]
        case nil: ["other"]
        }
    }

    private func write(_ value: WordValue?) -> String {
        switch value {
        case .text(let text): text
        case .number(let number): write(number)
        case nil: ""
        }
    }

    private func write(_ number: Double) -> String {
        guard let whole = Int(exactly: number) else { return String(number) }
        let digits = Array(String(abs(whole)))
        let grouped = digits.enumerated().map { index, digit in
            index > 0 && (digits.count - index) % 3 == 0 ? ",\(digit)" : String(digit)
        }
        return (whole < 0 ? "-" : "") + grouped.joined()
    }
}
