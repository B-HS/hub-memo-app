import MemoKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Asks for what goes into the text: an address, an article or another memo.
struct InsertHost: View {
    let editor: BodyEditor
    let page: MemoPage
    @State private var open: InsertKind?
    @State private var moved: [String]?
    @State private var isPicking = false
    @State private var types: [UTType] = [.item]
    @State private var target: BodyEditor?
    #if os(iOS)
        @State private var isPickingMedia = false
        @State private var media: [PhotosPickerItem] = []
        @State private var isChoosingSource = false
        @State private var isTakingPhoto = false
        @State private var isScanning = false
        @AppStorage(DeviceKey.keepsPhotos) private var keepsPhotos = false
    #endif
    @FileCommands private var files
    @RecordTools private var records
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    private static let maxMoved = 100

    var body: some View {
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: editor.insertRequest) { _, kind in
                guard let kind else { return }
                editor.insertRequest = nil
                switch kind {
                case .childPage: insertChild()
                case .image:
                    #if os(macOS)
                        pick([.image, .movie])
                    #else
                        if CameraPicker.isThere { isChoosingSource = true } else { isPickingMedia = true }
                    #endif
                case .file: pick([.item])
                case .scan:
                    #if os(iOS)
                        if DocumentScanner.isThere { return isScanning = true }
                    #endif
                    open = .scan
                case .recording, .meeting:
                    let target = editor.active
                    Task { await records.insert(into: target, isMeeting: kind == .meeting) }
                default: open = kind
                }
            }
            .fileImporter(isPresented: $isPicking, allowedContentTypes: types, allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result, let target else { return }
                Task { await files.insert(urls, into: target) }
            }
            #if os(iOS)
                .photosPicker(isPresented: $isPickingMedia, selection: $media, matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
                .onChange(of: media) { _, items in
                    guard !items.isEmpty else { return }
                    let target = editor.active
                    media = []
                    Task { await files.insert(await PickedMedia.load(items), into: target) }
                }
                .confirmationDialog(words("blockName.image"), isPresented: $isChoosingSource) {
                    Button(words("app.camera.library")) { isPickingMedia = true }
                    Button(words("app.camera.take")) { isTakingPhoto = true }
                }
                .fullScreenCover(isPresented: $isTakingPhoto) {
                    CameraPicker(keepsCopy: keepsPhotos) { url in
                        isTakingPhoto = false
                        let target = editor.active
                        if let url { Task { await files.insert([url], into: target) } }
                    }
                    .ignoresSafeArea()
                }
                .fullScreenCover(isPresented: $isScanning) {
                    DocumentScanner { content in
                        isScanning = false
                        guard let content else { return }
                        Task { do { try await keepScan(content) } catch { toasts.fail(words("scanFailed")) } }
                    }
                    .ignoresSafeArea()
                }
            #endif
            .task { await Sample.act(on: editor) }
            .onAppear { editor.takeFiles = { target, pasted in Task { await files.insert(await pasted.read(), into: target) } } }
            .onChange(of: editor.moveRequest) { _, names in
                guard let names else { return }
                editor.moveRequest = nil
                if names.count > Self.maxMoved {
                    toasts.show(Toast(text: words("moveBlocks.tooMany", ["count": .count(Self.maxMoved)]), kind: .error))
                } else if !names.isEmpty {
                    moved = names
                }
            }
            .dialog(item: $open) { kind in
                switch kind {
                case .ai: AIWritingDialog(editor: editor.active, page: page, writer: store.markdownWriter(words))
                case .bookmark: AddressDialog { insert($0) }
                case .articleQuote: ArticlePicker { insert($0) }
                case .drawing:
                    DrawingDialog(nil) { drawing, pictures in
                        let target = editor.active
                        target.insertBlocks([["type": "drawing", "attrs": .object(try await files.keep(drawing, pictures, for: target))]])
                    }
                case .scan: ScanDialog { try await keepScan($0) }
                case .database: EmbedDialog(pageId: page.id) { editor.insertBlocks([$0]) }
                case .button: AutomationDialog(automation: nil, pageId: page.id, source: nil, sources: store.sources) { editor.active.insertButton($0) }.withPeople(of: page)
                case .childPage, .image, .file, .recording, .meeting: EmptyView()
                }
            }
            .dialog(item: $moved) { names in
                MemoPicker(
                    title: words("moveBlocks.title"), description: words("moveBlocks.description", ["count": .count(names.count)]), ownId: page.id
                ) { move(names, to: $0) }
            }
    }

    private func pick(_ types: [UTType]) {
        (self.types, target) = (types, editor.active)
        isPicking = true
    }

