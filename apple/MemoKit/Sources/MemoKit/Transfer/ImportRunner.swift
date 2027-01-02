import Foundation
import MemoCore

/// What the app alone can find out about a file.
public struct FileKnowledge: Sendable {
    public var readPdf: PdfReader.Read
    /// Reads what kind of a file it is, and how large its picture is.
    public var describe: @Sendable (_ url: URL, _ name: String, _ type: String) async -> FileInfo

    public init(readPdf: @escaping PdfReader.Read, describe: @escaping @Sendable (URL, String, String) async -> FileInfo) {
        (self.readPdf, self.describe) = (readPdf, describe)
    }

    /// Goes by the names alone.
    static let plain = FileKnowledge(readPdf: { _ in [] }) { url, name, type in
        FileInfo(kind: FileKind(mimeType: type), name: name, mimeType: type, sizeBytes: (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
}

/// Sends a plan to the hub, one request after the other. When it throws, it can go on later with the progress that it told of last.
actor ImportRunner {
    enum News: Sendable {
        case count(Int)
        /// The name is of the file that is on its way, because a large one takes long.
        case progress(ImportProgress, fileName: String?)
    }

    private static let sendingLimit = 3
    private static let textMaxBytes = 1_048_576
    /// The hub takes 8 MiB. Quotation marks and line breaks make the request longer than the texts.
    private static let requestMaxBytes = 5 * 1_048_576

    private struct Item {
        var page: ImportPage
        var text: ImportText?
    }

    private var plan: ImportPlan
    private var progress: ImportProgress
    private var parentIds: [String: String?] = [:]
    private var lostPageIds: Set<String> = []
    private var infos: [String: FileInfo] = [:]
    private var usedFileIds: Set<String>
    private var lostFileIds: Set<String>
    private let api: any TransferAPI
    private let knowledge: FileKnowledge
    private let patience: Patience
    private let folder: URL
    private let tell: @Sendable (News) -> Void

    /// `folder` is for what is unpacked, and is empty again afterwards.
    init(
        _ job: ImportJob, api: any TransferAPI, knowledge: FileKnowledge, patience: Patience = Patience(), folder: URL, onNews tell: @escaping @Sendable (News) -> Void
    ) {
        plan = ImportPlan(job)
        progress = job.progress
        if progress.doneSteps == 0 { progress.left = plan.left }
        usedFileIds = progress.usedFileIds
        lostFileIds = progress.lostFileIds
        (self.api, self.knowledge, self.patience, self.folder, self.tell) = (api, knowledge, patience, folder, tell)
        for case .pages(let pages) in plan.steps { for page in pages { parentIds[page.id] = page.parentId } }
    }

    /// Returns what came of it, and the folder that everything is in. There is none for a single memo.
    func run() async throws -> (progress: ImportProgress, folderId: String?) {
        defer { try? FileManager.default.removeItem(at: folder) }
        tell(.count(plan.count))
        for step in plan.steps.dropFirst(progress.doneSteps) {
            let before = progress
            do {
                switch step {
                case .pages(let pages): try await run(pages)
                case .table(let table): try await run(table)
                }
            } catch {
                (progress.doneCount, progress.importedCount, progress.left) = (before.doneCount, before.importedCount, before.left)
                throw error
            }
            progress.doneSteps += 1
            (progress.usedFileIds, progress.lostFileIds) = (usedFileIds, lostFileIds)
            tell(.progress(progress, fileName: nil))
        }
        let unused = plan.files.values.filter { !usedFileIds.contains($0.id) && !lostFileIds.contains($0.id) }.map(\.path).sorted()
        progress.left += unused.map { ImportLeft($0, .unusedFile) }
        return (progress, plan.folderId)
    }

    private func leave(_ name: String, _ reason: ImportReason, count: Int? = nil) { progress.left.append(ImportLeft(name, reason, count: count)) }

    private func count(_ added: Int, _ imported: Int) {
        progress.doneCount += added
        progress.importedCount += imported
        tell(.progress(progress, fileName: nil))
    }

    // MARK: - Files

    private func send(_ file: ImportFile) async throws {
        do {
            let url = try file.content.place(in: folder, file.name)
            defer { if url.path.hasPrefix(folder.path) { try? FileManager.default.removeItem(at: url) } }
            let info = await knowledge.describe(url, file.name, file.type)
            tell(.progress(progress, fileName: file.name))
            let stored = StoredFile(id: file.id, info: info, isWaiting: true)
            try await patience.send { [api] in try await api.sendFile(stored, content: url) { _ in } }
            infos[file.id] = info
            usedFileIds.insert(file.id)
        } catch where Patience.isRefusal(error) {
            lostFileIds.insert(file.id)
            leave(file.path, .fileRefused)
        } catch is ArchiveError {
            lostFileIds.insert(file.id)
            leave(file.path, .unreadable)
        }
    }

    private func send(_ files: [ImportFile]) async throws {
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (index, file) in files.enumerated() {
                if index >= Self.sendingLimit { try await group.next() }
                group.addTask { try await self.send(file) }
            }
            try await group.waitForAll()
        }
    }

    // MARK: - Texts

    private func read(_ source: ImportSource) async throws -> ImportText {
        var plan = plan
        let text = try await plan.read(source, lost: lostFileIds, pdf: knowledge.readPdf, folder: folder)
        self.plan = plan
        return text
    }

    private func readText(_ page: ImportPage) async throws -> ImportText? {
        guard let source = page.text else { return nil }
        do {
            var text = try await read(source)
            let files = text.fileIds.compactMap { plan.files[$0] }.filter { infos[$0.id] == nil }
            try await send(files)
            if files.contains(where: { lostFileIds.contains($0.id) }) { text = try await read(source) }
            if text.markdown.utf8.count <= Self.textMaxBytes { return text }
            leave(page.path, .tooLong)
            (text.markdown, text.fileIds) = ("", [])
            return text
        } catch let error where error is ArchiveError || error is DecodingError || error is CocoaError {
            leave(page.path, .unreadable)
            return nil
        }
    }

    /// Markdown only has a sign for a picture that stands alone. The other files get a block of their own once the page is there.
    @discardableResult private func placeFiles(_ pageId: String, _ text: ImportText) async throws -> Bool {
        let isInText = text.markdown.split(separator: /\n[ \t]*\n/).contains {
            $0.contains(ImportPlan.filePath) && $0.wholeMatch(of: /(?:[>*+\-] |\d+\. |\s)*!\[[^\n]*\]\([^()\s]*\)\s*/) == nil
        }
        let files = text.fileIds.compactMap { id in infos[id].map { LinkedFile(id: id, block: $0.block(id).text) } }
        guard isInText, !files.isEmpty else { return false }
        let answer = try await patience.send { [api] in try await api.readBody(pageId, after: nil) }
        guard let added = try placeLinkedFiles(update: answer.update, files: files) else { return false }
        _ = try await patience.send { [api] in try await api.addToBody(pageId, added) }
        return true
    }

    // MARK: - Pages

    /// What lies in something that the hub did not take goes to the next place above it.
    private func parentId(of page: ImportPage) -> String? {
        var parentId = page.parentId
        while let id = parentId, lostPageIds.contains(id) { parentId = parentIds[id] ?? nil }
        return parentId
    }

    private func json(_ item: Item) -> JSON {
        var values: [String: JSON] = [
            "id": .string(item.page.id), "parentId": .optional(parentId(of: item.page)), "kind": .string(item.page.kind.rawValue),
            "title": .string(item.text?.title ?? item.page.title),
        ]
        if let text = item.text {
            if !text.markdown.isEmpty { values["markdown"] = .string(text.markdown) }
            if let time = text.createdAt { values["createdAt"] = .string(time) }
            if let time = text.updatedAt { values["updatedAt"] = .string(time) }
        }
        return .object(values)
    }

    private func lose(_ page: ImportPage) {
        lostPageIds.insert(page.id)
        leave(page.path.isEmpty ? page.title : page.path, .refused)
    }

    private func importPages(_ items: ArraySlice<Item>) async throws {
        if items.isEmpty { return }
        let pages = items.map(json)
        do {
            let refused = try await patience.send { [api] in try await api.importPages(pages) }
            for item in items where refused.contains(item.page.id) { lose(item.page) }
        } catch where Patience.isRefusal(error) {
            guard items.count > 1 else { return lose(items[items.startIndex].page) }
            let half = items.startIndex + (items.count + 1) / 2
            try await importPages(items[..<half])
            try await importPages(items[half...])
        }
    }

    private func run(_ pages: [ImportPage]) async throws {
        var batch: [Item] = []
        var bytes = 0
        for page in pages {
            let text = try await readText(page)
            let size = text?.markdown.utf8.count ?? 0
            if !batch.isEmpty, bytes + size > Self.requestMaxBytes {
                try await flush(batch)
                (batch, bytes) = ([], 0)
            }
            batch.append(Item(page: page, text: text))
            bytes += size
        }
        try await flush(batch)
    }

    private func flush(_ items: [Item]) async throws {
        try await importPages(items[...])
        let taken = items.filter { !lostPageIds.contains($0.page.id) }
        var changed: [Item] = []
        for item in taken {
            guard var text = item.text, try await placeFiles(item.page.id, text), text.createdAt ?? text.updatedAt != nil else { continue }
            text.markdown = ""
            changed.append(Item(page: item.page, text: text))
        }
        // Placing the files has changed the memos today. Sent again without its text, a page only gets its times back.
        if !changed.isEmpty {
            let pages = changed.map(json)
            _ = try await patience.send { [api] in try await api.importPages(pages) }
        }
        count(plan.count(items.map(\.page)), plan.count(taken.map(\.page)))
    }

    private func run(_ table: ImportTable) async throws {
        if lostPageIds.contains(table.databaseId) { return }
        var lostCount = 0
        var isMatching = true
        do {
            guard let sourceId = try await patience.send({ [api] in try await api.readSourceId(of: table.databaseId) }) else { throw HubError.invalidResponse }
            for piece in table.pieces {
                let receipt = try await patience.send { [api] in try await api.addCsv(piece.csv, id: piece.id, to: sourceId) }
                lostCount += receipt.lostCount
                isMatching = isMatching && receipt.rowCount == piece.count
                count(piece.count, receipt.rowCount)
            }
        } catch where Patience.isRefusal(error) {
            return leave(table.path, .refused)
        }
        if lostCount > 0 { leave(table.path, .cellsLost, count: lostCount) }
        if !isMatching, !table.rows.isEmpty { return leave(table.path, .rowsUnmatched, count: table.rows.count) }
        for row in table.rows {
            guard let text = try await readText(row), !text.markdown.isEmpty else { continue }
            do {
                try await patience.send { [api] in try await api.writeMarkdown(text.markdown, to: row.id) }
                try await placeFiles(row.id, text)
            } catch where Patience.isRefusal(error) {
                leave(row.path, .refused)
            }
        }
    }
}
