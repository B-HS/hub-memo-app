import Foundation

#if canImport(FoundationXML)
    import FoundationXML
#endif

/// The tree of a small XML file.
final class XMLTree {
    let name: String
    let attributes: [String: String]
    private(set) var children: [XMLTree] = []
    /// The letters that stand in this tag itself.
    private(set) var text = ""

    private init(_ name: String, _ attributes: [String: String] = [:]) { (self.name, self.attributes) = (name, attributes) }

    /// `nil` when it cannot be read.
    static func read(_ data: Data) -> XMLTree? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        return parser.parse() ? reader.root.children.first : nil
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let root = XMLTree("")
        private lazy var open = [root]

        func parser(_: XMLParser, didStartElement name: String, namespaceURI _: String?, qualifiedName _: String?, attributes: [String: String]) {
            let tree = XMLTree(name, attributes)
            open.last?.children.append(tree)
            open.append(tree)
        }

        func parser(_: XMLParser, didEndElement _: String, namespaceURI _: String?, qualifiedName _: String?) { open.removeLast() }
        func parser(_: XMLParser, foundCharacters letters: String) { open.last?.text += letters }
        func parser(_: XMLParser, foundCDATA data: Data) { open.last?.text += String(decoding: data, as: UTF8.self) }
    }

    /// The first child under each of the names, one in the other.
    subscript(path: String...) -> XMLTree? {
        var tree: XMLTree? = self
        for name in path { tree = tree?.children.first { $0.name == name } }
        return tree
    }

    func all(_ name: String) -> [XMLTree] { children.filter { $0.name == name } }

    /// Every tag of a name, however deep.
    func find(_ name: String) -> [XMLTree] { children.flatMap { ($0.name == name ? [$0] : []) + $0.find(name) } }

    /// All letters in it, as a line of Word has them.
    var wholeText: String { text + children.map(\.wholeText).joined() }

    /// What Word says with a tag that only has a value.
    var value: String? { attributes["w:val"] }

    /// Turns the names of letters into letters.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        let names = ["lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "amp": "&"]
        return text.replacing(/&(#x[0-9a-fA-F]+|#\d+|\w+);/) { match in
            let name = String(match.1)
            if let letter = names[name] { return letter }
            let number = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : name.hasPrefix("#") ? UInt32(name.dropFirst()) : nil
            return number.flatMap(Unicode.Scalar.init).map { String(Character($0)) } ?? String(match.0)
        }
    }
}