    private func keepScan(_ content: Data) async throws {
        let target = editor.active
        let name = "\(words("scan")) \(Day.today).pdf"
        let id = try await files.keep(content, name: name, type: .pdf, kind: .scan, for: target)
        target.insertBlocks([["type": "file", "attrs": ["fileId": .string(id), "name": .string(name), "view": "preview"]]])
    }

    private func insert(_ bookmark: JSON) { editor.active.insertBlocks([["type": "bookmark", "attrs": bookmark]]) }

    /// Opens the new memo, whose name is empty as long as nobody has written one.
    private func insertChild() {
        let id = commands.createMemo(in: page.id)
        editor.insertBlocks([["type": "childPage", "attrs": ["pageId": .string(id)]]])
        navigator.open(.page(id, in: .all))
    }

    /// Only the hub can change two texts at once, so what this device has written goes there first.
    private func move(_ names: [String], to target: MemoPage) {
        Task {
            do {
                try await store.sendEverything()
                try await session.hub.moveBlocks(names, of: page.id, to: target.id)
                await store.sync()
                toasts.show(
                    Toast(text: words("moveBlocks.done", ["name": .text(words.name(of: target))]), actionLabel: words("moveBlocks.show")) {
                        navigator.open(.page(PagePlace(pageId: target.id, blockId: names.first)))
                    })
            } catch {
                toasts.show(Toast(text: words("moveBlocks.failed"), kind: .error))
            }
        }
    }
}

/// Asks for the address of a page to keep.
private struct AddressDialog: View {
    let onInsert: (JSON) -> Void
    @State private var address = ""
    @State private var isInvalid = false
    @State private var isBusy = false
    @FocusState private var isFocused: Bool
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        DialogFrame(words("blockName.bookmark"), description: words("bookmarkDescription")) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: words("linkAddress")).text(.xs, .medium).foregroundStyle(.ink)
                TextBox(label: words("linkAddress"), text: $address, placeholder: "https://", hasError: isInvalid, onSubmit: submit).focused($isFocused)
                if isInvalid { Text(verbatim: words("linkInvalid")).text(.xxs, lineHeight: 15).foregroundStyle(.destructive) }
            }
            .padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("linkApply"), isBusy: isBusy, action: submit).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear { isFocused = true }
        .onChange(of: address) { isInvalid = false }
    }

    private func submit() {
        guard !isBusy else { return }
        guard let url = BodyLink.read(address), url.hasPrefix("http"), MemoRoute(address: url) == nil else { return isInvalid = true }
        isBusy = true
        Task {
            let bookmark = await session.hub.readBookmark(url)
            dismiss()
            onInsert(bookmark)
        }
    }
}

/// One of a list of things that are found by their names.
struct PickedRow: View {
    let title: String
    let detail: String
    let icon: IconName
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Hovering { isHovered in
                HStack(spacing: 10) {
                    Icon(icon, size: 14).foregroundStyle(.mutedInk)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: title).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                        if !detail.isEmpty { Text(verbatim: detail).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(minHeight: 48)
                .background(isHovered ? .muted.faded(0.4) : Tone.clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
    }
}

/// The field over a list in a dialog, by which it is searched.
struct PickerSearch: View {
    let label: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon(.search, size: 14).foregroundStyle(.mutedInk)
                TextField("", text: $text, prompt: Text(verbatim: label).foregroundStyle(.mutedInk)).textFieldStyle(.plain).text(.xs)
                    .foregroundStyle(.ink).focused($isFocused).accessibilityLabel(label)
            }
            .padding(.horizontal, 16)
            .frame(height: 43)
            Hairline()
        }
        .onAppear { isFocused = true }
    }
}

/// Finds another memo by its name.
struct MemoPicker: View {
    private static let limit = 50

    let title: String
    let description: String
    let ownId: String
    /// Whether memos that the user cannot change are there too.
    var takesAny = false
    let onPick: (MemoPage) -> Void
    @State private var text = ""
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        let found = store.pages.called(text, limit: Self.limit, except: ownId) { words.name(of: $0) }.filter { takesAny || $0.isEditable }
        DialogFrame(title, description: description) {
            PickerSearch(label: words("search"), text: $text)
            ThinScroll {
                LazyVStack(spacing: 0) {
                    ForEach(found) { page in
                        PickedRow(title: words.name(of: page), detail: store.pages.place(of: page).map(words.name(of:)) ?? "", icon: .fileText) {
                            dismiss()
                            onPick(page)
                        }
                        Hairline()
                    }
                    if found.isEmpty { Text(verbatim: words("searchNothing")).text(.xs).foregroundStyle(.mutedInk).padding(.vertical, 24) }
                }
            }
            .frame(height: 320)
        }
    }
}
