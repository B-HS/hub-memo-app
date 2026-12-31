import Foundation
import Observation

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// Holds the keys of the locked memos while the user has them open. They are only in the memory of the app. One password opens all memos at once,
/// as in the notes of macOS.
@MainActor @Observable public final class Vault {
    /// `nil` until they were read. The current one comes first, and there is none before the user locks something.
    public private(set) var keys: [VaultKey]?
    /// Those that are in the memory.
    public private(set) var openIds: Set<String> = []

    @ObservationIgnored private var open: [String: SymmetricKey] = [:]
    @ObservationIgnored var onOpen: () -> Void = {}
    private let api: any VaultAPI
    private let database: MemoDatabase

    init(api: any VaultAPI, database: MemoDatabase) {
        self.api = api
        self.database = database
    }

    public var current: VaultKey? { keys?.first(where: \.isCurrent) }
    public func isOpen(_ encryption: PageEncryption?) -> Bool { encryption.map { openIds.contains($0.keyId) } ?? true }
    /// Whether another memo can be locked without the password.
    public var canLock: Bool { current.map { openIds.contains($0.id) } ?? false }

    private func receive(_ keys: [VaultKey]) async {
        self.keys = keys
        do { try await database.write(keys) } catch { Log.error("잠금의 열쇠를 기기에 두지 못했다", error) }
    }

    /// Reads what this device has, and then what the hub has. Without a connection the first is enough.
    public func load() async throws {
        if keys == nil, let stored = try? await database.readVault(), keys == nil { keys = stored }
        await receive(try await api.readVault())
    }

    // MARK: - Opening

    private func open(_ part: KeyPath<VaultKey, String>, _ derive: (VaultKey) async throws -> SymmetricKey) async -> Bool {
        var found: [String: SymmetricKey] = [:]
        for key in keys ?? [] where open[key.id] == nil {
            guard let wrappingKey = try? await derive(key) else { continue }
            found[key.id] = try? VaultCrypto.unwrap(key[keyPath: part], with: wrappingKey, for: key.id)
        }
        guard !found.isEmpty else { return false }
        take(found)
        return true
    }

    private func take(_ found: [String: SymmetricKey]) {
        open.merge(found) { $1 }
        openIds = Set(open.keys)
        onOpen()
    }

    /// Returns `false` when the password opens nothing.
    public func open(password: String) async -> Bool { await open(\.wrappedKey) { try await VaultCrypto.passwordKey(password, $0.derivation) } }

    /// The same with the code that was written down.
    public func recover(_ text: String) async -> Bool {
        guard let code = VaultCrypto.readRecoveryCode(text) else { return false }
        return await open(\.recoveryKey) { _ in VaultCrypto.recoveryKey(code) }
    }

    /// The open keys, for a place that the system guards with a finger or a face.
    public func exportKeys() -> [String: Data] { open.mapValues { $0.withUnsafeBytes { Data($0) } } }

    /// Opens with keys that the system has guarded.
    public func open(keys found: [String: Data]) { take(found.mapValues(SymmetricKey.init)) }

    /// Forgets the keys.
    func close() {
        open = [:]
        openIds = []
    }

    // MARK: - The password

    /// A new password that nothing was told of yet, with the code that opens without it.
    public struct Prepared: Sendable {
        public let recoveryCode: String
        fileprivate let vault: NewVault
        fileprivate let key: SymmetricKey
        fileprivate let isReset: Bool
    }

