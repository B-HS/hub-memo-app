import Foundation

/// What a memo can be connected to in the other apps of the hub.
public enum ConnectionTarget: Hashable, Sendable {
    /// Without a day all times of the event are meant.
    case event(uid: String, occurrenceDate: String?)
    case mail(Int)
    case article(Int)
    case file(Int)
    /// Only made by sending the memo to the blog.
    case post(Int)

    init?(_ json: JSON) {
        switch json["kind"].string {
        case "event":
            guard let uid = json["uid"].string else { return nil }
            self = .event(uid: uid, occurrenceDate: json["occurrenceDate"].string)
        case "mail":
            guard let id = json["messageId"].int else { return nil }
            self = .mail(id)
        case "article":
            guard let id = json["articleId"].int else { return nil }
            self = .article(id)
        case "file":
            guard let id = json["assetId"].int else { return nil }
            self = .file(id)
        case "post":
            guard let id = json["postId"].int else { return nil }
            self = .post(id)
        default: return nil
        }
    }

    var values: [String: JSON] {
        switch self {
        case .event(let uid, let day): ["kind": "event", "uid": .string(uid), "occurrenceDate": .optional(day)]
        case .mail(let id): ["kind": "mail", "messageId": .optional(id)]
        case .article(let id): ["kind": "article", "articleId": .optional(id)]
        case .file(let id): ["kind": "file", "assetId": .optional(id)]
        case .post(let id): ["kind": "post", "postId": .optional(id)]
        }
    }
}

/// What a memo has to do with another app of the hub. Only whoever made it sees it.
public struct Connection: Decodable, Hashable, Sendable, Identifiable {
    public let id: String
    public let pageId: String
    /// What it was called last.
    public let title: String
    public let target: ConnectionTarget
    /// `null` when the other end is gone.
    public let detail: JSON

    public init(from decoder: any Decoder) throws {
        let json = try JSON(from: decoder)
        guard let id = json["id"].string, let title = json["title"].string, let target = ConnectionTarget(json) else { throw HubError.invalidResponse }
        self.id = id
        self.title = title
        self.target = target
        pageId = json["pageId"].string ?? ""
        detail = json["detail"]
    }

    public var isGone: Bool { detail.isNull }

    /// The last day of an event, which the hub ends on the day after it when it takes whole days.
    public var days: DayRange? {
        guard let from = detail["startDate"].string, let to = detail["endDate"].string else { return nil }
        return DayRange(from: from, to: detail["isAllDay"].bool == true ? max(from, Day.adding(-1, to: to)) : to)
    }
}

/// A memo that an event is connected to.
public struct ConnectedPage: Hashable, Sendable, Identifiable {
    public let id: String
    public let pageId: String
    public let title: String
    public let uid: String
    public let occurrenceDate: String?

    init?(_ json: JSON) {
        guard let id = json["id"].string, let pageId = json["page"]["id"].string, case .event(let uid, let day)? = ConnectionTarget(json) else { return nil }
        self.id = id
        self.pageId = pageId
        title = json["page"]["title"].string ?? ""
        self.uid = uid
        occurrenceDate = day
    }
}

/// What came of sending a memo to the blog.
public struct BlogDraft: Hashable, Sendable {
    public struct Missing: Hashable, Sendable {
        public let name: String
        /// `noContent`, `tooLarge` or `unreadable`.
        public let reason: String
    }

    public let postId: Int
    public let missingCount: Int
    public let missing: [Missing]
}

/// A file of the storage.
public struct StoredAsset: Decodable, Hashable, Sendable, Identifiable {
    public let id: Int
    public let originalName: String
    public let kind: String
    public let sizeBytes: Int
    public let createdAt: String
}

/// A mail, as the lists show it.
public struct MailLine: Decodable, Hashable, Sendable, Identifiable {
    struct Address: Decodable, Hashable {
        let name: String?
        let address: String
    }

