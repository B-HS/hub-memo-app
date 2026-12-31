import Foundation

/// A conversation about one's own memos.
public struct Ask: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    /// The hub takes the first question when nobody has given a name.
    public var title: String?
    /// Where the hub looks for an answer. Without anything, that is every memo.
    public var scope: JSON?
    public var updatedAt: String
}

/// A part of a memo that an answer is from.
public struct AskSource: Codable, Hashable, Sendable {
    public var number: Int
    public var pageId: String
    /// `nil` when the memo is gone or in the trash, and then the quote is as well.
    public var pageTitle: String?
    /// Where the part begins.
    public var blockId: String?
    /// The beginning of the part.
    public var quote: String?
}

/// What an answer will be made from.
public struct AskFound: Decodable, Hashable, Sendable {
    /// Whether the hub also looked for the meaning, or for the words alone.
    public var usedVectors: Bool?
    /// Parts found in many memos, one memo as a whole, or one that was too long to be read as a whole.
    public var coverage: String?
    public var sources: [AskSource]

    public init(usedVectors: Bool? = nil, coverage: String? = nil, sources: [AskSource] = []) {
        (self.usedVectors, self.coverage, self.sources) = (usedVectors, coverage, sources)
    }
}

public struct AskMessage: Decodable, Hashable, Sendable, Identifiable {
    public var id: String
    public var role: ChatMessage.Role
    public var content: String
    /// Only the parts that the answer names.
    public var sources: [AskSource]
    /// Left out of questions and of answers from before the hub kept it.
    public var usedVectors: Bool?
    public var coverage: String?

    public var found: AskFound { AskFound(usedVectors: usedVectors, coverage: coverage, sources: sources) }
}

/// What a model on this device needs for an answer.
struct AskPrompt: Decodable, Sendable {
    var usedVectors: Bool
    var coverage: String?
    var sources: [AskSource]
    var system: String
    /// Empty when nothing was found, so that there is nothing to ask.
    var messages: [ChatMessage]
}

/// What the user can choose to ask about.
public enum AskRange: Hashable, Sendable {
    case all
    case page(String)
    case folder(String)
    case tag(String)

    public var scope: JSON {
        func filter(_ field: String, _ value: String) -> JSON {
            ["filter": ["match": "all", "conditions": [["field": .string(field), "operator": "any_of", "value": [.string(value)]]]]]
        }
        return switch self {
        case .all: .null
        case .page(let id): ["pageIds": [.string(id)]]
        case .folder(let id): filter("folder", id)
        case .tag(let name): filter("tag", name)
        }
    }

    /// Reads the choice back, or returns `nil` for a scope that another program has made.
    public init?(scope: JSON?) {
        let scope = scope ?? .null
        let pageIds = scope["pageIds"].array
        if !scope["filter"].isNull {
            guard pageIds?.isEmpty ?? true, let conditions = scope["filter"]["conditions"].array, conditions.count == 1, let condition = conditions.first,
                condition["operator"].string == "any_of", let values = condition["value"].array, values.count == 1, let value = values.first?.string
            else { return nil }
            switch condition["field"].string {
            case "folder": self = .folder(value)
            case "tag": self = .tag(value)
            default: return nil
            }
        } else if let pageIds {
            guard pageIds.count == 1, let id = pageIds.first?.string else { return nil }
            self = .page(id)
        } else {
            self = .all
        }
    }
}

/// How the memos are prepared for being found by their meaning.
public struct IndexSettings: Decodable, Hashable, Sendable {
    /// `nil` while the user has not agreed to it.
    public var indexer: String?
    public var pageCount: Int
    public var indexedPageCount: Int
    public var serverSeenAt: String?
}

struct AskList: Decodable, Sendable {
    var items: [Ask]
    var nextCursor: String?
}

extension HubClient {
    private static func askPath(_ id: String, _ part: String = "") -> String { "/api/memo/asks/\(escape(id))\(part)" }

    func readAsks(after cursor: String?) async throws -> AskList { try await send(.get, "/api/memo/asks", query: ["cursor": cursor, "limit": "50"]) }
    /// Starts a conversation. Sending the same id again does not make another.
    func addAsk(_ id: String, _ scope: JSON) async throws { try await perform(.post, "/api/memo/asks", body: ["id": .string(id), "scope": scope]) }
    func changeAsk(_ id: String, _ changes: JSON) async throws -> Ask { try await send(.patch, Self.askPath(id), body: changes) }
    func removeAsk(_ id: String) async throws { try await perform(.delete, Self.askPath(id)) }

