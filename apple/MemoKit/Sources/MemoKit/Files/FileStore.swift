import Foundation
import Observation

/// What is known of a file, for everything that shows it.
@MainActor @Observable public final class OpenFile: Identifiable {
    public enum Status: Sendable {
        case loading, ready
        /// The hub does not have it yet.
        case waiting, sending
        /// The hub does not take it.
        case refused
        /// Another device has not sent it yet.
        case arriving
        /// Nobody has it.
        case gone
        /// It could not be read now.
        case failed
    }

    public nonisolated let id: String
    public internal(set) var status = Status.loading
    public internal(set) var info: FileInfo?
    /// A small picture as a `data:` address.
    public internal(set) var thumbnail: String?
    /// Shows the content. An address of the hub stops working after some minutes.
    public internal(set) var url: URL?
    public internal(set) var percent = 0
    /// The code of the hub for what it does not take.
    public internal(set) var refusal: String?
    @ObservationIgnored fileprivate var readAt = Date.distantPast
    @ObservationIgnored fileprivate var arrivalCount = 0
    @ObservationIgnored fileprivate let delay = Delay()

    fileprivate init(id: String) { self.id = id }

    public var isShown: Bool { url != nil }
}

/// A file that comes into a memo. What it is has been found out before.
public struct NewFile: Sendable {
    public enum Content: Sendable {
        case data(Data)
        /// It is copied, so that the original can go.
        case file(URL)

        func read() throws -> Data {
            switch self {
            case .data(let data): data
            case .file(let url): try Data(contentsOf: url, options: .mappedIfSafe)
            }
        }
    }

    public var content: Content
    public var info: FileInfo

    public init(_ content: Content, _ info: FileInfo) {
        self.content = content
        self.info = info
    }
}

struct FileDelays: Sendable {
    var retry = [5.0, 15, 30, 60]
    var arrival = [3.0, 5, 10, 20, 40]
}

/// Keeps the files of the memos. A new one is stored on this device, shows at once and goes to the hub when it can be reached. Pictures and small
/// files that were seen stay on this device, so that they are there without a connection.
@MainActor @Observable public final class FileStore {
    private struct Weak { weak var file: OpenFile? }

    private static let sendingLimit = 3
    private static let attemptLimit = 5
    private static let urlLifetime: TimeInterval = 240
    static let maxBytes = 1_073_741_824

    public private(set) var waitingCount = 0
    @ObservationIgnored var onSignedOut: () -> Void = {}
    @ObservationIgnored private var opened: [String: Weak] = [:]
    @ObservationIgnored private var refusals: [String: String] = [:]
    @ObservationIgnored private var attempts: [String: Int] = [:]
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var failureCount = 0
    /// Of the locked memos that are open.
    @ObservationIgnored private var secrets: [String: FileSecret] = [:]
    @ObservationIgnored private let retryDelay = Delay()
    private let api: any FileAPI
    private let database: MemoDatabase
    private let delays: FileDelays

    init(api: any FileAPI, database: MemoDatabase, delays: FileDelays) {
        self.api = api
        self.database = database
        self.delays = delays
        dropOpened()
    }

    /// The file, which is read as long as somebody has it.
    public func open(_ id: String) -> OpenFile {
        if let file = opened[id]?.file {
            if let url = file.url, !url.isFileURL, file.readAt.timeIntervalSinceNow < -Self.urlLifetime { Task { await load(file) } }
            return file
        }
        opened = opened.filter { $0.value.file != nil }
        let file = OpenFile(id: id)
        opened[id] = Weak(file: file)
        Task { await load(file) }
        return file
    }

    /// Reads the file again, as when its address has stopped working.
    public func reload(_ file: OpenFile) async {
        file.arrivalCount = 0
        await load(file)
    }

    private func load(_ file: OpenFile) async {
        do {
            if let (stored, url) = try await database.readFile(file.id) {
                let refusal = refusals[file.id]
                file.info = secrets[file.id]?.info ?? stored.info
                file.url = try await openStored(file.id, url)
                file.refusal = refusal
                if file.status != .sending { file.status = !stored.isWaiting ? .ready : refusal == nil ? .waiting : .refused }
                return
            }
            try await pull(file)
        } catch {
            let isGone = (error as? HubError)?.isNotFound == true
            if !(error is HubError) { Log.error("파일을 읽지 못했다", error) }
            file.status = isGone ? .gone : .failed
        }
    }

