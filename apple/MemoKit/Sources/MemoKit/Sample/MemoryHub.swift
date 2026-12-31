#if DEBUG
    import Foundation
    import MemoCore

    /// A hub that keeps pages and texts in memory, for tests and for pictures of the app.
    public actor MemoryHub: MemoAPI, FileAPI {
        private var files: [String: (info: FileInfo, content: URL)] = [:]
        public private(set) var pages: PageMap = [:]
        var bodies: [String: (body: Body, revision: Int)] = [:]
        var seq = 0
        var settings = MemoSettings()
        var isAway = false
        var refusedTitles: Set<String> = []
        var sentCount = 0
        var versions: [String] = []
        var isCursorExpired = false
        var deleted: [(id: String, seq: Int)] = []
        private var listeners: [AsyncThrowingStream<LiveEvent, any Error>.Continuation] = []

        public func setAway(_ isAway: Bool) { self.isAway = isAway }
        public init() {}

        func refuse(_ title: String) { refusedTitles.insert(title) }
        func expireCursor() { isCursorExpired = true }

        private func check() throws { if isAway { throw HubError.network } }

        public func put(_ page: MemoPage) {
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
            tell(.document(pageId: pageId, revision: revision, schemaVersion: MemoBody.schemaVersion, update: update))
            if var page = pages[pageId] {
                page.documentRevision = revision
                put(page)
            }
        }

        /// Keeps a text and what the lists show of it.
        public func put(_ page: MemoPage, _ body: Body) {
            var page = page
            page.documentRevision = 1
            page.snippet = body.snippet()
            page.tags = body.tags()
            bodies[page.id] = (body, 1)
            put(page)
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
            settings = settings.merging(changes)
            return settings
        }

        func save(_ state: PageState, of pageId: String) async throws { try check() }

        func readBody(_ pageId: String, after stateVector: Data?) async throws -> BodyAnswer {
            try check()
            guard let (body, revision) = bodies[pageId] else { throw HubError(code: "NOT_FOUND", status: 404) }
            return BodyAnswer(
                revision: revision, schemaVersion: MemoBody.schemaVersion, update: try stateVector.map(body.encodeSince) ?? body.encode(), stateVector: body.stateVector())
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

        /// Keeps a file whose content lies on this device.
        public func put(_ id: String, _ info: FileInfo, content: URL) { files[id] = (info, content) }

        func readFile(_ id: String) async throws -> MemoFile {
            try check()
            guard let file = files[id] else { throw HubError(code: "NOT_FOUND", status: 404) }
            let state: [String: JSON] = ["id": .string(id), "status": "ready", "url": .string(file.content.absoluteString)]
            return try JSON(encoding: file.info).merging(state).read() ?? { throw HubError.invalidResponse }()
        }

        func loadContent(_ address: String) async throws -> URL {
            try check()
            let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            guard let url = URL(string: address) else { throw HubError.invalidResponse }
            try FileManager.default.copyItem(at: url, to: copy)
            return copy
        }

        func sendFile(_ file: StoredFile, content: URL, onProgress: @escaping @Sendable (Int) -> Void) async throws {
            try check()
            let copy = FileManager.default.temporaryDirectory.appending(path: file.fileName)
            try? FileManager.default.removeItem(at: copy)
            try FileManager.default.copyItem(at: content, to: copy)
            onProgress(100)
            files[file.id] = (file.info, copy)
        }

        func content(of id: String) throws -> Data? { try files[id].map { try Data(contentsOf: $0.content) } }

        func leaveVersion(of pageId: String) async throws { versions.append(pageId) }

        nonisolated func listen(to pageIds: [String], clientId: String) -> AsyncThrowingStream<LiveEvent, any Error> {
            AsyncThrowingStream { continuation in Task { await self.add(continuation) } }
        }

        private func add(_ continuation: AsyncThrowingStream<LiveEvent, any Error>.Continuation) {
            listeners.append(continuation)
            continuation.yield(.changed(seq: seq))
        }
    }
#endif
