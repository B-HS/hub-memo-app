import Foundation
import MemoCore

#if canImport(CryptoKit)
    import CryptoKit
#else
    import Crypto
#endif

/// What an open text of a locked memo needs to be stored.
@MainActor final class BodyLock {
    let key: SymmetricKey
    let encryption: PageEncryption
    var files: [String: FileInfo]
    /// The edits on this device that the text has in it.
    var knownKeys: [Int]
    var isDirty = false
    var storing: Task<Void, Never>?

    init(key: SymmetricKey, encryption: PageEncryption, files: [String: FileInfo], knownKeys: [Int]) {
        self.key = key
        self.encryption = encryption
        self.files = files
        self.knownKeys = knownKeys
    }
}

/// The texts of the locked memos. The hub and the storage of this device only ever get them encrypted, always as a whole. When another device has
/// written in the meantime, the hub refuses, and the two texts are brought together here.
extension BodyStore {
    static let unsentCode = "MEMO_LOCK_UNSENT"
    static let tooLargeCode = "MEMO_LOCK_FILE_TOO_LARGE"
    private static let staleCode = "MEMO_STALE_DOCUMENT"
    private static let notLockedCode = "MEMO_PAGE_NOT_LOCKED"
    /// The hub already has the text locked.
    private static let lockedCode = "MEMO_PAGE_LOCKED"
    private static let attemptCount = 5

    // MARK: - Reading

    private func encryption(of pageId: String) -> PageEncryption? { getPage(pageId)?.encryption }

    private func openText(_ sealed: Data, _ encryption: PageEncryption, of pageId: String) async throws -> SealedText {
        let key = try vault.pageKey(encryption, of: pageId)
        return try await Task.detached { try SealedText(sealed, with: key, of: pageId) }.value
    }

    /// An edit that was written before this device heard that the memo is locked is not encrypted.
    private func openEdit(_ edit: BodyEdit) async throws -> SealedText {
        guard let sealed = edit.sealed else { return SealedText(update: edit.update) }
        return try await openText(edit.update, sealed.encryption, of: edit.pageId)
    }

    private func learnFiles(_ infos: [String: FileInfo], key: SymmetricKey, of pageId: String) {
        files.add(infos.mapValues { FileSecret(pageId: pageId, key: key, info: $0) })
    }

    /// Reads what the hub has and keeps it on this device, still encrypted.
    @discardableResult
    func fetchSealed(_ pageId: String) async throws -> SealedAnswer {
        let answer = try await api.readSealed(pageId)
        try await database.commitBody(pageId) { _ in StoredBody(state: answer.content, revision: answer.revision, sealed: answer.encryption) }
        return answer
    }

    private func readStoredSealed(_ pageId: String) async throws -> SealedAnswer? {
        guard let body = try await database.readBody(pageId).body, let encryption = body.sealed else { return nil }
        return SealedAnswer(revision: body.revision, encryption: encryption, content: body.state)
    }

    /// What this device has, or what the hub has when that is newer. Without a connection the older one is better than none.
    private func readSealed(_ pageId: String) async throws -> SealedAnswer {
        let stored = try await readStoredSealed(pageId)
        if let stored, stored.revision >= revision(of: pageId) { return stored }
        do { return try await fetchSealed(pageId) } catch let error as HubError {
            guard let stored else { throw error }
            return stored
        }
    }

    /// The text of a locked memo with what this device has not sent yet, or `nil` while nobody has opened the vault.
    private func readWhole(_ pageId: String) async throws -> (text: SealedText, known: SealedAnswer, keys: [Int])? {
        guard vault.isOpen(encryption(of: pageId)) else { return nil }
        let known = try await readSealed(pageId)
        let edits = try await database.readBody(pageId).edits
        var texts = [try await openText(known.content, known.encryption, of: pageId)]
        for edit in edits { texts.append(try await openEdit(edit)) }
        return (try SealedText(joining: texts), known, edits.map(\.key))
    }

    func readOpened(_ pageId: String) async throws -> SealedText? {
        guard let (text, known, _) = try await readWhole(pageId) else { return nil }
        learnFiles(text.files, key: try vault.pageKey(known.encryption, of: pageId), of: pageId)
        return text
    }

