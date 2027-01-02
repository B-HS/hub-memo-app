import Foundation
import MemoCore

/// What is in Apple Notes on this Mac. Nothing in it is changed: the database is read from a copy, and the files are copied as well.
public struct NotesLibrary: Sendable {
    /// An account or a folder.
    public struct Folder: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        public var depth: Int
        /// The notes that can come. The counts are only about what lies in the folder itself.
        public var count = 0
        /// The notes that came before.
        public var knownCount = 0
        public var lockedCount = 0
        /// The notes of which this Mac has no text yet, because it is only in iCloud.
        public var distantCount = 0
        public var missingFileCount = 0
        public var size = 0
    }

    private struct Place: Sendable {
        var folder: Folder
        var path: String
        var notes: [NotesStore.Note] = []
    }

    public static let folderName = "group.com.apple.notes"
    private static let fileName = "NoteStore.sqlite"
    private static let copyAttempts = 5
    private static let copyPrefix = "notes-"

    public var folders: [Folder] { places.map(\.folder) }

    private let places: [Place]
    private let attachments: [NotesStore.Attachment]
    private let files: NotesFiles
    private let seed: String
    private let knownIds: Set<String>
    private let copy: URL

    /// Whether a folder is the one that Apple Notes keeps everything in.
    public static func isLibrary(_ folder: URL) -> Bool { FileManager.default.fileExists(atPath: folder.appending(path: fileName).path) }

    /// Reads what is in `root`. `isKnown` tells whether the app has a memo already, and `notesName` is what the first folder is called in the language of the user.
    public static func open(_ root: URL, userId: String, notesName: String, isKnown: (String) -> Bool) throws -> NotesLibrary {
        let folder = FileManager.default.temporaryDirectory.appending(path: copyPrefix + UUID().uuidString, directoryHint: .isDirectory)
        do {
            return try NotesLibrary(root, copy: folder, seed: "apple-notes/\(userId)", notesName: notesName, isKnown: isKnown)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Takes the database along with what Apple Notes has written beside it and not yet put into it.
    private static func takeCopy(of root: URL, to folder: URL) throws {
        let (source, target) = (root.appending(path: fileName), folder.appending(path: fileName))
        let log = "-wal"
        func state() -> [String] {
            [source.path, source.path + log].map { path in
                let facts = try? FileManager.default.attributesOfItem(atPath: path)
                return "\(facts?[.size] ?? 0) \((facts?[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0)"
            }
        }
        // If Apple Notes writes in the meantime, the two files do not fit together.
        for _ in 0..<copyAttempts {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let before = state()
            try FileManager.default.copyItem(at: source, to: target)
            if FileManager.default.fileExists(atPath: source.path + log) { try FileManager.default.copyItem(atPath: source.path + log, toPath: target.path + log) }
            if state() == before { return }
        }
        throw ArchiveError.Unreadable
    }

    private init(_ root: URL, copy: URL, seed: String, notesName: String, isKnown: (String) -> Bool) throws {
        try Self.takeCopy(of: root, to: copy)
        let store = try NotesStore(copy.appending(path: Self.fileName))
        let accounts = try store.readAccounts()
        let all = try store.readFolders()
        let byKey = Dictionary(all.map { ($0.key, $0) }) { first, _ in first }
        func isGone(_ folder: NotesStore.Folder, _ depth: Int = 0) -> Bool {
            folder.isTrash || (depth < all.count && folder.parentKey.flatMap { byKey[$0] }.map { isGone($0, depth + 1) } == true)
        }
        let trashKeys = Set(all.filter { isGone($0) }.map(\.key))
        let shown = all.filter { !trashKeys.contains($0.key) && !$0.isSmart }
        let notes = try store.readNotes().filter { note in note.folderKey.map { !trashKeys.contains($0) } ?? true }
        let attachments = try store.readAttachments()
        let files = NotesFiles(root: root, media: try store.readMedia(), accounts: Dictionary(accounts.map { ($0.key, $0.id) }) { first, _ in first })

        /// A note whose folder is not there goes where Apple Notes puts new ones.
        func home(_ note: NotesStore.Note) -> Int? {
            if let key = note.folderKey, shown.contains(where: { $0.key == key }) { return key }
            return (shown.first { $0.accountKey == note.accountKey && $0.isDefault } ?? shown.first { $0.accountKey == note.accountKey } ?? shown.first)?.key
        }
        let notesByFolder = Dictionary(grouping: notes) { home($0) ?? 0 }
        let filled = accounts.filter { account in shown.contains { $0.accountKey == account.key && notesByFolder[$0.key] != nil } }

        var places: [Place] = []
        var names = PathGiver()
        func add(_ folders: [NotesStore.Folder], in path: String, _ depth: Int) {
            let sorted = folders.sorted { one, other in one.isDefault == other.isDefault ? one.name.localizedStandardCompare(other.name) == .orderedAscending : one.isDefault }
            for folder in sorted {
                let name = folder.isDefault ? notesName : folder.name
                let own = names.give(in: path, name)
                let notes = (notesByFolder[folder.key] ?? []).sorted { ($0.updatedAt ?? .distantPast) > ($1.updatedAt ?? .distantPast) }
                // The first folder has the same id in every account.
                let id = "\(folder.accountKey.flatMap { files.accounts[$0] } ?? "")/\(folder.id)"
                places.append(Place(folder: Folder(id: id, name: name, depth: depth), path: own, notes: notes))
                add(shown.filter { $0.parentKey == folder.key }, in: own, depth + 1)
            }
        }
        let keys = Set(shown.map(\.key))
        for account in filled {
            let top = shown.filter { $0.accountKey == account.key && $0.parentKey.map { !keys.contains($0) } ?? true }
            if filled.count == 1 { add(top, in: "", 0) } else {
                let path = names.give(in: "", account.name)
                places.append(Place(folder: Folder(id: account.id, name: account.name, depth: 0), path: path))
                add(top, in: path, 1)
            }
        }

        let byNote = Dictionary(grouping: attachments) { $0.noteKey ?? 0 }
        let parents = Set(attachments.compactMap(\.parentKey))
        var knownIds: Set<String> = []
        for index in places.indices {
            let id = ImportId.make(seed, places[index].folder.id)
            if isKnown(id) { knownIds.insert(id) }
            for note in places[index].notes {
                let id = ImportId.make(seed, note.id)
                if isKnown(id) {
                    knownIds.insert(id)
                    places[index].folder.knownCount += 1
                } else if note.isLocked {
                    places[index].folder.lockedCount += 1
                } else if !note.isHere {
                    places[index].folder.distantCount += 1
                } else {
                    places[index].folder.count += 1
                    for attachment in byNote[note.key] ?? [] where !parents.contains(attachment.key) && attachment.type != NotesFiles.table {
                        if let file = files.find(attachment) { places[index].folder.size += file.size } else if attachment.mediaKey != nil || attachment.address.isEmpty {
                            places[index].folder.missingFileCount += 1
                        }
                    }
                }
            }
        }
        let topId = ImportId.make(seed, ImportPlan.top)
        if isKnown(topId) { knownIds.insert(topId) }
        (self.places, self.attachments, self.files, self.seed, self.knownIds, self.copy) = (places, attachments, files, seed, knownIds, copy)
    }

    /// Forgets copies that are left from before, when the app was ended in the middle.
    public static func forgetCopies() {
        let files = FileManager.default
        for url in (try? files.contentsOfDirectory(at: files.temporaryDirectory, includingPropertiesForKeys: nil)) ?? [] where url.lastPathComponent.hasPrefix(copyPrefix) {
            try? files.removeItem(at: url)
        }
    }

    /// Forgets the copy of the database.
    public func close() { try? FileManager.default.removeItem(at: copy) }

    /// Writes the new notes of some folders into `folder`.
    func pack(_ folderIds: Set<String>, into folder: URL, name: String, redraw: @escaping NotesPacker.Redraw) throws -> ImportJob {
        let chosen = places.filter { folderIds.contains($0.folder.id) }
        func isNew(_ note: NotesStore.Note) -> Bool { !knownIds.contains(ImportId.make(seed, note.id)) }
        let reached = places.flatMap { place in
            place.notes.filter { isNew($0) ? folderIds.contains(place.folder.id) && !$0.isLocked && $0.isHere : true }
        }
        let memoIds = Dictionary(reached.map { ($0.id.uppercased(), ImportId.make(seed, $0.id)) }) { first, _ in first }
        let store = try NotesStore(copy.appending(path: Self.fileName))
        let packer = try NotesPacker(store, files, attachments: attachments, memoIds: memoIds, paths: places.map(\.path), folder: folder, redraw: redraw)
        for place in chosen {
            for note in place.notes where isNew(note) {
                try autoreleasing {
                    if note.isLocked { packer.leave(note, in: place.path, .locked) } else if !note.isHere { packer.leave(note, in: place.path, .notHere) } else {
                        try packer.write(note, in: place.path)
                    }
                }
            }
        }
        let folders = Dictionary(places.map { ($0.path, ImportLibrary.Folder(key: $0.folder.id, title: $0.folder.name)) }) { first, _ in first }
        return ImportJob(
            seed: seed, files: packer.files, name: name,
            library: ImportLibrary(folders: folders, memoIds: Set(memoIds.values), knownIds: knownIds, left: packer.left))
    }
}

/// Lets go of what Foundation holds on to on Apple platforms, one note after the other.
private func autoreleasing(_ work: () throws -> Void) rethrows {
    #if canImport(ObjectiveC)
        try autoreleasepool(invoking: work)
    #else
        try work()
    #endif
}
