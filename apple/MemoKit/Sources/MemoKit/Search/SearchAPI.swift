import Foundation

/// A memo that the hub has found. `excerpt` is the text around the first word, and missing when only the title fits.
public struct FoundPage: Decodable, Sendable {
    public var page: MemoPage
    public var excerpt: String?

    private enum CodingKeys: CodingKey { case excerpt }

    public init(from decoder: any Decoder) throws {
        page = try MemoPage(from: decoder)
        excerpt = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent(String.self, forKey: .excerpt)
    }
}

extension HubClient {
    private static let queryPath = "/api/memo/pages/query"
    private static let foundLimit = 50.0
    private static let filteredLimit = 100.0
    private static let filteredMax = 500

    private struct FoundPages: Decodable, Sendable {
        var items: Lenient<FoundPage>
        var nextCursor: String?
    }

    private struct PageIds: Decodable, Sendable {
        struct Item: Decodable, Sendable { var id: String }
        var items: [Item]
        var nextCursor: String?
    }

    static func searchBody(_ words: String, _ conditions: [MemoCondition], _ sort: MemoSort?) -> JSON {
        var body: JSON = ["timeZone": .string(TimeZone.current.identifier), "limit": .number(foundLimit)]
        if !words.isEmpty { body["text"] = .string(words) }
        if !conditions.isEmpty { body["filter"] = MemoFilter(conditions).json }
        if let sort { body["sorts"] = [sort.json] }
        return body
    }

    /// Looks through titles, texts and what was read in files. Without `sort` what fits best comes first.
    public func searchPages(_ words: String, _ conditions: [MemoCondition], sort: MemoSort?) async throws -> [FoundPage] {
        let found: FoundPages = try await send(.post, Self.queryPath, body: Self.searchBody(words, conditions, sort))
        return found.items.items
    }

    /// The ids of what fits a smart folder, for conditions that only the hub can check. Beyond the first 500 it stops.
    public func listPages(_ filter: MemoFilter) async throws -> [String] {
        var (ids, cursor) = ([String](), String?.none)
        repeat {
            var body: JSON = ["filter": filter.json, "timeZone": .string(TimeZone.current.identifier), "limit": .number(Self.filteredLimit)]
            if let cursor { body["cursor"] = .string(cursor) }
            let found: PageIds = try await send(.post, Self.queryPath, body: body)
            ids += found.items.map(\.id)
            cursor = found.nextCursor
        } while cursor != nil && ids.count < Self.filteredMax
        return ids
    }
}
