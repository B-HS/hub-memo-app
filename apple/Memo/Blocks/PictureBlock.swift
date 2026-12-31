import AVKit
import MemoKit
import SwiftUI

/// Shares of the width of the text that a picture has.
nonisolated enum PictureSize {
    static let shares = [0.25, 0.5, 0.75, 1]
    static let minShare = 0.1
    private static let maxHeight = 560.0

    static func share(_ value: JSON) -> Double? { value.number.flatMap { $0 > 0 ? min($0, 1) : nil } }

    /// How large the frame of a picture is before that has arrived. Without a chosen width no picture grows beyond its own size.
    static func frame(share: Double?, width: Int?, height: Int?, in room: Double) -> CGSize {
        guard let width, let height, width > 0, height > 0 else {
            let shown = room * (share ?? 1)
            return CGSize(width: shown, height: shown * 3 / 4)
        }
        let ratio = Double(height) / Double(width)
        let own = min(Double(width), maxHeight / ratio).rounded()
        let shown = min(share.map { room * $0 } ?? own, room)
        return CGSize(width: shown, height: shown * ratio)
    }

    /// The share that a picture gets when its edge is dragged to `x`.
    static func dragged(to x: Double, in room: Double, _ align: PictureAlign) -> Double {
        let width =
            switch align {
            case .left: x
            case .center: 2 * abs(x - room / 2)
            case .right: room - x
            }
        let share = min(max(width / max(room, 1), minShare), 1)
        return share >= 0.98 ? 1 : (share * 100).rounded() / 100
    }
}

nonisolated enum PictureAlign: String, CaseIterable {
    case left, center, right

    var icon: IconName {
        switch self {
        case .left: .alignLeft
        case .center: .alignCenter
        case .right: .alignRight
        }
    }

    var frame: Alignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }

    var column: HorizontalAlignment {
        switch self {
        case .left: .leading
        case .center: .center
        case .right: .trailing
        }
    }
}

/// A picture or a film in the text. Its width can be dragged, and a press shows it large.
struct PictureBlock: View {
    enum Kind: String { case image, video, drawing }

    let model: BlockModel
    let kind: Kind
    /// Opens a drawing to go on with it.
    var onDraw: (() -> Void)?
    @State private var dragged: Double?
    @State private var isViewing = false
    @State private var editing: PictureEditing?
    @FileCommands private var actions
    @Environment(MemoStore.self) private var store
    @Environment(\.slotWidth) private var room
    @Environment(\.shellWidth) private var shellWidth
    @Environment(\.words) private var words

    var body: some View {
        if let fileId = model.attributes["fileId"].string {
            WithFile(fileId) { file in figure(fileId, file) }.id(fileId)
        }
    }

    private var align: PictureAlign { model.attributes["align"].string.flatMap(PictureAlign.init) ?? .left }
    private var share: Double? { dragged ?? (kind == .drawing ? nil : PictureSize.share(model.attributes["width"])) }
    private var caption: String { model.attributes["caption"].string ?? "" }

    private func name(_ file: OpenFile) -> String {
        [caption, file.info?.name ?? ""].first { !$0.isEmpty } ?? words("blockCard.\(kind.rawValue)")
    }

    private func figure(_ fileId: String, _ file: OpenFile) -> some View {
        let width = file.info?.width ?? model.attributes["width"].number.flatMap { $0 > 1 ? Int($0) : nil }
        let height = file.info?.height ?? model.attributes["height"].number.map { Int($0) }
        let size = PictureSize.frame(share: share, width: width, height: height, in: room)
        return VStack(alignment: align.column, spacing: 4) {
            Hovering { isHovered in
                picture(file, size)
                    .frame(width: size.width, height: file.isShown ? size.height : max(size.height, 96))
                    .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                    .overlay(alignment: .topTrailing) {
                        let menu = menu(fileId, file)
                        if !menu.isEmpty { FileMenu(words("fileMenu", ["name": .text(name(file))]), look: .outline, actions: menu, isVisible: isHovered || Platform.isTouched).padding(8) }
                    }
                    .overlay(alignment: align == .right ? .leading : .trailing) {
                        if model.isEditable, kind != .drawing, file.isShown, shellWidth != .phone { edge(file, isHovered) }
                    }
            }
            FileNote(file: file)
            CaptionField(model: model, isOffered: kind != .drawing)
        }
        .frame(maxWidth: .infinity, alignment: align.frame)
        .coordinateSpace(.named("figure"))
        .padding(.vertical, 2)
        .dialog(isPresented: $isViewing) { if let url = file.url { PictureViewer(url: url, name: name(file)) } }
        .dialog(item: $editing) { way in
            PictureEditor(way: way, fileId: fileId, name: file.info?.name ?? name(file), editor: model.editor) { model.set(["fileId": .string($0)]) }
        }
    }

