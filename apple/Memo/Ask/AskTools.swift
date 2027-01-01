import MemoKit
import SwiftUI

extension Words {
    /// Says why a question or a connection to an AI failed.
    func trouble(withAI error: any Error) -> String {
        let key =
            switch (error as? HubError)?.code {
            case "NETWORK", "SERVICE_UNAVAILABLE": "askOffline"
            case "RATE_LIMITED": "askTooMany"
            case "VALIDATION_ERROR": "askRefused"
            case "AI_PROVIDER_NEEDS_REAUTH", "AI_PROVIDER_NOT_FOUND": "aiNeedsKey"
            case "AI_CREDENTIALS_INVALID": "aiKeyRefused"
            case "MEMO_LIMIT_REACHED": "askFull"
            case HubError.interrupted.code: "askInterrupted"
            case LocalModel.unreachable.code: "app.aiLocalUnreachable"
            case "LOCAL_MODEL_REFUSED": "aiLocalRefused"
            default: "askFailed"
            }
        return self(key)
    }
}

/// What the user can do with conversations, answers and the AIs that write them. All of it needs a connection. The user is told why something did not work.
struct AskCommands {
    static let connections = URL(string: "https://gumyo.net/manage/connections/ai")!
    private static let maxTitle = 60

    let session: MemoSession
    let navigator: Navigator
    let toasts: Toasts
    let words: Words

    private var room: AskRoom { session.asks }

    private func run(_ failure: String, _ task: () async throws -> Void) async -> Bool {
        do {
            try await task()
            return true
        } catch {
            toasts.fail(words(failure))
            return false
        }
    }

    func rename(_ ask: Ask, to title: String) async -> Bool { await run("askChangeFailed") { try await room.change(ask.id, title: title) } }
    func changeRange(of askId: String, to range: AskRange) async -> Bool { await run("askChangeFailed") { try await room.change(askId, scope: range.scope) } }
    func remove(_ ask: Ask) async -> Bool { await run("askChangeFailed") { try await room.remove(ask.id) } }

    /// Makes a memo of an answer, named after the question.
    func save(_ answer: AskMessage, to question: String) async {
        let title = String(question.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(Self.maxTitle))
        _ = await run("askSaveFailed") {
            let id = try await session.hub.createPage(title: title, markdown: markdown(answer))
            await session.store.sync()
            toasts.offer(words("askSaved"), words("quickNoteOpen")) { navigator.open(.page(PagePlace(pageId: id))) }
        }
    }

    /// Writes an answer below the text of a memo.
    func insert(_ answer: AskMessage, into page: MemoPage) async {
        _ = await run("askSaveFailed") {
            await session.store.sync()
            try await session.hub.append(markdown: markdown(answer), to: page.id)
            await session.store.sync()
            toasts.show(words("askInserted"))
        }
    }

    private func markdown(_ answer: AskMessage) -> String { AnswerText.markdown(answer.content, answer.sources, label: words("askSourcesLabel")) }

    func copy(_ text: String) {
        Clipboard.copy(text)
        toasts.show(Toast(text: words("askCopied"), kind: .success))
    }

    func setStatus(of connection: AIProvider, isActive: Bool) {
        Task { do { try await room.setStatus(of: connection, isActive: isActive) } catch { toasts.fail(words.trouble(withAI: error)) } }
    }

    func disconnect(_ connection: AIProvider) {
        Task {
            do {
                try await room.disconnect(connection)
                toasts.show(Toast(text: words("aiDisconnected"), kind: .success))
            } catch { toasts.fail(words.trouble(withAI: error)) }
        }
    }
}

@propertyWrapper struct AskTools: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words
    var wrappedValue: AskCommands { AskCommands(session: session, navigator: navigator, toasts: toasts, words: words) }
}

/// The model on this computer, which only this device knows of. Its key is in the keychain.
enum LocalModelBox {
    private static let secret = "local-model"

    static func read() -> LocalModel? {
        #if os(macOS)
            Secrets.read(secret).flatMap { try? JSONDecoder().decode(LocalModel.self, from: $0) }
        #else
            nil
        #endif
    }

    static func write(_ model: LocalModel?) { Secrets.write(secret, model.flatMap { try? JSONEncoder().encode($0) }) }
}
