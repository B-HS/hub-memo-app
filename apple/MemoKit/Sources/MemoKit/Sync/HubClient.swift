import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// Why the hub has not done something. `code` is one of the hub, or one of those below.
public struct HubError: Error, Hashable, Sendable {
    public var code: String
    public var status: Int
    public var message: String?
    public var details: JSON

    public init(code: String, status: Int, message: String? = nil, details: JSON = .null) {
        self.code = code
        self.status = status
        self.message = message
        self.details = details
    }

    /// The connection has failed.
    public static let network = HubError(code: "NETWORK", status: 0)
    public static let invalidResponse = HubError(code: "INVALID_RESPONSE", status: 500)

    public var isNetwork: Bool { code == Self.network.code }
    public var isNotFound: Bool { status == 404 }
    /// Refused credentials of an AI provider also answer with 401, so the code decides.
    public var isSignedOut: Bool { status == 401 && code == "UNAUTHORIZED" }
    /// Whether the hub does not take an edit however often it is sent. A hub that is busy or away is something else.
    public var isRefusal: Bool { [400, 403, 409, 413, 422].contains(status) }
    public var retrySeconds: Double? { details["retryAfterSeconds"].number }
}

public enum HubMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
}

/// Nothing that the app would read.
public struct Nothing: Decodable, Sendable {
    public init(from decoder: any Decoder) throws {}
}

private struct Envelope<Value: Decodable>: Decodable {
    let success: Bool?
    let data: Value
}

private struct Failure: Decodable {
    let error: JSON
}

/// Talks to the hub in the name of the user, whose session is in the cookies of `session`.
public struct HubClient: Sendable {
    public static let address = URL(string: "https://api.gumyo.net")!
    /// The hub takes requests with a session only from sites that it knows.
    static let origin = "https://memo.gumyo.net"
    public static let timeout: TimeInterval = 30

    public let base: URL
    public let session: URLSession

    public init(base: URL = HubClient.address, session: URLSession) {
        self.base = base
        self.session = session
    }

    /// Where the cookies of the app and its widgets are.
    public static func makeSession(cookies: HTTPCookieStorage = .shared) -> URLSession {
        let configuration = URLSessionConfiguration.default
        configuration.httpCookieStorage = cookies
        configuration.httpCookieAcceptPolicy = .always
        configuration.httpShouldSetCookies = true
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = timeout
        configuration.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: configuration)
    }

    public func url(_ path: String, _ query: [String: String?] = [:]) -> URL {
        var parts = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        parts.percentEncodedPath = path
        let items = query.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }.sorted { $0.name < $1.name }
        parts.queryItems = items.isEmpty ? nil : items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url!
    }

    /// A part of a path that comes from somewhere else.
    public static func escape(_ part: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_~.")
        return part.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    public func request(
        _ method: HubMethod, _ path: String, query: [String: String?] = [:], body: JSON? = nil, headers: [String: String] = [:]
    ) throws -> URLRequest {
        var request = URLRequest(url: url(path, query))
        request.httpMethod = method.rawValue
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        if let body {
            request.httpBody = try JSONEncoder().encode(body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    /// Sends a request and reads the `data` of the answer.
    public func send<Value: Decodable & Sendable>(
        _ method: HubMethod = .get, _ path: String, query: [String: String?] = [:], body: JSON? = nil, headers: [String: String] = [:],
        as type: Value.Type = Value.self
    ) async throws -> Value {
        let data = try await load(request(method, path, query: query, body: body, headers: headers)).data
        do {
            return try JSONDecoder().decode(Envelope<Value>.self, from: data.isEmpty ? Data(#"{"data":{}}"#.utf8) : data).data
        } catch {
            if type == Nothing.self { return try JSONDecoder().decode(Value.self, from: Data("{}".utf8)) }
            Log.error("hub 의 답이 계약과 다르다", path, error)
            throw HubError.invalidResponse
        }
    }

    public func perform(
        _ method: HubMethod, _ path: String, query: [String: String?] = [:], body: JSON? = nil, headers: [String: String] = [:]
    ) async throws {
        _ = try await load(request(method, path, query: query, body: body, headers: headers))
    }

    /// Sends a request and gives back the bytes of an answer that went well.
    public func load(_ request: URLRequest) async throws -> (data: Data, response: HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw HubError.network
        }
        guard let response = response as? HTTPURLResponse else { throw HubError.invalidResponse }
        try Self.check(data, response)
        return (data, response)
    }

    private static let codes = [
        400: "VALIDATION_ERROR", 401: "UNAUTHORIZED", 403: "FORBIDDEN", 404: "NOT_FOUND", 409: "CONFLICT", 413: "PAYLOAD_TOO_LARGE",
        429: "RATE_LIMITED", 502: "SERVICE_UNAVAILABLE", 503: "SERVICE_UNAVAILABLE", 504: "SERVICE_UNAVAILABLE",
    ]

    public static func check(_ data: Data, _ response: HTTPURLResponse) throws {
        let status = response.statusCode
        guard !(200..<300).contains(status) else { return }
        var details: [String: JSON] = [:]
        if status == 429 || status == 503, let seconds = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) {
            details["retryAfterSeconds"] = .number(seconds)
        }
        guard let error = try? JSONDecoder().decode(Failure.self, from: data).error, let code = error["code"].string else {
            throw HubError(code: codes[status] ?? "INVALID_RESPONSE", status: status, details: .object(details))
        }
        let known = error["details"].object ?? [:]
        throw HubError(
            code: code == "RATE_LIMIT_EXCEEDED" ? "RATE_LIMITED" : code, status: status, message: error["message"].string,
            details: .object(known.merging(details) { $1 })
        )
    }
}

public enum Log {
    public static func error(_ message: String, _ details: Any...) {
        #if DEBUG
            print("[memo]", message, details.map { "\($0)" }.joined(separator: " "))
        #endif
    }
}
