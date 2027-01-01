import Foundation

#if canImport(FoundationNetworking)
    import FoundationNetworking
#endif
#if canImport(CryptoKit)
    import CryptoKit
#endif

/// The requests that carry the contents of files.
protocol FileAPI: Sendable {
    func readFile(_ id: String) async throws -> MemoFile
    /// Loads what an address of `readFile` has into a file for a while.
    func loadContent(_ address: String) async throws -> URL
    /// Tells the hub of a file and sends its content, unless the hub has the same content already.
    func sendFile(_ file: StoredFile, content: URL, onProgress: @escaping @Sendable (Int) -> Void) async throws
}

extension HubClient: FileAPI {
    private static let filesPath = "/api/memo/files"

    private struct Ticket: Decodable, Sendable {
        var assetId: Int
        var s3Key: String
        var uploadToken: String
    }

    private struct Prepared: Decodable, Sendable { var upload: Ticket? }

    private struct FileList: Decodable, Sendable {
        var items: [MemoFile]
        var nextCursor: String?
    }

    private struct Heard: Decodable, Sendable { var transcript: [SpokenPart]? }

    private static func filePath(_ id: String) -> String { "\(filesPath)/\(escape(id))" }

    public func readFile(_ id: String) async throws -> MemoFile { try await send(.get, Self.filePath(id)) }

    /// Large files have no address of their own. The hub hands them out itself, at a path.
    public func contentURL(_ address: String) -> URL? { URL(string: address, relativeTo: base)?.absoluteURL }

    /// Only the hub itself needs the session.
    public func headers(for url: URL) -> [String: String] {
        guard url.host() == base.host(), let cookies = session.configuration.httpCookieStorage?.cookies(for: url) else { return [:] }
        return HTTPCookie.requestHeaderFields(with: cookies)
    }

    func loadContent(_ address: String) async throws -> URL {
        guard let url = contentURL(address) else { throw HubError.invalidResponse }
        let found: (url: URL, response: URLResponse)
        do {
            found = try await (url.host() == base.host() ? session : Self.plainSession).download(from: url)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw HubError.network
        }
        guard let response = found.response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else {
            throw HubError(code: HubError.invalidResponse.code, status: (found.response as? HTTPURLResponse)?.statusCode ?? 500)
        }
        return found.url
    }

    /// Neither the address of a content nor the ticket of an upload needs the session.
    private static let plainSession = URLSession(configuration: .ephemeral)

    func sendFile(_ file: StoredFile, content: URL, onProgress: @escaping @Sendable (Int) -> Void) async throws {
        let info = file.info
        let hash = try await Task.detached { try Self.hash(content) }.value
        var body: JSON = [
            "id": .string(file.id), "kind": .string(info.kind.rawValue), "name": .string(info.name),
            "mimeType": .string(info.mimeType ?? ""), "sizeBytes": .number(Double(info.sizeBytes ?? 0)), "fileHash": .string(hash),
            "width": .optional(info.width), "height": .optional(info.height), "durationMs": .optional(info.durationMs),
        ]
        if let pageId = file.pageId { body["pageId"] = .string(pageId) }
        let prepared: Prepared = try await send(.post, "\(Self.filesPath)/prepare", body: body)
        guard let ticket = prepared.upload else { return }

        let boundary = UUID().uuidString
        let form = try await Task.detached { try Self.writeForm(ticket, info, content, boundary) }.value
        defer { try? FileManager.default.removeItem(at: form) }
        var request = URLRequest(url: url("/upload"))
        request.httpMethod = HubMethod.post.rawValue
        request.setValue(Self.origin, forHTTPHeaderField: "Origin")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let answer: (data: Data, response: URLResponse)
        do {
            answer = try await Self.plainSession.upload(for: request, fromFile: form, delegate: UploadProgress(onProgress))
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw HubError.network
        }
        try Self.checkUpload(answer.data, (answer.response as? HTTPURLResponse)?.statusCode ?? 500)
    }

