import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// One event of an answer that comes piece by piece.
struct StreamEvent: Sendable {
    var name: String
    var data: String

    func read<Value: Decodable>(as type: Value.Type = Value.self) throws -> Value {
        guard let value = try? JSONDecoder().decode(Value.self, from: Data(data.utf8)) else { throw HubError.invalidResponse }
        return value
    }
}

/// Reads one answer. A refusal comes as a whole, with what the server says about it.
private final class AnswerConnection: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let continuation: AsyncThrowingStream<StreamEvent, any Error>.Continuation
    private let refuse: @Sendable (Data, HTTPURLResponse) -> any Error
    private var parser = EventParser()
    private var refusal: HTTPURLResponse?
    private var rest = Data()

    init(_ continuation: AsyncThrowingStream<StreamEvent, any Error>.Continuation, refuse: @escaping @Sendable (Data, HTTPURLResponse) -> any Error) {
        (self.continuation, self.refuse) = (continuation, refuse)
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        if let response = response as? HTTPURLResponse, !(200..<300).contains(response.statusCode) { refusal = response }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        if refusal != nil { return rest.append(data) }
        for event in parser.read(data) { continuation.yield(StreamEvent(name: event.name, data: event.data)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let refusal, error == nil { continuation.finish(throwing: refuse(rest, refusal)) } else { continuation.finish(throwing: error.map { _ in HubError.network }) }
        session.finishTasksAndInvalidate()
    }
}

extension HubError {
    /// The connection was cut before the server said that the answer is complete.
    public static let interrupted = HubError(code: "AI_STREAM_INTERRUPTED", status: 0)
}

extension URLSessionConfiguration {
    /// Sends a request and gives the events of the answer one by one. Leaving the loop closes the connection.
    func events(of request: URLRequest, silence: TimeInterval = 180, refuse: @escaping @Sendable (Data, HTTPURLResponse) -> any Error)
        -> AsyncThrowingStream<StreamEvent, any Error>
    {
        timeoutIntervalForRequest = silence
        timeoutIntervalForResource = .infinity
        return AsyncThrowingStream { continuation in
            var request = request
            request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
            request.timeoutInterval = silence
            let session = URLSession(configuration: self, delegate: AnswerConnection(continuation, refuse: refuse), delegateQueue: nil)
            let task = session.dataTask(with: request)
            continuation.onTermination = { _ in task.cancel() }
            task.resume()
        }
    }
}

extension HubClient {
    /// The events of an answer up to its end. An error on the way ends it too.
    func answer(_ path: String, _ body: JSON) throws -> AsyncThrowingStream<StreamEvent, any Error> {
        let events = session.configuration.events(of: try request(.post, path, body: body)) { data, response in
            do {
                try Self.check(data, response)
                return HubError.invalidResponse
            } catch { return error }
        }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        if event.name == "error" {
                            let error: JSON = try event.read()
                            throw HubError(code: error["code"].string ?? "INVALID_RESPONSE", status: 500, message: error["message"].string)
                        }
                        continuation.yield(event)
                        if event.name == "done" { return continuation.finish() }
                    }
                    continuation.finish(throwing: Task.isCancelled ? CancellationError() : HubError.interrupted)
                } catch { continuation.finish(throwing: Task.isCancelled ? CancellationError() : error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
