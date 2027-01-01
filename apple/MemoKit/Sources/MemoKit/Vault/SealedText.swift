import Foundation
import MemoCore

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// What is encrypted of a locked memo. The hub knows neither the names of its files nor of which version the text is, so both are in here.
struct SealedText: Sendable {
    var schemaVersion = MemoBody.schemaVersion
    var files: [String: FileInfo] = [:]
    /// The whole text as one update.
    var update: Data

    private static let lengthBytes = 4

    init(schemaVersion: Int = MemoBody.schemaVersion, files: [String: FileInfo] = [:], update: Data) {
        self.schemaVersion = schemaVersion
        self.files = files
        self.update = update
    }

    /// Brings several texts of one memo together.
    init(joining texts: [SealedText]) throws {
        schemaVersion = texts.map(\.schemaVersion).max() ?? MemoBody.schemaVersion
        files = texts.reduce(into: [:]) { files, text in files.merge(text.files) { $1 } }
        update = try mergeBodyUpdates(updates: texts.map(\.update))
    }

    /// Reads four bytes with the length of the head, the head as JSON, and the text.
    init(_ sealed: Data, with key: SymmetricKey, of pageId: String) throws {
        let bytes = [UInt8](try VaultCrypto.unseal(sealed, with: key, for: pageId))
        guard bytes.count >= Self.lengthBytes else { throw VaultCrypto.Failure.unreadable }
        let end = Self.lengthBytes + bytes[..<Self.lengthBytes].reduce(0) { $0 << 8 | Int($1) }
        guard end <= bytes.count else { throw VaultCrypto.Failure.unreadable }
        let head = try JSONDecoder().decode(JSON.self, from: Data(bytes[Self.lengthBytes..<end]))
        guard let version = head["schemaVersion"].int else { throw VaultCrypto.Failure.unreadable }
        schemaVersion = version
        files = head["files"].object?.compactMapValues { $0.read() } ?? [:]
        update = Data(bytes[end...])
    }

    /// The web reads names that are missing as a mistake, so what is not known is written as well.
    func seal(with key: SymmetricKey, of pageId: String) throws -> Data {
        let files = files.mapValues { info in
            JSON.object([
                "kind": .string(info.kind.rawValue), "name": .string(info.name), "mimeType": .optional(info.mimeType), "sizeBytes": .optional(info.sizeBytes),
                "width": .optional(info.width), "height": .optional(info.height), "durationMs": .optional(info.durationMs),
            ])
        }
        let head = try JSONEncoder().encode(JSON.object(["schemaVersion": .optional(schemaVersion), "files": .object(files)]))
        let length = withUnsafeBytes(of: UInt32(head.count).bigEndian) { Data($0) }
        return try VaultCrypto.seal(length + head + update, with: key, for: pageId)
    }

    /// The files that the text knows or shows.
    var fileIds: [String] {
        get throws {
            let shown = try listBodyFiles(update: update)
            return files.keys.sorted() + shown.filter { files[$0] == nil }
        }
    }
}
