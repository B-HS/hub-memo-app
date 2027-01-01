import Foundation

struct MemoOverview: Decodable, Sendable {
    var folders: Lenient<MemoPage>
    var recentPages: Lenient<MemoPage>
}

/// What has changed on the pages of somebody else.
struct ReceivedSpace: Decodable, Sendable {
    var spaceId: String
    var owner: MemoPerson
    /// What the user may do with each page.
    var roles: [String: MemoRole]
    /// The pages that the user may not see anymore, without those below them.
    var removed: [String]
    /// These pages are all that the user may see there.
    var isReset: Bool
    var parts: ChangedParts

    private enum CodingKeys: String, CodingKey { case spaceId, owner, roles, removed, isReset }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        spaceId = try container.decode(String.self, forKey: .spaceId)
        owner = try container.decode(MemoPerson.self, forKey: .owner)
        roles = container.read(.roles, or: [String: JSON]()).compactMapValues { $0.string.flatMap(MemoRole.init) }
        removed = container.read(.removed, or: [])
        isReset = container.read(.isReset, or: false)
        parts = try ChangedParts(from: decoder)
    }

    /// The tags of a page belong to its owner, and nobody else has them.
    var pages: [MemoPage] {
        parts.pages.map { page in
            var page = page
            page.tags = []
            page.share = PageShare(spaceId: spaceId, owner: owner, role: roles[page.id] ?? .viewer)
            return page
        }
    }
}

struct ChangedParts: Decodable, Sendable {
    var pages: [MemoPage]
    var sources: [MemoSource]
    var views: [MemoView]

    private enum CodingKeys: String, CodingKey { case pages, values, sources, views }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let values = container.read(.values, or: [String: [String: JSON]]())
        pages = try container.decode(Lenient<MemoPage>.self, forKey: .pages).items.map { page in
            var page = page
            page.values = (values[page.id] ?? [:]).filter { !$0.value.isNull }
            return page
        }
        sources = (container.read(.sources) as Lenient<MemoSource>?)?.items ?? []
        views = (container.read(.views) as Lenient<MemoView>?)?.items ?? []
    }
}

struct MemoChanges: Decodable, Sendable {
    struct Gone: Decodable, Sendable { var entity: String; var id: String }

    var parts: ChangedParts
    var deleted: [Gone]
    /// All of them, when one has changed.
    var settings: MemoSettings?
    var received: [ReceivedSpace]
    /// The spaces where the user may not see anything anymore.
    var leftSpaceIds: [String]
    var nextCursor: String
    var hasMore: Bool
    /// Whether something rings at another time than before.
    var hasSchedules: Bool

    private enum CodingKeys: String, CodingKey { case deleted, settings, received, leftSpaceIds, nextCursor, hasMore, schedules }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        parts = try ChangedParts(from: decoder)
        deleted = (container.read(.deleted) as Lenient<Gone>?)?.items ?? []
        let settings: JSON = container.read(.settings, or: .null)
        self.settings = settings.isNull ? nil : MemoSettings(raw: settings)
        received = (container.read(.received) as Lenient<ReceivedSpace>?)?.items ?? []
        leftSpaceIds = container.read(.leftSpaceIds, or: [])
        nextCursor = try container.decode(String.self, forKey: .nextCursor)
        hasMore = try container.decode(Bool.self, forKey: .hasMore)
        hasSchedules = !container.read(.schedules, or: [JSON]()).isEmpty || deleted.contains { $0.entity == "schedule" }
    }

    func deletedIds(_ entity: String) -> [String] { deleted.filter { $0.entity == entity }.map(\.id) }
}

/// Whether the hub has carried out a change. `code` is why not.
struct MemoOutcome: Decodable, Sendable {
    var id: String
    var code: String?

    private enum CodingKeys: String, CodingKey { case id, status, error }

    init(id: String, code: String?) {
        self.id = id
        self.code = code
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        let error: JSON = container.read(.error, or: .null)
        code = try container.decode(String.self, forKey: .status) == "rejected" ? error["code"].string ?? "INVALID_RESPONSE" : nil
    }
}

struct BodyAnswer: Decodable, Sendable {
    var revision: Int
    var schemaVersion: Int
    var update: Data
    var stateVector: Data
}

struct BodyReceipt: Decodable, Sendable {
    var revision: Int
    var seq: Int
}

/// What a page is for this user alone.
public enum PageState: Sendable {
    case visited
    case notify(PageNotify?)

    var json: JSON {
        switch self {
        case .visited: ["isVisited": true]
        case .notify(let notify): .object(["notify": .optional(notify?.rawValue)])
        }
    }
}

/// The requests that keep this device up to date.
protocol MemoAPI: Sendable {
    func readOverview() async throws -> MemoOverview
    func readChanges(after cursor: String?) async throws -> MemoChanges
    func send(_ queue: [QueuedOperation]) async throws -> [MemoOutcome]
    func changeSettings(_ changes: [String: JSON]) async throws -> MemoSettings
    func save(_ state: PageState, of pageId: String) async throws
    /// What the hub has after `stateVector`, or everything without one.
    func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer
    func addToBody(_ pageId: String, _ update: Data) async throws -> BodyReceipt
    /// Leaves a version of the memo as it is on the hub. The hub makes none when nothing has changed since the last one.
    func leaveVersion(of pageId: String) async throws
    /// Tells what happens in the memos of the user, and in the text of these pages. It ends when the connection breaks.
    func listen(to pageIds: [String], clientId: String) -> AsyncThrowingStream<LiveEvent, any Error>
    func sendPresence(_ clientId: String, on pageId: String, _ state: Data?) async throws -> Int
}

extension HubClient: MemoAPI {
    /// A longer one does not fit into the address. The hub then answers with everything.
    private static let maxStateVector = 4096
    private static let changesLimit = "500"

    static func pagePath(_ pageId: String, _ path: String = "") -> String {
        "/api/memo/pages/\(escape(pageId))\(path.isEmpty ? "" : "/\(path)")"
    }

    func readOverview() async throws -> MemoOverview { try await send(.get, "/api/memo/bootstrap") }

    func readChanges(after cursor: String?) async throws -> MemoChanges {
        try await send(.get, "/api/memo/changes", query: ["cursor": cursor, "limit": Self.changesLimit])
    }

    func send(_ queue: [QueuedOperation]) async throws -> [MemoOutcome] {
        struct Answer: Decodable, Sendable { var results: [MemoOutcome] }
        let answer: Answer = try await send(.post, "/api/memo/mutations", body: ["mutations": .array(queue.map(\.json))])
        return answer.results
    }

    func changeSettings(_ changes: [String: JSON]) async throws -> MemoSettings {
        try await send(.patch, "/api/memo/settings", body: .object(changes))
    }

    func save(_ state: PageState, of pageId: String) async throws {
        try await perform(.put, Self.pagePath(pageId, "state"), body: state.json)
    }

    func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer {
        let known = stateVector?.base64URL ?? ""
        return try await send(
            .get, Self.pagePath(pageId, "document"),
            query: ["stateVector": known.isEmpty || known.utf8.count > Self.maxStateVector ? nil : known])
    }

    func addToBody(_ pageId: String, _ update: Data) async throws -> BodyReceipt {
        try await send(
            .post, Self.pagePath(pageId, "document/updates"),
            body: [
                "id": .string(UUID().uuidString.lowercased()), "schemaVersion": .optional(MemoBody.schemaVersion),
                "update": .string(update.base64EncodedString()),
            ])
    }

    func leaveVersion(of pageId: String) async throws {
        try await perform(.post, Self.pagePath(pageId, "versions"), body: [:])
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
    }
}
