import Foundation

public struct Removal: Decodable, Sendable {
    public var pageCount: Int
}

public struct TagRemoval: Decodable, Sendable {
    public var pageCount: Int
    /// The smart folders whose conditions change.
    public var smartFolders: [MemoPage]
}

/// Nothing brings back what is deleted for good, so these wait for the hub and never in the queue.
extension HubClient {
    /// Only what was deleted itself, with everything that went to the trash together with it.
    public func removeForGood(_ pageId: String) async throws -> Removal { try await send(.delete, Self.pagePath(pageId)) }

    /// Also what has expired and is no longer in the list.
    public func emptyTrash() async throws -> Removal { try await send(.delete, "/api/memo/trash") }
}

/// The hub changes the text of every memo that has the tag, and the conditions of the smart folders.
extension HubClient {
    private struct Tag: Decodable, Sendable {
        var id: String
        var name: String
    }

    /// The pages only carry names, so the id is looked up when something happens to a tag.
    private func tagId(_ name: String) async throws -> String {
        let tags: [Tag] = try await send(.get, "/api/memo/tags")
        guard let tag = tags.first(where: { TagName.isSame($0.name, name) }) else { throw HubError(code: "MEMO_TAG_NOT_FOUND", status: 404) }
        return tag.id
    }

    /// The name of another tag puts the two together.
    public func renameTag(_ name: String, to newName: String) async throws {
        try await perform(.patch, "/api/memo/tags/\(Self.escape(tagId(name)))", body: ["name": .string(newName)])
    }

    /// With `isTrial` it only tells what it would do.
    public func removeTag(_ name: String, isTrial: Bool) async throws -> TagRemoval {
        try await send(.post, "/api/memo/tags/delete", body: ["ids": [.string(tagId(name))], "isTrial": .bool(isTrial)])
    }
}
