import Foundation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// What opens a file of a locked memo. The hub has it encrypted and under a name that says nothing.
struct FileSecret: Sendable {
    struct Lock: Sendable {
        var pageId: String
        var key: SymmetricKey
    }

    /// A file is encrypted only as a whole, in the memory.
    static let maxBytes = 200 * 1_048_576
    private static let name = "locked"
    private static let type = "application/octet-stream"

    var lock: Lock
    var info: FileInfo

    init(pageId: String, key: SymmetricKey, info: FileInfo) {
        lock = Lock(pageId: pageId, key: key)
        self.info = info
    }

    init(_ lock: Lock, _ info: FileInfo) {
        self.lock = lock
        self.info = info
    }

    /// Encrypts a file for a locked memo. What it is and how it is called goes into the text of the memo.
    @concurrent static func seal(_ content: Data, _ lock: Lock) async throws -> (content: Data, info: FileInfo) {
        let sealed = try VaultCrypto.seal(content, with: lock.key, for: lock.pageId)
        return (sealed, FileInfo(kind: .file, name: name, mimeType: type, sizeBytes: sealed.count))
    }

    /// Writes the content where only this app gets to it, for as long as the memo is open.
    @concurrent func open(_ sealed: URL, to url: URL) async throws {
        let content = try VaultCrypto.unseal(try Data(contentsOf: sealed, options: .mappedIfSafe), with: lock.key, for: lock.pageId)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
            try content.write(to: url, options: [.atomic, .completeFileProtection])
        #else
            try content.write(to: url, options: .atomic)
        #endif
    }
}
