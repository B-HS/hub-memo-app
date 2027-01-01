import Foundation

/// What was chosen in a text. The places stay right while others write, and the quote is there to find them again.
public struct ThreadAnchor: Codable, Hashable, Sendable {
    /// The hub takes no longer one.
    public static let maxQuote = 1000

    public var quote: String
    public var start: String?
    public var end: String?

    public init(quote: String, start: Data? = nil, end: Data? = nil) {
        self.quote = quote
        self.start = start?.base64EncodedString()
        self.end = end?.base64EncodedString()
    }
}

/// Where a conversation begins. Without a block or a property it is about the whole page.
public struct ThreadPlace: Hashable, Sendable {
    public var blockId: String?
    public var anchor: ThreadAnchor?
    public var propertyId: String?

    public init(blockId: String? = nil, anchor: ThreadAnchor? = nil, propertyId: String? = nil) {
        self.blockId = blockId
        self.anchor = anchor
        self.propertyId = propertyId
    }
}

/// What takes the place of the text of a block, what should stand below a block, or that a block should go.
public enum NewSuggestion: Hashable, Sendable {
    case edit(String)
    case insert(markdown: String, afterId: String)
    case delete

    var json: JSON {
        switch self {
        case .edit(let text): ["type": "edit", "text": .string(text)]
        case .insert(let markdown, let id): ["type": "insert", "markdown": .string(markdown), "position": ["after": .string(id)]]
        case .delete: ["type": "delete"]
        }
    }
}

/// One conversation about a page, with all that was said in it.
public struct MemoThread: Decodable, Hashable, Sendable, Identifiable {
    public enum State: String, CaseIterable, Sendable { case open, resolved }
    public enum Outcome: String, Decodable, Sendable { case accepted, rejected }

    public struct Reaction: Decodable, Hashable, Sendable {
        public var emoji: String
        public var people: [MemoPerson?]
    }

    public struct Comment: Decodable, Hashable, Sendable, Identifiable {
        public var id: String
        /// `nil` stands for somebody whose account is gone.
        public var author: MemoPerson?
        public var text: String
        public var reactions: [Reaction]
        public var editedAt: String?
        public var createdAt: String
    }

    public struct Suggestion: Decodable, Hashable, Sendable {
        public enum Kind: String, Decodable, Sendable { case edit, insert, delete }

        public var type: Kind
        public var text: String?
        public var markdown: String?
        /// What the block said when this was suggested.
        public var before: String?
    }

    public var id: String
    public var pageId: String
    public var blockId: String?
    public var propertyId: String?
    public var anchor: ThreadAnchor?
    public var suggestion: Suggestion?
    public var outcome: Outcome?
    public var author: MemoPerson?
    public var resolvedAt: String?
    public var createdAt: String
    public var comments: [Comment]

    public var state: State { resolvedAt == nil ? .open : .resolved }
    public var isAboutText: Bool { blockId != nil || anchor != nil }
    /// Whether somebody still has to say yes or no to it.
    public var isWaiting: Bool { suggestion != nil && outcome == nil && resolvedAt == nil }
}

extension MemoPage {
    /// The hub keeps no word about a page that it cannot read, or that has no text. A page that it does not know yet has none either.
    public var hasComments: Bool { kind == .page && !isLocked && trashedAt == nil && seq > 0 }
}

// MARK: - Mentions and files

/// The names after an `@` in a comment, which the hub reads as links.
public enum CommentText {
    /// Everybody who may see the page, in the addresses of the hub.
    public static let everybody = "all"
    public static let maxLength = 10_000

    public struct File: Hashable, Sendable, Identifiable {
        public var id: String
        public var name: String

        public init(id: String, name: String) {
            self.id = id
            self.name = name
        }
    }

    private static func escape(_ text: String) -> String { text.replacing(/[\[\]\\]/) { "\\\($0.output)" } }
    private static func unescape(_ text: some StringProtocol) -> String { String(text).replacing(/\\(.)/) { $0.output.1 } }

    /// Writes the names after an `@` as links. Longer names go first, because one may begin like another.
    public static func encode(_ text: String, _ people: [MemoPerson]) -> String {
        let people = people.filter { !$0.name.isEmpty }.sorted { $0.name.count > $1.name.count }
        var (written, rest) = ("", text[...])
        while let start = rest.firstIndex(of: "@") {
            let after = rest[rest.index(after: start)...]
            written += rest[..<start]
            if let person = people.first(where: { after.hasPrefix($0.name) }) {
                written += "[@\(escape(person.name))](/app/u/\(person.id))"
                rest = after.dropFirst(person.name.count)
            } else {
                written += "@"
                rest = after
            }
        }
        return written + rest
    }

