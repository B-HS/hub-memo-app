import Foundation
import MemoCore
import Observation

/// The text of a memo that is open. Every window that shows it has the same one.
@MainActor @Observable public final class MemoBody: Identifiable {
    public enum Status: Sendable {
        case loading, ready
        /// This device has no copy and could not get one.
        case missing
        /// The hub has a kind of block that this app does not know.
        case outdated
        /// The password is needed first.
        case locked
    }

    /// The version of the contract of the text that the app knows. A text of a later one is only read.
    public nonisolated static let schemaVersion = Int(bodySchemaVersion())

    public let pageId: String
    public nonisolated var id: String { pageId }
    public internal(set) var status = Status.loading
    /// The code of the hub for what it does not take. The edits wait on this device until the user tries again or gives them up.
    public internal(set) var refusal: String?
    @ObservationIgnored public private(set) var core: Body

    @ObservationIgnored var revision = 0
    @ObservationIgnored var openCount = 0
    /// Of a locked memo that is open.
    @ObservationIgnored var lock: BodyLock?
    /// Counts up whenever the text is read anew, so that one that arrives late does not show.
    @ObservationIgnored var round = 0
    @ObservationIgnored fileprivate(set) var unstored: [Data] = []
    @ObservationIgnored fileprivate var isStoring = false
    @ObservationIgnored fileprivate var isVersionDue = false
    @ObservationIgnored fileprivate let versionDelay = Delay()
    @ObservationIgnored fileprivate var onEdit: () -> Void = {}
    @ObservationIgnored private var held: [Data]?
    @ObservationIgnored private var listeners: [UUID: (part: Body?, call: (BodyChange?) -> Void)] = [:]

    init(pageId: String) {
        self.pageId = pageId
        core = Self.empty
    }

    /// A text that is only looked at, such as an earlier state of a memo.
    public init(viewing core: Body, of pageId: String) {
        self.pageId = pageId
        self.core = core
        status = .ready
    }

    private static var empty: Body {
        do { return try Body.open(updates: []) } catch { fatalError("An empty text cannot be read: \(error)") }
    }

    /// Calls `listener` with what has changed elsewhere, or with `nil` when everything is to be read again. `part` is a cell or a column whose
    /// lines the listener has. A part that is open goes on being the same `Body`.
    public func listen(_ id: UUID, to part: Body? = nil, _ listener: @escaping (BodyChange?) -> Void) { listeners[id] = (part, listener) }
    public func stopListening(_ id: UUID) { listeners[id] = nil }

    /// `change` is what is different in `part`. Everyone who has other lines finds out what is different in those.
    private func tell(_ change: BodyChange, in part: Body?, except id: UUID? = nil) {
        let whole = part == nil ? change : core.refresh()
        for (listenerId, listener) in listeners where listenerId != id {
            if listener.part === part { listener.call(change) } else {
                let change = listener.part?.refresh() ?? whole
                if change.splice != nil { listener.call(change) }
            }
        }
    }

    /// Changes the text, or a part of it. The one who does so gets the change back, and the others hear of it.
    @discardableResult
    public func edit(_ part: Body? = nil, as id: UUID? = nil, _ work: (Body) throws -> BodyChange) rethrows -> BodyChange {
        let change = try work(part ?? core)
        guard let update = change.update else { return change }
        unstored.append(update)
        tell(change, in: part, except: id)
        onEdit()
        return change
    }

    /// While the user composes a character, what comes from elsewhere has to wait. It would break the character apart.
    public func setHeld(_ isHeld: Bool) {
        guard isHeld != (held != nil) else { return }
        let waiting = held ?? []
        held = isHeld ? [] : nil
        receive(waiting)
    }

    func receive(_ updates: [Data]) {
        if held != nil {
            held?.append(contentsOf: updates)
            return
        }
        for update in updates {
            do {
                let change = try core.apply(update: update)
                if change.splice != nil { tell(change, in: nil) }
            } catch {
                Log.error("받은 본문을 읽지 못했다", error)
            }
        }
    }