    func loadSealed(_ body: MemoBody) async {
        let pageId = body.pageId
        guard let encryption = encryption(of: pageId) else { return }
        guard vault.isOpen(encryption) else { return body.status = .locked }
        body.round += 1
        let round = body.round
        var isLate: Bool { bodies[pageId] !== body || body.round != round }
        body.status = .loading
        do {
            guard let (text, known, keys) = try await readWhole(pageId), !isLate else { return }
            let key = try vault.pageKey(known.encryption, of: pageId)
            learnFiles(text.files, key: key, of: pageId)
            guard text.schemaVersion <= MemoBody.schemaVersion else { return body.status = .outdated }
            let shown = Set(try listBodyFiles(update: text.update))
            body.lock = BodyLock(
                key: key, encryption: try vault.renew(known.encryption, of: pageId), files: text.files.filter { shown.contains($0.key) }, knownKeys: keys)
            body.revision = known.revision
            body.receive([text.update])
            body.status = .ready
        } catch {
            if isLate { return }
            if !(error is HubError) { Log.error("잠긴 글을 열지 못했다", error) }
            body.status = .missing
        }
    }

    // MARK: - Writing

    /// Stores a text in the place of the edits that are in it.
    private func storeText(_ pageId: String, _ text: SealedText, _ encryption: PageEncryption, revision: Int, doneKeys: [Int]) async throws -> Int {
        let key = try vault.pageKey(encryption, of: pageId)
        let update = try await Task.detached { try text.seal(with: key, of: pageId) }.value
        let sealed = SealedEdit(encryption: encryption, revision: revision, fileIds: try text.fileIds)
        let edit = try await database.add(BodyEdit(pageId: pageId, update: update, changedAt: Moment.now, snippet: "", tags: [], sealed: sealed))
        try await database.commitBody(pageId, doneKeys: doneKeys)
        return edit
    }

    func storeSealedSoon(_ body: MemoBody) {
        guard let lock = body.lock else { return }
        lock.isDirty = true
        guard lock.storing == nil else { return }
        lock.storing = Task {
            await storeText(of: body, lock)
            lock.storing = nil
        }
    }

    private func storeText(of body: MemoBody, _ lock: BodyLock) async {
        while lock.isDirty {
            lock.isDirty = false
            do {
                let text = SealedText(files: lock.files, update: body.core.encode())
                lock.knownKeys = [try await storeText(body.pageId, text, lock.encryption, revision: body.revision, doneKeys: lock.knownKeys)]
                try await readWaiting()
            } catch {
                lock.isDirty = true
                return Log.error("잠긴 글을 기기에 저장하지 못했다", error)
            }
            sendSoon()
        }
    }

    /// Stores what was written, encrypted, while the key is still there.
    func storeSealed(_ body: MemoBody) async {
        guard let lock = body.lock else { return }
        await lock.storing?.value
        await storeText(of: body, lock)
    }

    func storeAllSealed() async { for body in Array(bodies.values) { await storeSealed(body) } }

    // MARK: - The hub

    /// Whether an edit belongs to a memo that is locked, or was when it was written.
    private func isSealed(_ edit: BodyEdit) -> Bool { edit.sealed != nil || isLocked(edit.pageId) }

    func sendSealed() async throws {
        var pageIds: [String] = []
        for edit in try await database.readEdits() where isSealed(edit) && !pageIds.contains(edit.pageId) { pageIds.append(edit.pageId) }
        for pageId in pageIds where refusals[pageId] == nil { try await sendSealed(pageId) }
    }

    /// What cannot be brought together without the password stays here.
    private func sendSealed(_ pageId: String, attempt: Int = 1) async throws {
        let edits = try await database.readBody(pageId).edits
        guard let edit = edits.first, attempt <= Self.attemptCount else { return }
        let stored = try await readStoredSealed(pageId)
        guard edits.count == 1, let sealed = edit.sealed, sealed.revision >= stored?.revision ?? 0 else {
            let known: SealedAnswer
            do { known = if let stored { stored } else { try await fetchSealed(pageId) } } catch let error as HubError {
                return try await handleRefusal(error, of: pageId, attempt)
            }
            if try await merge(known, into: pageId) { try await sendSealed(pageId, attempt: attempt + 1) }
            return
        }
        do {
            let isMoved = encryption(of: pageId)?.wrappedKey != sealed.encryption.wrappedKey
            let receipt = try await api.writeSealed(
                pageId, after: sealed.revision, SealedWrite(content: edit.update, fileIds: sealed.fileIds), isMoved ? sealed.encryption : nil)
            onSent(receipt.seq, pageId)
            try await database.commitBody(pageId, doneKeys: [edit.key]) { _ in
                StoredBody(state: edit.update, revision: receipt.revision, sealed: sealed.encryption)
            }
            if let body = bodies[pageId], body.revision == sealed.revision { body.revision = receipt.revision }
        } catch let error as HubError {
            try await handleRefusal(error, of: pageId, attempt)
        }
    }