    /// Writes a comment as it was typed. The people come along, because some of them may not see the page anymore.
    public static func decode(_ text: String) -> (text: String, people: [MemoPerson]) {
        let mention = /\[@((?:\\.|[^\]\\])*)\]\(\/app\/u\/([^)\s]+)\)/
        let people = text.matches(of: mention).map { MemoPerson(id: String($0.output.2), name: unescape($0.output.1), image: nil) }
        return (text.replacing(mention) { "@\(unescape($0.output.1))" }, people)
    }

    /// Takes the files out of a comment, so that they show below its words.
    public static func splitFiles(_ text: String) -> (text: String, files: [File]) {
        let link = /!?\[((?:\\.|[^\]\\])*)\]\(\/app\/f\/([^)\s]+)\)/
        let files = text.matches(of: link).map { File(id: String($0.output.2), name: unescape($0.output.1)) }
        if files.isEmpty { return (text, []) }
        return (text.replacing(link, with: "").replacing(/\n{3,}/, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines), files)
    }

    /// Puts the files behind the words, each on a line of its own.
    public static func join(_ text: String, _ files: [File]) -> String {
        let links = files.map { "[\(escape($0.name.replacing(/\s*[\r\n]+\s*/, with: " ")))](/app/f/\($0.id))" }.joined(separator: "\n")
        return [text, links].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The name that is being typed at the end of a text.
    public static func query(in text: String) -> String? { text.firstMatch(of: /(?:^|\s)@([^\n@]{0,40})$/).map { String($0.output.1) } }

    /// The people whose name goes on like that, with those whose name begins so first.
    public static func people(_ people: [MemoPerson], like query: String) -> [MemoPerson] {
        let query = query.lowercased()
        let found = people.filter { query.isEmpty || $0.name.lowercased().contains(query) }
        return found.filter { $0.name.lowercased().hasPrefix(query) } + found.filter { !$0.name.lowercased().hasPrefix(query) }
    }
}

// MARK: - Requests

/// What people say about pages. Every answer holds the whole conversation.
extension HubClient {
    struct ThreadList: Decodable, Sendable {
        var items: [MemoThread]
        var nextCursor: String?
    }

    private static func threadPath(_ id: String, _ rest: String = "") -> String { "/api/memo/threads/\(id)\(rest)" }
    private static func commentPath(_ id: String, _ rest: String = "") -> String { "/api/memo/comments/\(id)\(rest)" }

    func readThreads(of pageId: String, _ state: MemoThread.State, after cursor: String?) async throws -> ThreadList {
        try await send(.get, Self.pagePath(pageId, "threads"), query: ["state": state.rawValue, "cursor": cursor])
    }

    func readThread(_ id: String) async throws -> MemoThread { try await send(.get, Self.threadPath(id)) }

    func startThread(_ id: String, about pageId: String, _ place: ThreadPlace, text: String, _ suggestion: NewSuggestion?) async throws -> MemoThread {
        var body: [String: JSON] = ["id": .string(id)]
        body["blockId"] = place.blockId.map(JSON.string)
        body["propertyId"] = place.propertyId.map(JSON.string)
        body["anchor"] = try place.anchor.map { try JSON(encoding: $0) }
        body["suggestion"] = suggestion?.json
        if !text.isEmpty { body["comment"] = ["text": .string(text)] }
        return try await send(.post, Self.pagePath(pageId, "threads"), body: .object(body))
    }

    func settleThread(_ id: String, isResolved: Bool) async throws -> MemoThread { try await send(.patch, Self.threadPath(id), body: ["isResolved": .bool(isResolved)]) }
    func answerSuggestion(_ id: String, _ outcome: MemoThread.Outcome) async throws -> MemoThread { try await send(.patch, Self.threadPath(id), body: ["outcome": .string(outcome.rawValue)]) }
    func removeThread(_ id: String) async throws { try await perform(.delete, Self.threadPath(id)) }

    /// The id keeps an answer that is sent twice from standing there twice.
    func reply(to threadId: String, _ text: String, id: String) async throws -> MemoThread {
        try await send(.post, Self.threadPath(threadId, "/comments"), body: ["id": .string(id), "text": .string(text)])
    }

    func changeComment(_ id: String, _ text: String) async throws -> MemoThread { try await send(.patch, Self.commentPath(id), body: ["text": .string(text)]) }
    func removeComment(_ id: String) async throws { try await perform(.delete, Self.commentPath(id)) }

    func react(to commentId: String, _ emoji: String, isGiven: Bool) async throws -> MemoThread {
        let name = emoji.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return try await send(isGiven ? .put : .delete, Self.commentPath(commentId, "/reactions/\(name)"))
    }
}
