import Foundation
import Observation

public struct MemoStoreDelays: Sendable {
    var retry = [5.0, 15, 30, 60]
    var body = BodyDelays()
    var live = LiveDelays()
    var presence = PresenceDelays()
    var files = FileDelays()
    /// After the hub told of a change. What this device has sent itself is answered by then.
    var news = 1.5
    /// While the user writes, every edit of theirs is a change too.
    var newsWhileWriting = 30.0
    var slow = 2.0

    public init() {}
}

/// Keeps the memos of one user. What is changed shows at once, is stored on this device and goes to the hub as soon as it can be reached. The
/// pages of the hub and the waiting changes are kept apart, so that an answer never takes back what the user has done in the meantime.
@MainActor @Observable public final class MemoStore {
    public enum Status: Sendable {
        case loading, ready
        /// The hub gave nothing and this device has nothing either.
        case failed
    }

    public enum Connection: Sendable { case online, offline, unavailable }

    private static let batchSize = 100
    private static let keptCount = 200
    private static let cursorExpiredCode = "MEMO_CURSOR_EXPIRED"

    public private(set) var status = Status.loading
    /// Whether every page is here. Before that, one that is missing may still come.
    public private(set) var isComplete = false
    /// With the changes that the hub does not have yet.
    public private(set) var pages: PageMap = [:]
    /// How the databases are made. Only the hub changes this.
    public private(set) var sources: SourceMap = [:]
    public private(set) var views: ViewMap = [:]
    public private(set) var settings = MemoSettings()
    public private(set) var waitingCount = 0
    public private(set) var connection = Connection.online
    /// Counts how often the hub has told that something rings at another time than before.
    public private(set) var scheduleNews = 0
    /// Up to which change of the hub this device has read.
    public private(set) var changeSeq = 0
    /// The hub takes longer than usual.
    public private(set) var isSlow = false

    /// Gets the codes of the changes that the hub did not carry out. They are taken back.
    @ObservationIgnored public var onRefused: ([String]) -> Void = { _ in }
    @ObservationIgnored public var onSignedOut: () -> Void = {} { didSet { files.onSignedOut = onSignedOut } }
    /// The pages have changed, for what lies outside of the app, such as its widgets.
    @ObservationIgnored public var onPagesChange: () -> Void = {}
    /// Gets what the hub tells besides changes of pages and texts.
    @ObservationIgnored public var onLiveEvent: (LiveEvent) -> Void = { _ in }
    /// The memos and folders that the user wants on this device.
    @ObservationIgnored public var readChosenIds: () -> Set<String> = { [] }

    public let userId: String
    public let database: MemoDatabase
    public let files: FileStore
    /// The keys of the locked memos.
    public let vault: Vault
    private let api: any MemoAPI & HistoryAPI
    private let delays: MemoStoreDelays
    private let bodies: BodyStore
    private let live: LiveListener
    /// Who else is on the pages that are open.
    public let presence: Presence

    @ObservationIgnored private var histories: [String: PageHistory] = [:]
    @ObservationIgnored private var confirmed: PageMap = [:]
    @ObservationIgnored private var confirmedViews: ViewMap = [:]
    @ObservationIgnored private var queue: [QueuedOperation] = []
    @ObservationIgnored private var unstoredIds: Set<String> = []
    @ObservationIgnored private var lastOrder = 0
    @ObservationIgnored private var storing: Task<Void, Never>?
    @ObservationIgnored private var syncing: Task<Void, Never>?
    @ObservationIgnored private var neededScope: SyncScope?
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var isHidden = false
    @ObservationIgnored private var failureCount = 0
    @ObservationIgnored private let retryDelay = Delay()
    @ObservationIgnored private let newsDelay = Delay()
    @ObservationIgnored private let slowDelay = Delay()
    /// The number of the last change that the hub told of, and of the last one that is here.
    @ObservationIgnored private var heardSeq = 0
    @ObservationIgnored private var knownSeq = 0
    /// The hub told of a change in the space of somebody else, whose numbers are not those of the user.
    @ObservationIgnored private var hasSharedNews = false

