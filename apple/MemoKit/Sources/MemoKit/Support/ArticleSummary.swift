import Foundation

/// The beginning of an article without its headings, code and tables. The article is HTML or Markdown, as its site wrote it.
public enum ArticleSummary {
    private static let maxLength = 200
    /// What is no sentence. A heading says what comes next, and that is not in the summary.
    private static let skipped = Set("head script style noscript template svg pre table figcaption button h1 h2 h3 h4 h5 h6".split(separator: " ").map(String.init))
    private static let inline = Set("a abbr b code del em i ins kbd mark s small span strong sub sup u".split(separator: " ").map(String.init))

    public static func make(_ content: String) -> String? {
        var body = content
        if let start = body.firstMatch(of: /^\s*<!\[CDATA\[/) { body.removeSubrange(start.range) }
        if let end = body.firstMatch(of: /\]\]>\s*$/) { body.removeSubrange(end.range) }
        if !isHTML(body), body.contains("&lt;"), isHTML(HTMLEntities.decode(body)) { body = HTMLEntities.decode(body) }
        let text = isHTML(body) ? readHTML(body) : readMarkdown(body)
        let letters = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if letters.isEmpty { return nil }
        guard letters.unicodeScalars.count > maxLength else { return letters }
        var kept = String(String.UnicodeScalarView(letters.unicodeScalars.prefix(maxLength - 1)))
        while kept.last?.isWhitespace == true { kept.removeLast() }
        return kept + "…"
    }

    private static func isHTML(_ text: String) -> Bool {
        let near = text.prefix(20_000)
        let tags = near.matches(of: /(?i)<\/(?:a|article|b|blockquote|code|div|em|figure|h[1-6]|li|ol|p|pre|section|span|strong|table|ul)\s*>|<(?:br|hr|img)\b[^<>]*>/).count
        let marks = near.matches(of: /(?m)^ {0,3}(?:#{1,6} |[-*+] |\d{1,9}[.)] |> |```)|\*\*[^*\n]+\*\*/).count
        return tags > 0 && tags >= marks
    }

    private static func readHTML(_ html: String) -> String {
        var text = ""
        var skippedNames: [String] = []
        var rest = html[...]
        while let start = rest.firstIndex(of: "<") {
            if skippedNames.isEmpty { text += HTMLEntities.decode(String(rest[..<start])) }
            rest = rest[start...]
            if rest.hasPrefix("<!--") {
                rest = rest.range(of: "-->").map { rest[$0.upperBound...] } ?? ""
                continue
            }
            guard let tag = rest.prefixMatch(of: /<(\/?)([A-Za-z][A-Za-z0-9]*)(?:"[^"]*"|'[^']*'|[^'">])*>/) else {
                if skippedNames.isEmpty { text += "<" }
                rest = rest.dropFirst()
                continue
            }
            let name = tag.2.lowercased()
            if skipped.contains(name) {
                if tag.1.isEmpty { skippedNames.append(name) } else if skippedNames.last == name { skippedNames.removeLast() }
            }
            if !inline.contains(name) { text += " " }
            rest = rest[tag.range.upperBound...]
        }
        return skippedNames.isEmpty ? text + HTMLEntities.decode(String(rest)) : text
    }

    private static func readMarkdown(_ markdown: String) -> String {
        var lines: [Substring] = []
        var isCode = false
        for line in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " }
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                isCode.toggle()
            } else if !isCode, !trimmed.hasPrefix("|"), trimmed.prefixMatch(of: /#{1,6}\s/) == nil, trimmed.wholeMatch(of: /[-*_=\s]{3,}/) == nil {
                let sign = trimmed.prefixMatch(of: /(?:>\s?|[-*+]\s+(?:\[[ xX]\]\s+)?|\d{1,9}[.)]\s+)+/)
                lines.append(sign.map { trimmed[$0.range.upperBound...] } ?? trimmed)
            }
        }
        let text = lines.joined(separator: "\n").replacing(/!\[[^\]\n]*\]\([^)\n]*\)/, with: "").replacing(/\[([^\]\n]*)\]\([^)\n]*\)/) { $0.1 }
            .replacing(/\*\*|__|~~|`/, with: "").replacing(/(^|\s)[*_](\S[^*_\n]*)[*_]/) { "\($0.1)\($0.2)" }
        return HTMLEntities.decode(readHTML(text))
    }
}

/// Letters that HTML writes by a name or a number.
public enum HTMLEntities {
    private static let names: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’",
        "ldquo": "“", "rdquo": "”", "middot": "·", "bull": "•", "copy": "©", "reg": "®", "trade": "™", "laquo": "«", "raquo": "»", "times": "×", "deg": "°",
        "euro": "€", "yen": "¥", "pound": "£", "cent": "¢", "sect": "§", "para": "¶", "larr": "←", "rarr": "→", "uarr": "↑", "darr": "↓",
    ]

    public static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text.replacing(/&(?:#[xX]([0-9A-Fa-f]{1,6})|#([0-9]{1,7})|([A-Za-z]{2,8}));/) { match in
            if let name = match.3 { return names[String(name)] ?? String(match.0) }
            let number = match.1.flatMap { UInt32($0, radix: 16) } ?? match.2.flatMap { UInt32($0) }
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }
}
