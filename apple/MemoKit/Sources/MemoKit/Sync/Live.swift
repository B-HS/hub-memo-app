import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

public enum LiveEvent: Hashable, Sendable {
    /// The number of the last change of the user. It also comes first after each connection.
    case changed(seq: Int)
    /// Something in the space of somebody who shares pages with the user.
    case shared
    /// The user was told of something, or has read of it on another device.
    case notification
    /// Something in the calendar of the user, wherever it was changed.
    case calendar
    /// What the user has connected a page to.
    case connected(pageId: String)
    /// Somebody has said something about a page that this device listens for, or has taken it back.
    case thread(pageId: String, threadId: String)
    /// Somebody is on a page that this device listens for, or without a state has left it.
    case presence(userId: String, clientId: String, pageId: String, state: Data?)
    /// What was written into a page that this device listens for.
    case document(pageId: String, revision: Int, schemaVersion: Int?, update: Data)

    init?(name: String, data: String) {
        let json = (try? JSON(text: data)) ?? .null
        let pageId = json["pageId"].string
        switch name {
        case "changed":
            guard let seq = json["seq"].int else { return nil }
            self = .changed(seq: seq)
        case "shared": self = .shared
        case "notification": self = .notification
        case "calendar": self = .calendar
        case "connected":
            guard let pageId else { return nil }
            self = .connected(pageId: pageId)
        case "thread":
            guard let pageId, let threadId = json["threadId"].string else { return nil }
            self = .thread(pageId: pageId, threadId: threadId)
        case "presence":
            guard let pageId, let userId = json["userId"].string, let clientId = json["clientId"].string else { return nil }
            self = .presence(userId: userId, clientId: clientId, pageId: pageId, state: json["state"].string.flatMap { Data(base64Encoded: $0) })
        case "document":
            guard let pageId, let revision = json["revision"].int, let update = json["update"].string.flatMap({ Data(base64Encoded: $0) }) else {
                return nil
            }
            self = .document(pageId: pageId, revision: revision, schemaVersion: json["schemaVersion"].int, update: update)
        default: return nil
        }
    }
}

/// Puts events together from the bytes of a `text/event-stream`.
struct EventParser {
    struct Event: Equatable { var name = "message"; var data = "" }

    private var rest = Data()
    private var event = Event()
    private var hasData = false

    mutating func read(_ bytes: Data) -> [Event] {
        rest.append(bytes)
        var events: [Event] = []
        while let end = rest.firstIndex(of: UInt8(ascii: "\n")) {
            var line = rest[rest.startIndex..<end]
            if line.last == UInt8(ascii: "\r") { line = line.dropLast() }
            if let finished = read(line: String(decoding: line, as: UTF8.self)) { events.append(finished) }
            rest = Data(rest[rest.index(after: end)...])
        }
        return events
    }

    private mutating func read(line: String) -> Event? {
        if line.isEmpty {
            defer { (event, hasData) = (Event(), false) }
            return hasData ? event : nil
        }
        let parts = line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let value = parts.count < 2 ? "" : parts[1].hasPrefix(" ") ? String(parts[1].dropFirst()) : String(parts[1])
        switch parts[0] {
        case "event": event.name = value
        case "data":
            event.data += hasData ? "\n\(value)" : value
            hasData = true
        default: break
        }
        return nil
    }
}

