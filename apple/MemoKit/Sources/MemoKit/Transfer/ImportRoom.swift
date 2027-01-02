import Foundation
import Observation

/// Runs one import at a time. It goes on while the user does something else, and after the app was closed from where it was.
@MainActor @Observable public final class ImportRoom {
    /// `waiting` is for one that has begun and does not go on by itself.
    public enum Status: Sendable { case idle, reading, sending, waiting, done }

    public private(set) var status = Status.idle
    /// How many memos, folders and rows there are. It is not known before the files are read.
    public private(set) var count: Int?
    public private(set) var doneCount = 0
    /// Without what the hub did not take.
    public private(set) var importedCount = 0
    /// The file that is on its way.
    public private(set) var fileName: String?
    public private(set) var left: [ImportLeft] = []
    public private(set) var failure: TransferFailure?
    /// What came is in this folder. It is `nil` for a single memo.
    public private(set) var folderId: String?

    @ObservationIgnored private var job: ImportJob?
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Tells the news of an import from those of one that was stopped.
    @ObservationIgnored private var run = 0
    @ObservationIgnored private let api: any TransferAPI
    @ObservationIgnored private let knowledge: FileKnowledge
    @ObservationIgnored private let patience: Patience
    @ObservationIgnored private let folder: URL
    /// New pages are at the hub.
    @ObservationIgnored private let onPages: () -> Void

    public convenience init(hub: HubClient, knowledge: FileKnowledge, store: MemoStore) {
        self.init(api: hub, knowledge: knowledge, folder: store.database.folder) { [weak store] in Task { await store?.sync() } }
    }

    init(api: any TransferAPI, knowledge: FileKnowledge, patience: Patience = Patience(), folder: URL, onPages: @escaping () -> Void) {
        (self.api, self.knowledge, self.patience, self.onPages) = (api, knowledge, patience, onPages)
        self.folder = folder.appending(path: "import", directoryHint: .isDirectory)
    }

    private var jobFile: URL { folder.appending(path: "job.json") }

    private func clear() {
        job = nil
        do {
            if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
        } catch {
            Log.error("끝난 가져오기를 기기에서 지우지 못했다", error)
        }
    }

    private func keep(_ job: ImportJob) {
        do { try JSONEncoder().encode(job).write(to: jobFile, options: .atomic) } catch { Log.error("가져온 곳까지를 기기에 적지 못했다", error) }
    }

    private func show(_ progress: ImportProgress) {
        (doneCount, importedCount, left) = (progress.doneCount, progress.importedCount, progress.left)
    }

    private func reset() {
        (status, count, fileName, failure, folderId) = (.idle, nil, nil, nil, nil)
        show(ImportProgress())
    }

    /// Finds what was left from before. Returns whether there is something that can go on.
    public func restore() -> Bool {
        guard status == .idle, let data = try? Data(contentsOf: jobFile), var job = try? JSONDecoder().decode(ImportJob.self, from: data) else { return false }
        // The place of the app may have changed with a new version.
        for index in job.files.indices { job.files[index].url = folder.appending(path: job.files[index].url.lastPathComponent) }
        self.job = job
        show(job.progress)
        status = .waiting
        return true
    }

    /// Takes the files, of which a copy is made. `parentId` is where a single memo goes, which gets no folder of its own.
    public func begin(_ files: [ChosenFile], memoParentId: String?, name: String) async throws {
        if !files.isEmpty { try await begin { _ in ImportJob(files: files, memoParentId: memoParentId, name: name) } }
    }

    /// Takes the new notes of some folders of Apple Notes. `redraw` gives a picture as a PNG.
    public func begin(_ library: NotesLibrary, _ folderIds: Set<String>, name: String, redraw: @escaping @Sendable (URL) -> Data?) async throws {
        try await begin { try library.pack(folderIds, into: $0, name: name, redraw: redraw) }
    }

    /// How many bytes the files of the user may still take up, or `nil` when the hub does not say.
    public func readRoom() async -> Int? { try? await api.readRoom() }

    /// `prepare` gets a folder for what it has to write.
    private func begin(_ prepare: @escaping @Sendable (URL) throws -> ImportJob) async throws {
        guard status == .idle else { return }
        reset()
        status = .reading
        clear()
        do {
            let folder = folder
            let job = try await Task.detached {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let written = folder.appending(path: "written", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: written) }
                var job = try prepare(written)
                job.files = try job.files.enumerated().map { index, file in
                    var copy = file
                    copy.url = folder.appending(path: "\(index).\(ArchivePath.ending(file.path))")
                    try FileManager.default.copyItem(at: file.url, to: copy.url)
                    return copy
                }
                return job
            }.value
            keep(job)
            start(job)
        } catch {
            clear()
            reset()
            throw error
        }
    }

    private func start(_ job: ImportJob) {
        self.job = job
        run += 1
        let run = run
        (status, failure, fileName) = (.reading, nil, nil)
        show(job.progress)
        let folder = folder.appending(path: "unpacked", directoryHint: .isDirectory)
        task = Task { [api, knowledge, patience, weak self] in
            let tell: @Sendable (ImportRunner.News) -> Void = { news in Task { @MainActor in self?.receive(news, run) } }
            do {
                let runner = await Task.detached { ImportRunner(job, api: api, knowledge: knowledge, patience: patience, folder: folder, onNews: tell) }.value
                let result = try await runner.run()
                self?.finish(result.progress, result.folderId, run)
            } catch {
                self?.stop(error, run)
            }
        }
    }

    private func receive(_ news: ImportRunner.News, _ run: Int) {
        guard run == self.run, task != nil else { return }
        switch news {
        case .count(let count): (status, self.count) = (.sending, count)
        case .progress(let progress, let fileName):
            show(progress)
            self.fileName = fileName
            guard var job, progress.doneSteps != job.progress.doneSteps else { return }
            job.progress = progress
            self.job = job
            keep(job)
            onPages()
        }
    }

    private func finish(_ progress: ImportProgress, _ folderId: String?, _ run: Int) {
        guard run == self.run else { return }
        task = nil
        show(progress)
        (status, self.folderId, fileName) = (.done, folderId, nil)
        clear()
        onPages()
    }

    private func stop(_ error: any Error, _ run: Int) {
        guard run == self.run, task != nil else { return }
        task = nil
        if !(error is HubError) { Log.error("가져오기가 멈췄다", error) }
        (status, failure, fileName) = (.waiting, TransferFailure(error), nil)
    }

    /// Goes on from the last step that was finished.
    public func resume() { if let job, task == nil { start(job) } }

    private func cancel() {
        run += 1
        task?.cancel()
        task = nil
    }

    /// Lets the user go on later. What came already stays.
    public func pause() {
        guard task != nil else { return }
        cancel()
        (status, failure, fileName) = (.waiting, nil, nil)
    }

    /// Forgets the rest. What came already stays.
    public func discard() {
        cancel()
        clear()
        reset()
    }

    /// Makes room for the next one.
    public func dismiss() { if status == .done { reset() } }
}