    /// A 401 of the upload server means a bad ticket and not an ended login.
    static func checkUpload(_ data: Data, _ status: Int) throws {
        let answer = (try? JSONDecoder().decode(JSON.self, from: data)) ?? .null
        let isGood = (200..<300).contains(status)
        if isGood, answer["success"].bool == true { return }
        guard !isGood || answer["success"].bool == false else { throw HubError.invalidResponse }
        let code = answer["code"].string ?? "UPLOAD_FAILED"
        throw HubError(code: status == 401 || code == "UNAUTHORIZED" ? "UPLOAD_FAILED" : code, status: status, message: answer["error"].string)
    }

    static func hash(_ url: URL) throws -> String {
        #if canImport(CryptoKit)
            var hash = SHA256()
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            while let part = try handle.read(upToCount: 4_194_304), !part.isEmpty { hash.update(data: part) }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        #else
            throw HubError.invalidResponse
        #endif
    }

    /// The ticket goes first, so that the hub can check it before it takes the file.
    private static func writeForm(_ ticket: Ticket, _ info: FileInfo, _ content: URL, _ boundary: String) throws -> URL {
        let form = FileManager.default.temporaryDirectory.appending(path: "upload-\(boundary)")
        _ = FileManager.default.createFile(atPath: form.path, contents: nil)
        let output = try FileHandle(forWritingTo: form)
        defer { try? output.close() }
        func write(_ text: String) throws { try output.write(contentsOf: Data(text.utf8)) }
        for (name, value) in [("assetId", String(ticket.assetId)), ("s3Key", ticket.s3Key), ("uploadToken", ticket.uploadToken)] {
            try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        let name = info.name.replacing("\"", with: "%22").replacing("\r", with: "%0D").replacing("\n", with: "%0A")
        let type = info.mimeType ?? "application/octet-stream"
        try write("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n")
        let input = try FileHandle(forReadingFrom: content)
        defer { try? input.close() }
        while let part = try input.read(upToCount: 4_194_304), !part.isEmpty { try output.write(contentsOf: part) }
        try write("\r\n--\(boundary)--\r\n")
        return form
    }

    /// What the texts of the memos have, the newest first.
    public func listFiles(_ kind: FileKind?, after cursor: String?) async throws -> (files: [MemoFile], nextCursor: String?) {
        let list: FileList = try await send(.get, Self.filesPath, query: ["kind": kind?.rawValue, "cursor": cursor, "limit": "60"])
        return (list.items, list.nextCursor)
    }

    public func renameFile(_ id: String, _ name: String) async throws {
        try await perform(.patch, Self.filePath(id), body: ["name": .string(name)])
    }

    /// Takes the file out of every text. Nothing brings it back.
    public func removeFile(_ id: String) async throws { try await perform(.delete, Self.filePath(id)) }

    /// What was heard in a sound. The hub also looks through it in a search.
    public func readTranscript(_ id: String) async throws -> [SpokenPart] {
        let heard: Heard = try await send(.get, Self.filePath(id))
        return heard.transcript ?? []
    }

    /// What a device has read in a picture or a document. The hub looks through it in a search.
    public func writeText(_ id: String, _ text: String) async throws { try await perform(.patch, Self.filePath(id), body: ["text": .string(text)]) }

    public func writeTranscript(_ id: String, _ parts: [SpokenPart]) async throws {
        try await perform(.patch, Self.filePath(id), body: ["transcript": try JSON(encoding: parts)])
    }
}

private final class UploadProgress: NSObject, URLSessionTaskDelegate {
    private let onProgress: @Sendable (Int) -> Void

    init(_ onProgress: @escaping @Sendable (Int) -> Void) { self.onProgress = onProgress }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData sent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend total: Int64) {
        if total > 0 { onProgress(Int((Double(totalBytesSent) / Double(total) * 100).rounded())) }
    }
}
