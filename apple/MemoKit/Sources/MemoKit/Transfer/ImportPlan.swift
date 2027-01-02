import Foundation
import MemoCore

/// Decides what becomes of the files that somebody has chosen, without sending anything.
struct ImportPlan: Sendable {
    private enum Kind { case markdown, plain, page, word, pdf, evernote, table, file }

    private static let pagesAtOnce = 50
    private static let titleMaxLength = 1000
    private static let textMaxLength = 300_000
    static let filePath = "/app/f/"
    static let pagePath = "/app/p/"
    /// What the id of the folder around everything is made of.
    static let top = "/"

    /// The folder that everything goes into, or `nil` for a single memo.
    private(set) var folderId: String?
    private(set) var steps: [ImportStep] = []
    private(set) var files: [String: ImportFile] = [:]
    private(set) var left: [ImportLeft]
    /// How many memos, folders and rows there are.
    private(set) var count = 0

    private let seed: String
    private let isLibrary: Bool
    /// The address of everything in the archive that has a place in the app.
    private var addresses: [String: String] = [:]
    private var notionAddresses: [String: String] = [:]
    /// What a folder of the archive belongs to: a page or a table of the same name, or a folder in the app.
    private var owners: [String: String] = [:]
    private var topId: String?

    private static func kind(_ path: String) -> Kind {
        switch ArchivePath.ending(path) {
        case "md", "markdown": .markdown
        case "txt": .plain
        case "html", "htm": .page
        case "enex": .evernote
        case "csv": .table
        case "docx": .word
        case "pdf": .pdf
        default: .file
        }
    }

    private static func kind(_ file: ArchiveFile) -> Kind {
        switch file.role {
        case .memo: .markdown
        case .part: .file
        case nil: kind(file.path)
        }
    }

    /// The name of a memo in the list of what was left out. The ending says something only of a file of the user.
    private static func shown(_ file: ArchiveFile) -> String { if case .memo = file.role { ArchivePath.withoutEnding(file.path) } else { file.path } }

    private static func cut(_ title: String) -> String { String(title.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(titleMaxLength)) }

    private static func folders(of path: String) -> [String] {
        let folder = ArchivePath.folder(path)
        return folder.isEmpty ? [] : folders(of: folder) + [folder]
    }

    private static func readText(_ file: ArchiveFile) throws -> String {
        try CsvTable.decode(file.content.read()) ?? { throw ArchiveError.Unreadable }()
    }

    /// Notion writes a table twice: as a view shows it, and with all rows.
    private static func isWhole(_ path: String) -> Bool { path.lowercased().hasSuffix("_all.csv") }
    private static func ofView(_ path: String) -> String { isWhole(path) ? path.dropLast(8) + ".csv" : path }
    private static func tableName(_ path: String) -> String { ArchivePath.withoutEnding(ofView(path)) }

    private static func source(_ file: ArchiveFile, _ kind: Kind) -> ImportSource {
        switch kind {
        case .plain: .plain(file)
        case .page: .page(file)
        case .word: .word(file)
        case .pdf: .pdf(file)
        default: .markdown(file)
        }
    }