    /// Makes a vault. Nothing is sent before `commit`. With `isReset` it takes the place of one whose password and code are gone. What is locked
    /// already still needs the old password.
    public func prepare(password: String, hint: String, isReset: Bool = false) async throws -> Prepared {
        let id = UUID().uuidString.lowercased()
        let code = VaultCrypto.makeRecoveryCode()
        let key = SymmetricKey(size: .bits256)
        let derivation = await VaultCrypto.makeDerivation()
        let passwordKey = try await VaultCrypto.passwordKey(password, derivation)
        let vault = NewVault(
            id: id, derivation: derivation, wrappedKey: try VaultCrypto.wrap(key, with: passwordKey, for: id),
            recoveryKey: try VaultCrypto.wrap(key, with: VaultCrypto.recoveryKey(code), for: id), hint: hint.isEmpty ? nil : hint)
        return Prepared(recoveryCode: code, vault: vault, key: key, isReset: isReset)
    }

    public func commit(_ prepared: Prepared) async throws {
        let keys = try await prepared.isReset ? api.resetVault(prepared.vault) : api.createVault(prepared.vault)
        await receive(keys)
        take([prepared.vault.id: prepared.key])
    }

    /// Wraps the same key with another password, so that no memo has to be encrypted again. `secret` is the old password or the recovery key.
    /// Returns `false` when it is wrong.
    public func changePassword(_ secret: String, isRecoveryCode: Bool, to password: String, hint: String) async throws -> Bool {
        await receive(try await api.readVault())
        guard let current else { return false }
        let wrappingKey: SymmetricKey
        if isRecoveryCode {
            guard let code = VaultCrypto.readRecoveryCode(secret) else { return false }
            wrappingKey = VaultCrypto.recoveryKey(code)
        } else {
            wrappingKey = try await VaultCrypto.passwordKey(secret, current.derivation)
        }
        guard let key = try? VaultCrypto.unwrap(isRecoveryCode ? current.recoveryKey : current.wrappedKey, with: wrappingKey, for: current.id) else {
            return false
        }
        let derivation = await VaultCrypto.makeDerivation()
        let wrapped = try VaultCrypto.wrap(key, with: try await VaultCrypto.passwordKey(password, derivation), for: current.id)
        await receive(
            try await api.changeVaultPassword(
                NewVaultPassword(revision: current.revision, derivation: derivation, wrappedKey: wrapped, hint: hint.isEmpty ? nil : hint)))
        take([current.id: key])
        return true
    }

    // MARK: - The keys of the memos

    /// Fails when the vault of the memo is closed.
    func pageKey(_ encryption: PageEncryption, of pageId: String) throws -> SymmetricKey {
        guard let key = open[encryption.keyId] else { throw VaultCrypto.Failure.unreadable }
        return try VaultCrypto.unwrap(encryption.wrappedKey, with: key, for: pageId)
    }

    /// The same key of a memo, wrapped with the current vault. After a reset that moves the memos that are written to the new password.
    func renew(_ encryption: PageEncryption, of pageId: String) throws -> PageEncryption {
        guard let current, current.id != encryption.keyId, let next = open[current.id], open[encryption.keyId] != nil else { return encryption }
        return PageEncryption(keyId: current.id, wrappedKey: try VaultCrypto.wrap(pageKey(encryption, of: pageId), with: next, for: pageId))
    }

    /// Makes a key for a memo that is locked now. Fails when the current vault is closed.
    func makePageKey(for pageId: String) throws -> (key: SymmetricKey, encryption: PageEncryption) {
        guard let current, let vaultKey = open[current.id] else { throw VaultCrypto.Failure.unreadable }
        let key = SymmetricKey(size: .bits256)
        return (key, PageEncryption(keyId: current.id, wrappedKey: try VaultCrypto.wrap(key, with: vaultKey, for: pageId)))
    }
}

extension Vault {
    /// The locked memos among some pages and what is below them that nobody has opened.
    public func listClosed(_ chosen: [MemoPage], in pages: PageMap) -> [MemoPage] {
        let chosenIds = Set(chosen.map(\.id))
        return pages.values.filter { page in
            !isOpen(page.encryption) && page.trashedAt == nil && (chosenIds.contains(page.id) || pages.wayUp(from: page.parentId).contains { chosenIds.contains($0.id) })
        }
    }
}