    public convenience init(userId: String, hub: HubClient, folder: URL) {
        self.init(userId: userId, api: hub, folder: folder)
    }

    #if DEBUG
        /// Memos that no server has.
        public convenience init(userId: String, sample: MemoryHub, folder: URL) {
            self.init(userId: userId, api: sample, folder: folder)
        }
    #endif

    init(userId: String, api: any MemoAPI & FileAPI & HistoryAPI & VaultAPI, folder: URL, delays: MemoStoreDelays = MemoStoreDelays()) {
        self.userId = userId
        self.api = api
        self.delays = delays
        database = MemoDatabase(folder: folder)
        files = FileStore(api: api, database: database, delays: delays.files)
        vault = Vault(api: api, database: database)
        bodies = BodyStore(api: api, database: database, vault: vault, files: files, delays: delays.body)
        let clientId = UUID().uuidString.lowercased()
        let live = LiveListener(delays: delays.live) { api.listen(to: $0, clientId: clientId) }
        self.live = live
        presence = Presence(clientId: clientId, delays: delays.presence, isHearing: { [weak live] in live?.isHearing($0) ?? false }) {
            (try? await api.sendPresence(clientId, on: $0, $1)) ?? 0
        }

        bodies.getPage = { [weak self] in self?.confirmed[$0] }
        bodies.sync = { [weak self] in await self?.sync($0) }
        bodies.onDraftsChange = { [weak self] in self?.show() }
        bodies.onOpenChange = { [weak self] in self?.live.setPages($0) }
        bodies.onSent = { [weak self] in self?.learnSent($0, pageId: $1) }
        bodies.onRefused = { [weak self] in self?.onRefused($0) }
        vault.onOpen = { [weak self] in self?.bodies.handleVaultOpen() }
        live.onEvent = { [weak self] in self?.hear($0) }
        live.onConnect = { [weak self] in self?.presence.handleConnect($0) }
        live.onLost = { [weak self] in
            guard let self else { return }
            Task { await self.sync() }
        }
    }

    // MARK: - Showing

    private func show() {
        var pages = confirmed
        for queued in queue { pages.apply(queued, sources: sources, userId: userId) }
        for (pageId, draft) in bodies.drafts {
            guard var page = pages[pageId] else { continue }
            page.snippet = draft.snippet
            if page.isOwn { page.tags = draft.tags }
            if page.updatedAt.precedes(draft.changedAt) { (page.updatedAt, page.updatedBy) = (draft.changedAt, userId) }
            pages[pageId] = page
        }
        var views = confirmedViews
        for queued in queue { views.apply(queued) }
        let waitingCount = queue.count + bodies.waitingCount
        if self.waitingCount != waitingCount { self.waitingCount = waitingCount }
        if self.views != views { self.views = views }
        guard self.pages != pages else { return }
        self.pages = pages
        onPagesChange()
    }

    // MARK: - News

    private func hear(_ event: LiveEvent) {
        switch event {
        case .changed(let seq): heardSeq = max(heardSeq, seq)
        case .shared: hasSharedNews = true
        case .document(let pageId, let revision, let schemaVersion, let update):
            Task { await bodies.receiveLive(pageId, revision: revision, schemaVersion: schemaVersion, update: update) }
            return
        case .presence(let userId, let clientId, let pageId, let state):
            let peer = Peer(clientId: clientId, userId: userId, cursor: state.flatMap(Presence.readCursor))
            return presence.hear(peer, on: pageId, hasLeft: state == nil)
        default: return onLiveEvent(event)
        }
        readNewsSoon()
    }

    private var hasNews: Bool { hasSharedNews || heardSeq > knownSeq }

    private func readNewsSoon() {
        guard !newsDelay.isRunning, hasNews else { return }
        newsDelay.start(bodies.isWriting ? delays.newsWhileWriting : delays.news) { [weak self] in
            guard let self, hasNews else { return }
            Task { await self.sync() }
        }
    }

