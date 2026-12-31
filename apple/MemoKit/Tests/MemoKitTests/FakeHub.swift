import Foundation
import MemoCore

@testable import MemoKit

/// A hub that keeps pages and texts in memory.
actor FakeHub: MemoAPI {
    var pages: PageMap = [:]
    var bodies: [String: (body: Body, revision: Int)] = [:]
    var seq = 0
    var isAway = false
    var refusedTitles: Set<String> = []
    var sentCount = 0
    var versions: [String] = []
    var isCursorExpired = false
    var deleted: [(id: String, seq: Int)] = []
    private var listeners: [AsyncThrowingStream<LiveEvent, any Error>.Continuation] = []

    func setAway(_ isAway: Bool) { self.isAway = isAway }
    func refuse(_ title: String) { refusedTitles.insert(title) }
    func expireCursor() { isCursorExpired = true }

    private func check() throws { if isAway { throw HubError.network } }

    func put(_ page: MemoPage) {
        seq += 1
        var page = page
        page.seq = seq
        pages[page.id] = page
        tell(.changed(seq: seq))
    }

    func remove(_ id: String) {
        seq += 1
        pages[id] = nil
        deleted.append((id, seq))
    }

    func write(_ text: String, into pageId: String) throws {
        let body = try bodies[pageId]?.body ?? Body.open(updates: [])
        let line = body.lines().first?.key ?? ""
        guard let update = body.insertText(point: BodyPoint(key: line, at: 0), text: text, marks: []).update else { return }
        let revision = (bodies[pageId]?.revision ?? 0) + 1
        bodies[pageId] = (body, revision)
        tell(.document(pageId: pageId, revision: revision, schemaVersion: 3, update: update))
        if var page = pages[pageId] {
            page.documentRevision = revision
            put(page)
        }
    }

    func text(of pageId: String) -> String { bodies[pageId]?.body.snippet() ?? "" }
    private func tell(_ event: LiveEvent) { for listener in listeners { listener.yield(event) } }

    // MARK: - Requests

    func readOverview() async throws -> MemoOverview {
        try check()
        return try JSON(encoding: ["folders": pages.values.filter(\.isFolder), "recentPages": []]).read() ?? { throw HubError.invalidResponse }()
    }

    func readChanges(after cursor: String?) async throws -> MemoChanges {
        try check()
        if cursor != nil, isCursorExpired {
            isCursorExpired = false
            throw HubError(code: "MEMO_CURSOR_EXPIRED", status: 410)
        }
        let known = cursor.flatMap(Int.init) ?? 0
        let changed = pages.values.filter { $0.seq > known }.sorted { $0.seq < $1.seq }
        let part = changed.prefix(3)
        let hasMore = changed.count > part.count
        let gone = known == 0 ? [] : deleted.filter { $0.seq > known }
        let json: JSON = [
            "pages": try JSON(encoding: Array(part)), "values": .object(try Dictionary(part.map { ($0.id, try JSON(encoding: $0.values)) }) { $1 }),
            "deleted": .array(gone.map { ["entity": "page", "id": .string($0.id)] }),
            "nextCursor": .string("\(hasMore ? part.last!.seq : seq)"), "hasMore": .bool(hasMore),
        ]
        return try json.read() ?? { throw HubError.invalidResponse }()
    }

    func send(_ queue: [QueuedOperation]) async throws -> [MemoOutcome] {
        try check()
        return queue.map { queued in
            sentCount += 1
            if case .createPage(let page) = queued.operation, refusedTitles.contains(page.title) {
                return MemoOutcome(id: queued.id, code: "MEMO_LIMIT_REACHED")
            }
            let before = pages
            pages.apply(queued)
            for page in pages.values where before[page.id] != page { put(page) }
            return MemoOutcome(id: queued.id, code: nil)
        }
    }

    func changeSettings(_ changes: [String: JSON]) async throws -> MemoSettings {
        try check()
        return MemoSettings().merging(changes)
    }

    func save(_ state: PageState, of pageId: String) async throws { try check() }

    func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer {
        try check()
        guard let (body, revision) = bodies[pageId] else { throw HubError(code: "NOT_FOUND", status: 404) }
        return BodyAnswer(
            revision: revision, schemaVersion: 3, update: try stateVector.map(body.encodeSince) ?? body.encode(), stateVector: body.stateVector())
    }

    func addToBody(_ pageId: String, _ update: Data) async throws -> BodyReceipt {
        try check()
        guard var page = pages[pageId] else { throw HubError(code: "NOT_FOUND", status: 404) }
        let known = try bodies[pageId] ?? (Body.open(updates: []), 0)
        _ = try known.body.apply(update: update)
        bodies[pageId] = (known.body, known.revision + 1)
        page.documentRevision = known.revision + 1
        put(page)
        return BodyReceipt(revision: known.revision + 1, seq: seq)
    }

    func leaveVersion(of pageId: String) async throws { versions.append(pageId) }

    nonisolated func listen(to pageIds: [String], clientId: String) -> AsyncThrowingStream<LiveEvent, any Error> {
        AsyncThrowingStream { continuation in Task { await self.add(continuation) } }
    }

    private func add(_ continuation: AsyncThrowingStream<LiveEvent, any Error>.Continuation) {
        listeners.append(continuation)
        continuation.yield(.changed(seq: seq))
    }
}

func makePage(_ id: String, _ title: String = "", kind: PageKind = .page, in parentId: String? = nil) -> MemoPage {
    MemoPage(id: id, kind: kind, parentId: parentId, position: "V", title: title, createdAt: "2026-12-30T00:00:00.000Z")
}

func makeFolder() -> URL { FileManager.default.temporaryDirectory.appending(path: "memo-\(UUID().uuidString)") }

extension MemoStoreDelays {
    /// The same order as in the app, a hundred times as fast.
    static var fast: MemoStoreDelays {
        var delays = MemoStoreDelays()
        delays.retry = [0.05]
        delays.body = BodyDelays(send: 0.02, sendAtMost: 0.1, settle: 0.08, version: 5, keep: 0)
        delays.live = LiveDelays(change: 0.01, pause: 0.1, retry: [0.05])
        delays.news = 0.02
        delays.newsWhileWriting = 0.2
        return delays
    }
}

struct Timeout: Error {}

/// Waits until something is so, and fails when it does not come.
@MainActor func wait(_ isSo: () async -> Bool) async throws {
    for _ in 0..<500 {
        if await isSo() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    throw Timeout()
}