    private func handleRefusal(_ error: HubError, of pageId: String, _ attempt: Int) async throws {
        switch error.code {
        case Self.staleCode:
            if try await merge(fetchSealed(pageId), into: pageId) { try await sendSealed(pageId, attempt: attempt + 1) }
        case Self.notLockedCode: try await release(pageId)
        case _ where error.isNotFound:
            try await database.commitBody(pageId, doneKeys: database.readBody(pageId).edits.map(\.key))
        case _ where error.isRefusal:
            refusals[pageId] = error.code
            bodies[pageId]?.refusal = error.code
        default: throw error
        }
    }

    /// Brings the edits that wait here together with a text of the hub. It needs the password, so without it everything waits on.
    private func merge(_ known: SealedAnswer, into pageId: String) async throws -> Bool {
        let edits = try await database.readBody(pageId).edits
        guard ([known.encryption] + edits.compactMap(\.sealed?.encryption)).allSatisfy(vault.isOpen) else { return false }
        var texts = [try await openText(known.content, known.encryption, of: pageId)]
        for edit in edits { texts.append(try await openEdit(edit)) }
        let text = try SealedText(joining: texts)
        let doneKeys = edits.map(\.key)
        let key = try await storeText(pageId, text, vault.renew(known.encryption, of: pageId), revision: known.revision, doneKeys: doneKeys)
        guard let body = bodies[pageId], let lock = body.lock, body.status == .ready else { return true }
        lock.files.merge(text.files) { old, _ in old }
        lock.knownKeys = lock.knownKeys.filter { !doneKeys.contains($0) } + [key]
        learnFiles(text.files, key: lock.key, of: pageId)
        body.revision = known.revision
        body.receive([text.update])
        return true
    }

    /// A memo that another device has unlocked takes its edits as any other.
    private func release(_ pageId: String) async throws {
        let edits = try await database.readBody(pageId).edits.filter { $0.sealed != nil }
        guard !edits.isEmpty, edits.allSatisfy({ vault.isOpen($0.sealed?.encryption) }) else { return }
        var texts: [SealedText] = []
        for edit in edits { texts.append(try await openEdit(edit)) }
        let text = try SealedText(joining: texts)
        _ = try await database.add(BodyEdit(pageId: pageId, update: text.update, changedAt: Moment.now, snippet: "", tags: []))
        try await database.commitBody(pageId, doneKeys: edits.map(\.key))
        Task { await sync(.everything) }
    }

    func catchUpSealed(_ body: MemoBody) async throws {
        if body.status == .missing { return await loadSealed(body) }
        guard body.status == .ready, revision(of: body.pageId) > body.revision else { return }
        let known = try await fetchSealed(body.pageId)
        guard vault.isOpen(known.encryption), let lock = body.lock else { return }
        let text = try await openText(known.content, known.encryption, of: body.pageId)
        learnFiles(text.files, key: lock.key, of: body.pageId)
        lock.files.merge(text.files) { $1 }
        body.revision = known.revision
        body.receive([text.update])
    }

    /// Deletes what this device has of locked memos in a form that anyone can read, and keeps them encrypted.
    func adoptSealed(_ pageIds: [String]) async throws {
        for pageId in pageIds {
            guard let body = try await database.readBody(pageId).body, body.sealed == nil else { continue }
            await files.forgetCopies(try listBodyFiles(update: body.state))
            try await fetchSealed(pageId)
        }
    }

    // MARK: - The vault

    /// Opens what waited for the password.
    func handleVaultOpen() {
        for body in bodies.values where body.status == .locked { Task { await loadSealed(body) } }
        Task { await sync(.bodies) }
    }

