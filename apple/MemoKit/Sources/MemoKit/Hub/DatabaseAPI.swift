import Foundation

/// How many values another type of a property would lose.
public struct TypeTrial: Decodable, Hashable, Sendable {
    public var valueCount: Int
    public var lostCount: Int
}

/// What the hub says about a formula that somebody is writing.
public struct FormulaCheck: Decodable, Sendable {
    public struct Mistake: Decodable, Hashable, Sendable {
        public var message: String
        /// Counts letters as `utf16` does.
        public var position: Int
    }
    private struct Kind: Decodable, Sendable { var type: String }
    private enum CodingKeys: String, CodingKey { case error, result, value }

    public var error: Mistake?
    public var type: String?
    /// What it comes to for one row.
    public var value: JSON

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        error = try container.decodeIfPresent(Mistake.self, forKey: .error)
        type = try container.decodeIfPresent(Kind.self, forKey: .result)?.type
        value = (try? container.decodeIfPresent(JSON.self, forKey: .value)) ?? .null
    }
}

/// A row that a relation leads to.
public struct RelatedRow: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
}

public struct CsvReceipt: Decodable, Sendable {
    public var source: MemoSource
    public var rowCount: Int
    public var lostCount: Int
}

/// How databases are made. The hub answers with the whole source, in which the properties and options stand in their order.
extension HubClient {
    private struct Rows: Decodable, Sendable {
        struct Row: Decodable, Sendable {
            var id: String
            var values: [String: JSON]
        }
        var items: [Row]
        var nextCursor: String?
    }
    private struct Row: Decodable, Sendable { var values: [String: JSON]? }
    private struct Related: Decodable, Sendable {
        var items: [RelatedRow]
        var nextCursor: String?
    }

    /// The most that the hub gives in one answer.
    private static let rowsAtOnce = 100
    /// Rows after this stay without the results of formulas, so that one large table does not keep the hub busy.
    private static let mostRows = 1000

    private static func path(_ kind: String, _ id: String, _ part: String = "") -> String { "/api/memo/\(kind)/\(escape(id))\(part)" }

    // MARK: - Sources

    public func addSource(to databaseId: String, title: String) async throws -> MemoSource {
        try await send(.post, Self.path("databases", databaseId, "/sources"), body: ["title": .string(title)])
    }

    public func changeSource(_ id: String, _ changes: [String: JSON]) async throws -> MemoSource {
        try await send(.patch, Self.path("sources", id), body: .object(changes))
    }

    /// The rows go to the trash with it, and come back with it.
    public func trashSource(_ id: String) async throws -> MemoSource { try await send(.delete, Self.path("sources", id)) }
    public func restoreSource(_ id: String) async throws -> MemoSource { try await send(.post, Self.path("sources", id, "/restore")) }

    /// The rows go with it.
    public func moveSource(_ id: String, to databaseId: String) async throws -> MemoSource {
        try await send(.post, Self.path("sources", id, "/move"), body: ["databaseId": .string(databaseId)])
    }

    // MARK: - Properties and options

    /// `property` has `name` and `type`, and may have `id`, `config`, `options` and `mirror`.
    public func addProperty(to sourceId: String, _ property: JSON) async throws -> MemoSource {
        try await send(.post, Self.path("sources", sourceId, "/properties"), body: property)
    }

    public func changeProperty(_ id: String, _ changes: [String: JSON]) async throws -> MemoSource {
        try await send(.patch, Self.path("properties", id), body: .object(changes))
    }

    /// Tells how many values another type would lose. It changes nothing.
    public func tryType(_ type: PropertyType, of propertyId: String) async throws -> TypeTrial {
        try await send(.post, Self.path("properties", propertyId, "/type"), body: ["type": .string(type.rawValue)])
    }

    public func changeType(of propertyId: String, to type: PropertyType) async throws -> MemoSource {
        try await send(.put, Self.path("properties", propertyId, "/type"), body: ["type": .string(type.rawValue)])
    }

    public func duplicateProperty(_ id: String) async throws -> MemoSource { try await send(.post, Self.path("properties", id, "/duplicate"), body: [:]) }
    public func removeProperty(_ id: String) async throws -> MemoSource { try await send(.delete, Self.path("properties", id)) }
    public func restoreProperty(_ id: String) async throws -> MemoSource { try await send(.post, Self.path("properties", id, "/restore")) }

