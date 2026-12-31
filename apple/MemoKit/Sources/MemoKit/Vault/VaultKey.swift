import Foundation

/// How the password becomes a key. The numbers are kept with each vault, so that they can grow later.
public struct Derivation: Codable, Hashable, Sendable {
    public var algorithm = "PBKDF2-SHA256"
    public var iterations: Int
    /// In base64, as all bytes here.
    public var salt: String
}

/// The key of the locked memos as the hub keeps it, wrapped with the password and once more with the recovery key.
public struct VaultKey: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var derivation: Derivation
    public var wrappedKey: String
    public var recoveryKey: String
    public var hint: String?
    public var revision: Int
    /// Whether memos are locked with it from now on. The others are from before a reset.
    public var isCurrent: Bool
    public var pageCount: Int
}

struct NewVault: Sendable {
    var id: String
    var derivation: Derivation
    var wrappedKey: String
    var recoveryKey: String
    var hint: String?

    var json: JSON {
        get throws {
            .object([
                "id": .string(id), "derivation": try JSON(encoding: derivation), "wrappedKey": .string(wrappedKey), "recoveryKey": .string(recoveryKey),
                "hint": .optional(hint),
            ])
        }
    }
}

struct NewVaultPassword: Sendable {
    var revision: Int
    var derivation: Derivation
    var wrappedKey: String
    var hint: String?

    var json: JSON {
        get throws {
            .object([
                "revision": .optional(revision), "derivation": try JSON(encoding: derivation), "wrappedKey": .string(wrappedKey), "hint": .optional(hint),
            ])
        }
    }
}

/// The text of a memo as only its user can read it, with the ids of the files in it.
struct SealedWrite: Sendable {
    var content: Data
    var fileIds: [String]

    var json: [String: JSON] { ["content": .string(content.base64EncodedString()), "fileIds": .array(fileIds.map(JSON.string))] }
}

struct SealedAnswer: Decodable, Sendable {
    var revision: Int
    var encryption: PageEncryption
    var content: Data
}

/// The hub keeps the keys and the texts of locked memos and can read neither. No request has a password or a key in it.
protocol VaultAPI: Sendable {
    func readVault() async throws -> [VaultKey]
    func createVault(_ vault: NewVault) async throws -> [VaultKey]
    /// Begins with another key. The user has to have signed in within the last ten minutes.
    func resetVault(_ vault: NewVault) async throws -> [VaultKey]
    func changeVaultPassword(_ password: NewVaultPassword) async throws -> [VaultKey]
    func readSealed(_ pageId: String) async throws -> SealedAnswer
    /// Refused when the hub has another revision. `encryption` is for a memo that gets another key.
    func writeSealed(_ pageId: String, after revision: Int, _ text: SealedWrite, _ encryption: PageEncryption?) async throws -> BodyReceipt
    func lock(_ pageId: String, at revision: Int, _ text: SealedWrite, _ encryption: PageEncryption) async throws -> BodyReceipt
    func unlock(_ pageId: String, at revision: Int, _ update: Data) async throws -> BodyReceipt
}

extension HubClient: VaultAPI {
    private struct Keys: Decodable, Sendable { var keys: [VaultKey] }
    private static let vaultPath = "/api/memo/vault"

    private func sendVault(_ method: HubMethod, _ path: String = "", _ body: JSON? = nil) async throws -> [VaultKey] {
        try await send(method, Self.vaultPath + path, body: body, as: Keys.self).keys
    }

    func readVault() async throws -> [VaultKey] { try await sendVault(.get) }
    func createVault(_ vault: NewVault) async throws -> [VaultKey] { try await sendVault(.post, "", vault.json) }
    func resetVault(_ vault: NewVault) async throws -> [VaultKey] { try await sendVault(.post, "/reset", vault.json) }
    func changeVaultPassword(_ password: NewVaultPassword) async throws -> [VaultKey] { try await sendVault(.patch, "", password.json) }
    func readSealed(_ pageId: String) async throws -> SealedAnswer { try await send(.get, Self.pagePath(pageId, "document")) }

    func writeSealed(_ pageId: String, after revision: Int, _ text: SealedWrite, _ encryption: PageEncryption?) async throws -> BodyReceipt {
        var body = text.json
        if let encryption { body["encryption"] = try JSON(encoding: encryption) }
        return try await send(.put, Self.pagePath(pageId, "document"), body: .object(body), headers: ["If-Match": "\"\(revision)\""])
    }

    func lock(_ pageId: String, at revision: Int, _ text: SealedWrite, _ encryption: PageEncryption) async throws -> BodyReceipt {
        let body = text.json.merging(["encryption": try JSON(encoding: encryption), "revision": .optional(revision)]) { $1 }
        return try await send(.post, Self.pagePath(pageId, "lock"), body: .object(body))
    }

    func unlock(_ pageId: String, at revision: Int, _ update: Data) async throws -> BodyReceipt {
        try await send(
            .post, Self.pagePath(pageId, "unlock"),
            body: ["revision": .optional(revision), "schemaVersion": .optional(MemoBody.schemaVersion), "update": .string(update.base64EncodedString())])
    }
}
