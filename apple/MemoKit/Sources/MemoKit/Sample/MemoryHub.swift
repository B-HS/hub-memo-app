#if DEBUG
    import Foundation
    import MemoCore

    /// A hub that keeps pages and texts in memory, for tests and for pictures of the app.
    public actor MemoryHub: MemoAPI, FileAPI, HistoryAPI, VaultAPI {
        private var files: [String: (info: FileInfo, content: URL)] = [:]
        public private(set) var pages: PageMap = [:]
        var bodies: [String: (body: Body, revision: Int)] = [:]
        private var structure = MemoStructure()
        private var structureSeq = 0
        var seq = 0
        var settings = MemoSettings()
        var isAway = false
        var refusedTitles: Set<String> = []
        var sentCount = 0
        var versions: [String] = []
        var isCursorExpired = false
        var deleted: [(id: String, seq: Int)] = []
        private var listeners: [AsyncThrowingStream<LiveEvent, any Error>.Continuation] = []

        private var company: [LiveEvent] = []

        /// Lets others be on pages, which everybody who comes there hears of.
        public func put(company: [LiveEvent]) { self.company = company }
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

        /// Keeps the databases with their views. They are answered as a whole when one of them is new.
        public func put(_ structure: MemoStructure) {
            seq += 1
            (self.structure, structureSeq) = (structure, seq)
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
        func lineCount(of pageId: String) -> Int { bodies[pageId]?.body.lines().count ?? 0 }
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
                "sources": known < structureSeq ? .array(structure.sources.map(\.raw)) : [], "views": known < structureSeq ? .array(structure.views.map(\.raw)) : [],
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

        // MARK: - Locked memos

        private var vault: [VaultKey] = []
        /// The locked texts with their revision and the ids of their files.
        private(set) var sealed: [String: (text: SealedWrite, revision: Int)] = [:]

        func readVault() async throws -> [VaultKey] {
            try check()
            return vault
        }

        private func add(_ new: NewVault) -> [VaultKey] {
            for index in vault.indices { vault[index].isCurrent = false }
            vault.insert(
                VaultKey(
                    id: new.id, derivation: new.derivation, wrappedKey: new.wrappedKey, recoveryKey: new.recoveryKey, hint: new.hint, revision: 1, isCurrent: true,
                    pageCount: 0), at: 0)
            return vault
        }

        func createVault(_ new: NewVault) async throws -> [VaultKey] {
            try check()
            guard vault.isEmpty else { throw HubError(code: "MEMO_VAULT_EXISTS", status: 409) }
            return add(new)
        }

        func resetVault(_ new: NewVault) async throws -> [VaultKey] {
            try check()
            return add(new)
        }

        func changeVaultPassword(_ password: NewVaultPassword) async throws -> [VaultKey] {
            try check()
            guard let index = vault.firstIndex(where: \.isCurrent), vault[index].revision == password.revision else {
                throw HubError(code: "MEMO_CONFLICT", status: 409)
            }
            (vault[index].derivation, vault[index].wrappedKey, vault[index].hint) = (password.derivation, password.wrappedKey, password.hint)
            vault[index].revision += 1
            return vault
        }

        func readSealed(_ pageId: String) async throws -> SealedAnswer {
            try check()
            guard let (text, revision) = sealed[pageId], let encryption = pages[pageId]?.encryption else { throw HubError(code: "MEMO_PAGE_NOT_LOCKED", status: 409) }
            return SealedAnswer(revision: revision, encryption: encryption, content: text.content)
        }

        private func keep(_ pageId: String, _ text: SealedWrite?, _ encryption: PageEncryption?, _ revision: Int) throws -> BodyReceipt {
            guard var page = pages[pageId] else { throw HubError(code: "NOT_FOUND", status: 404) }
            sealed[pageId] = text.map { ($0, revision) }
            (page.encryption, page.documentRevision) = (encryption, revision)
            if encryption != nil { page.snippet = "" }
            put(page)
            return BodyReceipt(revision: revision, seq: seq)
        }

        func writeSealed(_ pageId: String, after revision: Int, _ text: SealedWrite, _ encryption: PageEncryption?) async throws -> BodyReceipt {
            try check()
            guard let known = sealed[pageId] else { throw HubError(code: "MEMO_PAGE_NOT_LOCKED", status: 409) }
            guard known.revision == revision else { throw HubError(code: "MEMO_STALE_DOCUMENT", status: 409) }
            return try keep(pageId, text, encryption ?? pages[pageId]?.encryption, revision + 1)
        }

        func lock(_ pageId: String, at revision: Int, _ text: SealedWrite, _ encryption: PageEncryption) async throws -> BodyReceipt {
            try check()
            guard sealed[pageId] == nil else { throw HubError(code: "MEMO_PAGE_LOCKED", status: 409) }
            guard bodies[pageId]?.revision == revision else { throw HubError(code: "MEMO_STALE_DOCUMENT", status: 409) }
            bodies[pageId] = nil
            return try keep(pageId, text, encryption, revision + 1)
        }

        func unlock(_ pageId: String, at revision: Int, _ update: Data) async throws -> BodyReceipt {
            try check()
            guard sealed[pageId]?.revision == revision else { throw HubError(code: "MEMO_STALE_DOCUMENT", status: 409) }
            bodies[pageId] = (try Body.open(updates: [update]), revision + 1)
            return try keep(pageId, nil, nil, revision + 1)
        }

        // MARK: - Versions

        /// The newest first.
        private var histories: [String: [HistoryEntry]] = [:]
        private var texts: [String: Data] = [:]

        public func put(_ version: MemoVersion, _ body: Body, of pageId: String) {
            histories[pageId, default: []].insert(.version(version), at: 0)
            texts[version.id] = body.encode()
        }

        public func put(_ activity: MemoActivity, of pageId: String) { histories[pageId, default: []].insert(.activity(activity), at: 0) }

        func readHistory(of pageId: String, after cursor: String?) async throws -> HistoryAnswer {
            try check()
            let entries = histories[pageId] ?? []
            let start = cursor.flatMap(Int.init) ?? 0
            let end = min(start + 4, entries.count)
            return HistoryAnswer(items: Array(entries[start..<end]), nextCursor: end < entries.count ? String(end) : nil)
        }

        func readVersion(_ id: String, of pageId: String) async throws -> VersionText {
            try check()
            guard let version = histories[pageId]?.versions.first(where: { $0.id == id }), let text = texts[id] else {
                throw HubError(code: "NOT_FOUND", status: 404)
            }
            return VersionText(version: version, update: text)
        }

        private func keep(_ pageId: String, _ reason: MemoVersion.Reason, _ name: String? = nil) {
            guard let body = bodies[pageId]?.body else { return }
            put(MemoVersion(id: UUID().uuidString, reason: reason, name: name, title: pages[pageId]?.title ?? "", createdAt: Moment.now), body, of: pageId)
        }

        func keepVersion(of pageId: String, as name: String) async throws {
            try check()
            keep(pageId, .manual, name)
        }

        private func change(_ id: String, of pageId: String, _ work: (MemoVersion) -> MemoVersion?) throws {
            try check()
            histories[pageId] = histories[pageId]?.compactMap { entry in
                guard let version = entry.version, version.id == id else { return entry }
                return work(version).map(HistoryEntry.version)
            }
        }

        func renameVersion(_ id: String, of pageId: String, to name: String?) async throws {
            try change(id, of: pageId) { version in
                var version = version
                version.name = name
                return version
            }
        }

        func removeVersion(_ id: String, of pageId: String) async throws { try change(id, of: pageId) { _ in nil } }

        func restoreVersion(_ id: String, of pageId: String) async throws {
            try check()
            guard let text = texts[id], let body = bodies[pageId]?.body, let first = body.lines().first, let last = body.lines().last else { return }
            keep(pageId, .restore)
            let old = try Body.open(updates: [text])
            let blocks = old.blocks(from: old.lines()[0].key, to: old.lines().last?.key ?? "", depth: 0)
            _ = try body.exchangeBlocks(from: first.key, to: last.key, depth: 0, blocks: blocks)
            guard var page = pages[pageId] else { return }
            let revision = (bodies[pageId]?.revision ?? 0) + 1
            page.documentRevision = revision
            bodies[pageId] = (body, revision)
            put(page)
        }

        nonisolated func listen(to pageIds: [String], clientId: String) -> AsyncThrowingStream<LiveEvent, any Error> {
            AsyncThrowingStream { continuation in Task { await self.add(continuation, pageIds) } }
        }

        func sendPresence(_ clientId: String, on pageId: String, _ state: Data?) async throws -> Int { 0 }

        private func add(_ continuation: AsyncThrowingStream<LiveEvent, any Error>.Continuation, _ pageIds: [String]) {
            listeners.append(continuation)
            continuation.yield(.changed(seq: seq))
            for case .presence(let userId, let clientId, let pageId, let state) in company where pageIds.contains(pageId) {
                continuation.yield(.presence(userId: userId, clientId: clientId, pageId: pageId, state: state))
            }
        }
    }
#endif
