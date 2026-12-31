import Foundation
import Observation

/// A question whose answer is on its way, or did not come.
public struct AskRun: Sendable {
    public let question: String
    public let scope: JSON
    public fileprivate(set) var found: AskFound?
    public fileprivate(set) var text = ""
    public fileprivate(set) var error: (any Error)?

    public var isRunning: Bool { error == nil }
}

/// The AIs that can answer, the conversations with them and the answers on their way. An answer goes on while the user looks at something else.
@MainActor @Observable public final class AskRoom {
    /// What the hub answers without asking a model. It is the same sentence in every language.
    private static let nothingFound = "메모에서 찾지 못했습니다."

    public private(set) var asks: [Ask]?
    public private(set) var cursor: String?
    public private(set) var hasMissedAsks = false
    public private(set) var providers: [AIProvider]?
    public private(set) var hasMissedProviders = false
    public private(set) var isReadingModels = false
    private var models: [AIProvider.Name: [AIModel]] = [:]
    private var messages: [String: [AskMessage]] = [:]
    private var missed: Set<String> = []
    private var runs: [String: AskRun] = [:]
    /// A model on this computer, which only a Mac has.
    public var localModel: LocalModel?
    /// The name of a model on this computer among the others.
    public var localLabel = ""
    public var chosenId: String?
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored let hub: HubClient

    public init(hub: HubClient) { self.hub = hub }

    // MARK: - Who answers

    public var choices: [AIChoice] {
        let known = (providers ?? []).filter { $0.status == .active }.flatMap { connection in
            (models[connection.provider] ?? []).map {
                AIChoice(provider: connection.provider.rawValue, modelId: $0.modelId, label: "\(connection.provider.title) · \($0.displayName)")
            }
        }
        return known + (localModel.map { [AIChoice(provider: AIChoice.local, modelId: $0.modelId, label: "\(localLabel) · \($0.modelId)")] } ?? [])
    }
    public var chosen: AIChoice? { choices.first { $0.id == chosenId } ?? choices.first }
    /// Whether there is anything to ask at all. Models that could not be listed do not count.
    public var hasAny: Bool { localModel != nil || (providers ?? []).contains { $0.status == .active } }
    public var isLoading: Bool { isReadingModels || (providers == nil && !hasMissedProviders) }

    /// Asks the hub again who is connected. Models that are known are not asked for again.
    public func readProviders(isFresh: Bool = false) async {
        if !isFresh, providers != nil || isReadingModels { return }
        isReadingModels = true
        defer { isReadingModels = false }
        do {
            let found = try await hub.readProviders()
            for connection in found where connection.status == .active && models[connection.provider] == nil {
                models[connection.provider] = (try? await hub.readModels(of: connection.provider)) ?? []
            }
            for connection in found where connection.status != .active { models[connection.provider] = nil }
            (providers, hasMissedProviders) = (found, false)
        } catch { if !Task.isCancelled { hasMissedProviders = true } }
    }

    public func connect(_ provider: AIProvider.Name, key: String) async throws {
        try await hub.connect(provider, key: key)
        models[provider] = nil
        await readProviders(isFresh: true)
    }

    public func setStatus(of connection: AIProvider, isActive: Bool) async throws {
        defer { Task { await readProviders(isFresh: true) } }
        try await hub.setStatus(of: connection, isActive: isActive)
    }

    public func disconnect(_ connection: AIProvider) async throws {
        defer { Task { await readProviders(isFresh: true) } }
        try await hub.disconnect(connection)
        models[connection.provider] = nil
    }

    /// Asks a model once, through the hub with the key of the user or on this computer.
    public func chat(_ choice: AIChoice, _ messages: [ChatMessage], onText: @MainActor (String) async -> Void) async throws {
        guard choice.isLocal else { return try await hub.chat(choice, messages, onText: onText) }
        guard let localModel else { throw LocalModel.unreachable }
        try await localModel.chat(messages, onText: onText)
    }

    // MARK: - Conversations

    public func ask(_ id: String) -> Ask? { asks?.first { $0.id == id } }

    public func readAsks(isMore: Bool = false) async {
        hasMissedAsks = false
        do {
            let found = try await hub.readAsks(after: isMore ? cursor : nil)
            let known = isMore ? asks ?? [] : []
            asks = known + found.items.filter { item in !known.contains { $0.id == item.id } }
            cursor = found.nextCursor
        } catch { if !Task.isCancelled { hasMissedAsks = true } }
    }

    public func change(_ id: String, title: String? = nil, scope: JSON? = nil) async throws {
        var changes: [String: JSON] = [:]
        changes["title"] = title.map(JSON.string)
        changes["scope"] = scope
        let changed = try await hub.changeAsk(id, .object(changes))
        asks = asks?.map { $0.id == id ? changed : $0 }
    }

    public func remove(_ id: String) async throws {
        try await hub.removeAsk(id)
        cancel(id)
        messages[id] = nil
        asks?.removeAll { $0.id == id }
    }

    /// `nil` until the hub has answered.
    public func messages(of askId: String) -> [AskMessage]? { messages[askId] }
    public func hasMissedMessages(of askId: String) -> Bool { missed.contains(askId) }

    public func readMessages(of askId: String) async {
        missed.remove(askId)
        do {
            let found = try await hub.readMessages(of: askId)
            if runs[askId] == nil || messages[askId] == nil { messages[askId] = found }
        } catch { if !Task.isCancelled { missed.insert(askId) } }
    }

