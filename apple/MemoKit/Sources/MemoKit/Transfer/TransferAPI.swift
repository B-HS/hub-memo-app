import Foundation

struct ExportedPages: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        var page: MemoPage
        /// Missing for a page without a text, and for a locked one.
        var markdown: String?
        var fileIds: [String]
    }

    var items: [Item]
    /// What did not fit into the answer.
    var remainingIds: [String]
    var missingIds: [String]
}

/// The requests that bring many memos in, or take them out.
protocol TransferAPI: FileAPI {
    /// Makes many pages at once. One that the hub refuses keeps no other from coming, and the same id never comes twice. Returns the refused ones.
    func importPages(_ pages: [JSON]) async throws -> Set<String>
    func exportPages(_ ids: [String]) async throws -> ExportedPages
    /// The first source of a database, which came with it.
    func readSourceId(of databaseId: String) async throws -> String?
    func addCsv(_ csv: String, id: String, to sourceId: String) async throws -> CsvReceipt
    func readCsv(of sourceId: String, _ viewId: String) async throws -> Data
    func writeMarkdown(_ markdown: String, to pageId: String) async throws
    func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer
    func addToBody(_ pageId: String, _ update: Data) async throws -> BodyReceipt
    /// How many bytes the files of the user may still take up.
    func readRoom() async throws -> Int
}

extension HubClient: TransferAPI {
    private struct Imported: Decodable, Sendable {
        struct Result: Decodable, Sendable {
            var id: String
            var status: String
        }
        var results: [Result]
    }
    private struct Database: Decodable, Sendable {
        struct Source: Decodable, Sendable { var id: String }
        var sources: [Source]
    }

    func importPages(_ pages: [JSON]) async throws -> Set<String> {
        let answer: Imported = try await send(.post, "/api/memo/pages/import", body: ["pages": .array(pages)])
        return Set(answer.results.filter { $0.status == "rejected" }.map(\.id))
    }

    func readRoom() async throws -> Int {
        let quota: JSON = try await send(.get, "/api/drive/quota")
        return max(0, try quota["remaining"].int ?? { throw HubError.invalidResponse }())
    }

    func exportPages(_ ids: [String]) async throws -> ExportedPages {
        try await send(.post, "/api/memo/pages/export", body: ["ids": .array(ids.map(JSON.string))])
    }

    func readSourceId(of databaseId: String) async throws -> String? {
        let database: Database = try await send(.get, "/api/memo/databases/\(Self.escape(databaseId))")
        return database.sources.first?.id
    }

    func writeMarkdown(_ markdown: String, to pageId: String) async throws {
        try await perform(.put, Self.pagePath(pageId, "markdown"), body: ["markdown": .string(markdown)])
    }
}

/// Why an import or an export has stopped. The first two end by themselves once the user or the network is back.
public enum TransferFailure: String, Codable, Sendable {
    case signedOut = "signed-out"
    case tooLarge = "too-large"
    case offline, failed

    init(_ error: any Error) {
        guard let error = error as? HubError else {
            self = (error as? CocoaError)?.code == .fileWriteOutOfSpace ? .tooLarge : .failed
            return
        }
        self = error.isSignedOut ? .signedOut : error.isNetwork ? .offline : .failed
    }
}

/// Sends requests so that a hub that is busy or away for a moment does not end a long work.
struct Patience: Sendable {
    private static let longestWait = 120.0

    var delays = [3.0, 15, 45]

    /// What the hub does not take however often it is sent.
    static func isRefusal(_ error: any Error) -> Bool {
        guard let error = error as? HubError else { return false }
        return (400..<500).contains(error.status) && error.status != 401 && error.status != 429
    }

    /// Waits as long as the hub asks for and tries again, a few times.
    func send<Result>(_ task: () async throws -> Result) async throws -> Result {
        for delay in delays {
            try Task.checkCancellation()
            do {
                return try await task()
            } catch let error as HubError where !Self.isRefusal(error) && error.status != 401 {
                try await Task.sleep(for: .seconds(error.retrySeconds.map { min($0, Self.longestWait) } ?? delay))
            }
        }
        try Task.checkCancellation()
        return try await task()
    }
}