    /// Forgets every text that is open.
    func handleVaultClose() {
        for body in bodies.values where isLocked(body.pageId) {
            body.reset()
            body.status = .locked
        }
    }

    /// The text has to know a file before it shows it.
    func addFiles(_ added: [(id: String, info: FileInfo)], to pageId: String) {
        for (id, info) in added { bodies[pageId]?.lock?.files[id] = info }
    }

    // MARK: - Locking and unlocking

    private func checkNothingWaits(_ pageId: String) async throws {
        if !(try await database.readBody(pageId).edits.isEmpty) { throw HubError(code: Self.unsentCode, status: 409) }
    }

    /// Runs `work` again as long as the hub has a newer text than it has begun with.
    private func untilFresh(_ work: () async throws -> Void) async throws {
        for attempt in 1... {
            do { return try await work() } catch let error as HubError where error.code == Self.staleCode && attempt < Self.attemptCount {}
        }
    }

    /// Gives the files of a memo another id, one after the other. A file whose content is gone stays as it is.
    private func exchange(
        _ ids: [String], _ exchanged: inout [String: String], _ onProgress: (Int) -> Void, _ send: (String) async throws -> String
    ) async throws {
        for (index, id) in ids.enumerated() {
            do { exchanged[id] = try await send(id) } catch let error as HubError where error.isNotFound {}
            onProgress((index + 1) * 100 / ids.count)
        }
    }

    /// Encrypts the files and the text of a memo here and lets the hub forget what it had. Everything that was written has to be on the hub before.
    func lock(_ pageId: String, _ onProgress: (Int) -> Void) async throws {
        await sync(.bodies)
        try await checkNothingWaits(pageId)
        let (key, encryption) = try vault.makePageKey(for: pageId)
        var exchanged: [String: String] = [:]
        var infos: [String: FileInfo] = [:]
        do {
            try await untilFresh {
                let answer = try await api.readBody(pageId, after: nil)
                let ids = try listBodyFiles(update: answer.update).filter { exchanged[$0] == nil }
                try await exchange(ids, &exchanged, onProgress) { id in
                    let (newId, info) = try await files.sendLocked(id, FileSecret.Lock(pageId: pageId, key: key))
                    infos[newId] = info
                    return newId
                }
                let update = try replaceBodyFiles(update: answer.update, exchanged: exchanged.map { ExchangedFile(id: $0.key, newId: $0.value) })
                let shown = try listBodyFiles(update: update)
                let text = SealedText(schemaVersion: answer.schemaVersion, files: infos.filter { shown.contains($0.key) }, update: update)
                let sealed = try text.seal(with: key, of: pageId)
                let receipt = try await api.lock(pageId, at: answer.revision, SealedWrite(content: sealed, fileIds: shown), encryption)
                onSent(receipt.seq, pageId)
                try await database.commitBody(pageId) { _ in StoredBody(state: sealed, revision: receipt.revision, sealed: encryption) }
            }
        } catch let error as HubError where error.code == Self.lockedCode {}
        await files.forgetCopies(Array(exchanged.keys))
        await sync(.everything)
    }

    /// Makes a locked memo an ordinary one again.
    func unlock(_ pageId: String, _ onProgress: (Int) -> Void) async throws {
        await storeAllSealed()
        await sync(.bodies)
        try await checkNothingWaits(pageId)
        var exchanged: [String: String] = [:]
        do {
            try await untilFresh {
                let known = try await fetchSealed(pageId)
                let text = try await openText(known.content, known.encryption, of: pageId)
                learnFiles(text.files, key: try vault.pageKey(known.encryption, of: pageId), of: pageId)
                let ids = try listBodyFiles(update: text.update).filter { exchanged[$0] == nil && text.files[$0] != nil }
                try await exchange(ids, &exchanged, onProgress) { try await files.sendOpened($0) }
                let update = try replaceBodyFiles(update: text.update, exchanged: exchanged.map { ExchangedFile(id: $0.key, newId: $0.value) })
                let receipt = try await api.unlock(pageId, at: known.revision, update)
                onSent(receipt.seq, pageId)
                try await database.commitBody(pageId) { _ in StoredBody(state: update, revision: receipt.revision) }
            }
        } catch let error as HubError where error.code == Self.notLockedCode {}
        await files.forgetCopies(Array(exchanged.keys))
        await sync(.everything)
    }
}