    // MARK: - Asking

    public func run(of askId: String) -> AskRun? { runs[askId] }

    /// Asks and keeps the answer. A failure stays with the question until it is asked again or put away.
    public func ask(_ askId: String, _ question: String, _ choice: AIChoice, scope: JSON = .null) {
        tasks[askId]?.cancel()
        runs[askId] = AskRun(question: question, scope: scope)
        let isNew = messages[askId]?.isEmpty ?? true
        tasks[askId] = Task {
            do {
                if isNew { try await hub.addAsk(askId, scope) }
                let answer = try await choice.isLocal ? askLocal(askId, question) : askHub(askId, question, choice)
                try Task.checkCancellation()
                keep(answer, question, in: askId)
            } catch {
                if !Task.isCancelled { runs[askId]?.error = error }
            }
        }
    }

    private func askHub(_ askId: String, _ question: String, _ choice: AIChoice) async throws -> AskMessage {
        struct Delta: Decodable { var text: String }
        for try await event in try hub.ask(askId, question, choice) {
            try Task.checkCancellation()
            switch event.name {
            case "sources": runs[askId]?.found = try event.read()
            case "delta": runs[askId]?.text += try event.read(as: Delta.self).text
            case "done": return try event.read()
            default: break
            }
        }
        throw HubError.interrupted
    }

    private func askLocal(_ askId: String, _ question: String) async throws -> AskMessage {
        guard let localModel else { throw LocalModel.unreachable }
        let prompt = try await hub.makePrompt(for: askId, question)
        let found = AskFound(usedVectors: prompt.usedVectors, coverage: prompt.coverage, sources: prompt.sources)
        runs[askId]?.found = found
        var content = prompt.messages.isEmpty ? Self.nothingFound : ""
        if !prompt.messages.isEmpty {
            try await localModel.chat([ChatMessage(.system, prompt.system)] + prompt.messages) { text in
                content += text
                runs[askId]?.text += text
            }
        }
        if content.allSatisfy(\.isWhitespace) { throw HubError.invalidResponse }
        return try await hub.addAnswer(to: askId, question, content, modelId: localModel.modelId, found)
    }

    private func keep(_ answer: AskMessage, _ question: String, in askId: String) {
        if !(messages[askId] ?? []).contains(where: { $0.id == answer.id }) {
            messages[askId, default: []] += [AskMessage(id: "question-\(answer.id)", role: .user, content: question, sources: []), answer]
        }
        runs[askId] = nil
        tasks[askId] = nil
        Task { await readAsks() }
    }

    /// Stops an answer or puts a failed question away. The hub keeps nothing of either.
    public func cancel(_ askId: String) {
        tasks[askId]?.cancel()
        (tasks[askId], runs[askId]) = (nil, nil)
    }
}

/// One answer that comes piece by piece. A new question ends the one before.
@MainActor @Observable public final class AIAnswer {
    public enum Status: Sendable { case idle, writing, done, failed }

    public private(set) var status = Status.idle
    public private(set) var text = ""
    public private(set) var error: (any Error)?
    @ObservationIgnored private var task: Task<Void, Never>?

    public init() {}

    /// `onDone` gets the whole answer.
    public func ask(_ room: AskRoom, _ choice: AIChoice, _ messages: [ChatMessage], onDone: ((String) -> Void)? = nil) {
        task?.cancel()
        (status, text, error) = (.writing, "", nil)
        task = Task {
            do {
                try await room.chat(choice, messages) { piece in if !Task.isCancelled { text += piece } }
                try Task.checkCancellation()
                if text.allSatisfy(\.isWhitespace) { throw HubError.invalidResponse }
                status = .done
                onDone?(text)
            } catch {
                if !Task.isCancelled { (status, self.error) = (.failed, error) }
            }
        }
    }

    public func stop() {
        task?.cancel()
        if status == .writing { status = text.isEmpty ? .idle : .done }
    }
}

/// The values of many rows, some at a time. What has come stays when it is stopped or fails.
@MainActor @Observable public final class AIFill {
    public enum Status: Sendable { case idle, filling, done }

    public private(set) var status = Status.idle
    public private(set) var doneCount = 0
    public private(set) var cells: [(rowId: String, value: RowValue)] = []
    public private(set) var error: (any Error)?
    @ObservationIgnored private var task: Task<Void, Never>?

    public init() {}

    public func start(_ room: AskRoom, _ choice: AIChoice, _ fill: FillTask, _ rows: [FillTask.Row], withText: Bool) {
        task?.cancel()
        (status, doneCount, cells, error) = (.filling, 0, [], nil)
        task = Task {
            do {
                for from in stride(from: 0, to: rows.count, by: FillTask.batch) {
                    var batch = Array(rows[from..<min(from + FillTask.batch, rows.count)])
                    // A page whose text cannot be read is asked about without it.
                    if withText { for index in batch.indices { batch[index].text = (try? await room.hub.readMarkdown(of: batch[index].id)) ?? "" } }
                    var answer = ""
                    try await room.chat(choice, fill.messages(for: batch)) { answer += $0 }
                    try Task.checkCancellation()
                    cells += fill.read(answer, for: batch)
                    doneCount = from + batch.count
                }
            } catch { if !Task.isCancelled { self.error = error } }
            if !Task.isCancelled { status = .done }
        }
    }

    public func stop() {
        task?.cancel()
        if status == .filling { status = .done }
    }
}