    init(_ job: ImportJob) {
        seed = job.seed
        let archive = OpenedArchive(job.files)
        let library = job.library
        isLibrary = library != nil
        left = (library?.left ?? []) + archive.left
        func make(_ key: String) -> String { ImportId.make(job.seed, key) }

        // Beside texts in an archive, the documents belong to the texts.
        var entries = archive.files.map { (file: $0, kind: Self.kind($0)) }
        let hasPackedTexts = entries.contains { $0.file.isPacked && ![.file, .word, .pdf].contains($0.kind) }
        if hasPackedTexts { entries = entries.map { $0.file.isPacked && [.word, .pdf].contains($0.kind) ? ($0.file, .file) : $0 } }

        // Archives often have one folder around everything.
        var folderName: String?
        if library == nil, let first = entries.first?.file.path, first.contains("/"), let name = first.split(separator: "/").first.map(String.init),
            entries.allSatisfy({ $0.file.path.hasPrefix("\(name)/") })
        {
            folderName = name
            for index in entries.indices { entries[index].file.path.removeFirst(name.count + 1) }
        }
        let twice = Set(entries.map(\.file.path).filter(Self.isWhole).map(Self.ofView))
        entries.removeAll { twice.contains($0.file.path) }

        let written = entries.filter { ![.file, .table, .evernote].contains($0.kind) }
        let tables = entries.filter { $0.kind == .table }.map(\.file)
        let notebooks = entries.filter { $0.kind == .evernote }.map(\.file)
        for (file, kind) in entries where kind == .file {
            let id = addFile(file.key, ArchivePath.name(file.path), file.path, ArchivePath.contentType(file.path), file.content)
            place(file.path, Self.filePath + id)
        }

        let isSingle = library == nil && written.count == 1 && tables.isEmpty && notebooks.isEmpty
        folderId = isSingle ? nil : make(Self.top)
        for id in library?.memoIds ?? [] { addresses[ArchivePath.join("", Self.pagePath + id)] = Self.pagePath + id }
        topId = folderId ?? job.memoParentId
        var pages: [ImportPage] = []

        for (file, _) in written {
            let id = make(file.key)
            owners[ArchivePath.withoutEnding(file.path)] = id
            place(file.path, Self.pagePath + id)
        }
        for file in tables {
            let id = make(file.path)
            let name = Self.tableName(file.path)
            if owners[name] == nil { owners[name] = id }
            place(file.path, Self.pagePath + id)
            addresses["\(name).csv"] = Self.pagePath + id
        }
        if !isSingle {
            let paths = Set((written.map(\.file) + tables + notebooks).flatMap { Self.folders(of: $0.path) }).filter { owners[$0] == nil }
            for path in paths.sorted(by: { (ArchivePath.depth($0), $0) < (ArchivePath.depth($1), $1) }) {
                let known = library?.folders[path]
                let key = known?.key ?? "\(path)/"
                owners[path] = make(key)
                pages.append(page(path, .folder, Self.cut(known?.title ?? ArchivePath.readable(path)), key: key))
            }
        }

        var planned: [(depth: Int, table: ImportTable)] = []
        var rowPaths: Set<String> = []
        for file in tables {
            guard let text = try? Self.readText(file) else {
                left.append(ImportLeft(file.path, .unreadable))
                continue
            }
            pages.append(page(file.path, .database, Self.cut(ArchivePath.readable(Self.tableName(file.path)))))
            if let table = plan(file, text, rows: written.filter { $0.kind == .markdown }.map(\.file), &rowPaths) {
                planned.append((ArchivePath.depth(file.path), table))
            }
        }
        for (file, kind) in written where !rowPaths.contains(file.path) {
            let title = Self.cut(ArchivePath.readable(ArchivePath.withoutEnding(file.path)))
            pages.append(page(Self.shown(file), .page, title, text: Self.source(file, kind), key: file.key))
        }

        let isOnlyNotebook = notebooks.count == 1 && written.isEmpty && tables.isEmpty
        for file in notebooks {
            let notes = (try? Self.readText(file)).map(EvernoteNote.read) ?? []
            if notes.isEmpty {
                left.append(ImportLeft(file.path, .unreadable))
                continue
            }
            let folder = page(file.path, .folder, Self.cut(ArchivePath.readable(ArchivePath.withoutEnding(file.path))))
            if !isOnlyNotebook { pages.append(folder) }
            for (index, note) in notes.enumerated() {
                let path = "\(file.path)/\(index + 1)"
                for (place, one) in note.files.enumerated() { _ = addFile("\(path)#\(place)", one.name, "\(path)/\(one.name)", one.type, one.content) }
                pages.append(
                    ImportPage(
                        id: make(path), parentId: isOnlyNotebook ? folderId : folder.id, kind: .page, title: Self.cut(note.title),
                        path: "\(file.path)/\(note.title.isEmpty ? String(index + 1) : note.title)", text: .note(file, path: path, note)))
            }
        }

        if let folderId, !pages.isEmpty {
            let own = library == nil && job.files.count == 1 ? ArchivePath.readable(ArchivePath.withoutEnding(job.files[0].path)) : ""
            let name = [folderName.map(ArchivePath.readable) ?? "", own].first { !$0.isEmpty && ArchivePath.isGivenName($0) } ?? job.name
            pages.insert(ImportPage(id: folderId, parentId: job.parentId, kind: .folder, title: Self.cut(name), path: ""), at: 0)
        }
        if let knownIds = library?.knownIds { pages.removeAll { knownIds.contains($0.id) } }
        let byDepth = Dictionary(grouping: pages) { $0.path.isEmpty ? 0 : ArchivePath.depth($0.path) }
        for depth in Set(byDepth.keys).union(planned.map(\.depth)).sorted() {
            let pages = byDepth[depth] ?? []
            for start in stride(from: 0, to: pages.count, by: Self.pagesAtOnce) {
                steps.append(.pages(Array(pages[start..<min(start + Self.pagesAtOnce, pages.count)])))
            }
            steps += planned.filter { $0.depth == depth }.map { .table($0.table) }
        }
        count = count(pages) + planned.reduce(0) { $0 + $1.table.pieces.reduce(0) { $0 + $1.count } }
    }