    @ViewBuilder private func picture(_ file: OpenFile, _ size: CGSize) -> some View {
        if let url = file.url {
            if kind == .video {
                FilmView(url: url, label: name(file)) { Task { await store.files.reload(file) } }
            } else {
                Button { if kind == .drawing, model.isEditable, let onDraw { onDraw() } else { isViewing = true } } label: {
                    StoredPicture(url: url, isInk: kind == .drawing && (model.attributes["width"].number ?? 0) <= Drawing.paperWidth) {
                        Task { await store.files.reload(file) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(words("fileViewNamed", ["name": .text(name(file))]))
            }
        } else {
            ZStack {
                Rectangle().fill(.muted.faded(0.3))
                Icon(kind == .video ? .video : .image, size: 20).foregroundStyle(.mutedInk)
            }
        }
    }

    private func edge(_ file: OpenFile, _ isHovered: Bool) -> some View {
        Rectangle().fill(.signal).frame(width: 2).opacity(isHovered || dragged != nil ? 1 : 0)
            .frame(width: 12).frame(maxHeight: .infinity).contentShape(.rect)
            .resizePointer()
            .offset(x: align == .right ? -6 : 6)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("figure"))
                    .onChanged { dragged = PictureSize.dragged(to: $0.location.x, in: room, align) }
                    .onEnded {
                        model.set(["width": .number(PictureSize.dragged(to: $0.location.x, in: room, align))])
                        dragged = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(words("pictureResize", ["name": .text(name(file))]))
            .accessibilityValue("\(Int(((share ?? 1) * 100).rounded()))%")
            .accessibilityAdjustableAction { direction in
                let next = (share ?? 1) + (direction == .increment ? 0.05 : -0.05)
                model.set(["width": .number(min(max(next, PictureSize.shares[0]), 1))])
            }
    }

    private func menu(_ fileId: String, _ file: OpenFile) -> [MenuAction] {
        let isEditable = model.isEditable
        var actions: [MenuAction] = []
        if kind != .video, file.isShown { actions.append(MenuAction("view", words("fileView"), .maximize2) { isViewing = true }) }
        if isEditable, let onDraw { actions.append(MenuAction("draw", words("drawingContinue"), .pencilLine, action: onDraw)) }
        if isEditable, kind == .image, file.isShown {
            actions.append(MenuAction("crop", words("pictureCrop"), .crop) { editing = .crop })
            actions.append(MenuAction("mark", words("pictureDraw"), .pencilLine) { editing = .draw })
        }
        if isEditable, kind != .drawing {
            actions.append(MenuAction("caption", words("fileCaptionWrite"), .captions) { model.isCaptionOpen = true })
            for share in PictureSize.shares {
                actions.append(
                    MenuAction("width\(share)", words("pictureWidth", ["percent": .count(Int(share * 100))]), .scaling) {
                        model.set(["width": .number(share)])
                    })
            }
            if let editor = model.editor, editor.pictureKeys.count > 1 {
                let share = share ?? 1
                actions.append(
                    MenuAction("widthAll", words("pictureWidthAll", ["percent": .count(Int((share * 100).rounded()))]), .images) {
                        editor.resizePictures(share)
                    })
            }
            for align in PictureAlign.allCases {
                actions.append(MenuAction(align.rawValue, words("pictureAlign.\(align.rawValue)"), align.icon) { model.set(["align": .string(align.rawValue)]) })
            }
        }
        if file.isShown {
            actions.append(MenuAction("download", words("fileDownload"), .download) { self.actions.download(fileId, file.info?.name ?? name(file)) })
        }
        if isEditable { actions.append(MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.remove() }) }
        return actions
    }
}

extension BodyEditor {
    /// The pictures and films of this text.
    var pictureKeys: [String] { text.lines.filter { ["image", "video"].contains($0.kind) }.map(\.key) }

    /// Gives every picture and film the same width, in one step that can be undone.
    func resizePictures(_ share: Double) { step { for key in pictureKeys { setAttributes(key, ["width": .number(share)]) } } }
}

/// Has a file as long as the view is there.
struct WithFile<Content: View>: View {
    let id: String
    @ViewBuilder let content: (OpenFile) -> Content
    @State private var file: OpenFile?
    @Environment(MemoStore.self) private var store

    init(_ id: String, @ViewBuilder content: @escaping (OpenFile) -> Content) {
        self.id = id
        self.content = content
    }

    var body: some View {
        if let file { content(file) } else { Color.clear.frame(height: 32).onAppear { file = store.files.open(id) } }
    }
}

/// The menu of a file at its corner or its end.
struct FileMenu: View {
    let label: String
    var look = ButtonLook.ghost
    let actions: [MenuAction]
    var isVisible = true

    init(_ label: String, look: ButtonLook = .ghost, actions: [MenuAction], isVisible: Bool = true) {
        self.label = label
        self.look = look
        self.actions = actions
        self.isVisible = isVisible
    }

    var body: some View {
        BoxMenu {
            MenuRows(actions: actions)
        } label: { isOpen in
            Hovering { isHovered in
                Icon(.ellipsis, size: 14).foregroundStyle(.ink).frame(width: 28, height: 28)
                    .background(isHovered || isOpen ? Tone.muted : look == .outline ? .paper : .clear)
                    .overlay { if look == .outline { Rectangle().strokeBorder(.field) } }
                    .contentShape(.rect)
            }
            .opacity(isVisible || isOpen ? 1 : 0)
        }
        .accessibilityLabel(label)
    }
}

/// A picture that lies on this device or at the hub.
struct StoredPicture: View {
    let url: URL
    /// Of a drawing that is nothing but ink, which turns light in the dark.
    var isInk = false
    var maxPixels = 2400
    var onFailure: () -> Void = {}
    @State private var picture: CGImage?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if let picture {
                Image(decorative: picture, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .modifier(InkInvert(isOn: isInk && scheme == .dark))
            }
        }
        .task(id: url) {
            let found = await MediaReader.picture(url, maxPixels: maxPixels)
            if let found { picture = found } else if !Task.isCancelled, !url.isFileURL { onFailure() }
        }
    }
}

/// A film with the controls of the system.
struct FilmView: View {
    let url: URL
    let label: String
    let onFailure: () -> Void
    @State private var player: AVPlayer?
    @Environment(MemoSession.self) private var session

