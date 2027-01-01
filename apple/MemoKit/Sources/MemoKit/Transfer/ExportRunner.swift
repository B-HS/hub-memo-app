import Foundation
import MemoCore
import Observation

/// A locked memo that this device has opened, because the hub cannot read it.
public struct OpenedMemo: Sendable {
    struct File: Sendable {
        var name: String
        var content: URL
    }

    var markdown: String
    var files: [String: File]
}

extension MemoStore {
    /// `nil` while nobody has opened the memo.
    public func openForExport(_ pageId: String, name: @escaping (MemoPage) -> String) async throws -> OpenedMemo? {
        guard let text = try await readLocked(pageId) else { return nil }
        let body = try Body.open(updates: [text.update])
        let lines = body.lines()
        let blocks = JSON(stored: body.blocks(from: lines.first?.key ?? "", to: lines.last?.key ?? "", depth: 0)).array ?? []
        var files: [String: OpenedMemo.File] = [:]
        for (id, info) in text.files { files[id] = OpenedMemo.File(name: info.name, content: try await self.files.readContent(id)) }
        return OpenedMemo(markdown: MarkdownWriter { [pages] id in pages[id].map(name) }.write(blocks), files: files)
    }
}

/// Reads the memos from the hub and puts them with their files into an archive, in which the links lead from one to the other.
actor ExportRunner {
    private static let pagesAtOnce = 50
    private static let filesFolder = "files"
    private static let site = "https://memo.gumyo.net"
    private static let style = [
        "body{max-width:42rem;margin:0 auto;padding:2rem 1rem;font:16px/1.7 system-ui,sans-serif;color:#18181b;background:#fff}",
        "img{max-width:100%}", "pre{overflow-x:auto;padding:1rem;background:#f4f4f5}", "code{font-family:ui-monospace,monospace;font-size:.9em}",
        "blockquote{margin:1rem 0;padding-left:1rem;border-left:2px solid #d4d4d8}", "table{border-collapse:collapse}",
        "th,td{border:1px solid #d4d4d8;padding:.25rem .5rem;text-align:left}",
        ".columns{display:grid;grid-auto-flow:column;grid-auto-columns:1fr;gap:1rem}", "@media(max-width:40rem){.columns{display:block}}",
    ].joined()

    private let plan: ExportPlan
    private let items: [String: ExportPlan.Item]
    private let opened: [String: OpenedMemo]
    private let format: ExportFormat
    private let language: String
    private let api: any TransferAPI
    private let patience: Patience
    private let archive: ArchiveWriter
    private let tell: @Sendable (Int) -> Void
    private var paths: PathGiver
    /// Where the files are in the archive, or `nil` for one that nobody has.
    private var filePaths: [String: String?] = [:]
    private var left: [ExportLeft] = []
    private var doneCount = 0
    private var memoCount = 0

    /// Links to memos that are not in the archive lead to the app.
    init(
        _ plan: ExportPlan, opened: [String: OpenedMemo] = [:], as format: ExportFormat, language: String, to target: URL, api: any TransferAPI, patience: Patience = Patience(),
        onNews tell: @escaping @Sendable (Int) -> Void
    ) throws {
        (self.plan, self.opened, self.format, self.language, self.api, self.patience, self.tell) = (plan, opened, format, language, api, patience, tell)
        items = Dictionary(plan.items.map { ($0.id, $0) }) { first, _ in first }
        paths = PathGiver((plan.items.map(\.path) + plan.tables.map(\.path)).flatMap { ["\($0)\(format.ending)", "\($0).csv"] })
        archive = try ArchiveWriter.create(path: target.path)
    }

    func run() async throws -> (count: Int, left: [ExportLeft]) {
        for table in plan.tables {
            do {
                let csv = try await patience.send { [api] in try await api.readCsv(of: table.sourceId, "") }
                try archive.addData(name: "\(table.path).csv", time: ArchiveTime(Date()), data: csv)
                memoCount += 1
            } catch where Patience.isRefusal(error) {
                left.append(ExportLeft(name: table.path, reason: .refused))
            }
            count()
        }
        for (id, memo) in opened {
            for (fileId, file) in memo.files { try keep(fileId, file.name, from: file.content, at: Date()) }
            try await add(id, memo.markdown, [])
            count()
        }
        var waiting = plan.items.map(\.id).filter { opened[$0] == nil }
        while !waiting.isEmpty {
            let ids = Array(waiting.prefix(Self.pagesAtOnce))
            let answer = try await patience.send { [api] in try await api.exportPages(ids) }
            for id in answer.missingIds {
                left.append(ExportLeft(name: items[id]?.title ?? id, reason: .gone))
                count()
            }
            for item in answer.items {
                if item.page.isLocked {
                    left.append(ExportLeft(name: items[item.page.id]?.title ?? item.page.title, reason: .locked))
                } else {
                    try await add(item.page.id, item.markdown ?? "", item.fileIds)
                }
                count()
            }
            // A hub that answers with nothing new must not keep the app going round.
            guard answer.remainingIds.count < ids.count else { throw HubError.invalidResponse }
            waiting = answer.remainingIds + waiting.dropFirst(ids.count)
        }
        try archive.finish()
        return (memoCount, left)
    }

    private func count() {
        doneCount += 1
        tell(doneCount)
    }

    private func addFile(_ id: String) async throws -> String? {
        if let known = filePaths[id] { return known }
        var name = id
        do {
            let file = try await patience.send { [api] in try await api.readFile(id) }
            name = file.info.name
            guard let address = file.url else { throw HubError(code: "NOT_FOUND", status: 404) }
            let content = try await patience.send { [api] in try await api.loadContent(address) }
            defer { try? FileManager.default.removeItem(at: content) }
            return try keep(id, name, from: content, at: Moment.read(file.createdAt) ?? Date())
        } catch let error as HubError where !error.isSignedOut && !error.isNetwork {
            left.append(ExportLeft(name: name, reason: .missingFile))
            filePaths[id] = .some(nil)
            return nil
        }
    }

    /// Returns where the file is in the archive.
    @discardableResult private func keep(_ id: String, _ name: String, from content: URL, at time: Date) throws -> String {
        let ending = ArchivePath.ending(name)
        let hasEnding = (1...16).contains(ending.count) && name.count > ending.count + 1
        let path = paths.give(
            in: Self.filesFolder, hasEnding ? String(name.dropLast(ending.count + 1)) : name, ending: hasEnding ? String(name.suffix(ending.count + 1)) : "")
        try archive.addFile(name: path, time: ArchiveTime(time), path: content.path)
        filePaths[id] = .some(path)
        return path
    }

    /// The way from one place in the archive to another, as an address.
    static func address(from: String, to: String) -> String {
        let folders = ArchivePath.folder(from).split(separator: "/")
        let target = to.split(separator: "/")
        let shared = min(zip(folders, target).prefix { $0 == $1 }.count, target.count - 1)
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.!~*'()")
        let names = target.dropFirst(shared).map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
        return (Array(repeating: "..", count: folders.count - shared) + names).joined(separator: "/")
    }

    private func add(_ id: String, _ text: String, _ fileIds: [String]) async throws {
        guard let item = items[id] else { return }
        for fileId in fileIds { _ = try await addFile(fileId) }
        let (filePaths, items, ending) = (filePaths, items, format.ending)
        let mover = AddressMover(resolve: { address in
            if address.hasPrefix("/app/f/") {
                guard let path = filePaths[String(address.dropFirst(7))] ?? nil else { return Self.site + address }
                return Self.address(from: item.path, to: path)
            }
            guard address.hasPrefix("/app/p/") else { return address }
            let target = items[String(address.dropFirst(7).prefix { $0 != "#" })]
            return target.map { Self.address(from: item.path, to: $0.path + ending) } ?? Self.site + address
        })
        let markdown = mover.move(markdown: text)
        let content = format == .html ? page(item.title, markdown) : "# \(MarkdownWriter.escape(item.title))\n\n\(markdown)"
        try archive.addData(name: item.path + ending, time: ArchiveTime(Moment.read(item.updatedAt) ?? Date()), data: Data(content.utf8))
        memoCount += 1
    }

    /// Makes a page that any browser shows without the app. Nothing in it can run.
    private func page(_ title: String, _ markdown: String) -> String {
        let name = title.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
        return """
            <!doctype html>
            <html lang="\(language)">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width">
            <title>\(name)</title>
            <style>\(Self.style)</style>
            </head>
            <body>
            <h1>\(name)</h1>
            \(writeMarkdownAsHtml(markdown: markdown))
            </body>
            </html>

            """
    }
}