/// Holds one connection on which the hub sends events.
private final class EventConnection: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<LiveEvent, any Error>.Continuation
    private var parser = EventParser()

    init(_ continuation: AsyncThrowingStream<LiveEvent, any Error>.Continuation) {
        self.continuation = continuation
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        completionHandler(status == 200 ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        for event in parser.read(data) {
            if event.name == "bye" || event.name == "error" { return dataTask.cancel() }
            if let event = LiveEvent(name: event.name, data: event.data) { continuation.yield(event) }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        continuation.finish(throwing: HubError.network)
        session.finishTasksAndInvalidate()
    }
}

extension HubClient {
    /// The hub sends a sign of life more often than this.
    private static let silence: TimeInterval = 60

    func listen(to pageIds: [String], clientId: String) -> AsyncThrowingStream<LiveEvent, any Error> {
        let address = url("/api/memo/events", ["pages": pageIds.isEmpty ? nil : pageIds.joined(separator: ","), "clientId": clientId])
        let configuration = session.configuration
        configuration.timeoutIntervalForRequest = Self.silence
        configuration.timeoutIntervalForResource = .infinity
        return AsyncThrowingStream { continuation in
            var request = URLRequest(url: address)
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.setValue(Self.origin, forHTTPHeaderField: "Origin")
            let connection = URLSession(configuration: configuration, delegate: EventConnection(continuation), delegateQueue: nil)
            let task = connection.dataTask(with: request)
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }
}

/// Does something later, unless it is told not to.
@MainActor final class Delay {
    private var task: Task<Void, Never>?

    var isRunning: Bool { task != nil }

    func start(_ seconds: Double, _ work: @escaping @MainActor () -> Void) {
        task?.cancel()
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.task = nil
            work()
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
    }
}

struct LiveDelays: Sendable {
    /// After the last change of the pages, so that a walk through the list connects once.
    var change = 0.8
    /// After the app was hidden.
    var pause = 30.0
    /// After each connection in a row that broke.
    var retry = [3.0, 15, 30, 60]
}

/// Keeps one connection to the hub while the app is in use. In the background it holds none, because each one costs the hub memory.
@MainActor final class LiveListener {
    private static let maxPages = 20
    private static let lostCount = 2

    private let connect: ([String]) -> AsyncThrowingStream<LiveEvent, any Error>
    private let delays: LiveDelays
    var onEvent: (LiveEvent) -> Void = { _ in }
    /// The hub has answered, and tells what happens on these pages from now on.
    var onConnect: ([String]) -> Void = { _ in }
    /// Two connections in a row broke. The hub does not say why, so a request has to find out.
    var onLost: () -> Void = {}

    private var isAwake = false
    private var pageIds: [String] = []
    private var heardIds: [String] = []
    private var connection: Task<Void, Never>?
    private var hasAnswered = false
    private var failureCount = 0
    private let connectDelay = Delay()
    private let pauseDelay = Delay()

    init(delays: LiveDelays = LiveDelays(), connect: @escaping ([String]) -> AsyncThrowingStream<LiveEvent, any Error>) {
        self.delays = delays
        self.connect = connect
    }

    /// Connects, or goes on after `pause`.
    func wake() {
        pauseDelay.cancel()
        isAwake = true
        guard connection == nil else { return }
        failureCount = 0
        connectNow()
    }

    func pause() {
        pauseDelay.start(delays.pause) { [weak self] in self?.stop() }
    }

    func stop() {
        pauseDelay.cancel()
        isAwake = false
        disconnect()
    }

    /// The pages whose text should come at once. A page that was closed stays until the next connection.
    func setPages(_ ids: [String]) {
        pageIds = Array(ids.suffix(Self.maxPages))
        guard isAwake, connection != nil, !pageIds.allSatisfy(heardIds.contains) else { return }
        connectDelay.start(delays.change) { [weak self] in self?.connectNow() }
    }

    /// Whether the hub tells what happens on the page.
    func isHearing(_ pageId: String) -> Bool { hasAnswered && heardIds.contains(pageId) }

    private func disconnect() {
        connectDelay.cancel()
        connection?.cancel()
        connection = nil
        hasAnswered = false
    }

    private func connectNow() {
        disconnect()
        heardIds = pageIds
        let events = connect(heardIds)
        connection = Task { [weak self] in
            do {
                for try await event in events {
                    guard !Task.isCancelled else { return }
                    self?.hear(event)
                }
            } catch {}
            guard !Task.isCancelled else { return }
            self?.handleEnd()
        }
    }

    private func hear(_ event: LiveEvent) {
        failureCount = 0
        if !hasAnswered {
            hasAnswered = true
            onConnect(heardIds)
        }
        onEvent(event)
    }

    private func handleEnd() {
        connection = nil
        hasAnswered = false
        let delay = delays.retry[min(failureCount, delays.retry.count - 1)]
        failureCount += 1

        connectDelay.start(delay * Double.random(in: 0.5..<1.5)) { [weak self] in self?.connectNow() }
        if failureCount == Self.lostCount { onLost() }
    }
}
