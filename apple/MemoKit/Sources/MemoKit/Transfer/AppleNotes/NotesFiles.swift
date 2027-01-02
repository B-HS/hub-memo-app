import Foundation

/// Finds the files of Apple Notes. They lie in folders beside the database, and each version has put them elsewhere.
struct NotesFiles {
    struct Found {
        var url: URL
        var name: String
        var size: Int
    }

    private static let papers = "com.apple.paper.doc"
    private static let drawings: Set = ["com.apple.paper", "com.apple.drawing", "com.apple.drawing.2", "com.apple.notes.sketch"]
    static let gallery = "com.apple.notes.gallery"
    static let table = "com.apple.notes.table"
    private static let sizeKeys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]

    let root: URL
    let media: [Int: NotesStore.Media]
    /// The ids of the accounts, by their keys.
    let accounts: [Int: String]

    private func folders(_ accountKey: Int?) -> [URL] {
        let own = accountKey.flatMap { accounts[$0] }.map { root.appending(path: "Accounts/\($0)", directoryHint: .isDirectory) }
        return [own, root].compactMap(\.self)
    }

    private static func found(_ url: URL, _ name: String) -> Found? {
        guard let values = try? url.resourceValues(forKeys: sizeKeys), values.isRegularFile == true, let size = values.fileSize, size > 0 else { return nil }
        let ending = url.pathExtension.lowercased()
        let isOther = !ending.isEmpty && ending != ArchivePath.ending(name)
        return Found(url: url, name: isOther ? "\(ArchivePath.withoutEnding(name)).\(ending)" : name, size: size)
    }

    /// The newest file anywhere below a folder, for a generation that the database does not name.
    private static func newest(in folder: URL) -> URL? {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(sizeKeys), options: .skipsHiddenFiles)
        let files = (all?.allObjects as? [URL] ?? []).filter { $0.pathExtension != "encrypted" && (try? $0.resourceValues(forKeys: sizeKeys))?.isRegularFile == true }
        return files.max { Self.time($0) < Self.time($1) }
    }

    private static func time(_ url: URL) -> Date { (try? url.resourceValues(forKeys: sizeKeys))?.contentModificationDate ?? .distantPast }

    /// Takes the first of some places that has a file. The last of them is a folder in which the file may be deeper.
    private static func first(of places: [String], deepIn folder: String, _ roots: [URL], _ name: String) -> Found? {
        for root in roots {
            for place in places { if let found = found(root.appending(path: place), name) { return found } }
            if let url = newest(in: root.appending(path: folder, directoryHint: .isDirectory)), let found = found(url, name) { return found }
        }
        return nil
    }

    private static func named(_ title: String, _ name: String) -> String {
        let ending = ArchivePath.ending(name)
        return title.isEmpty ? name : ArchivePath.ending(title) == ending ? title : "\(title).\(ending)"
    }

    /// The name that a file has for the user, also when this Mac does not have it.
    func name(of attachment: NotesStore.Attachment) -> String {
        if attachment.type.hasPrefix(Self.papers) { return Self.named(attachment.title, "Scan.pdf") }
        if Self.drawings.contains(attachment.type) { return Self.named(attachment.title, "Drawing.png") }
        let name = attachment.mediaKey.flatMap { media[$0]?.name } ?? ""
        return [name, attachment.title].first { !$0.isEmpty } ?? attachment.type
    }

    /// The content of an attachment, or `nil` if this Mac does not have it.
    func find(_ attachment: NotesStore.Attachment) -> Found? {
        let (id, roots, name) = (attachment.id, folders(attachment.accountKey), name(of: attachment))
        if attachment.type.hasPrefix(Self.papers) {
            let places = ["FallbackPDFs/\(id)/\(attachment.paperGeneration)/FallbackPDF.pdf", "FallbackPDFs/\(id).pdf"]
            if let found = Self.first(of: places, deepIn: "FallbackPDFs/\(id)", roots, name) { return found }
        }
        if Self.drawings.contains(attachment.type) {
            let places = ["FallbackImages/\(id)/\(attachment.pictureGeneration)/FallbackImage.png", "FallbackImages/\(id).png", "FallbackImages/\(id).jpg"]
            if let found = Self.first(of: places, deepIn: "FallbackImages/\(id)", roots, name) { return found }
        }
        guard let media = attachment.mediaKey.flatMap({ media[$0] }), !media.id.isEmpty else { return nil }
        let folder = "Media/\(media.id)"
        return Self.first(of: ["\(folder)/\(media.generation)/\(media.name)", "\(folder)/\(media.name)"], deepIn: folder, folders(media.accountKey ?? attachment.accountKey), name)
    }

    /// A page of a pile of scans as it was cut, or else the whole photo of it.
    func findSheet(_ attachment: NotesStore.Attachment) -> Found? {
        let name = ArchivePath.withoutEnding(name(of: attachment))
        let cut = "Previews/\(attachment.id)-1-\(attachment.width)x\(attachment.height)-0"
        for root in folders(attachment.accountKey) {
            for ending in ["jpeg", "png"] { if let found = Self.found(root.appending(path: "\(cut).\(ending)"), "\(name).\(ending)") { return found } }
        }
        return find(attachment)
    }
}