    /// A conversation that nobody has begun has no messages.
    func readMessages(of askId: String) async throws -> [AskMessage] {
        do { return try await send(.get, Self.askPath(askId, "/messages")) } catch let error as HubError where error.code == "MEMO_ASK_NOT_FOUND" { return [] }
    }

    func ask(_ askId: String, _ question: String, _ choice: AIChoice) throws -> AsyncThrowingStream<StreamEvent, any Error> {
        try answer(Self.askPath(askId, "/messages"), ["content": .string(question), "provider": .string(choice.provider), "modelId": .string(choice.modelId)])
    }

    func makePrompt(for askId: String, _ question: String) async throws -> AskPrompt {
        try await send(.post, Self.askPath(askId, "/prompt"), body: ["content": .string(question)])
    }

    /// Keeps what a model on this device has answered.
    func addAnswer(to askId: String, _ question: String, _ content: String, modelId: String, _ found: AskFound) async throws -> AskMessage {
        var body: JSON = [
            "question": .string(question), "content": .string(content), "modelId": .string(modelId), "usedVectors": .bool(found.usedVectors ?? false),
            "sources": try JSON(encoding: found.sources),
        ]
        if let coverage = found.coverage { body = body.merging(["coverage": .string(coverage)]) }
        return try await send(.post, Self.askPath(askId, "/answers"), body: body)
    }

    public func readIndexSettings() async throws -> IndexSettings { try await send(.get, "/api/memo/rag/settings") }
    /// `false` stops it and deletes what was prepared.
    public func setIndexing(_ isOn: Bool) async throws -> IndexSettings {
        try await send(.put, "/api/memo/rag/settings", body: ["indexer": isOn ? "server" : .null])
    }

    /// Makes a memo with a text in the default folder.
    public func createPage(title: String, markdown: String) async throws -> String {
        let id = UUID().uuidString.lowercased()
        try await perform(.post, "/api/memo/pages", body: ["id": .string(id), "kind": "page", "title": .string(title), "markdown": .string(markdown)])
        return id
    }

    public func append(markdown: String, to pageId: String) async throws {
        try await perform(.patch, Self.pagePath(pageId, "markdown"), body: ["append": .string(markdown)])
    }
}

/// Changes the numbers in an answer, which stand for its sources. Code stays as it is.
public enum AnswerText {
    public static let anchor = "#memo-source-"

    private static func outsideCode(_ text: String, _ change: (String) -> String) -> String {
        var result = ""
        var rest = text[...]
        while let code = rest.firstMatch(of: /```[\s\S]*?(?:```|$)|`[^`\n]*`/) {
            result += change(String(rest[..<code.range.lowerBound])) + code.output
            rest = rest[code.range.upperBound...]
        }
        return result + change(String(rest))
    }

    /// Makes links of the numbers, so that a press on one can open its source. Numbers without a source stay text.
    public static func linkSources(_ text: String, _ sources: [AskSource]) -> String {
        outsideCode(text) { part in
            part.replacing(/\[(\d{1,2})\](?![(:])/) { found in
                sources.contains { $0.number == Int(found.output.1) } ? "[\(found.output.1)](\(anchor)\(found.output.1))" : String(found.output.0)
            }
        }
    }

    /// The answer as Markdown for a memo: without its numbers, and with links to the memos that it is from at the end.
    public static func markdown(_ text: String, _ sources: [AskSource], label: String) -> String {
        let text = outsideCode(text) { $0.replacing(/[ \t]*\[(\d{1,2})\](?![(:])/, with: "") }.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen: Set<String> = []
        let links = sources.compactMap { source -> String? in
            guard let title = source.pageTitle, seen.insert(source.pageId).inserted else { return nil }
            let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
            return "[\(name.isEmpty ? source.pageId : name.replacing(/[\\\[\]]/) { "\\\($0.output)" })](/app/p/\(source.pageId))"
        }
        return links.isEmpty ? text : "\(text)\n\n\(label): \(links.joined(separator: ", "))"
    }

    /// Pictures of an answer would be fetched from anywhere, so only their names stay.
    public static func withoutPictures(_ text: String) -> String { outsideCode(text) { $0.replacing(/!\[([^\]]*)\]\([^)]*\)/) { String($0.output.1) } } }
}
