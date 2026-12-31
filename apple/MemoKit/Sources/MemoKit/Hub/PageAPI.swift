import Foundation

/// A place in another memo that points to a page.
public struct Backlink: Decodable, Hashable, Sendable {
    /// The hub lists no more of them.
    public static let limit = 200

    public var pageId: String
    public var title: String
    public var blockId: String?
    public var text: String
}

/// What only the hub can do with a page, because this device does not have every text.
extension HubClient {
    private struct Made: Decodable, Sendable { var id: String }
    private struct Markdown: Decodable, Sendable { var markdown: String }

    private static var newId: String { UUID().uuidString.lowercased() }

    /// Copies a page with its text and what is below it. Returns the id of the copy.
    public func duplicatePage(_ id: String) async throws -> String {
        let made: Made = try await send(.post, Self.pagePath(id, "duplicate"), body: ["id": .string(Self.newId)])
        return made.id
    }

    /// Makes a memo of a template with its text. Without a place it goes to the default folder.
    public func createPage(from template: MemoPage, in parentId: String?, at position: String?) async throws -> String {
        var body: JSON = ["id": .string(Self.newId), "kind": "page", "templateId": .string(template.id), "title": .string(template.title)]
        if let parentId, let position { body = body.merging(["parentId": .string(parentId), "position": .string(position)]) }
        let made: Made = try await send(.post, "/api/memo/pages", body: body)
        return made.id
    }

    public func readMarkdown(of pageId: String) async throws -> String {
        let found: Markdown = try await send(.get, Self.pagePath(pageId, "markdown"))
        return found.markdown
    }

    public func readBacklinks(of pageId: String) async throws -> [Backlink] { try await send(.get, Self.pagePath(pageId, "backlinks")) }
}
