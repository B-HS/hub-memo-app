import Foundation

/// A file that somebody has chosen, or one of a folder. Its content is a copy that the app keeps until the import is done.
public struct ChosenFile: Codable, Hashable, Sendable {
    /// What a file is that the app has written for an import. The ids stay the same when a note gets another name or place.
    enum Role: Codable, Hashable, Sendable {
        case memo(String)
        /// It belongs to a memo, whatever kind of a file it is.
        case part(String)
    }

    /// With the folder that was chosen, if one was.
    public var path: String
    public var url: URL
    public var modifiedAt: Date?
    public var size: Int
    var role: Role?

    public init(path: String, url: URL, modifiedAt: Date? = nil, size: Int = 0) { (self.path, self.url, self.modifiedAt, self.size) = (path, url, modifiedAt, size) }

    init(path: String, url: URL, modifiedAt: Date? = nil, size: Int, role: Role) {
        self.init(path: path, url: url, modifiedAt: modifiedAt, size: size)
        self.role = role
    }
}

/// How far an import has come. The same files and `seed` lead to the same steps and ids, so that it can go on later.
struct ImportProgress: Codable, Hashable, Sendable {
    var doneSteps = 0
    /// What was gone through, also when the hub did not take it.
    var doneCount = 0
    var importedCount = 0
    var left: [ImportLeft] = []
    var usedFileIds: Set<String> = []
    var lostFileIds: Set<String> = []
}

/// What is known of an application on this device whose notes can be read again and again. Only what is new comes then.
struct ImportLibrary: Codable, Sendable {
    struct Folder: Codable, Sendable {
        /// The id that the folder has there.
        var key: String
        var title: String
    }

    var folders: [String: Folder]
    /// Where links between the notes may lead.
    var memoIds: Set<String>
    /// What the app has already. It stays as it is.
    var knownIds: Set<String>
    var left: [ImportLeft]
}

struct ImportJob: Codable, Sendable {
    var seed = UUID().uuidString.lowercased()
    var files: [ChosenFile]
    /// Where the new folder for the memos is made.
    var parentId: String?
    /// Where a single memo goes, which gets no folder of its own.
    var memoParentId: String?
    /// For the new folder, when the files have no name of their own.
    var name: String
    var library: ImportLibrary?
    var progress = ImportProgress()
}

struct ImportText: Sendable {
    var title: String
    var markdown: String
    var fileIds: [String] = []
    var createdAt: String?
    var updatedAt: String?
}

struct ImportPage: Sendable {
    enum Kind: String, Sendable { case page, folder, database }

    var id: String
    var parentId: String?
    var kind: Kind
    var title: String
    /// Where it stands in the archive.
    var path: String
    var text: ImportSource?
}

struct ImportFile: Sendable {
    var id: String
    var name: String
    var path: String
    var type: String
    var content: FileContent
}

struct ImportTable: Sendable {
    var databaseId: String
    var path: String
    var pieces: [(id: String, csv: String, count: Int)]
    /// Rows that have a text. They are there once the pieces are sent, with these ids.
    var rows: [ImportPage] = []
}

/// One after the other. What lies above comes before what lies below it.
enum ImportStep: Sendable {
    case pages([ImportPage])
    case table(ImportTable)
}

/// Where the text of a memo comes from.
enum ImportSource: Sendable {
    case markdown(ArchiveFile)
    case plain(ArchiveFile)
    case page(ArchiveFile)
    case word(ArchiveFile)
    case pdf(ArchiveFile)
    case note(ArchiveFile, path: String, EvernoteNote)
    /// The page of a row that Notion has written, without the values that stand above it.
    case row(ArchiveFile, RowText)
}

public enum PdfReader {
    /// Gives the lines of every page of a PDF. The app can, because only the system knows how.
    public typealias Read = @Sendable (URL) async -> [[PdfLine]]
}