    /// Forgets the text, so that it can be read anew.
    func reset() {
        core = Self.empty
        (revision, unstored, held, isVersionDue, refusal, status) = (0, [], nil, false, nil, .loading)
        lock = nil
        round += 1
        versionDelay.cancel()
        for listener in listeners.values { listener.call(nil) }
    }
}

/// What the lists show of a memo while the hub does not have its last edit.
struct BodyDraft: Equatable {
    var changedAt: String
    var snippet: String
    var tags: [String]

    /// Whether the lists show the same for both.
    func looksLike(_ other: BodyDraft?) -> Bool {
        guard let other else { return false }
        return snippet == other.snippet && tags == other.tags && changedAt.prefix(16) == other.changedAt.prefix(16)
    }
}

struct BodyDelays: Sendable {
    /// After the last keystroke.
    var send = 1.0
    /// After the first keystroke that was not sent.
    var sendAtMost = 5.0
    /// After the last keystroke. The hub needs some seconds to make the snippet of a body.
    var settle = 6.0
    var version = 120.0
    /// Between two bodies that are only read to be there without a connection.
    var keep = 1.0
}

enum SyncScope { case bodies, everything }

/// Keeps the bodies of the memos that are open, and the edits of all bodies until the hub has them. An edit is stored on this device before it
/// is sent.
@MainActor final class BodyStore {
    /// The hub takes 1 MiB, and base64 makes a third more of it.
    private static let maxUpdate = 700_000
    private static let behindCode = "MEMO_DOCUMENT_BEHIND"
    private static let outdatedCode = "MEMO_CLIENT_OUTDATED"

    let api: any MemoAPI & FileAPI & VaultAPI
    let database: MemoDatabase
    let vault: Vault
    let files: FileStore
    private let delays: BodyDelays

    /// The page as the hub has it.
    var getPage: (String) -> MemoPage? = { _ in nil }
    /// Sends the edits, and with `everything` also reads what is new.
    var sync: (SyncScope) async -> Void = { _ in }
    var onDraftsChange: () -> Void = {}
    var onOpenChange: ([String]) -> Void = { _ in }
    /// The hub has an edit of this device under this number.
    var onSent: (_ seq: Int, _ pageId: String) -> Void = { _, _ in }
    var onRefused: ([String]) -> Void = { _ in }

    private(set) var bodies: [String: MemoBody] = [:]
    private var openOrder: [String] = []
    var refusals: [String: String] = [:]
    private var outdatedIds: Set<String> = []
    /// The revisions that this device was seen to have.
    private var keptRevisions: [String: Int] = [:]
    private var waiting: [String: BodyDraft] = [:]
    /// Sent, but the lists of the hub do not show it yet.
    private var sent: [String: BodyDraft] = [:]
    private var isSettling = false
    private var isKeeping = false
    private var firstUnsentAt: Date?
    private let sendDelay = Delay()
    private let settleDelay = Delay()

    init(api: any MemoAPI & FileAPI & VaultAPI, database: MemoDatabase, vault: Vault, files: FileStore, delays: BodyDelays) {
        self.api = api
        self.database = database
        self.vault = vault
        self.files = files
        self.delays = delays
    }

    var drafts: [String: BodyDraft] { sent.merging(waiting) { $1 } }
    var waitingCount: Int { waiting.count }
    /// Whether the user has written something in the last seconds. What is new is read when they pause.
    var isWriting: Bool { settleDelay.isRunning }

    func isLocked(_ pageId: String) -> Bool { getPage(pageId)?.isLocked ?? false }
    func revision(of pageId: String) -> Int { getPage(pageId)?.documentRevision ?? 0 }

    // MARK: - What is open

    /// Opens a body, or gives the one that is open. Everyone who has it closes it.
    func open(_ pageId: String) -> MemoBody {
        if let body = bodies[pageId] {
            body.openCount += 1
            return body
        }
        let body = MemoBody(pageId: pageId)
        body.openCount = 1
        bodies[pageId] = body
        openOrder.append(pageId)
        onOpenChange(openOrder)
        body.onEdit = { [weak self, weak body] in
            guard let self, let body else { return }
            handleEdit(of: body)
        }
        begin(body)
        return body
    }