    private func learnSent(_ seq: Int, pageId: String) {
        if seq == knownSeq + 1, pages[pageId]?.isOwn ?? true { knownSeq = seq }
    }

    private func learnSeqs() {
        knownSeq = max(knownSeq, confirmed.values.lazy.filter(\.isOwn).map(\.seq).max() ?? 0)
    }

    // MARK: - What is stored

    private func readStored() async {
        do {
            let stored = try await database.readAll()
            confirmed = Dictionary(stored.pages.map { ($0.id, $0) }) { $1 }
            sources = Dictionary(stored.sources.map { ($0.id, $0) }) { $1 }
            confirmedViews = Dictionary(stored.views.map { ($0.id, $0) }) { $1 }
            if stored.cursor != nil { learnSeqs() }
            queue = Self.sort(stored.queue + queue.filter { unstoredIds.contains($0.id) })
            lastOrder = max(lastOrder, queue.last?.order ?? 0)
            if let settings = stored.settings { self.settings = settings }
            if !confirmed.isEmpty {
                isComplete = stored.cursor != nil
                status = .ready
            }
            try await bodies.readWaiting()
        } catch {
            Log.error("기기에 둔 메모를 읽지 못했다", error)
        }
        show()
    }

    private static func sort(_ queue: [QueuedOperation]) -> [QueuedOperation] { queue.sorted { $0.order < $1.order } }

    private func hold(_ structure: MemoStructure) {
        guard !structure.isEmpty else { return }
        var (sources, views) = (sources, confirmedViews)
        for source in structure.sources { sources[source.id] = source }
        for id in structure.deletedSourceIds { sources[id] = nil }
        for view in structure.views { views[view.id] = view }
        for id in structure.deletedViewIds { views[id] = nil }
        self.sources = sources
        confirmedViews = views
    }

    private func storeAnswer(_ commit: MemoCommit) async {
        do { try await database.commit(commit) } catch { Log.error("받은 메모를 기기에 저장하지 못했다", error) }
        for page in commit.pages { confirmed[page.id] = page }
        for id in commit.deletedPageIds { confirmed[id] = nil }
        hold(commit.structure)
        if !commit.doneIds.isEmpty {
            unstoredIds.subtract(commit.doneIds)
            queue.removeAll { commit.doneIds.contains($0.id) }
        }
        if status != .ready { status = .ready }
        if isComplete != (commit.cursor != nil) { isComplete = commit.cursor != nil }
        if let settings = commit.settings { self.settings = settings }
        show()
        let isVaultNeeded = vault.keys == nil ? commit.pages.contains(where: \.isLocked) : commit.settings != nil
        if isVaultNeeded { Task { try? await vault.load() } }
    }

    // MARK: - Exchanging

    /// The hub answers each operation on its own, so a 403 for all of them is about the account. They stay until the account is let in again,
    /// because a refused operation is forgotten.
    private static func isRefusedOperation(_ error: HubError) -> Bool { error.isRefusal && error.status != 403 }

    private func send(_ queue: [QueuedOperation]) async throws -> [MemoOutcome] {
        var outcomes: [MemoOutcome] = []
        var batches = stride(from: 0, to: queue.count, by: Self.batchSize).map { Array(queue[$0..<min($0 + Self.batchSize, queue.count)]) }
        while !batches.isEmpty {
            let batch = batches.removeFirst()
            do {
                outcomes += try await api.send(batch)
            } catch let error as HubError where Self.isRefusedOperation(error) {
                if batch.count == 1 {
                    outcomes.append(MemoOutcome(id: batch[0].id, code: error.code))
                } else {
                    let half = (batch.count + 1) / 2
                    batches = [Array(batch[..<half]), Array(batch[half...])] + batches
                }
            }
        }
        return outcomes
    }

