import Foundation

/// Writes notes as Markdown with their files beside them, which the import reads like those of any other application.
final class NotesPacker {
    /// Gives a picture of a kind that browsers do not show as a PNG.
    typealias Redraw = @Sendable (URL) -> Data?

    private static let redrawn: Set = ["tif", "tiff"]

    private(set) var files: [ChosenFile] = []
    private(set) var left: [ImportLeft] = []

    private let store: NotesStore
    private let found: NotesFiles
    private let attachments: [String: NotesStore.Attachment]
    private let parts: [Int: [NotesStore.Attachment]]
    private let inlines: [String: NotesStore.Inline]
    /// The memos that a link can lead to, by the ids of their notes.
    private let memoIds: [String: String]
    private let folder: URL
    private let redraw: Redraw
    private var names: PathGiver

    /// Files that are made for it go into `folder`. No note gets a path of `paths`.
    init(_ store: NotesStore, _ found: NotesFiles, attachments: [NotesStore.Attachment], memoIds: [String: String], paths: [String], folder: URL, redraw: @escaping Redraw) throws {
        (self.store, self.found, self.memoIds, self.folder, self.redraw) = (store, found, memoIds, folder, redraw)
        self.attachments = Dictionary(attachments.map { ($0.id, $0) }) { first, _ in first }
        parts = Dictionary(grouping: attachments.filter { $0.parentKey != nil }) { $0.parentKey ?? 0 }
        inlines = try store.readInlines()
        names = PathGiver(paths.map { "\($0).md" })
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func save(_ data: Data) throws -> URL {
        let url = folder.appending(path: UUID().uuidString)
        try data.write(to: url)
        return url
    }

    func leave(_ note: NotesStore.Note, in path: String, _ reason: ImportReason) {
        left.append(ImportLeft(ArchivePath.withoutEnding(names.give(in: path, note.title, ending: ".md")), reason))
    }

    func write(_ note: NotesStore.Note, in path: String) throws {
        guard let text = try? store.readText(of: note) else { return leave(note, in: path, .unreadable) }
        let file = names.give(in: path, note.title, ending: ".md")
        let place = ArchivePath.withoutEnding(file)
        var own = PathGiver()
        // The title is read before the text, and both ask for what stands in the first line.
        var known: [String: NotesBlocks.Piece] = [:]
        let blocks = NotesBlocks { [self] mark in
            if let piece = known[mark.id] { return piece }
            let piece = self.piece(mark, in: place, &own)
            known[mark.id] = piece
            return piece
        } memo: { [self] in address($0) }
        let written = blocks.write(text)
        let title = (written.title ?? note.title).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let times = [("created", note.createdAt), ("updated", note.updatedAt ?? note.createdAt)].compactMap { name, time in time.map { "\(name): \(WrittenTime.write($0))\n" } }
        let markdown = "---\ntitle: \"\(title)\"\n\(times.joined())---\n\(MarkdownWriter().write(written.blocks))"
        let data = Data(markdown.utf8)
        files.append(ChosenFile(path: file, url: try save(data), modifiedAt: note.updatedAt, size: data.count, role: .memo(note.id)))
    }

    // MARK: - What stands in a text

    private func address(_ link: String) -> String? {
        let note = link.firstMatch(of: /^(?:applenotes|mobilenotes|notes):.*?([0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12})/.ignoresCase())
        return note.flatMap { memoIds[$0.1.uppercased()] }.map { ImportPlan.pagePath + $0 }
    }

    private static func text(_ letters: String, link: String? = nil) -> JSON {
        var node: JSON = ["type": "text", "text": .string(letters)]
        if let link { node["marks"] = [["type": "link", "attrs": ["href": .string(link)]]] }
        return node
    }

    private static func line(_ node: JSON) -> JSON { ["type": "paragraph", "content": [node]] }

    private func piece(_ mark: NotesText.Attachment, in place: String, _ own: inout PathGiver) -> NotesBlocks.Piece {
        if mark.isInline { return inline(mark) }
        guard let attachment = attachments[mark.id] else { return .blocks([miss(mark.type, in: place)]) }
        let parts = parts[attachment.key] ?? []
        if attachment.type == NotesFiles.table { return .blocks(table(attachment, in: place)) }
        if attachment.type == NotesFiles.gallery {
            let order = (try? store.readObjects(of: attachment).names) ?? []
            let sheets = parts.sorted { (order.firstIndex(of: $0.id) ?? order.count) < (order.firstIndex(of: $1.id) ?? order.count) }
            return .blocks(sheets.isEmpty ? [miss(found.name(of: attachment), in: place)] : sheets.map { put(found.findSheet($0), found.name(of: $0), $0.id, in: place, &own) })
        }
        if let file = found.find(attachment) { return .blocks([put(file, file.name, attachment.id, in: place, &own)]) }
        if attachment.mediaKey == nil, let url = URL(string: attachment.address), ["http", "https"].contains(url.scheme?.lowercased()) {
            let card: JSON = ["url": .string(attachment.address), "title": .string(attachment.title.isEmpty ? attachment.address : attachment.title)]
            return .blocks([["type": "bookmark", "attrs": card]])
        }
        // What was recorded in the app lies in a part of the attachment, and only the attachment has the name.
        let recorded = parts.filter { $0.mediaKey != nil }
        if attachment.mediaKey == nil, !recorded.isEmpty {
            return .blocks(
                recorded.map { part in
                    let name = found.name(of: part)
                    let title = attachment.title.isEmpty ? name : "\(attachment.title).\(ArchivePath.ending(name))"
                    return put(found.find(part), title, part.id, in: place, &own)
                })
        }
        return .blocks([miss(found.name(of: attachment), in: place)])
    }

    private func inline(_ mark: NotesText.Attachment) -> NotesBlocks.Piece {
        let kind = mark.type.dropFirst(NotesText.Attachment.inlinePrefix.count + 1)
        if kind == "dividerline" { return .blocks([["type": "horizontalRule"]]) }
        guard let inline = inlines[mark.id] else { return .inline([]) }
        let letters = inline.text.isEmpty && kind == "hashtag" ? inline.token : inline.text
        if letters.isEmpty { return .inline([]) }
        switch kind {
        case "hashtag":
            let name = ImportedTags.name(letters)
            return .inline(name.isEmpty ? [] : [["type": "tag", "attrs": ["name": .string(name)]]])
        case "link": return .inline([Self.text(letters, link: address(inline.token))])
        default: return .inline([Self.text(letters)])
        }
    }

    private func table(_ attachment: NotesStore.Attachment, in place: String) -> [JSON] {
        guard let rows = try? store.readObjects(of: attachment).readTable(), !rows.isEmpty else {
            left.append(ImportLeft(place, .tableUnreadable))
            return []
        }
        let cells = NotesBlocks { [self] in $0.isInline ? inline($0) : .inline([]) } memo: { [self] in address($0) }
        let written = rows.map { row -> JSON in
            let content = row.map { cell -> JSON in
                let blocks = cell.map { cells.write($0.lines[...]) } ?? []
                return ["type": "tableCell", "content": .array(blocks.isEmpty ? [["type": "paragraph"]] : blocks)]
            }
            return ["type": "tableRow", "content": .array(content)]
        }
        return [["type": "table", "content": .array(written)]]
    }

    // MARK: - Files

    /// The name of a file stays where it has stood, so that the user sees what is missing.
    private func miss(_ name: String, in place: String) -> JSON {
        left.append(ImportLeft("\(place)/\(name)", .fileNotHere))
        return Self.line(Self.text(name))
    }

    private func put(_ file: NotesFiles.Found?, _ name: String, _ id: String, in place: String, _ own: inout PathGiver) -> JSON {
        guard var file else { return miss(name, in: place) }
        var name = name
        if Self.redrawn.contains(ArchivePath.ending(file.url.path)), let data = redraw(file.url), let url = try? save(data) {
            file = NotesFiles.Found(url: url, name: file.name, size: data.count)
            name = "\(ArchivePath.withoutEnding(name)).png"
        }
        let ending = ArchivePath.ending(name)
        let path = own.give(in: place, ending.isEmpty ? name : ArchivePath.withoutEnding(name), ending: ending.isEmpty ? "" : ".\(ending)")
        files.append(ChosenFile(path: path, url: file.url, size: file.size, role: .part(id)))
        let address = "\(ArchivePath.name(place))/\(ArchivePath.name(path))"
        let written = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? address
        if ArchivePath.contentType(path).hasPrefix("image/") { return ["type": "image", "attrs": ["url": .string(written)]] }
        return Self.line(Self.text(name, link: written))
    }
}
