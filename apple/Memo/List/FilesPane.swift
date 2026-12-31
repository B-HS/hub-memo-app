import MemoKit
import SwiftUI

/// The files of all memos, in the place of the list. The hub knows them, so they need a connection.
struct FilesPane: View {
    /// Scans only come from other apps so far, so they are only among all files.
    private static let shownKinds: [FileKind] = [.image, .drawing, .video, .audio, .pdf, .file]

    let kindName: String?
    let selectedId: String?
    @State private var files: [MemoFile]?
    @State private var cursor: String?
    @State private var hasFailed = false
    @Commands private var commands
    @FileCommands private var fileCommands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var kind: FileKind? { kindName.flatMap(FileKind.init(rawValue:)).flatMap { Self.shownKinds.contains($0) ? $0 : nil } }
    /// The strokes of a drawing are a file of their own, which means nothing to the user.
    private var shown: [MemoFile] { (files ?? []).filter { $0.info.kind != .drawing || $0.info.mimeType?.hasPrefix("image/") ?? true } }

    var body: some View {
        MemoPane(title: words("files")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: files == nil || cursor != nil ? nil : words("countItem", ["count": .count(shown.count)]))
        } actions: {
        } content: {
            VStack(spacing: 0) {
                FilterChips(
                    label: words("fileKinds"),
                    options: [(nil, words("fileKindAll"))] + Self.shownKinds.map { ($0, words("condition.attachmentKind.\($0.rawValue)")) }, value: kind
                ) { navigator.replace(.list(.files(kind: $0?.rawValue))) }
                content
            }
        }
        .task(id: session.fileNews) { await load(isNew: true) }
    }

    @ViewBuilder private var content: some View {
        if files == nil {
            if hasFailed {
                EmptyBox(words("filesFailed"), description: words("filesFailedDescription"), icon: .cloudOff) {
                    BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await load(isNew: true) } }
                }
                Spacer(minLength: 0)
            } else {
                RowSkeleton()
            }
        } else if shown.isEmpty, cursor == nil {
            EmptyBox(words("filesEmptyTitle"), description: words("filesEmptyDescription"), icon: .paperclip)
            Spacer(minLength: 0)
        } else {
            ThinScroll {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 0)], spacing: 0) { ForEach(shown, content: tile) }
                if cursor != nil { ListEnd(hasFailed: hasFailed) { await load(isNew: false) }.id(cursor) }
            }
        }
    }

    private func load(isNew: Bool) async {
        hasFailed = false
        do {
            let found = try await session.hub.listFiles(kind, after: isNew ? nil : cursor)
            files = (isNew ? [] : files ?? []) + found.files
            cursor = found.nextCursor
        } catch {
            if !Task.isCancelled { hasFailed = true }
        }
    }

    private func tile(_ file: MemoFile) -> some View {
        let page = file.pageIds.lazy.compactMap { store.pages[$0] }.first
        let place = PagePlace(pageId: file.pageIds.first ?? "", view: .files(kind: kind?.rawValue), fileId: file.id)
        return Button { navigator.open(.page(place)) } label: {
            Hovering { isHovered in
                FileTile(
                    file: file, name: page?.isLocked == true ? words("lock.file") : file.info.name,
                    description: page.map(words.name(of:)) ?? file.info.sizeBytes.map(FileSize.format) ?? ""
                )
                .background(file.id == selectedId ? .ink.faded(0.08) : isHovered ? .muted.faded(0.6) : Tone.clear)
                .background(.card)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) { Hairline(isVertical: true) }
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityAddTraits(file.id == selectedId ? .isSelected : [])
        .actionMenu {
            [
                MenuAction("download", words("fileDownload"), .download) { fileCommands.download(file.id, file.info.name) },
                MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameFile(file) },
                MenuAction("remove", words("fileRemoveEverywhere"), .trash2, isDestructive: true) { navigator.dialog = .removeFile(file) },
            ]
        }
    }
}

/// The picture of a file, or the sign of its kind, over its name.
private struct FileTile: View {
    let file: MemoFile
    let name: String
    let description: String

    private var icon: IconName {
        switch file.info.kind {
        case .image: .image
        case .video: .video
        case .audio: .mic
        case .pdf: .fileText
        case .scan: .scanText
        case .drawing: .pencil
        case .file: .file
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image = file.thumbnail.flatMap(PictureAddress.read).flatMap(PlatformImage.init(data:)) {
                        Image(platform: image).resizable().scaledToFill()
                    } else {
                        Icon(icon, size: 20).foregroundStyle(.mutedInk)
                    }
                }
                .clipped()
                .background(.muted.faded(0.3))
            Hairline()
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name).text(.xxs, .medium).foregroundStyle(.ink).lineLimit(1)
                Text(verbatim: description).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A small picture that comes inside its address.
enum PictureAddress {
    static func read(_ address: String) -> Data? {
        guard address.hasPrefix("data:"), let comma = address.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(address[address.index(after: comma)...]))
    }
}
