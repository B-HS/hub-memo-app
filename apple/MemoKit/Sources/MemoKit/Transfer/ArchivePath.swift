import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// The places of the files of an import, which have a slash between the folders.
enum ArchivePath {
    private static let types = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp", "avif": "image/avif",
        "svg": "image/svg+xml", "bmp": "image/bmp", "heic": "image/heic", "heif": "image/heif", "mp4": "video/mp4", "m4v": "video/mp4",
        "mov": "video/quicktime", "webm": "video/webm", "mp3": "audio/mpeg", "m4a": "audio/mp4", "wav": "audio/wav", "ogg": "audio/ogg",
        "flac": "audio/flac", "aac": "audio/aac", "pdf": "application/pdf", "zip": "application/zip", "json": "application/json",
        "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xlsx": "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        "pptx": "application/vnd.openxmlformats-officedocument.presentationml.presentation",
    ]

    /// Macs write letters such as 가 in several parts, and other computers in one.
    static func tidy(_ path: String) -> String {
        path.precomposedStringWithCanonicalMapping.split(separator: "/").filter { $0 != "." }.joined(separator: "/")
    }

    static func folder(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    static func name(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path }
    static func depth(_ path: String) -> Int { path.split(separator: "/", omittingEmptySubsequences: false).count }

    static func ending(_ path: String) -> String {
        let name = name(path)
        return name.lastIndex(of: ".").map { name[name.index(after: $0)...].lowercased() } ?? ""
    }

    static func withoutEnding(_ path: String) -> String {
        guard let dot = path.lastIndex(of: "."), path.index(after: dot) != path.endIndex, !path[dot...].contains("/") else { return path }
        return String(path[..<dot])
    }

    /// Archives do not say what their files are, but the names do.
    static func contentType(_ path: String) -> String { types[ending(path)] ?? "application/octet-stream" }

    /// The id that Notion writes behind the name of a file.
    static func notionId(_ path: String) -> String? {
        withoutEnding(name(path)).firstMatch(of: /[ _-]([0-9a-fA-F]{32})$/).map { $0.1.lowercased() }
    }

    /// The name of a file or a folder as people would write it.
    static func readable(_ path: String) -> String {
        name(path).replacing(/[ _-][0-9a-fA-F]{32}$/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isGivenName(_ name: String) -> Bool { name.firstMatch(of: /[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}/) == nil }
    static func isWebAddress(_ address: String) -> Bool { address.prefixMatch(of: /[a-zA-Z][a-zA-Z\d+.\-]*:/) != nil }

    /// Finds where an address in a file leads to within the archive.
    static func join(_ folder: String, _ address: String) -> String {
        let written = String(address.prefix { $0 != "?" && $0 != "#" })
        let path = written.removingPercentEncoding ?? written
        var parts = path.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for part in path.split(separator: "/") {
            if part == ".." { _ = parts.popLast() } else { parts.append(String(part)) }
        }
        return tidy(parts.joined(separator: "/"))
    }

    /// Makes a name of a title that Windows, macOS and phones all take for a file or a folder.
    static func safeName(_ title: String) -> String {
        let letters = title.precomposedStringWithCanonicalMapping.unicodeScalars.map { scalar -> Character in
            "\\/:*?\"<>|".unicodeScalars.contains(scalar) || scalar.properties.generalCategory == .control ? " " : Character(scalar)
        }
        let words = String(letters).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var name = String(words.drop { $0 == "." }.prefix(80))
        while let last = name.last, last == "." || last.isWhitespace { name.removeLast() }
        name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "memo" : name
    }
}

/// Names that are always the same for the same thing, so that something that is sent again does not come twice.
enum ImportId {
    static func hash(_ data: Data) -> String { hex(Insecure.MD5.hash(data: data)) }
    static func make(_ seed: String, _ key: String) -> String { uuid(hash(Data("\(seed)/\(key)".utf8))) }
    /// The id that the hub gives to a row that comes with a piece of a table.
    static func row(_ pieceId: String, _ index: Int) -> String { uuid(hex(SHA256.hash(data: Data("\(pieceId)/\(index)".utf8)))) }

    private static func hex(_ digest: some Sequence<UInt8>) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    private static func uuid(_ hex: String) -> String {
        let letters = Array(hex)
        func part(_ range: Range<Int>) -> String { String(letters[range]) }
        let variant = String((Int(part(16..<17), radix: 16) ?? 0) & 0x3 | 0x8, radix: 16)
        return [part(0..<8), part(8..<12), "8" + part(13..<16), variant + part(17..<20), part(20..<32)].joined(separator: "-")
    }
}

/// Gives names within folders, each only once. Windows and macOS do not tell large letters from small ones.
struct PathGiver {
    private var taken: Set<String>

    init(_ paths: [String] = []) { taken = Set(paths.map { $0.lowercased() }) }

    mutating func give(in folder: String, _ title: String, ending: String = "") -> String {
        let name = ArchivePath.safeName(title)
        var count = 1
        while true {
            let path = (folder.isEmpty ? "" : "\(folder)/") + name + (count == 1 ? "" : " \(count)") + ending
            if taken.insert(path.lowercased()).inserted { return path }
            count += 1
        }
    }
}

public enum ArchiveName {
    /// A name that every system takes for a file.
    public static func safe(_ title: String) -> String { ArchivePath.safeName(title) }
}