    private func pull(_ file: OpenFile) async throws {
        let found = try await api.readFile(file.id)
        file.info = secrets[file.id]?.info ?? found.info
        file.thumbnail = found.thumbnail
        guard found.status == "ready", let address = found.url else {
            file.status = found.status == nil ? .gone : .arriving
            guard found.status != nil, delays.arrival.indices.contains(file.arrivalCount) else { return }
            let seconds = delays.arrival[file.arrivalCount]
            file.arrivalCount += 1
            file.delay.start(seconds) { [weak self, weak file] in
                guard let self, let file else { return }
                Task { await self.load(file) }
            }
            return
        }
        file.readAt = Date()
        if found.info.isKept {
            let content = try await api.loadContent(address)
            let url = try await database.keep(StoredFile(id: file.id, info: found.info, isWaiting: false), .file(content), isMoved: true)
            file.url = try await openStored(file.id, url)
        } else if secrets[file.id] != nil {
            let content = try await api.loadContent(address)
            defer { try? FileManager.default.removeItem(at: content) }
            file.url = try await openStored(file.id, content)
        } else {
            file.url = (api as? HubClient)?.contentURL(address) ?? URL(string: address)
        }
        file.status = .ready
    }

    /// Takes files of the user and returns their names for the text. They do not wait for the hub. For a locked memo `lock` encrypts them first.
    func add(_ files: [NewFile], pageId: String? = nil, lock: FileSecret.Lock? = nil) async throws -> [(id: String, info: FileInfo)] {
        guard files.allSatisfy({ ($0.info.sizeBytes ?? 0) <= (lock == nil ? Self.maxBytes : FileSecret.maxBytes) }) else { throw HubError(code: "DRIVE_FILE_TOO_LARGE", status: 413) }
        var added: [(id: String, info: FileInfo)] = []
        for file in files {
            let id = UUID().uuidString.lowercased()
            if let lock {
                let (content, info) = try await FileSecret.seal(file.content.read(), lock)
                secrets[id] = FileSecret(lock, file.info)
                _ = try await database.keep(StoredFile(id: id, info: info, pageId: pageId, isWaiting: true), .data(content))
            } else {
                _ = try await database.keep(StoredFile(id: id, info: file.info, pageId: pageId, isWaiting: true), file.content)
            }
            added.append((id, file.info))
        }
        await count()
        sendAll()
        return added
    }

    /// Waits until the hub has a file. Returns `false` when it does not take it.
    public func waitForArrival(_ id: String) async -> Bool {
        let file = open(id)
        while !Task.isCancelled {
            switch file.status {
            case .ready: return true
            case .refused, .gone: return false
            default: try? await Task.sleep(for: .milliseconds(300))
            }
        }
        return false
    }

    /// The content itself, for a download or to go on with a drawing.
    public func readContent(_ id: String) async throws -> URL {
        if let stored = try await database.readFile(id) { return try await openStored(id, stored.url) }
        let found = try await api.readFile(id)
        guard let address = found.url else { throw HubError(code: "NOT_FOUND", status: 404) }
        return try await openStored(id, try await api.loadContent(address))
    }

    // MARK: - Locked memos

    /// Where the contents of locked memos are while somebody looks at them.
    private var openedFolder: URL { database.folder.appending(path: "opened", directoryHint: .isDirectory) }

    private func dropOpened() { try? FileManager.default.removeItem(at: openedFolder) }

    /// A content that can be shown: the file as it is, or an opened copy of one that belongs to a locked memo.
    private func openStored(_ id: String, _ url: URL) async throws -> URL {
        guard let secret = secrets[id] else { return url }
        let opened = openedFolder.appending(path: StoredFile(id: id, info: secret.info, isWaiting: false).fileName)
        if !FileManager.default.fileExists(atPath: opened.path) { try await secret.open(url, to: opened) }
        guard secrets[id] != nil else {
            try? FileManager.default.removeItem(at: opened)
            throw VaultCrypto.Failure.unreadable
        }
        return opened
    }

    /// Lets the files of a locked memo be shown while the memo is open.
    func add(_ added: [String: FileSecret]) {
        let unknown = added.keys.filter { secrets[$0] == nil }
        secrets.merge(added) { $1 }
        for file in unknown.compactMap({ opened[$0]?.file }) { Task { await reload(file) } }
    }

    /// Forgets how the files of locked memos are opened, and what was shown of them.
    func dropSecrets() {
        for file in secrets.keys.compactMap({ opened[$0]?.file }) { (file.status, file.info, file.thumbnail, file.url) = (.loading, nil, nil, nil) }
        secrets = [:]
        dropOpened()
    }

    private func readInfo(_ id: String) async throws -> FileInfo {
        if let stored = try await database.readFile(id) { return stored.file.info }
        return try await api.readFile(id).info
    }