    func close(_ body: MemoBody) {
        body.openCount -= 1
        guard body.openCount == 0, bodies[body.pageId] === body else { return }
        bodies[body.pageId] = nil
        openOrder.removeAll { $0 == body.pageId }
        onOpenChange(openOrder)
        Task {
            await storeSealed(body)
            await leaveVersion(of: body)
        }
    }

    func begin(_ body: MemoBody) {
        body.refusal = refusals[body.pageId]
        if outdatedIds.contains(body.pageId) { return body.status = .outdated }
        if isLocked(body.pageId) {
            Task { await loadSealed(body) }
            return
        }
        Task {
            do {
                try await load(body)
            } catch {
                Log.error("기기에 둔 본문을 읽지 못했다", error)
                body.status = .missing
            }
        }
    }

    private func load(_ body: MemoBody) async throws {
        let (stored, edits) = try await readBody(body.pageId)
        guard bodies[body.pageId] === body else { return }
        body.receive((stored.map { [$0.state] } ?? []) + edits.map(\.update))
        body.revision = stored?.revision ?? 0
        let revision = revision(of: body.pageId)
        if stored != nil || revision == 0 { body.status = .ready }
        guard revision > body.revision else { return }
        do {
            _ = try await pull(body.pageId)
        } catch {
            if body.status == .loading { body.status = .missing }
        }
    }

    /// What this device has of a memo, without what only the password opens.
    private func readBody(_ pageId: String) async throws -> (body: StoredBody?, edits: [BodyEdit]) {
        let (body, edits) = try await database.readBody(pageId)
        return (body?.sealed == nil ? body : nil, edits.filter { $0.sealed == nil })
    }

    // MARK: - Edits

    private func handleEdit(of body: MemoBody) {
        if body.lock != nil {
            body.unstored = []
            return storeSealedSoon(body)
        }
        body.isVersionDue = true
        body.versionDelay.start(delays.version) { [weak self, weak body] in
            guard let self, let body else { return }
            Task { await self.leaveVersion(of: body) }
        }
        guard !body.isStoring else { return }
        body.isStoring = true
        Task {
            while !body.unstored.isEmpty { await storeEdits(of: body) }
            body.isStoring = false
        }
    }

    private func storeEdits(of body: MemoBody) async {
        let updates = body.unstored
        body.unstored = []
        let draft = BodyDraft(changedAt: Moment.now, snippet: body.core.snippet(), tags: body.core.tags())
        do {
            let update = updates.count == 1 ? updates[0] : try mergeBodyUpdates(updates: updates)
            _ = try await database.add(
                BodyEdit(pageId: body.pageId, update: update, changedAt: draft.changedAt, snippet: draft.snippet, tags: draft.tags))
        } catch {
            Log.error("쓴 글을 기기에 저장하지 못했다", error)
        }
        let last = waiting.updateValue(draft, forKey: body.pageId)
        if !draft.looksLike(last) { onDraftsChange() }
        sendSoon()
    }

    func sendSoon() {
        let now = Date()
        let first = firstUnsentAt ?? now
        firstUnsentAt = first
        sendDelay.start(min(delays.send, max(0, first.timeIntervalSince(now) + delays.sendAtMost))) { [weak self] in
            guard let self else { return }
            Task { await self.sync(.bodies) }
        }
        settleDelay.start(delays.settle) { [weak self] in
            guard let self else { return }
            isSettling = true
            Task { await self.sync(.everything) }
        }
    }

    private func leaveVersion(of body: MemoBody) async {
        body.versionDelay.cancel()
        guard body.isVersionDue else { return }
        body.isVersionDue = false
        await sync(.bodies)
        guard waiting[body.pageId] == nil else {
            body.isVersionDue = true
            return
        }
        do { try await api.leaveVersion(of: body.pageId) } catch { Log.error("버전을 남기지 못했다", error) }
    }

    func leaveVersions() async {
        for body in bodies.values { await leaveVersion(of: body) }
    }

    private func readEdits() async throws -> [BodyEdit] {
        try await database.readEdits().filter { $0.sealed == nil && !isLocked($0.pageId) }
    }