    /// Who chooses among the folders of another application sees how many notes are in them, and the folders do not count.
    func count(_ pages: [ImportPage]) -> Int { isLibrary ? pages.count { $0.kind != .folder } : pages.count }

    private mutating func addFile(_ key: String, _ name: String, _ path: String, _ type: String, _ content: FileContent) -> String {
        let id = ImportId.make(seed, key)
        files[id] = ImportFile(id: id, name: name, path: path, type: type, content: content)
        return id
    }

    private mutating func place(_ path: String, _ address: String) {
        addresses[path] = address
        if let id = ArchivePath.notionId(path) { notionAddresses[id] = address }
    }

    private func page(_ path: String, _ kind: ImportPage.Kind, _ title: String, text: ImportSource? = nil, key: String? = nil) -> ImportPage {
        let folder = ArchivePath.folder(path)
        return ImportPage(id: ImportId.make(seed, key ?? path), parentId: folder.isEmpty ? topId : owners[folder] ?? topId, kind: kind, title: title, path: path, text: text)
    }

    private mutating func plan(_ file: ArchiveFile, _ text: String, rows: [ArchiveFile], _ rowPaths: inout Set<String>) -> ImportTable? {
        // Behind the title of another page, Notion writes where its file is.
        guard let table = CsvTable(text.replacing(/\ \([^()]*[0-9a-f]{32}[^()]*\.md\)/, with: ""))?.withoutEmptyLines else { return nil }
        let pieces = table.pieces.enumerated().map { (id: ImportId.make(seed, "\(file.path)#\($0.offset)"), csv: $0.element.csv, count: $0.element.count) }
        let columns = table.cells(table.head).map { $0.trimmingCharacters(in: .whitespaces) }
        let folder = Self.tableName(file.path)
        let found = ArchivePath.notionId(Self.ofView(file.path)) == nil ? [] : rows.filter { ArchivePath.folder($0.path) == folder }
        let texts = found.map { RowText(path: $0.path, (try? Self.readText($0)) ?? "", columns: columns) }
        let lines = RowText.match(table, texts)
        let ids = lines.isEmpty ? [] : pieces.flatMap { piece in (0..<piece.count).map { ImportId.row(piece.id, $0) } }
        let databaseId = ImportId.make(seed, file.path)
        var kept: [ImportPage] = []
        for (row, text) in zip(found, texts) {
            guard let line = lines[row.path], ids.indices.contains(line) else { continue }
            rowPaths.insert(row.path)
            owners[ArchivePath.withoutEnding(row.path)] = ids[line]
            place(row.path, Self.pagePath + ids[line])
            if text.body.isEmpty { continue }
            kept.append(ImportPage(id: ids[line], parentId: databaseId, kind: .page, title: Self.cut(text.title), path: row.path, text: .row(row, text)))
        }
        return ImportTable(databaseId: databaseId, path: file.path, pieces: pieces, rows: kept)
    }

    // MARK: - Texts

    /// Moves the links in the file at `path`, and notes which files its text needs.
    private final class Links {
        private(set) var fileIds: [String] = []
        private let plan: ImportPlan
        private let folder: String
        private let lost: Set<String>

        init(_ plan: ImportPlan, _ path: String, _ lost: Set<String>) { (self.plan, self.folder, self.lost) = (plan, ArchivePath.folder(path), lost) }

        func use(_ id: String) { if !fileIds.contains(id) { fileIds.append(id) } }

        func resolve(_ address: String) -> String? {
            let isOutside = ArchivePath.isWebAddress(address)
            var moved: String?
            if !isOutside {
                moved = plan.addresses[ArchivePath.join(folder, address)]
            } else if address.contains("notion"), let id = ArchivePath.notionId(String(address.prefix { $0 != "?" && $0 != "#" })) {
                moved = plan.notionAddresses[id]
            }
            guard let moved else { return isOutside && address.lowercased().prefixMatch(of: /(?:https?|mailto|tel):/) != nil ? address : nil }
            guard moved.hasPrefix(ImportPlan.filePath) else { return moved }
            let id = String(moved.dropFirst(ImportPlan.filePath.count))
            if lost.contains(id) { return nil }
            use(id)
            return moved
        }

        func isPicture(_ address: String) -> Bool {
            if ArchivePath.isWebAddress(address) { return true }
            return plan.files[String(address.dropFirst(ImportPlan.filePath.count))]?.type.hasPrefix("image/") == true
        }

        var mover: AddressMover { AddressMover(resolve: resolve, isPicture: isPicture) }
    }

