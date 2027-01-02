import Foundation
import MemoCore

/// The database of Apple Notes. It is only ever opened as a copy.
final class NotesStore {
    struct Folder {
        private static let trash = 1
        private static let smart = 3

        var key: Int
        var id: String
        var name: String
        var parentKey: Int?
        var accountKey: Int?
        var type: Int

        var isTrash: Bool { type == Self.trash || id.hasPrefix("TrashFolder") }
        /// It only shows notes of other folders.
        var isSmart: Bool { type == Self.smart }
        /// The system shows another name for it in each language.
        var isDefault: Bool { id.hasPrefix("DefaultFolder") }
    }

    struct Account {
        var key: Int
        var id: String
        var name: String
    }

    struct Note {
        var key: Int
        var id: String
        var title: String
        var folderKey: Int?
        var accountKey: Int?
        var createdAt: Date?
        var updatedAt: Date?
        var isLocked: Bool
        /// Whether the text is on this Mac, and not only in iCloud.
        var isHere: Bool
    }

    struct Attachment {
        var key: Int
        var id: String
        var type: String
        var title: String
        var address: String
        var noteKey: Int?
        var parentKey: Int?
        var accountKey: Int?
        var mediaKey: Int?
        var pictureGeneration: String
        var paperGeneration: String
        var width: Int
        var height: Int
    }

    struct Media {
        var id: String
        var name: String
        var generation: String
        var accountKey: Int?
    }

    /// Something that stands among the letters, such as a tag.
    struct Inline {
        var text: String
        var token: String
    }

    private static let objects = "ZICCLOUDSYNCINGOBJECT"

    private let database: SQLite
    private let columns: [String]
    private let kinds: [String: Int]

    init(_ file: URL) throws {
        guard FileManager.default.fileExists(atPath: file.path) else { throw ArchiveError.Unreadable }
        database = try SQLite(path: file.path)
        columns = try database.read("SELECT name FROM pragma_table_info(?)", [.text(Self.objects)]) { $0.text(0) }
        kinds = Dictionary(try database.read("SELECT Z_NAME, Z_ENT FROM Z_PRIMARYKEY") { ($0.text(0), $0.int(1)) }) { first, _ in first }
        guard !columns.isEmpty, kinds["ICNote"] != nil else { throw ArchiveError.Unreadable }
    }

    /// All kinds of things are in one table. Where several have a column of the same name, Core Data numbers them, in another way with each version.
    /// A row only has something in its own.
    private func column(_ name: String) -> String {
        let own = columns.filter { $0.hasPrefix(name) && $0.dropFirst(name.count).allSatisfy(\.isNumber) }
        return own.count > 1 ? "COALESCE(\(own.joined(separator: ", ")))" : own.first ?? "NULL"
    }

    /// Reads all of a kind, without what was deleted and only waits for iCloud to hear of it.
    private func read<Item>(_ kind: String, _ names: [String], _ make: (SQLiteRow) -> Item) throws -> [Item] {
        guard let number = kinds[kind] else { return [] }
        let isLeft = "COALESCE(\(column("ZMARKEDFORDELETION")), 0) = 0"
        return try database.read(
            "SELECT Z_PK, \(names.map(column).joined(separator: ", ")) FROM \(Self.objects) WHERE Z_ENT = ? AND \(isLeft) ORDER BY Z_PK", [.integer(number)], make)
    }

    private static func key(_ row: SQLiteRow, _ column: Int32) -> Int? { row.numberIfAny(column).map { Int($0) } }
    private static func date(_ row: SQLiteRow, _ column: Int32) -> Date? { row.numberIfAny(column).flatMap { $0 > 0 ? Date(timeIntervalSinceReferenceDate: $0) : nil } }

    func readAccounts() throws -> [Account] {
        try read("ICAccount", ["ZIDENTIFIER", "ZNAME"]) { Account(key: $0.int(0), id: $0.text(1), name: $0.text(2)) }
    }

    func readFolders() throws -> [Folder] {
        try read("ICFolder", ["ZIDENTIFIER", "ZTITLE", "ZPARENT", "ZOWNER", "ZACCOUNT", "ZFOLDERTYPE"]) { row in
            Folder(key: row.int(0), id: row.text(1), name: row.text(2), parentKey: Self.key(row, 3), accountKey: Self.key(row, 4) ?? Self.key(row, 5), type: row.int(6))
        }
    }

    func readNotes() throws -> [Note] {
        let written = Set(try database.read("SELECT ZNOTE FROM ZICNOTEDATA WHERE LENGTH(ZDATA) > 0") { $0.int(0) })
        return try read("ICNote", ["ZIDENTIFIER", "ZTITLE", "ZFOLDER", "ZACCOUNT", "ZCREATIONDATE", "ZMODIFICATIONDATE", "ZISPASSWORDPROTECTED"]) { row in
            Note(
                key: row.int(0), id: row.text(1), title: row.text(2), folderKey: Self.key(row, 3), accountKey: Self.key(row, 4), createdAt: Self.date(row, 5),
                updatedAt: Self.date(row, 6), isLocked: row.int(7) != 0, isHere: written.contains(row.int(0)))
        }
    }

    func readAttachments() throws -> [Attachment] {
        let names = [
            "ZIDENTIFIER", "ZTYPEUTI", "ZTITLE", "ZURLSTRING", "ZNOTE", "ZPARENTATTACHMENT", "ZACCOUNT", "ZMEDIA", "ZFALLBACKIMAGEGENERATION", "ZFALLBACKPDFGENERATION",
            "ZSIZEWIDTH", "ZSIZEHEIGHT",
        ]
        return try read("ICAttachment", names) { row in
            Attachment(
                key: row.int(0), id: row.text(1), type: row.text(2), title: row.text(3), address: row.text(4), noteKey: Self.key(row, 5), parentKey: Self.key(row, 6),
                accountKey: Self.key(row, 7), mediaKey: Self.key(row, 8), pictureGeneration: row.text(9), paperGeneration: row.text(10), width: row.int(11), height: row.int(12))
        }
    }

    func readMedia() throws -> [Int: Media] {
        let media = try read("ICMedia", ["ZIDENTIFIER", "ZFILENAME", "ZGENERATION", "ZACCOUNT"]) { row in
            (row.int(0), Media(id: row.text(1), name: row.text(2), generation: row.text(3), accountKey: Self.key(row, 4)))
        }
        return Dictionary(media) { first, _ in first }
    }

    func readInlines() throws -> [String: Inline] {
        let inlines = try read("ICInlineAttachment", ["ZIDENTIFIER", "ZALTTEXT", "ZTOKENCONTENTIDENTIFIER"]) { ($0.text(1), Inline(text: $0.text(2), token: $0.text(3))) }
        return Dictionary(inlines) { first, _ in first }
    }

    func readText(of note: Note) throws -> NotesText {
        let data = try database.read("SELECT ZDATA FROM ZICNOTEDATA WHERE ZNOTE = ?", [.integer(note.key)]) { $0.data(0) }
        return try NotesText(packed: data.first ?? Data())
    }

    /// What a table or a pile of scans is made of.
    func readObjects(of attachment: Attachment) throws -> NotesObjects {
        let data = try database.read("SELECT \(column("ZMERGEABLEDATA")) FROM \(Self.objects) WHERE Z_PK = ?", [.integer(attachment.key)]) { $0.data(0) }
        return try NotesObjects(packed: data.first ?? Data())
    }
}
