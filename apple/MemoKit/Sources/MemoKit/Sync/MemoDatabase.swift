import Foundation

/// How the databases are made, and how they show their rows.
public struct MemoStructure: Sendable {
    public var sources: [MemoSource] = []
    public var views: [MemoView] = []
    public var deletedSourceIds: [String] = []
    public var deletedViewIds: [String] = []

    public init(sources: [MemoSource] = [], views: [MemoView] = [], deletedSourceIds: [String] = [], deletedViewIds: [String] = []) {
        self.sources = sources
        self.views = views
        self.deletedSourceIds = deletedSourceIds
        self.deletedViewIds = deletedViewIds
    }

    var isEmpty: Bool { sources.isEmpty && views.isEmpty && deletedSourceIds.isEmpty && deletedViewIds.isEmpty }
}

struct MemoCommit: Sendable {
    var pages: [MemoPage] = []
    var deletedPageIds: [String] = []
    var structure = MemoStructure()
    /// Where the next request for changes goes on. Missing while a first read is not complete.
    var cursor: String?
    /// Changes that the hub has answered.
    var doneIds: Set<String> = []
    /// Missing when they have not changed.
    var settings: MemoSettings?
}

/// A body as the hub has it. With `sealed` nobody can read the `state` without the password.
struct StoredBody: Sendable, Equatable {
    var state: Data
    var revision: Int
    var sealed: PageEncryption?
}

/// What was written into a body and may not be on the hub yet.
struct BodyEdit: Sendable, Equatable {
    var key = 0
    var pageId: String
    var update: Data
    var changedAt: String
    var snippet: String
    var tags: [String]
    var sealed: SealedEdit?
}

/// Of an edit of a locked memo. It is the whole text, made from what the hub had at a revision.
struct SealedEdit: Codable, Sendable, Equatable {
    var encryption: PageEncryption
    var revision: Int
    var fileIds: [String]
}

struct StoredMemos: Sendable {
    var pages: [MemoPage]
    var sources: [MemoSource]
    var views: [MemoView]
    var queue: [QueuedOperation]
    var cursor: String?
    var settings: MemoSettings?
}

