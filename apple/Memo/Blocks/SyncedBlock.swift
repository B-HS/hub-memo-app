import MemoCore
import MemoKit
import SwiftUI

/// A block that shows the same content in several places.
struct SyncedBlock: View {
    let model: BlockModel

    var body: some View {
        if let pageId = model.attributes["sourcePageId"].string, let blockId = model.attributes["sourceBlockId"].string {
            SyncedCopy(model: model, pageId: pageId, blockId: blockId).id("\(pageId) \(blockId)")
        } else {
            SyncedOriginal(model: model)
        }
    }
}

/// The frame of a synced block, so that one can see where the shared content begins and ends.
private struct SyncedFrame<Name: View, Content: View>: View {
    let actions: [MenuAction]
    @ViewBuilder let name: () -> Name
    @ViewBuilder let content: () -> Content
    @Environment(\.isOnPaper) private var isOnPaper
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Icon(.repeat2, size: 12)
                name()
                Spacer(minLength: 0)
                if !actions.isEmpty, !isOnPaper {
                    BoxMenu {
                        MenuRows(actions: actions)
                    } label: { _ in
                        Hovering { isHovered in
                            Icon(.ellipsis, size: 14).foregroundStyle(.ink).frame(width: 28, height: 28).background(isHovered ? Tone.muted : .clear)
                                .contentShape(.rect)
                        }
                    }
                    .accessibilityLabel(words("synced.menu"))
                }
            }
            .text(.xxs)
            .foregroundStyle(.mutedInk)
            .padding(.leading, 12)
            .frame(height: 28)
            .background(.muted.faded(0.3))
            Hairline()
            content().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
        }
        .overlay { Rectangle().strokeBorder(.border) }
        .padding(.vertical, 2)
    }
}

/// Lets the user put a copy of a block into another memo.
private struct SyncedCopying {
    let words: Words
    let toasts: Toasts

    func action(_ pageId: String, _ blockId: String) -> MenuAction {
        MenuAction("copy", words("synced.copy"), .copy) {
            let block: JSON = ["type": "syncedBlock", "attrs": ["sourcePageId": .string(pageId), "sourceBlockId": .string(blockId)]]
            Clipboard.copy(MemoRoute.page(PagePlace(pageId: pageId, blockId: blockId)).url.absoluteString, blocks: JSON.array([block]).text)
            toasts.show(Toast(text: words("synced.copied"), kind: .success))
        }
    }
}

/// The content that the copies of a synced block show too.
private struct SyncedOriginal: View {
    let model: BlockModel
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        SyncedFrame(actions: actions) {
            Text(verbatim: words("synced.original")).lineLimit(1)
        } content: {
            if let editor = model.parts.first.flatMap(model.editor) { PartText(editor: editor) }
        }
    }

    private var actions: [MenuAction] {
        guard let editor = model.editor, let id = model.attributes["id"].string else { return [] }
        let copy = SyncedCopying(words: words, toasts: toasts).action(editor.body.pageId, id)
        guard model.isEditable else { return [copy] }
        return [
            copy, MenuAction("unwrap", words("synced.unwrap"), .unlink) { model.exchange(model.content["content"].array ?? [BodyEditor.emptyLine]) },
            MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.remove() },
        ]
    }
}

/// The original of a copy, in the memo that it stands in.
@Observable private final class SyncedSource {
    private(set) var body: MemoBody?
    private(set) var editor: BodyEditor?
    @ObservationIgnored private let id = UUID()
    private let blockId: String

    init(blockId: String) { self.blockId = blockId }

    func open(_ body: MemoBody, in model: BlockModel) {
        self.body = body
        body.listen(id) { [weak self, weak model] _ in if let model { self?.find(in: model) } }
        find(in: model)
    }

    /// Reads whether the original is still there.
    func find(in model: BlockModel) {
        guard let body, body.status == .ready, body.core.hasShared(id: blockId) else {
            editor?.close()
            editor = nil
            return
        }
        guard editor == nil, let core = body.core.openShared(id: blockId), let outer = model.editor else { return }
        let next = BodyEditor(body: body, part: core, of: model, styler: outer.styler)
        editor = next
        model.source = next
    }