    var body: some View {
        VideoPlayer(player: player)
            .accessibilityLabel(label)
            .onAppear { if player == nil { player = AVPlayer(playerItem: AVPlayerItem(asset: session.hub.asset(url))) } }
            .onDisappear { player?.pause() }
            .task(id: ObjectIdentifier(player ?? AVPlayer())) {
                guard let item = player?.currentItem else { return }
                for await status in item.publisher(for: \.status).values where status == .failed { onFailure() }
            }
    }
}

extension HubClient {
    /// What plays an address. The hub hands out large files itself and wants to know who asks.
    func asset(_ url: URL) -> AVURLAsset {
        guard !url.isFileURL, url.host() == base.host() else { return AVURLAsset(url: url) }
        return AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: session.configuration.httpCookieStorage?.cookies(for: url) ?? []])
    }
}

/// The line below a picture.
private struct CaptionField: View {
    let model: BlockModel
    /// A drawing has none.
    let isOffered: Bool
    @State private var text = ""
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        let caption = model.attributes["caption"].string ?? ""
        if model.isCaptionOpen, model.isEditable, isOffered {
            TextField("", text: $text, prompt: Text(verbatim: words("fileCaption")).foregroundStyle(.mutedInk)).textFieldStyle(.plain)
                .text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
                .focused($isFocused)
                .accessibilityLabel(words("fileCaption"))
                .onAppear {
                    text = caption
                    isFocused = true
                }
                .onSubmit {
                    keep(caption)
                    model.leave()
                }
                .onChange(of: isFocused) { _, isFocused in if !isFocused { keep(caption) } }
        } else if !caption.isEmpty {
            if model.isEditable, isOffered {
                Button { model.isCaptionOpen = true } label: { line(caption) }.buttonStyle(.plain)
                    .accessibilityLabel(words("fileCaptionNamed", ["caption": .text(caption)]))
            } else {
                line(caption)
            }
        }
    }

    private func line(_ caption: String) -> some View { Text(verbatim: caption).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk) }

    private func keep(_ caption: String) {
        guard model.isCaptionOpen else { return }
        model.isCaptionOpen = false
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if next != caption { model.set(["caption": next.isEmpty ? .null : .string(next)]) }
    }
}

/// A picture over the whole window. Two fingers or a double press make it larger.
struct PictureViewer: View {
    let url: URL
    let name: String
    @State private var scale = 1.0
    @State private var place = CGSize.zero
    @GestureState private var pinch = 1.0
    @GestureState private var drag = CGSize.zero
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private static let maxScale = 8.0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(verbatim: name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).padding(.horizontal, 16)
                Spacer(minLength: 0)
                IconButton(words("close"), .x, action: dismiss)
            }
            .frame(height: 40)
            Hairline()
            StoredPicture(url: url, maxPixels: 4800)
                .scaleEffect(scale * pinch)
                .offset(x: place.width + drag.width, y: place.height + drag.height)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
                .gesture(
                    MagnifyGesture().updating($pinch) { value, pinch, _ in pinch = value.magnification }
                        .onEnded { zoom(scale * $0.magnification) }
                        .simultaneously(
                            with: DragGesture().updating($drag) { value, drag, _ in if scale > 1 { drag = value.translation } }
                                .onEnded { if scale > 1 { place = CGSize(width: place.width + $0.translation.width, height: place.height + $0.translation.height) } })
                )
                .onTapGesture(count: 2) { withAnimation(.easeOut(duration: 0.15)) { zoom(scale > 1 ? 1 : 2.5) } }
                .clipped()
                .accessibilityElement()
                .accessibilityLabel(name)
                .accessibilityAddTraits(.isImage)
        }
        .background(.paper)
        .overlay { Rectangle().strokeBorder(.border) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func zoom(_ next: Double) {
        scale = min(max(next, 1), Self.maxScale)
        if scale == 1 { place = .zero }
    }
}