    public let id: Int
    public let subject: String?
    let fromAddress: Address?
    let sentAt: String?
    let receivedAt: String?

    public var sender: String? { fromAddress.map { $0.name.flatMap { $0.isEmpty ? nil : $0 } ?? $0.address } }
    public var moment: String? { receivedAt ?? sentAt }
}

extension HubClient {
    private static func connectionsPath(_ pageId: String) -> String { "/api/memo/pages/\(escape(pageId))/connections" }

    /// Leaves out what this app does not know yet.
    func readConnections(of pageId: String) async throws -> [Connection] {
        let answer: [JSON] = try await send(.get, Self.connectionsPath(pageId))
        return answer.compactMap { $0.read() }
    }

    /// The same `id` again does not connect twice.
    func connect(_ pageId: String, id: String, to target: ConnectionTarget) async throws {
        try await perform(.post, Self.connectionsPath(pageId), body: .object(target.values.merging(["id": .string(id)]) { $1 }))
    }

    func disconnect(_ id: String) async throws { try await perform(.delete, "/api/memo/connections/\(Self.escape(id))") }

    func readConnectedPages(ofEvents uids: [String]) async throws -> [ConnectedPage] {
        let body: JSON = ["kind": "event", "targets": .array(uids.prefix(500).map(JSON.string))]
        let answer: [JSON] = try await send(.post, "/api/memo/connections/query", body: body)
        return answer.compactMap(ConnectedPage.init)
    }

    /// Makes a memo and connects it at once.
    func clip(_ page: [String: JSON], to target: ConnectionTarget) async throws {
        try await perform(.post, "/api/memo/clips", body: ["page": .object(page), "target": .object(target.values)])
    }

    func sendToBlog(_ pageId: String, id: String, isNew: Bool, overwrites: Bool) async throws -> BlogDraft {
        let answer: JSON = try await send(
            .post, "/api/memo/pages/\(Self.escape(pageId))/blog-draft", body: ["id": .string(id), "isNew": .bool(isNew), "overwrites": .bool(overwrites)])
        guard let postId = answer["connection"]["postId"].int else { throw HubError.invalidResponse }
        return BlogDraft(
            postId: postId, missingCount: answer["missingFileCount"].int ?? 0,
            missing: (answer["missingFiles"].array ?? []).compactMap { file in
                file["name"].string.map { BlogDraft.Missing(name: $0, reason: file["reason"].string.flatMap { ["noContent", "tooLarge"].contains($0) ? $0 : nil } ?? "unreadable") }
            })
    }

    /// The files of the storage in all folders, the newest first.
    public func readAssets(_ words: String, limit: Int) async throws -> [StoredAsset] {
        try await send(
            .get, "/api/drive/assets", query: ["q": words.isEmpty ? nil : words, "limit": String(limit), "sort": "created", "order": "desc", "uploadStatus": "ready"])
    }

    /// Where a file of the storage can be read. The address works for five minutes.
    public func assetAddress(_ id: Int) async throws -> URL {
        let answer: JSON = try await send(.get, "/api/drive/assets/\(id)")
        guard let address = answer["url"].string, let url = URL(string: address, relativeTo: base) else { throw HubError.invalidResponse }
        return url.absoluteURL
    }

    public func downloadAddress(ofAsset id: Int) async throws -> URL {
        let answer: JSON = try await send(.get, "/api/drive/assets/\(id)/download-url")
        guard let address = answer["url"].string, let url = URL(string: address, relativeTo: base) else { throw HubError.invalidResponse }
        return url.absoluteURL
    }

    /// The mail of every account. Without words it is what came since `from`.
    public func readMail(_ words: String, since from: String, limit: Int) async throws -> [MailLine] {
        try await send(.get, "/api/mail/messages/search", query: ["q": words.isEmpty ? nil : words, "dateFrom": words.isEmpty ? from : nil, "limit": String(limit), "page": "1"])
    }
}