    func readWaiting() async throws {
        let left = Dictionary(
            try await database.readEdits().map { edit in
                let isOpen = edit.sealed == nil && !isLocked(edit.pageId)
                return (edit.pageId, BodyDraft(changedAt: edit.changedAt, snippet: isOpen ? edit.snippet : "", tags: isOpen ? edit.tags : []))
            }) { $1 }
        for (pageId, draft) in waiting where left[pageId] == nil { sent[pageId] = draft }
        waiting = left
        onDraftsChange()
    }

    // MARK: - The hub

    /// Reads what the hub has and this device does not. Gives nothing when the hub has more than this app knows.
    private func pull(_ pageId: String) async throws -> (answer: BodyAnswer, state: Data)? {
        let known = try await readBody(pageId).body
        let answer = try await api.readBody(pageId, after: known.map { try bodyStateVector(update: $0.state) })
        guard answer.schemaVersion <= MemoBody.schemaVersion else {
            outdatedIds.insert(pageId)
            bodies[pageId]?.status = .outdated
            return nil
        }
        let stored = try await database.commitBody(pageId) { found in
            let readable = found?.sealed == nil ? found : nil
            return StoredBody(
                state: try mergeBodyUpdates(updates: (readable.map { [$0.state] } ?? []) + [answer.update]),
                revision: max(readable?.revision ?? 0, answer.revision))
        }
        if let body = bodies[pageId] {
            body.receive([answer.update])
            body.revision = max(body.revision, answer.revision)
            body.status = .ready
        }
        return (answer, stored?.state ?? answer.update)
    }

    /// Keeps an update that follows the stored revision.
    private func keep(_ update: Data, of pageId: String, as revision: Int, doneKeys: [Int] = []) async throws -> StoredBody? {
        try await database.commitBody(pageId, doneKeys: doneKeys) { found in
            let readable = found?.sealed == nil ? found : nil
            let known = readable?.revision ?? 0
            return StoredBody(
                state: try mergeBodyUpdates(updates: (readable.map { [$0.state] } ?? []) + [update]),
                revision: revision == known + 1 ? revision : known)
        }
    }

    private func add(_ update: Data, to pageId: String, doneKeys: [Int]) async throws {
        let receipt = try await api.addToBody(pageId, update)
        onSent(receipt.seq, pageId)
        let stored = try await keep(update, of: pageId, as: receipt.revision, doneKeys: doneKeys)
        guard let body = bodies[pageId] else { return }
        body.revision = max(body.revision, stored?.revision ?? 0)
        if receipt.revision > body.revision { _ = try await pull(pageId) }
    }

    /// Sends everything that the hub lacks, for a hub that was set back to an older copy.
    private func addAll(_ edits: [BodyEdit], to pageId: String) async throws {
        guard let (answer, state) = try await pull(pageId) else { return }
        let everything = try Body.open(updates: [state] + edits.map(\.update))
        try await add(try everything.encodeSince(stateVector: answer.stateVector), to: pageId, doneKeys: edits.map(\.key))
    }

    /// Keeps edits together as long as the hub can take them in one request.
    private static func split(_ edits: [BodyEdit]) -> [[BodyEdit]] {
        var (parts, size) = ([[BodyEdit]](), 0)
        for edit in edits {
            if parts.isEmpty || size + edit.update.count > maxUpdate {
                parts.append([])
                size = 0
            }
            parts[parts.count - 1].append(edit)
            size += edit.update.count
        }
        return parts
    }

    private func send(_ edits: [BodyEdit], of pageId: String) async throws {
        do {
            do {
                for part in Self.split(edits) {
                    try await add(try mergeBodyUpdates(updates: part.map(\.update)), to: pageId, doneKeys: part.map(\.key))
                }
            } catch let error as HubError where error.code == Self.behindCode {
                try await addAll(try await readBody(pageId).edits, to: pageId)
            }
        } catch let error as HubError {
            if error.isNotFound {
                try await database.commitBody(pageId, doneKeys: edits.map(\.key))
                return onRefused([error.code])
            }
            guard error.isRefusal else { throw error }
            refusals[pageId] = error.code
            bodies[pageId]?.refusal = error.code
            if error.code == Self.outdatedCode {
                outdatedIds.insert(pageId)
                bodies[pageId]?.status = .outdated
            }
        }
    }

