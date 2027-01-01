import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif

/// A model that runs on this computer and speaks the way of OpenAI. Neither the address nor the key ever leaves this device.
public struct LocalModel: Codable, Hashable, Sendable {
    /// Where Ollama listens.
    public static let example = "http://localhost:11434"
    private static let hosts: Set = ["localhost", "127.0.0.1"]
    private static let timeout: TimeInterval = 10

    public var address: String
    public var key: String
    public var modelId: String

    public init(address: String, key: String = "", modelId: String = "") { (self.address, self.key, self.modelId) = (address, key, modelId) }

    /// The address without what comes after the port, or `nil` for one that is not on this computer.
    public static func read(address: String) -> String? {
        guard let parts = URLComponents(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), parts.scheme?.lowercased() == "http",
            let host = parts.host?.lowercased(), hosts.contains(host)
        else { return nil }
        return "http://\(host)\(parts.port.map { ":\($0)" } ?? "")"
    }

    public static let unreachable = HubError(code: "LOCAL_MODEL_UNREACHABLE", status: 0)
    static func refused(_ status: Int) -> HubError { HubError(code: "LOCAL_MODEL_REFUSED", status: status) }

    private func request(_ path: String, _ body: JSON? = nil) throws -> URLRequest {
        guard let url = URL(string: "\(address)/v1\(path)") else { throw Self.unreachable }
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = Data(body.text.utf8)
        }
        return request
    }

    private struct Models: Decodable {
        struct Model: Decodable { var id: String }
        var data: [Model]
    }

    /// The names of the models there, which also shows that it can be reached.
    public func readModels() async throws -> [String] {
        var request = try request("/models")
        request.timeoutInterval = Self.timeout
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession(configuration: .ephemeral).data(for: request) } catch { throw Self.unreachable }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw Self.refused(status) }
        guard let models = try? JSONDecoder().decode(Models.self, from: data) else { throw HubError.invalidResponse }
        return models.data.map(\.id)
    }

    func chat(_ messages: [ChatMessage], onText: @MainActor (String) async -> Void) async throws {
        let body: JSON = ["model": .string(modelId), "messages": .array(messages.map(\.json)), "stream": true]
        let events = URLSessionConfiguration.ephemeral.events(of: try request("/chat/completions", body), silence: 600) { _, response in Self.refused(response.statusCode) }
        do {
            for try await event in events {
                if event.data == "[DONE]" { return }
                let chunk: JSON = (try? event.read()) ?? .null
                if let text = chunk["choices"].array?.first?["delta"]["content"].string, !text.isEmpty { await onText(text) }
            }
            if Task.isCancelled { throw CancellationError() }
        } catch let error as HubError where error.isNetwork { throw Self.unreachable }
    }
}