    /// Without a cursor it reads everything, and forgets the pages that the hub no longer has at the end.
    private func readChanges(after firstCursor: String?, doneIds: Set<String>) async throws {
        var (cursor, knownIds, hasMore) = (firstCursor, Set<String>(), true)
        while hasMore {
            let answer = try await api.readChanges(after: cursor)
            hasMore = answer.hasMore
            cursor = answer.nextCursor
            changeSeq = Self.readSeq(answer.nextCursor) ?? knownSeq
            if answer.hasSchedules { scheduleNews += 1 }
            let fromOthers = confirmed.take(answer.received, leaving: answer.leftSpaceIds)
            let pages = answer.parts.pages + fromOthers.pages
            knownIds.formUnion(pages.map(\.id))

            var deletedIds = fromOthers.deletedIds.union(answer.deletedIds("page"))
            if firstCursor == nil, !hasMore { deletedIds.formUnion(confirmed.keys.filter { !knownIds.contains($0) }) }
            let structure = MemoStructure(
                sources: answer.parts.sources + answer.received.flatMap(\.parts.sources),
                views: answer.parts.views + answer.received.flatMap(\.parts.views),
                deletedSourceIds: answer.deletedIds("source")
                    + (deletedIds.isEmpty ? [] : sources.values.filter { deletedIds.contains($0.databaseId) }.map(\.id)),
                deletedViewIds: answer.deletedIds("view")
                    + (deletedIds.isEmpty ? [] : confirmedViews.values.filter { deletedIds.contains($0.pageId) }.map(\.id)))

            await storeAnswer(
                MemoCommit(
                    pages: pages.filter { $0.seq >= confirmed[$0.id]?.seq ?? 0 }, deletedPageIds: Array(deletedIds), structure: structure,
                    cursor: firstCursor == nil && hasMore ? nil : cursor, doneIds: hasMore ? [] : doneIds, settings: answer.settings))
        }
    }

    private func exchange(_ scope: SyncScope) async throws {
        let heardSeq = heardSeq
        if scope == .everything { hasSharedNews = false }
        let (storedQueue, cursor) = try await database.readProgress()
        let queue = Self.sort(storedQueue + queue.filter { unstoredIds.contains($0.id) })
        if scope == .bodies, queue.isEmpty { return try await bodies.sendAll() }
        if cursor == nil, confirmed.isEmpty {
            let overview = try await api.readOverview()
            confirmed = Dictionary((overview.folders.items + overview.recentPages.items).map { ($0.id, $0) }) { $1 }
            status = .ready
            show()
        }

        let outcomes = try await send(queue)
        try await bodies.sendAll()
        let doneIds = Set(outcomes.map(\.id))
        do {
            try await readChanges(after: cursor, doneIds: doneIds)
        } catch let error as HubError where error.code == Self.cursorExpiredCode {
            try await readChanges(after: nil, doneIds: doneIds)
        }

        learnSeqs()
        knownSeq = max(knownSeq, heardSeq)
        try await bodies.adoptSealed(confirmed.values.filter(\.isLocked).map(\.id))
        try await bodies.catchUp()
        let codes = outcomes.compactMap(\.code)
        if !codes.isEmpty { onRefused(codes) }
    }

    private func handleFailure(_ error: any Error) {
        let hubError = error as? HubError
        if hubError?.isSignedOut == true { return onSignedOut() }
        if hubError == nil { Log.error("동기화하지 못했다", error) }
        connection = hubError?.isNetwork == true ? .offline : .unavailable
        if status == .loading { status = .failed }
        retryDelay.start(hubError?.retrySeconds ?? delays.retry[min(failureCount, delays.retry.count - 1)]) { [weak self] in
            guard let self else { return }
            Task { await self.sync() }
        }
        failureCount += 1
    }

    private func syncUntilDone() async {
        while let scope = neededScope, isStarted {
            neededScope = nil
            retryDelay.cancel()
            slowDelay.start(delays.slow) { [weak self] in self?.isSlow = true }
            defer {
                slowDelay.cancel()
                if isSlow { isSlow = false }
            }
            do {
                try await exchange(scope)
            } catch {
                if isStarted { handleFailure(error) }
                return
            }
            failureCount = 0
            if connection != .online { connection = .online }
            if scope == .everything, neededScope == nil { Task { await keepBodies() } }
        }
    }

