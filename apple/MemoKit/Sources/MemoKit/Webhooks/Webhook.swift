import Foundation
import Observation

/// An address that hears of what happens to the memos.
public struct Webhook: Decodable, Hashable, Identifiable, Sendable {
    /// What a webhook can hear of. The words for it cannot have dots in their keys.
    public static let events: [(event: String, name: String)] = [
        ("page.created", "created"), ("page.updated", "updated"), ("page.moved", "moved"), ("page.trashed", "trashed"), ("page.restored", "restored"),
        ("page.published", "published"), ("page.unpublished", "unpublished"), ("comment.created", "commented"), ("reminder.due", "reminded"),
    ]
    public static let firstEvents = ["page.created", "page.updated", "page.trashed"]

    public let id: String
    public let name: String
    public let url: String
    /// Those that the app does not know stay as they are.
    public let events: [String]
    /// Only what happens to this page and those below it.
    public let pageId: String?
    /// The hub turns it off by itself when nothing arrives for days.
    public let isActive: Bool
    public let failingSince: String?
    public let createdAt: String

    /// Whether the hub can reach an address. It has to be a public one on the web.
    public static func isAddress(_ text: String) -> Bool {
        guard let url = URL(string: text), url.scheme?.lowercased() == "https", let host = url.host, !host.isEmpty else { return false }
        return url.user == nil && url.password == nil
    }
}

/// Something that was sent to a webhook, and what came back.
public struct WebhookDelivery: Decodable, Hashable, Identifiable, Sendable {
    public enum Status: String, Decodable, Sendable { case waiting, sending, delivered, failed }

    public let id: String
    public let event: String
    public let payload: JSON
    public let status: Status
    public let attempts: Int
    public let nextAt: String?
    public let responseStatus: Int?
    /// Why there was no answer.
    public let failure: String?
    public let durationMs: Int?
    public let createdAt: String

    /// What was sent, line by line.
    public var writtenPayload: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(payload)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }
}

public enum DeliveryFilter: String, CaseIterable, Sendable { case all, delivered, waiting, failed }

public struct DeliveryList: Decodable, Sendable {
    public let items: [WebhookDelivery]
    public let nextCursor: String?
}

extension Words {
    /// An event that the app does not know is shown as it is.
    public func webhookEvent(_ event: String) -> String {
        if event == "ping" { return self("webhookEvent.ping") }
        return Webhook.events.first { $0.event == event }.map { self("webhookEvent.\($0.name)") } ?? event
    }
}

extension HubClient {
    private struct NewSecret: Decodable { let secret: String }

    private static func webhookPath(_ id: String, _ part: String = "") -> String { "/api/memo/webhooks/\(escape(id))\(part)" }

    func readWebhooks() async throws -> [Webhook] { try await send(.get, "/api/memo/webhooks") }

    func addWebhook(name: String, url: String, events: [String], pageId: String?) async throws -> (webhook: Webhook, secret: String) {
        let answer: JSON = try await send(
            .post, "/api/memo/webhooks",
            body: .object(["name": .string(name), "url": .string(url), "events": .array(events.map(JSON.string)), "pageId": .optional(pageId)]))
        guard let webhook: Webhook = answer.read(), let secret = answer["secret"].string else { throw URLError(.cannotParseResponse) }
        return (webhook, secret)
    }

    func changeWebhook(_ id: String, _ changes: [String: JSON]) async throws -> Webhook { try await send(.patch, Self.webhookPath(id), body: .object(changes)) }
    func removeWebhook(_ id: String) async throws { try await perform(.delete, Self.webhookPath(id)) }

    func renewSecret(of id: String) async throws -> String {
        let answer: NewSecret = try await send(.post, Self.webhookPath(id, "/secret"))
        return answer.secret
    }

    /// Sends something that means nothing and waits for the answer.
    func testWebhook(_ id: String) async throws -> WebhookDelivery { try await send(.post, Self.webhookPath(id, "/test")) }

    func readDeliveries(of id: String, _ filter: DeliveryFilter, after cursor: String?) async throws -> DeliveryList {
        try await send(.get, Self.webhookPath(id, "/deliveries"), query: ["status": filter == .all ? nil : filter.rawValue, "cursor": cursor, "limit": "50"])
    }

    func sendAgain(_ deliveryId: String) async throws -> WebhookDelivery { try await send(.post, "/api/memo/webhook-deliveries/\(Self.escape(deliveryId))/redeliver") }
}

/// The webhooks of the user. The hub keeps them, so all of it needs a connection.
@MainActor @Observable public final class WebhookRoom {
    public private(set) var all: [Webhook]?
    @ObservationIgnored private let hub: HubClient

    public init(hub: HubClient) { self.hub = hub }

    public subscript(id: String) -> Webhook? { all?.first { $0.id == id } }

    public func read() async throws { all = try await hub.readWebhooks() }

    /// Returns the new one and its secret, which nobody can read again.
    public func add(name: String, url: String, events: [String], pageId: String?) async throws -> (webhook: Webhook, secret: String) {
        let added = try await hub.addWebhook(name: name, url: url, events: events, pageId: pageId)
        all = (all ?? []) + [added.webhook]
        return added
    }

    public func change(_ id: String, _ changes: [String: JSON]) async throws {
        let changed = try await hub.changeWebhook(id, changes)
        all = all?.map { $0.id == id ? changed : $0 }
    }

    public func remove(_ id: String) async throws {
        try await hub.removeWebhook(id)
        all?.removeAll { $0.id == id }
    }

    public func renewSecret(of id: String) async throws -> String { try await hub.renewSecret(of: id) }
    public func test(_ id: String) async throws -> WebhookDelivery { try await hub.testWebhook(id) }
    public func sendAgain(_ deliveryId: String) async throws -> WebhookDelivery { try await hub.sendAgain(deliveryId) }

    public func readDeliveries(of id: String, _ filter: DeliveryFilter, after cursor: String? = nil) async throws -> DeliveryList {
        try await hub.readDeliveries(of: id, filter, after: cursor)
    }
}