    /// Sends the edits of all bodies, after the pages that they belong to were sent.
    func sendAll() async throws {
        firstUnsentAt = nil
        let edits = try await readEdits()
        var byPage: [(pageId: String, edits: [BodyEdit])] = []
        for edit in edits {
            if let index = byPage.firstIndex(where: { $0.pageId == edit.pageId }) { byPage[index].edits.append(edit) } else { byPage.append((edit.pageId, [edit])) }
        }
        for (pageId, edits) in byPage where refusals[pageId] == nil && !outdatedIds.contains(pageId) { try await send(edits, of: pageId) }
        try await sendSealed()
        if !edits.isEmpty || !waiting.isEmpty { try await readWaiting() }
    }

    /// Brings the open bodies up to date with their pages.
    func catchUp() async throws {
        for body in bodies.values {
            if isLocked(body.pageId) != (body.lock != nil || body.status == .locked) {
                body.reset()
                begin(body)
                continue
            }
            if isLocked(body.pageId) {
                try await catchUpSealed(body)
                continue
            }
            if body.status != .missing, body.status == .outdated || revision(of: body.pageId) <= body.revision { continue }
            do {
                _ = try await pull(body.pageId)
            } catch let error as HubError where error.isRefusal || error.isNotFound {
                if body.status != .ready { body.status = .missing }
            }
        }
        guard isSettling else { return }
        isSettling = false
        sent = [:]
        onDraftsChange()
    }

    /// Takes what the hub tells at once about an open body. After a gap it asks for what is missing.
    func receiveLive(_ pageId: String, revision: Int, schemaVersion: Int?, update: Data) async {
        guard !isLocked(pageId), let body = bodies[pageId], body.status == .ready, revision > body.revision else { return }
        do {
            if revision > body.revision + 1 || (schemaVersion ?? 0) > MemoBody.schemaVersion {
                _ = try await pull(pageId)
                return
            }
            body.revision = revision
            body.receive([update])
            _ = try await keep(update, of: pageId, as: revision)
        } catch {
            if !(error is HubError) { Log.error("다른 기기에서 쓴 글을 저장하지 못했다", error) }
        }
    }

    /// Reads the bodies that this device lacks, one after the other, so that they open without a connection.
    func keep(_ pageIds: [String], while canGoOn: () -> Bool) async {
        guard !isKeeping else { return }
        isKeeping = true
        defer { isKeeping = false }
        func isKept(_ id: String) -> Bool { outdatedIds.contains(id) || (keptRevisions[id] ?? 0) >= revision(of: id) }
        do {
            for pageId in pageIds where !isKept(pageId) {
                keptRevisions[pageId] = try await database.readBody(pageId).body?.revision ?? 0
                if isKept(pageId) { continue }
                guard canGoOn() else { return }
                do {
                    keptRevisions[pageId] = isLocked(pageId) ? try await fetchSealed(pageId).revision : try await pull(pageId)?.answer.revision ?? 0
                } catch let error as HubError where error.isNotFound {}
                try await Task.sleep(for: .seconds(delays.keep))
            }
        } catch {
            if !(error is HubError) { Log.error("본문을 미리 받지 못했다", error) }
        }
    }

    // MARK: - What the user decides

    /// Lets the edits of a body go to the hub once more.
    func retry(_ pageId: String) async {
        refusals[pageId] = nil
        bodies[pageId]?.refusal = nil
        await sync(.bodies)
    }

    /// Goes back to what the hub has.
    func discard(_ pageId: String) async throws {
        let edits = isLocked(pageId) ? try await database.readBody(pageId).edits : try await readBody(pageId).edits
        try await database.commitBody(pageId, doneKeys: edits.map(\.key))
        refusals[pageId] = nil
        try await readWaiting()
        guard let body = bodies[pageId] else { return }
        body.reset()
        begin(body)
    }

    func stop() {
        sendDelay.cancel()
        settleDelay.cancel()
        for body in bodies.values { body.versionDelay.cancel() }
    }
}