    private func keepBodies() async {
        let ids = confirmed.keptIds(recentCount: Self.keptCount, chosenIds: readChosenIds())
        await bodies.keep(ids) { [self] in isStarted && !isHidden && connection == .online }
    }

    func sync(_ scope: SyncScope) async {
        if neededScope != .everything { neededScope = scope }
        guard isStarted else { return }
        if let syncing { return await syncing.value }
        let task = Task { await syncUntilDone() }
        syncing = task
        await task.value
        syncing = nil
        if neededScope != nil, isStarted, !retryDelay.isRunning { await sync(neededScope ?? .bodies) }
    }

    /// Sends the waiting changes and reads what is new.
    public func sync() async { await sync(.everything) }

    /// Sends what this device has written, for what only the hub can do.
    public func sendEverything() async throws {
        await sync()
        if connection != .online { throw URLError(.notConnectedToInternet) }
    }

    /// The hub puts the number of the last change before everything else in its cursor.
    private static func readSeq(_ cursor: String) -> Int? {
        let text = cursor.replacing("-", with: "+").replacing("_", with: "/")
        let data = Data(base64Encoded: text + String(repeating: "=", count: (4 - text.count % 4) % 4))
        return data.flatMap { Int(String(decoding: $0.prefix { $0 != UInt8(ascii: ";") }, as: UTF8.self)) }
    }

    /// The number of the last change of the hub that this device has.
    public var lastSeq: Int { pages.values.lazy.map(\.seq).max() ?? 0 }

    // MARK: - What the user does

    /// Changes pages at once, and sends the changes when the hub can be reached.
    public func change(_ operations: MemoOperation...) { change(operations) }

    public func change(_ operations: [MemoOperation]) {
        guard !operations.isEmpty else { return }
        let changedAt = Moment.now
        let added = operations.map { operation in
            lastOrder = max(lastOrder + 1, Int(Date().timeIntervalSince1970 * 1000))
            return QueuedOperation(order: lastOrder, changedAt: changedAt, operation: operation)
        }
        unstoredIds.formUnion(added.map(\.id))
        queue += added
        show()

        let last = storing
        storing = Task {
            await last?.value
            do {
                try await database.enqueue(added)
                unstoredIds.subtract(added.map(\.id))
            } catch {
                Log.error("바꾼 것을 기기에 저장하지 못했다", error)
            }
            Task { await sync() }
        }
    }

    /// Shows at once and is taken back when the hub cannot be reached, because settings do not wait in the queue.
    public func changeSettings(_ changes: [String: JSON]) async throws {
        let before = settings
        settings = before.merging(changes)
        do {
            settings = try await api.changeSettings(changes)
        } catch {
            settings = before
            throw error
        }
        do { try await database.write(settings) } catch { Log.error("설정을 기기에 저장하지 못했다", error) }
    }

    /// Tells the hub what a page is for the user alone. The hub does not send that around, so this device notes it itself.
    public func save(_ state: PageState, of pageId: String) async throws {
        try await api.save(state, of: pageId)
        guard var page = confirmed[pageId] else { return }
        switch state {
        case .visited: page.visitedAt = page.updatedAt.precedes(Moment.now) ? Moment.now : page.updatedAt
        case .notify(let notify): page.notify = notify
        }
        confirmed[pageId] = page
        show()
        do { try await database.write(page) } catch { Log.error("메모의 상태를 기기에 저장하지 못했다", error) }
    }

    /// Takes what the hub has answered to a change of a database. What this has done to the rows follows with the next sync.
    public func receive(_ structure: MemoStructure) async {
        hold(structure)
        show()
        do { try await database.commit(structure) } catch { Log.error("데이터베이스의 구조를 기기에 저장하지 못했다", error) }
        Task { await sync() }
    }

