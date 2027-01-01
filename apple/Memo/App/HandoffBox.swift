import MemoCore
import MemoKit
import SwiftUI

/// Turns what other apps have given into memos, when the app is there again.
struct HandoffBox: ViewModifier {
    @Commands private var commands
    @State private var isTaking = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase, initial: true) { if scenePhase == .active { Task { await takeAll() } } }
            .onChange(of: store.isComplete) { Task { await takeAll() } }
    }

    private func takeAll() async {
        guard !Sample.isAsked, !isTaking, store.isComplete else { return }
        isTaking = true
        defer { isTaking = false }
        for handoff in Handoff.waiting() { await take(handoff) }
    }

    /// Without files it goes where all quick notes go, which is what the hub does. A file makes a memo of its own, which works without a connection.
    private func take(_ handoff: Handoff) async {
        if handoff.files.isEmpty {
            guard (try? await session.hub.write(QuickNote(id: handoff.id, text: handoff.text, url: handoff.url, title: handoff.title))) != nil else { return }
            handoff.remove()
            return await store.sync()
        }
        var files: [NewFile] = []
        for name in handoff.files { if let file = try? await MediaReader.read(handoff.folder.appending(path: name)) { files.append(file) } }
        guard let added = try? await store.addFiles(files) else { return }
        let title = handoff.title.isEmpty ? handoff.files.first.map { URL(filePath: $0).deletingPathExtension().lastPathComponent } ?? "" : handoff.title
        let pageId = commands.createMemo(title: title)
        let body = store.openBody(pageId)
        defer { store.closeBody(body) }
        for _ in 0..<50 where body.status == .loading { try? await Task.sleep(for: .milliseconds(100)) }
        guard body.status == .ready, let line = body.core.lines().first else { return }
        let link = handoff.url.map { "[\(MarkdownWriter.escape(handoff.title.isEmpty ? $0 : handoff.title))](\($0))" }
        let text = [link, handoff.text.isEmpty ? nil : handoff.text].compactMap(\.self).joined(separator: "\n\n")
        let written = text.isEmpty ? [] : readMarkdown(text: text).flatMap { JSON(stored: $0).array } ?? []
        let blocks = JSON.array(written + added.map { $0.info.block($0.id) })
        let place = BodyPoint(key: line.key, at: 0)
        guard (try? body.edit { try $0.paste(from: place, to: place, blocks: blocks.text) }) != nil else { return commands.remove([store.pages[pageId]].compactMap(\.self)) }
        handoff.remove()
    }
}