    func close(_ store: MemoStore) {
        editor?.close()
        editor = nil
        body?.stopListening(id)
        if let body { store.closeBody(body) }
        body = nil
    }
}

/// Shows the content of a synced block that stands elsewhere. What is written here goes into the memo of the original.
private struct SyncedCopy: View {
    let model: BlockModel
    let pageId: String
    let blockId: String
    @State private var source: SyncedSource
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    init(model: BlockModel, pageId: String, blockId: String) {
        self.model = model
        self.pageId = pageId
        self.blockId = blockId
        _source = State(initialValue: SyncedSource(blockId: blockId))
    }

    /// A copy in a shared text only leads to its memo, so that nothing shows itself.
    private var isWithinShared: Bool { model.editor?.isWithinShared ?? false }

    var body: some View {
        if let page = store.pages[pageId] {
            if isWithinShared { card(page) } else { copy(page) }
        } else {
            SyncedFrame(actions: model.isEditable ? [removal] : []) {
                Text(verbatim: words("synced.original")).lineLimit(1)
            } content: {
                note(store.isComplete ? "synced.missing" : "synced.unavailable")
            }
        }
    }

    private var removal: MenuAction { MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.remove() } }
    private func note(_ key: String) -> some View { Text(verbatim: words(key)).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk) }

    private func card(_ page: MemoPage) -> some View {
        Button { navigator.open(page.route()) } label: {
            Hovering { isHovered in
                HStack(spacing: 8) {
                    Icon(.repeat2, size: 14).foregroundStyle(.mutedInk)
                    Text(verbatim: words("synced.card", ["name": .text(words.name(of: page))])).text(.xs, lineHeight: 20).foregroundStyle(.ink)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isHovered ? Tone.muted.faded(0.6) : .card)
                .overlay { Rectangle().strokeBorder(.border) }
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 2)
    }

    private func copy(_ page: MemoPage) -> some View {
        SyncedFrame(actions: actions) {
            Text(verbatim: words("synced.from")).fixedSize()
            Button { navigator.open(page.route()) } label: {
                Hovering { isHovered in Text(verbatim: words.name(of: page)).lineLimit(1).foregroundStyle(isHovered ? Tone.ink : .mutedInk) }
            }
            .buttonStyle(.plain)
        } content: {
            text(page)
        }
        .onAppear { if source.body == nil { source.open(store.openBody(page.id), in: model) } }
        .onDisappear { source.close(store) }
        .onChange(of: source.body?.status) { source.find(in: model) }
    }

    @ViewBuilder private func text(_ page: MemoPage) -> some View {
        switch source.body?.status {
        case nil, .loading: RowSkeleton(count: 1)
        case .locked: note("synced.locked")
        case .ready:
            if let editor = source.editor {
                PartText(editor: editor)
                    .onChange(of: !page.isReadOnly && page.isEditable && page.trashedAt == nil, initial: true) { _, canEdit in editor.isClosedToEdits = !canEdit }
            } else {
                note("synced.missing")
            }
        default: note("synced.unavailable")
        }
    }

    private var actions: [MenuAction] {
        let copy = SyncedCopying(words: words, toasts: toasts).action(pageId, blockId)
        guard model.isEditable else { return [copy] }
        return [
            copy,
            MenuAction("unlink", words("synced.unlink"), .unlink, isDisabled: source.editor == nil) {
                guard let core = source.editor?.core, let first = core.lines().first, let last = core.lines().last else { return }
                let blocks = JSON(stored: core.blocks(from: first.key, to: last.key, depth: 0)).array ?? []
                model.exchange(blocks.map(\.withoutNames))
            }, removal,
        ]
    }
}

extension JSON {
    /// A block without its name and those of what is in it, so that a copy gets new ones.
    var withoutNames: JSON {
        var block = self
        if !block["attrs"].isNull { block["attrs"]["id"] = .null }
        if let content = block["content"].array { block["content"] = .array(content.map(\.withoutNames)) }
        return block
    }
}