    private func send(_ content: Data, _ info: FileInfo) async throws -> String {
        let id = UUID().uuidString.lowercased()
        let url = FileManager.default.temporaryDirectory.appending(path: "sent-\(id)")
        try content.write(to: url, options: .atomic)
        defer { try? FileManager.default.removeItem(at: url) }
        try await api.sendFile(StoredFile(id: id, info: info, isWaiting: false), content: url) { _ in }
        return id
    }

    /// Sends a file once more, encrypted and under a new id.
    func sendLocked(_ id: String, _ lock: FileSecret.Lock) async throws -> (id: String, info: FileInfo) {
        let info = try await readInfo(id)
        let content = try Data(contentsOf: try await readContent(id), options: .mappedIfSafe)
        guard content.count <= FileSecret.maxBytes else { throw HubError(code: BodyStore.tooLargeCode, status: 413) }
        let sealed = try await FileSecret.seal(content, lock)
        return (try await send(sealed.content, sealed.info), info)
    }

    /// The other way round, for a memo whose lock goes away.
    func sendOpened(_ id: String) async throws -> String {
        guard let info = secrets[id]?.info else { throw HubError(code: "NOT_FOUND", status: 404) }
        return try await send(Data(contentsOf: try await readContent(id), options: .mappedIfSafe), info)
    }

    private func count() async {
        guard let ids = try? await database.listWaitingFiles() else { return }
        waitingCount = ids.count
    }

    // MARK: - Sending

    /// Sends what waits, a few files at a time, until none is left that can go.
    func sendAll() {
        guard sending == nil else { return }
        retryDelay.cancel()
        sending = Task {
            let isDone = await sendUntilDone()
            sending = nil
            guard !isDone, !Task.isCancelled else { return failureCount = 0 }
            let seconds = delays.retry[min(failureCount, delays.retry.count - 1)]
            failureCount += 1
            retryDelay.start(seconds) { [weak self] in self?.sendAll() }
        }
    }

    /// Returns when what waits is at the hub, or could not go there.
    func settle() async {
        sendAll()
        await sending?.value
    }

    private func sendUntilDone() async -> Bool {
        while !Task.isCancelled {
            await count()
            let ids = ((try? await database.listWaitingFiles()) ?? []).filter { refusals[$0] == nil }
            if ids.isEmpty { return true }
            for start in stride(from: 0, to: ids.count, by: Self.sendingLimit) {
                let tasks = ids[start..<min(start + Self.sendingLimit, ids.count)].map { id in Task { await self.send(id) } }
                for task in tasks where await !task.value { return false }
            }
        }
        return false
    }

    /// Returns whether the next files can go on.
    private func send(_ id: String) async -> Bool {
        guard let (stored, url) = try? await database.readFile(id), stored.isWaiting else { return true }
        let shown = opened[id]?.file
        shown?.status = .sending
        shown?.percent = 0
        do {
            try await api.sendFile(stored, content: url) { [weak self] percent in
                Task { @MainActor in self?.opened[id]?.file?.percent = percent }
            }
            attempts[id] = nil
            try await database.markSent(id)
            opened[id]?.file?.status = .ready
            return true
        } catch {
            opened[id]?.file?.status = .waiting
            guard let error = error as? HubError else {
                Log.error("파일을 보내지 못했다", error)
                return false
            }
            if error.isSignedOut {
                onSignedOut()
                return false
            }
            if !error.isNetwork, error.status != 429 { attempts[id, default: 0] += 1 }
            guard error.isRefusal || attempts[id, default: 0] >= Self.attemptLimit else { return false }
            refusals[id] = error.code
            opened[id]?.file?.refusal = error.code
            opened[id]?.file?.status = .refused
            return true
        }
    }

    /// Sends a file once more that the hub did not take, or reads one again that could not be read.
    public func retry(_ file: OpenFile) {
        guard file.status == .refused else {
            Task { await reload(file) }
            return
        }
        refusals[file.id] = nil
        attempts[file.id] = nil
        file.refusal = nil
        file.status = .waiting
        sendAll()
    }

    /// Forgets the copies of this device that the hub has as well.
    public func forgetCopies(_ ids: [String]) async { try? await database.removeFiles(ids) }

    /// Looks again for what could not be read, and sends what waits.
    func wake() {
        for file in opened.values.compactMap(\.file) where file.status == .failed || file.status == .arriving { Task { await reload(file) } }
        sendAll()
    }

    func stop() {
        sending?.cancel()
        retryDelay.cancel()
        for file in opened.values.compactMap(\.file) { file.delay.cancel() }
    }
}