/// Takes everything out of the app, or what is in one folder or database.
@MainActor @Observable public final class ExportWork {
    public enum Status: Sendable {
        case idle, preparing
        case running(doneCount: Int)
        case done(count: Int, left: [ExportLeft])
        case failed(TransferFailure)
    }

    public private(set) var status = Status.idle
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let api: any TransferAPI

    public convenience init(hub: HubClient) { self.init(api: hub) }
    init(api: any TransferAPI) { self.api = api }

    public var isBusy: Bool {
        switch status {
        case .preparing, .running: true
        default: false
        }
    }

    /// `prepare` sends what this device has written and gives the locked memos that go along. `take` gets the archive, which is gone afterwards.
    public func start(
        _ plan: ExportPlan, as format: ExportFormat, language: String, prepare: @escaping () async throws -> [String: OpenedMemo], take: @escaping (URL) throws -> Void
    ) {
        guard !isBusy else { return }
        status = .preparing
        let target = FileManager.default.temporaryDirectory.appending(path: "export-\(UUID().uuidString).zip")
        task = Task { [api, weak self] in
            defer { try? FileManager.default.removeItem(at: target) }
            do {
                let opened = try await prepare()
                self?.show(.running(doneCount: 0))
                let runner = try ExportRunner(plan, opened: opened, as: format, language: language, to: target, api: api) { count in
                    Task { @MainActor in if self?.isBusy == true { self?.show(.running(doneCount: count)) } }
                }
                let result = try await runner.run()
                try Task.checkCancellation()
                try take(target)
                self?.show(.done(count: result.count, left: result.left))
            } catch {
                if !(error is HubError || error is URLError || error is CancellationError) { Log.error("내보내지 못했다", error) }
                self?.show(error is CancellationError ? .idle : .failed(error is URLError ? .offline : TransferFailure(error)))
            }
        }
    }

    private func show(_ status: Status) {
        if task?.isCancelled == true { self.status = .idle } else { self.status = status }
    }

    public func stop() {
        task?.cancel()
        status = .idle
    }
}