    private static func link(_ file: ImportFile) -> JSON {
        let link: JSON = ["type": "link", "attrs": ["href": .string(filePath + file.id)]]
        return ["type": "paragraph", "content": [["type": "text", "text": .string(file.name), "marks": [link]]]]
    }

    /// Reads the text of a page. Files that the hub did not take are left out of it.
    mutating func read(_ source: ImportSource, lost: Set<String>, pdf: PdfReader.Read, folder: URL) async throws -> ImportText {
        switch source {
        case .markdown(let file):
            let links = Links(self, file.path, lost)
            let facts = MarkdownFacts(try Self.readText(file))
            let markdown = ImportedTags.add(facts.tags, to: links.mover.move(markdown: facts.body))
            return text(file, facts.title, markdown, links.fileIds, facts.createdAt, facts.updatedAt)
        case .row(let file, let row):
            let links = Links(self, file.path, lost)
            return text(file, row.title, links.mover.move(markdown: row.body), links.fileIds)
        case .plain(let file): return text(file, nil, PlainText.write(try Self.readText(file)), [])
        case .page(let file):
            let links = Links(self, file.path, lost)
            let page = readPage(html: try Self.readText(file))
            var blocks = links.mover.move(try JSON(text: page.blocks).array ?? [])
            if let first = blocks.first, first["type"].string == "heading", first["content"].array?.map({ $0["text"].string ?? "" }).joined() == page.title {
                blocks.removeFirst()
            }
            return text(file, page.title.isEmpty ? nil : page.title, MarkdownWriter().write(blocks), links.fileIds)
        case .word(let file):
            var found: [ImportFile] = []
            let seed = seed
            let word = try WordFile(try file.content.read()) { path, content in
                let id = ImportId.make(seed, "\(file.path)#\(path)")
                let type = ArchivePath.contentType(path)
                guard type.hasPrefix("image/"), !lost.contains(id) else { return nil }
                let name = ArchivePath.name(path)
                if !found.contains(where: { $0.id == id }) {
                    found.append(ImportFile(id: id, name: name, path: "\(file.path)/\(name)", type: type, content: content))
                }
                return Self.filePath + id
            }
            for one in found { files[one.id] = one }
            return text(file, word.title, MarkdownWriter().write(word.blocks), found.map(\.id), word.createdAt, word.updatedAt)
        case .pdf(let file):
            // The file itself comes along, because its text is only a guess and a scanned one has none.
            let id = addFile("\(file.path)#file", ArchivePath.name(file.path), file.path, "application/pdf", file.content)
            let blocks = PdfText.blocks(await pdf(try file.content.place(in: folder, ArchivePath.name(file.path))))
            if lost.contains(id) { return text(file, nil, MarkdownWriter().write(blocks), []) }
            let own = files[id].map { [Self.link($0)] } ?? []
            let whole = MarkdownWriter().write(own + blocks)
            return text(file, nil, whole.count > Self.textMaxLength ? MarkdownWriter().write(own) : whole, [id])
        case .note(let file, let path, let note):
            let links = Links(self, file.path, lost)
            var blocks: [String: (id: String, block: JSON)] = [:]
            for (index, one) in note.files.enumerated() {
                guard let known = files[ImportId.make(seed, "\(path)#\(index)")], !lost.contains(known.id), let content = try? one.content.read() else { continue }
                let picture: JSON = ["type": "image", "attrs": ["url": .string(Self.filePath + known.id)]]
                blocks[ImportId.hash(content)] = (known.id, one.type.hasPrefix("image/") ? picture : Self.link(known))
            }
            var mover = links.mover
            mover.media = { hash in
                blocks[hash].map {
                    links.use($0.id)
                    return $0.block
                }
            }
            let moved = mover.move(try JSON(text: readPage(html: note.html).blocks).array ?? [])
            return ImportText(
                title: Self.cut(note.title), markdown: ImportedTags.add(note.tags, to: MarkdownWriter().write(moved)), fileIds: links.fileIds,
                createdAt: note.createdAt, updatedAt: note.updatedAt ?? note.createdAt)
        }
    }

    private func text(_ file: ArchiveFile, _ title: String?, _ markdown: String, _ fileIds: [String], _ createdAt: String? = nil, _ updatedAt: String? = nil) -> ImportText {
        let changedAt = ArchivePath.notionId(file.path) == nil ? file.modifiedAt.map(WrittenTime.write) : nil
        return ImportText(
            title: Self.cut(title ?? ArchivePath.readable(ArchivePath.withoutEnding(file.path))), markdown: markdown, fileIds: fileIds,
            createdAt: createdAt ?? changedAt, updatedAt: updatedAt ?? changedAt)
    }
}