    // MARK: - Texts

    /// Opens a text, or gives the one that is open. Everyone who has it closes it.
    /// What was done with a memo. Everyone who asks gets the same one.
    public func history(of pageId: String) -> PageHistory {
        if let history = histories[pageId] { return history }
        let links = PageHistory.Links(
            leaveVersions: { [weak self] in await self?.bodies.leaveVersions() }, sendEverything: { [weak self] in try await self?.sendEverything() },
            sync: { [weak self] in await self?.sync() })
        let history = PageHistory(pageId: pageId, api: api, links: links)
        histories[pageId] = history
        return history
    }

    public func openBody(_ pageId: String) -> MemoBody { bodies.open(pageId) }
    public func closeBody(_ body: MemoBody) { bodies.close(body) }
    public func retryBody(_ pageId: String) async { await bodies.retry(pageId) }
    public func discardBody(_ pageId: String) async throws { try await bodies.discard(pageId) }

    /// Takes files for the text of a memo. Those of a locked memo leave this device encrypted.
    public func addFiles(_ added: [NewFile], to pageId: String? = nil, of ownerPageId: String? = nil) async throws -> [(id: String, info: FileInfo)] {
        guard let pageId else { return try await files.add(added, pageId: ownerPageId) }
        let lock = bodies.bodies[pageId]?.lock.map { FileSecret.Lock(pageId: pageId, key: $0.key) }
        if lock == nil, pages[pageId]?.isLocked == true { throw VaultCrypto.Failure.unreadable }
        let result = try await files.add(added, pageId: ownerPageId, lock: lock)
        bodies.addFiles(result, to: pageId)
        return result
    }

    // MARK: - Locked memos

    /// Why a memo was not locked: something of it is not at the hub yet, or a file is larger than this device can encrypt.
    public static let lockUnsentCode = BodyStore.unsentCode
    public static let lockTooLargeCode = BodyStore.tooLargeCode

    /// Encrypts a memo, so that the hub cannot read it. The vault is open then. `onProgress` tells how many of its files are done, in percent.
    public func lock(_ pageId: String, onProgress: (Int) -> Void = { _ in }) async throws { try await bodies.lock(pageId, onProgress) }
    public func unlock(_ pageId: String, onProgress: (Int) -> Void = { _ in }) async throws { try await bodies.unlock(pageId, onProgress) }

    /// Locks all memos that are open. What was written is encrypted first.
    public func closeVault() async {
        guard !vault.openIds.isEmpty else { return }
        await bodies.storeAllSealed()
        vault.close()
        bodies.handleVaultClose()
        files.dropSecrets()
    }

    /// The whole text of a locked memo, or `nil` while nobody has opened it.
    public func readLocked(_ pageId: String) async throws -> (update: Data, files: [String: FileInfo])? {
        try await bodies.readOpened(pageId).map { ($0.update, $0.files) }
    }

    // MARK: - Beginning and ending

    /// Begins to read and to listen.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true
        await readStored()
        if !isHidden { live.wake() }
        try? await database.removeLargeFiles()
        files.sendAll()
        await sync()
    }

    /// The hub may have something new, as when the user returns to the app.
    public func wake() {
        isHidden = false
        guard isStarted else { return }
        live.wake()
        presence.wake()
        files.wake()
        Task { await sync() }
    }

    /// The user has left the app. Returns when what was written is at the hub, or could not go there.
    public func hide() async {
        isHidden = true
        live.pause()
        presence.pause()
        await storing?.value
        await bodies.storeAllSealed()
        await bodies.leaveVersions()
        await sync(.bodies)
        await files.settle()
    }

    public func stop() {
        isStarted = false
        presence.stop()
        live.stop()
        bodies.stop()
        files.stop()
        for delay in [retryDelay, newsDelay, slowDelay] { delay.cancel() }
    }

    /// Deletes what this device has of the user, for the sign-out.
    public func forget() async throws {
        stop()
        await syncing?.value
        try await database.destroy()
    }
}
