import Foundation

/// Something that is written down without choosing where.
public struct QuickNote: Hashable, Sendable {
    /// Sending the same one again writes nothing twice.
    public var id: String
    public var text: String
    public var url: String?
    /// What the page at `url` is called.
    public var title: String

    public init(id: String = UUID().uuidString.lowercased(), text: String = "", url: String? = nil, title: String = "") {
        self.id = id
        self.text = text
        self.url = url
        self.title = title
    }
}

extension HubClient {
    private struct Written: Decodable, Sendable { var page: MemoPage }

    /// Writes something down in the folder for quick notes, below the last one or as a new one, as in the settings. Returns the memo.
    public func write(_ note: QuickNote) async throws -> MemoPage {
        var body: JSON = ["id": .string(note.id), "text": .string(note.text)]
        if let url = note.url { body["url"] = .string(url) }
        if !note.title.isEmpty { body["title"] = .string(note.title) }
        let written: Written = try await send(.post, "/api/memo/quick-notes", body: body)
        return written.page
    }

    /// The quick notes that have this address in their text.
    public func findQuickNotes(about url: String) async throws -> [MemoPage] {
        let found: Lenient<MemoPage> = try await send(.get, "/api/memo/quick-notes/lookup", query: ["url": url])
        return found.items
    }
}
