import Foundation

struct HistoryAnswer: Decodable, Sendable {
    var items: [HistoryEntry]
    var nextCursor: String?
}

/// A version with the whole text as it was then.
struct VersionText: Decodable, Sendable {
    var version: MemoVersion
    var schemaVersion: Int
    var update: Data

    private enum CodingKeys: String, CodingKey { case schemaVersion, update }

    init(version: MemoVersion, schemaVersion: Int = MemoBody.schemaVersion, update: Data) {
        self.version = version
        self.schemaVersion = schemaVersion
        self.update = update
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try MemoVersion(from: decoder)
        schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        update = try container.decode(Data.self, forKey: .update)
    }
}

/// The requests for what was done with a memo and for its versions.
protocol HistoryAPI: Sendable {
    /// The newest first.
    func readHistory(of pageId: String, after cursor: String?) async throws -> HistoryAnswer
    func readVersion(_ id: String, of pageId: String) async throws -> VersionText
    /// Keeps the memo as it is now under a name. Such a version is never deleted by itself.
    func keepVersion(of pageId: String, as name: String) async throws
    func renameVersion(_ id: String, of pageId: String, to name: String?) async throws
    func removeVersion(_ id: String, of pageId: String) async throws
    /// The hub leaves a version of what is there now first, so this can be taken back as well.
    func restoreVersion(_ id: String, of pageId: String) async throws
}

extension HubClient: HistoryAPI {
    private static let historyLimit = "50"

    private static func versionPath(_ id: String, of pageId: String) -> String { pagePath(pageId, "versions/\(escape(id))") }

    func readHistory(of pageId: String, after cursor: String?) async throws -> HistoryAnswer {
        try await send(.get, Self.pagePath(pageId, "history"), query: ["cursor": cursor, "limit": Self.historyLimit])
    }

    func readVersion(_ id: String, of pageId: String) async throws -> VersionText { try await send(.get, Self.versionPath(id, of: pageId)) }

    func keepVersion(of pageId: String, as name: String) async throws {
        try await perform(.post, Self.pagePath(pageId, "versions"), body: ["name": .string(name)])
    }

    func renameVersion(_ id: String, of pageId: String, to name: String?) async throws {
        try await perform(.patch, Self.versionPath(id, of: pageId), body: ["name": .optional(name)])
    }

    func removeVersion(_ id: String, of pageId: String) async throws { try await perform(.delete, Self.versionPath(id, of: pageId)) }

    func restoreVersion(_ id: String, of pageId: String) async throws {
        try await perform(.post, "\(Self.versionPath(id, of: pageId))/restore", body: ["id": .string(UUID().uuidString.lowercased())])
    }
}
