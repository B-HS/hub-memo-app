import Foundation

/// Who may see a page and what they may do with it.
public struct PageAccess: Decodable, Hashable, Sendable {
    public struct Member: Decodable, Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var image: String?
        /// Only for those who may invite.
        public var email: String?
        public var role: MemoRole
        /// What the page is called where this was granted, if the user may see it.
        public var pageTitle: String?
        /// It was granted above, where it has to be changed as well.
        public var isInherited: Bool

        public var person: MemoPerson { MemoPerson(id: id, name: name, image: image) }
    }

    public struct Invite: Decodable, Hashable, Sendable, Identifiable {
        public var id: String
        /// Everybody who has the link may come when this is missing.
        public var email: String?
        public var role: MemoRole
        public var expiresAt: String?
    }

    /// Somebody who has asked to be let in.
    public struct Request: Decodable, Hashable, Sendable, Identifiable {
        public var id: String
        public var person: MemoPerson
        public var email: String
        public var role: MemoRole
        public var message: String?
    }

    public var role: MemoRole
    public var owner: MemoPerson
    /// What is granted above the page counts for it as well.
    public var inherits: Bool
    public var members: [Member]
    /// Those that nobody has accepted yet, and those who have asked. Only for those who may invite.
    public var invites: [Invite]
    public var requests: [Request]

    public var canManage: Bool { role >= .manager }
    /// Everybody who sees the page.
    public var people: [MemoPerson] { [owner] + members.filter { $0.role != .none }.map(\.person) }
}

/// An invite with its token, which the hub tells only once.
public struct NewInvite: Decodable, Hashable, Sendable {
    public var token: String
    public var address: URL { MemoRoute.invite(token: token).url }
}

/// What somebody else lets the user see.
public struct ReceivedInvite: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    public var role: MemoRole
    public var from: MemoPerson
}

/// Everything here needs a connection, because the hub decides all of it.
extension HubClient {
    private struct Accepted: Decodable, Sendable { var pageId: String }

    private static func memberPath(_ pageId: String, _ userId: String) -> String { pagePath(pageId, "access/\(userId)") }

    public func readAccess(to pageId: String) async throws -> PageAccess { try await send(.get, Self.pagePath(pageId, "access")) }

    /// `none` keeps somebody from the page who may see what is above it.
    public func changeRole(of userId: String, in pageId: String, to role: MemoRole) async throws -> PageAccess {
        try await send(.put, Self.memberPath(pageId, userId), body: ["role": .string(role.rawValue)])
    }

    /// Everybody may do this to themselves.
    public func removeMember(_ userId: String, from pageId: String) async throws { try await perform(.delete, Self.memberPath(pageId, userId)) }

    public func setInheritance(of pageId: String, _ inherits: Bool) async throws -> PageAccess {
        try await send(.put, Self.pagePath(pageId, "inheritance"), body: ["inherits": .bool(inherits)])
    }

    /// Without `email` it is for everybody who gets the link.
    public func invite(to pageId: String, email: String?, as role: MemoRole) async throws -> NewInvite {
        var body: JSON = ["role": .string(role.rawValue)]
        if let email { body = body.merging(["email": .string(email)]) }
        return try await send(.post, Self.pagePath(pageId, "invites"), body: body)
    }

    /// Takes an invite back, or refuses one that the user got.
    public func removeInvite(_ id: String) async throws { try await perform(.delete, "/api/memo/invites/\(id)") }
    public func readReceivedInvites() async throws -> [ReceivedInvite] { try await send(.get, "/api/memo/invites") }

    /// Returns the id of the page.
    public func acceptInvite(token: String) async throws -> String { try await accept(["token": .string(token)]) }
    public func acceptInvite(id: String) async throws -> String { try await accept(["id": .string(id)]) }

    private func accept(_ invite: JSON) async throws -> String {
        let accepted: Accepted = try await send(.post, "/api/memo/invites/accept", body: invite)
        return accepted.pageId
    }

    /// The hub says the same when there is no such page.
    public func requestAccess(to pageId: String, as role: MemoRole, message: String) async throws {
        var body: JSON = ["role": .string(role.rawValue)]
        if !message.isEmpty { body = body.merging(["message": .string(message)]) }
        try await perform(.post, Self.pagePath(pageId, "access-requests"), body: body)
    }

    /// `nil` refuses it, and nobody is told.
    public func answerRequest(_ id: String, as role: MemoRole?) async throws {
        try await perform(.post, "/api/memo/access-requests/\(id)", body: ["role": .optional(role?.rawValue)])
    }
}
