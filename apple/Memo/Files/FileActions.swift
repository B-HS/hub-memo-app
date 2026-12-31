import MemoKit
import SwiftUI

/// What can be done with a file outside of its text.
struct FileActions {
    let session: MemoSession
    let toasts: Toasts
    let words: Words

    var store: MemoStore { session.store }
    private var hub: HubClient { session.hub }

    func download(_ id: String, _ name: String) {
        Task {
            do { try FileSaver.save(try await store.files.readContent(id), name) } catch { toasts.fail(words("fileDownloadFailed")) }
        }
    }

    /// Copies the letters that this device finds in a picture.
    func copyLetters(_ id: String) {
        Task {
            guard let content = try? await store.files.readContent(id), let text = await LetterFinder.read(content, isDocument: false), !text.isEmpty else { return toasts.fail(words("app.letters.none")) }
            Clipboard.copy(text)
            toasts.show(Toast(text: words("app.letters.copied"), kind: .success))
        }
    }

    func rename(_ id: String, _ name: String) {
        Task {
            do {
                try await hub.renameFile(id, name)
                session.fileNews += 1
            } catch {
                toasts.fail(words("fileRenameFailed"))
            }
        }
    }

    /// Returns whether the file is gone.
    func removeEverywhere(_ id: String) async -> Bool {
        do {
            try await hub.removeFile(id)
            session.fileNews += 1
            toasts.show(words("fileRemoved"))
            return true
        } catch {
            toasts.fail(words("fileRemoveFailed"))
            return false
        }
    }

    /// Puts files into a text at once. They go to the hub in the background.
    func insert(_ files: [NewFile], into editor: BodyEditor) async {
        let filled = files.filter { ($0.info.sizeBytes ?? 0) > 0 }
        if filled.count < files.count { toasts.fail(words("fileEmpty")) }
        guard !filled.isEmpty else { return }
        do {
            let page = store.pages[editor.body.pageId]
            let added = try await store.addFiles(filled, to: editor.body.pageId, of: page?.isOwn == false ? page?.id : nil)
            editor.insertBlocks(added.map { $0.info.block($0.id) })
        } catch {
            toasts.fail(words("fileRefusedLarge"))
        }
    }

    func insert(_ urls: [URL], into editor: BodyEditor) async { await read(urls) { await insert($0, into: editor) } }

    /// Reads files that the user has picked. Whoever takes them copies them before the access ends.
    private func read(_ urls: [URL], _ take: ([NewFile]) async -> Void) async {
        let opened = urls.filter { $0.startAccessingSecurityScopedResource() }
        defer { for url in opened { url.stopAccessingSecurityScopedResource() } }
        var files: [NewFile] = []
        for url in urls { if let file = try? await MediaReader.read(url) { files.append(file) } }
        await take(files)
    }

    /// Adds files to what a row has. The hub only takes the value once it has the files. Returns the ids of those that have arrived there.
    func add(_ urls: [URL], toRow rowId: String) async -> [String] {
        var added: [String] = []
        await read(urls) { files in
            let page = store.pages[rowId]
            added = (try? await store.addFiles(files, of: page?.isOwn == false ? rowId : nil))?.map(\.id) ?? []
        }
        var arrived: [String] = []
        for id in added where await store.files.waitForArrival(id) { arrived.append(id) }
        if arrived.count < urls.count { toasts.fail(words("fileRefusedLarge")) }
        return arrived
    }
}

/// Gives the actions that belong to the memos of the window.
@propertyWrapper struct FileCommands: DynamicProperty {
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var wrappedValue: FileActions { FileActions(session: session, toasts: toasts, words: words) }
}

enum FileSize {
    private static let units = ["B", "KB", "MB", "GB", "TB"]

    static func format(_ bytes: Int) -> String {
        var (size, unit) = (Double(max(0, bytes)), 0)
        while unit < units.count - 1, (unit == 0 ? size : (size * 10).rounded() / 10) >= 1024 { (size, unit) = (size / 1024, unit + 1) }
        return "\(unit == 0 ? String(Int(size)) : String(format: "%.1f", size)) \(units[unit])"
    }
}

/// Says where a file is while the hub does not have it, or why it cannot be shown. Nothing for one that is there.
struct FileNote: View {
    let file: OpenFile
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        if let text {
            HStack(spacing: 8) {
                Text(verbatim: text).text(.xxs, lineHeight: 16).foregroundStyle(file.status == .refused ? .destructive : .mutedInk)
                if file.status == .refused || file.status == .failed {
                    BoxButton(words("retry"), look: .outline, size: .xs) { store.files.retry(file) }
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private var text: String? {
        switch file.status {
        case .loading, .ready: nil
        case .waiting: words(store.connection == .online ? "fileWaiting" : "fileWaitingOffline")
        case .sending: words("fileSending", ["percent": .count(file.percent)])
        case .arriving: words("fileArriving")
        case .gone: words("fileGone")
        case .failed: words("fileFailed")
        case .refused:
            switch file.refusal {
            case "DRIVE_QUOTA_EXCEEDED": words("fileRefusedFull")
            case "DRIVE_FILE_TOO_LARGE": words("fileRefusedLarge")
            case "DRIVE_INVALID_MIME_TYPE", "DRIVE_BLOCKED_EXTENSION": words("fileRefusedKind")
            default: words("fileRefused")
            }
        }
    }
}