    public func addOption(to propertyId: String, _ option: JSON) async throws -> MemoSource {
        try await send(.post, Self.path("properties", propertyId, "/options"), body: option)
    }

    /// The name of another option puts the two together.
    public func changeOption(_ id: String, _ changes: [String: JSON]) async throws -> MemoSource {
        try await send(.patch, Self.path("options", id), body: .object(changes))
    }

    public func removeOption(_ id: String) async throws -> MemoSource { try await send(.delete, Self.path("options", id)) }

    // MARK: - Views

    public func addView(_ view: JSON) async throws -> MemoView { try await send(.post, "/api/memo/views", body: view) }
    /// The hub also copies the views of a dashboard, which come with the next sync.
    public func duplicateView(_ id: String) async throws -> MemoView { try await send(.post, Self.path("views", id, "/duplicate"), body: [:]) }
    /// The views of a dashboard go with it.
    public func removeView(_ id: String) async throws { try await perform(.delete, Self.path("views", id)) }

    // MARK: - Rows

    /// What the hub works out for the rows of a source.
    public func readMadeValues(of sourceId: String, _ propertyIds: [String]) async throws -> HubValues {
        var values: HubValues = [:]
        var cursor: String?
        repeat {
            var body: JSON = ["properties": .array(propertyIds.map(JSON.string)), "limit": .number(Double(Self.rowsAtOnce))]
            if let cursor { body = body.merging(["cursor": .string(cursor)]) }
            let found: Rows = try await send(.post, Self.path("sources", sourceId, "/query"), body: body)
            for row in found.items { values[row.id] = row.values }
            cursor = found.nextCursor
        } while cursor != nil && values.count < Self.mostRows
        return values
    }

    public func readMadeValues(ofRow pageId: String) async throws -> [String: JSON] {
        let row: Row = try await send(.get, Self.pagePath(pageId))
        return row.values ?? [:]
    }

    /// The rows that a relation leads to. The values of a row have only the first of them.
    public func readRelated(to pageId: String, by propertyId: String, after cursor: String?) async throws -> (rows: [RelatedRow], nextCursor: String?) {
        let found: Related = try await send(.get, Self.pagePath(pageId, "values/\(Self.escape(propertyId))"), query: ["cursor": cursor])
        return (found.items, found.nextCursor)
    }

    /// The row gets everything that the template has, with what is below it. What the values say counts more. Returns its id.
    public func addRow(of template: MemoPage, to source: MemoSource, at position: String, values: [String: JSON]) async throws -> String {
        let id = UUID().uuidString.lowercased()
        let page: MemoPage = try await send(.post, "/api/memo/pages", body: [
            "id": .string(id), "kind": "page", "title": "", "sourceId": .string(source.id), "parentId": .string(source.databaseId), "position": .string(position),
            "templateId": .string(template.id), "values": .object(values),
        ])
        return page.id
    }

    public func checkFormula(_ expression: String, in sourceId: String, for pageId: String?) async throws -> FormulaCheck {
        try await send(.post, "/api/memo/formulas/check", body: ["sourceId": .string(sourceId), "expression": .string(expression), "pageId": .optional(pageId)])
    }

    // MARK: - In and out

    public func readCsv(of sourceId: String, _ viewId: String) async throws -> Data {
        try await load(request(.get, Self.path("sources", sourceId, "/csv"), query: ["viewId": viewId])).data
    }

    /// Adds the lines as rows. The same `id` adds them once however often it is sent.
    public func addCsv(_ csv: String, id: String, to sourceId: String) async throws -> CsvReceipt {
        try await send(.post, Self.path("sources", sourceId, "/csv"), body: ["id": .string(id), "csv": .string(csv)])
    }

    /// Makes a database of a table or a list in a text, and leaves a block there that shows it.
    public func convertBlock(_ blockId: String, of pageId: String, to databaseId: String, title: String) async throws {
        try await perform(
            .post, Self.pagePath(pageId, "blocks/\(Self.escape(blockId))/convert"), body: ["kind": "database", "id": .string(databaseId), "title": .string(title)])
    }

    /// Makes a database of a folder, and rows of the memos in it. Nothing takes this back.
    public func convertFolder(_ folderId: String) async throws {
        try await perform(.post, Self.pagePath(folderId, "convert"), body: ["kind": "database"])
    }
}