/// What this device keeps for one user.
public actor MemoDatabase {
    nonisolated let folder: URL
    private var connection: SQLite?

    private enum Name: String {
        case cursor, settings, vault, calendar, me
    }

    private static let version = 1
    private static let tables = """
        CREATE TABLE IF NOT EXISTS pages (id TEXT PRIMARY KEY, content BLOB NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS sources (id TEXT PRIMARY KEY, content BLOB NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS views (id TEXT PRIMARY KEY, content BLOB NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS queue (id TEXT PRIMARY KEY, place INTEGER NOT NULL, content BLOB NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS notes (name TEXT PRIMARY KEY, content BLOB NOT NULL) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS bodies (pageId TEXT PRIMARY KEY, revision INTEGER NOT NULL, sealed BLOB, state BLOB NOT NULL);
        CREATE TABLE IF NOT EXISTS edits (
            key INTEGER PRIMARY KEY AUTOINCREMENT, pageId TEXT NOT NULL, changedAt TEXT NOT NULL, snippet TEXT NOT NULL, tags BLOB NOT NULL,
            sealed BLOB, content BLOB NOT NULL
        );
        CREATE INDEX IF NOT EXISTS edits_page ON edits (pageId);
        CREATE TABLE IF NOT EXISTS files (
            id TEXT PRIMARY KEY, isWaiting INTEGER NOT NULL, usedAt INTEGER NOT NULL, content BLOB NOT NULL
        ) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS hubValues (sourceId TEXT PRIMARY KEY, content BLOB NOT NULL) WITHOUT ROWID;
        PRAGMA user_version = \(version);
        """

    /// `folder` is made when it is first needed. The app, its widgets and its share sheet use the same one.
    public init(folder: URL) {
        self.folder = folder
    }

    private func open() throws -> SQLite {
        if let connection { return connection }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let opened = try SQLite(path: folder.appending(path: "memo.sqlite").path)
        if try opened.read("PRAGMA user_version", [], { $0.int(0) }).first != Self.version { try opened.execute(Self.tables) }
        connection = opened
        return opened
    }

    private static func encode(_ value: some Encodable) throws -> SQLiteValue { .blob(try JSONEncoder().encode(value)) }

    /// What a later version of the app has stored may not be readable, and then comes from the hub again.
    private static func decode<Value: Decodable & SendableMetatype>(_ data: Data) -> Value? { try? JSONDecoder().decode(Value.self, from: data) }

    private static func readAll<Value: Decodable & SendableMetatype>(_ table: String, order: String = "id", in database: SQLite) throws -> [Value] {
        try database.read("SELECT content FROM \(table) ORDER BY \(order)") { $0.data(0) }.compactMap(decode)
    }

    private static func put(_ value: some Encodable, _ id: String, into table: String, in database: SQLite) throws {
        try database.run("INSERT OR REPLACE INTO \(table) (id, content) VALUES (?, ?)", [.text(id), encode(value)])
    }

    private static func delete(_ ids: some Sequence<String>, from table: String, by column: String = "id", in database: SQLite) throws {
        for id in ids { try database.run("DELETE FROM \(table) WHERE \(column) = ?", [.text(id)]) }
    }

    private static func note<Value: Decodable & SendableMetatype>(_ name: Name, in database: SQLite) throws -> Value? {
        try database.read("SELECT content FROM notes WHERE name = ?", [.text(name.rawValue)]) { $0.data(0) }.first.flatMap(decode)
    }

    private static func write(_ value: (some Encodable)?, as name: Name, in database: SQLite) throws {
        guard let value else { return try database.run("DELETE FROM notes WHERE name = ?", [.text(name.rawValue)]) }
        try database.run("INSERT OR REPLACE INTO notes (name, content) VALUES (?, ?)", [.text(name.rawValue), encode(value)])
    }

    // MARK: - Pages

    func readAll() throws -> StoredMemos {
        let database = try open()
        return StoredMemos(
            pages: try Self.readAll("pages", in: database), sources: try Self.readAll("sources", in: database),
            views: try Self.readAll("views", in: database), queue: try Self.readAll("queue", order: "place", in: database),
            cursor: try Self.note(.cursor, in: database), settings: try Self.note(.settings, in: database))
    }

    func readProgress() throws -> (queue: [QueuedOperation], cursor: String?) {
        let database = try open()
        return (try Self.readAll("queue", order: "place", in: database), try Self.note(.cursor, in: database))
    }

    func enqueue(_ queue: [QueuedOperation]) throws {
        let database = try open()
        try database.transaction {
            for queued in queue {
                try database.run(
                    "INSERT OR REPLACE INTO queue (id, place, content) VALUES (?, ?, ?)",
                    [.text(queued.id), .integer(queued.order), Self.encode(queued)])
            }
        }
    }

    func commit(_ commit: MemoCommit) throws {
        let database = try open()
        try database.transaction {
            for page in commit.pages { try Self.put(page, page.id, into: "pages", in: database) }
            try Self.delete(commit.deletedPageIds, from: "pages", in: database)
            try Self.delete(commit.deletedPageIds, from: "bodies", by: "pageId", in: database)
            try Self.delete(commit.doneIds, from: "queue", in: database)
            try Self.commit(commit.structure, in: database)
            try Self.write(commit.cursor, as: .cursor, in: database)
            if let settings = commit.settings { try Self.write(settings, as: .settings, in: database) }
        }
    }

    /// For what a page is to the user alone, which is no change of the page.
    func write(_ page: MemoPage) throws {
        try Self.put(page, page.id, into: "pages", in: open())
    }

    /// For what the hub answers to a change of a database, which comes outside of the other changes.
    func commit(_ structure: MemoStructure) throws {
        let database = try open()
        try database.transaction { try Self.commit(structure, in: database) }
    }

    private static func commit(_ structure: MemoStructure, in database: SQLite) throws {
        for source in structure.sources { try put(source, source.id, into: "sources", in: database) }
        for view in structure.views { try put(view, view.id, into: "views", in: database) }
        try delete(structure.deletedSourceIds, from: "sources", in: database)
        try delete(structure.deletedSourceIds, from: "hubValues", by: "sourceId", in: database)
        try delete(structure.deletedViewIds, from: "views", in: database)
    }

    func write(_ settings: MemoSettings) throws {
        try Self.write(settings, as: .settings, in: open())
    }

    // MARK: - Bodies

    private static func readEdit(_ row: SQLiteRow) -> BodyEdit {
        BodyEdit(
            key: row.int(0), pageId: row.text(1), update: row.data(6), changedAt: row.text(2), snippet: row.text(3),
            tags: decode(row.data(4)) ?? [], sealed: decode(row.data(5)))
    }

    private static let editColumns = "SELECT key, pageId, changedAt, snippet, tags, sealed, content FROM edits"

    func readBody(_ pageId: String) throws -> (body: StoredBody?, edits: [BodyEdit]) {
        let database = try open()
        return (
            try Self.readBody(pageId, in: database),
            try database.read("\(Self.editColumns) WHERE pageId = ? ORDER BY key", [.text(pageId)], Self.readEdit)
        )
    }

    private static func readBody(_ pageId: String, in database: SQLite) throws -> StoredBody? {
        try database.read("SELECT revision, sealed, state FROM bodies WHERE pageId = ?", [.text(pageId)]) {
            StoredBody(state: $0.data(2), revision: $0.int(0), sealed: decode($0.data(1)))
        }.first
    }

    /// Which memos are here with their text, and how many bytes that takes.
    public func measureBodies() throws -> [String: Int] {
        let sizes = try open().read("SELECT pageId, LENGTH(state) FROM bodies") { ($0.text(0), $0.int(1)) }
        return Dictionary(sizes) { $1 }
    }

    /// The edits of all bodies in the order they were made.
    func readEdits() throws -> [BodyEdit] {
        try open().read("\(Self.editColumns) ORDER BY key", [], Self.readEdit)
    }

    func add(_ edit: BodyEdit) throws -> Int {
        let database = try open()
        try database.run(
            "INSERT INTO edits (pageId, changedAt, snippet, tags, sealed, content) VALUES (?, ?, ?, ?, ?, ?)",
            [
                .text(edit.pageId), .text(edit.changedAt), .text(edit.snippet), Self.encode(edit.tags),
                edit.sealed.map(Self.encode) ?? .null, .blob(edit.update),
            ])
        return database.lastRowId
    }

    /// Changes a body and forgets edits that the hub has, or that were given up. `change` gets what is stored at that moment.
    @discardableResult
    func commitBody(
        _ pageId: String, doneKeys: [Int] = [], change: (@Sendable (StoredBody?) throws -> StoredBody)? = nil
    ) throws -> StoredBody? {
        let database = try open()
        return try database.transaction {
            for key in doneKeys { try database.run("DELETE FROM edits WHERE key = ?", [.integer(key)]) }
            let known = try Self.readBody(pageId, in: database)
            guard let next = try change?(known) else { return known }
            if next != known {
                try database.run(
                    "INSERT OR REPLACE INTO bodies (pageId, revision, sealed, state) VALUES (?, ?, ?, ?)",
                    [.text(pageId), .integer(next.revision), next.sealed.map(Self.encode) ?? .null, .blob(next.state)])
            }
            return next
        }
    }

    // MARK: - Files

    private static let keptFiles = 400
    private var filesFolder: URL { folder.appending(path: "files", directoryHint: .isDirectory) }

    /// The file and where its content is, and notes that it was used.
    func readFile(_ id: String) throws -> (file: StoredFile, url: URL)? {
        let database = try open()
        guard let file: StoredFile = try database.read("SELECT content FROM files WHERE id = ?", [.text(id)], { $0.data(0) }).first.flatMap(Self.decode)
        else { return nil }
        let url = filesFolder.appending(path: file.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        try database.run("UPDATE files SET usedAt = ? WHERE id = ?", [.integer(Int(Date().timeIntervalSince1970)), .text(id)])
        return (file, url)
    }

    /// Stores a file. The ones of the hub that were not used for the longest time go when there are too many.
    func keep(_ file: StoredFile, _ content: NewFile.Content, isMoved: Bool = false) throws -> URL {
        let database = try open()
        try FileManager.default.createDirectory(at: filesFolder, withIntermediateDirectories: true)
        let url = filesFolder.appending(path: file.fileName)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        switch content {
        case .data(let data): try data.write(to: url, options: .atomic)
        case .file(let source) where isMoved: try FileManager.default.moveItem(at: source, to: url)
        case .file(let source): try FileManager.default.copyItem(at: source, to: url)
        }
        try write(file, in: database)
        let old: [String] = try database.read(
            "SELECT id FROM files WHERE isWaiting = 0 ORDER BY usedAt DESC LIMIT -1 OFFSET ?", [.integer(Self.keptFiles)]) { $0.text(0) }
        try removeFiles(old)
        return url
    }

    private func write(_ file: StoredFile, in database: SQLite) throws {
        try database.run(
            "INSERT OR REPLACE INTO files (id, isWaiting, usedAt, content) VALUES (?, ?, ?, ?)",
            [.text(file.id), .integer(file.isWaiting ? 1 : 0), .integer(Int(Date().timeIntervalSince1970)), Self.encode(file)])
    }

    func listWaitingFiles() throws -> [String] {
        try open().read("SELECT id FROM files WHERE isWaiting = 1 ORDER BY usedAt, id") { $0.text(0) }
    }

    /// The hub has the content now. A large one can go, unless it is on the screen, and then goes with the next ones.
    func markSent(_ id: String) throws {
        guard var (file, _) = try readFile(id) else { return }
        file.isWaiting = false
        try write(file, in: open())
    }

    /// Deletes the copies of files that the hub has as well.
    func removeFiles(_ ids: [String]) throws {
        let database = try open()
        for id in ids {
            guard let file: StoredFile = try database.read("SELECT content FROM files WHERE id = ? AND isWaiting = 0", [.text(id)], { $0.data(0) }).first
                .flatMap(Self.decode)
            else { continue }
            try database.run("DELETE FROM files WHERE id = ?", [.text(id)])
            try? FileManager.default.removeItem(at: filesFolder.appending(path: file.fileName))
        }
    }

    /// Large files that the hub has as well do not stay.
    func removeLargeFiles() throws {
        let files: [StoredFile] = try open().read("SELECT content FROM files WHERE isWaiting = 0") { $0.data(0) }.compactMap(Self.decode)
        try removeFiles(files.filter { !$0.info.isKept }.map(\.id))
    }

    // MARK: - Other things

    func readVault() throws -> [VaultKey]? { try Self.note(.vault, in: open()) }
    func write(_ keys: [VaultKey]) throws { try Self.write(keys, as: .vault, in: open()) }

    /// What was last seen of the calendar.
    public func readCalendar() throws -> JSON? { try Self.note(.calendar, in: open()) }
    public func writeCalendar(_ calendar: JSON) throws { try Self.write(calendar, as: .calendar, in: open()) }

    /// What the hub has last worked out for the rows of a source. It goes with the source.
    public func readHubValues(_ sourceId: String) throws -> JSON? {
        try open().read("SELECT content FROM hubValues WHERE sourceId = ?", [.text(sourceId)]) { $0.data(0) }.first.flatMap(Self.decode)
    }

    public func writeHubValues(_ values: JSON, of sourceId: String) throws {
        try open().run("INSERT OR REPLACE INTO hubValues (sourceId, content) VALUES (?, ?)", [.text(sourceId), Self.encode(values)])
    }

    /// Deletes everything. It begins anew when it is used afterwards.
    public func destroy() throws {
        connection?.close()
        connection = nil
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }
}
