import Foundation

public struct ChatMessage: Codable, Hashable, Sendable {
    public enum Role: String, Codable, Sendable { case system, user, assistant }

    public var role: Role
    public var content: String

    public init(_ role: Role, _ content: String) { (self.role, self.content) = (role, content) }

    var json: JSON { ["role": .string(role.rawValue), "content": .string(content)] }
}

/// A company whose models the hub reaches with a key of the user.
public struct AIProvider: Decodable, Hashable, Sendable, Identifiable {
    public enum Name: String, Decodable, CaseIterable, Sendable {
        case anthropic, openai, codex, ollama

        public var title: String {
            switch self {
            case .anthropic: "Claude"
            case .openai: "OpenAI"
            case .codex: "Codex"
            case .ollama: "Ollama Cloud"
            }
        }
        /// Codex takes the login of an account, which the app cannot give.
        public var takesKey: Bool { self != .codex }
    }

    public enum Status: String, Decodable, Sendable {
        case active, disabled
        case needsKey = "reauth_required"
    }

    public var id: Int
    public var provider: Name
    public var status: Status
}

public struct AIModel: Decodable, Hashable, Sendable {
    public var modelId: String
    public var displayName: String
}

/// Who answers: a model that the hub reaches with the key of the user, or one on this computer.
public struct AIChoice: Hashable, Sendable, Identifiable {
    public static let local = "local"

    public var provider: String
    public var modelId: String
    public var label: String

    public var isLocal: Bool { provider == Self.local }
    /// The choice as one word, for the settings of this device.
    public var id: String { "\(provider)/\(modelId)" }

    public init(provider: String, modelId: String, label: String) { (self.provider, self.modelId, self.label) = (provider, modelId, label) }
}

extension HubClient {
    private static let providersPath = "/api/ai/providers"

    /// Connections of a company that this app does not know are left out.
    public func readProviders() async throws -> [AIProvider] {
        let found: [JSON] = try await send(.get, Self.providersPath)
        return found.compactMap { try? JSONDecoder().decode(AIProvider.self, from: Data($0.text.utf8)) }
    }

    public func readModels(of provider: AIProvider.Name) async throws -> [AIModel] { try await send(.get, "/api/ai/\(provider.rawValue)/models") }

    /// The hub asks the company first, and refuses a key that does not work.
    public func connect(_ provider: AIProvider.Name, key: String) async throws {
        try await perform(.post, Self.providersPath, body: ["provider": .string(provider.rawValue), "credentials": ["apiKey": .string(key)]])
    }

    public func setStatus(of connection: AIProvider, isActive: Bool) async throws {
        try await perform(.patch, "\(Self.providersPath)/\(connection.id)", body: ["status": isActive ? "active" : "disabled"])
    }

    public func disconnect(_ connection: AIProvider) async throws { try await perform(.delete, "\(Self.providersPath)/\(connection.id)") }

    private struct Delta: Decodable { var text: String }

    /// Asks a model once and passes the answer on piece by piece.
    func chat(_ choice: AIChoice, _ messages: [ChatMessage], onText: @MainActor (String) async -> Void) async throws {
        let body: JSON = ["provider": .string(choice.provider), "modelId": .string(choice.modelId), "messages": .array(messages.map(\.json))]
        for try await event in try answer("/api/ai/completions/stream", body) where event.name == "delta" {
            let delta: Delta = try event.read()
            await onText(delta.text)
        }
    }
}
