import Foundation

/// A note of an Evernote export. The files stay packed until somebody needs them.
struct EvernoteNote: Sendable {
    struct File: Sendable {
        var name: String
        var type: String
        var content: FileContent
    }

    var title = ""
    var tags: [String] = []
    var createdAt: String?
    var updatedAt: String?
    var html = ""
    var files: [File] = []

    static func read(_ xml: String) -> [EvernoteNote] { inside(xml[...], "note").map(EvernoteNote.init) }

    private init(_ note: Substring) {
        let resources = Self.inside(note, "resource")
        let facts = note.range(of: "<resource>").map { note[..<$0.lowerBound] } ?? note
        // What stands behind the files, in case a program writes it there.
        let rest = note.range(of: "</resource>", options: .backwards).map { note[$0.upperBound...] } ?? ""
        func read(_ tag: String) -> [String] { Self.values(facts, tag) + Self.values(rest, tag) }
        title = read("title").first ?? ""
        tags = read("tag")
        createdAt = read("created").first.flatMap(Self.time)
        updatedAt = read("updated").first.flatMap(Self.time)
        html = read("content").first ?? ""
        files = resources.enumerated().map { index, resource in
            let name = Self.values(resource, "file-name").first ?? ""
            return File(
                name: name.isEmpty ? "\(index + 1)" : name, type: Self.values(resource, "mime").first ?? "",
                content: .encoded(Self.inside(resource, "data").first ?? ""))
        }
    }

    /// What lies between the tags of a name, one after the other.
    private static func inside(_ xml: Substring, _ tag: String) -> [Substring] {
        var found: [Substring] = []
        var rest = xml
        while let start = rest.range(of: "<\(tag)"), let next = rest[start.upperBound...].first {
            guard next == ">" || next.isWhitespace, let open = rest[start.upperBound...].firstIndex(of: ">") else {
                rest = rest[start.upperBound...]
                continue
            }
            guard let end = rest[open...].range(of: "</\(tag)>") else { break }
            found.append(rest[rest.index(after: open)..<end.lowerBound])
            rest = rest[end.upperBound...]
        }
        return found
    }

    private static func values(_ xml: Substring, _ tag: String) -> [String] {
        inside(xml, tag).map { part in
            let text = String(part).trimmingCharacters(in: .whitespacesAndNewlines)
            if text.hasPrefix("<![CDATA["), text.hasSuffix("]]>") { return String(text.dropFirst(9).dropLast(3)) }
            return XMLTree.decode(text)
        }
    }

    private static func time(_ text: String) -> String? {
        guard let parts = text.wholeMatch(of: /(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z/) else { return nil }
        return "\(parts.1)-\(parts.2)-\(parts.3)T\(parts.4):\(parts.5):\(parts.6).000Z"
    }
}
