import MemoKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The frame of a dialog that takes nearly the whole window, with its buttons below.
struct WorkFrame<Bar: View, Content: View, Footer: View>: View {
    @ViewBuilder let bar: () -> Bar
    @ViewBuilder let content: () -> Content
    @ViewBuilder let footer: () -> Footer

    @Environment(\.isPhoneSheet) private var isPhoneSheet

    var body: some View {
        VStack(spacing: 0) {
            bar()
            content().frame(maxWidth: .infinity, maxHeight: .infinity).background(.muted.faded(0.3)).clipped()
            Hairline()
            HStack(spacing: 8) { footer() }.padding(12).background(isPhoneSheet ? Tone.clear : .muted.faded(0.35))
        }
        .frame(idealHeight: isPhoneSheet ? PhoneSheetHeight.whole : nil)
        .frame(maxWidth: 1024, maxHeight: .infinity)
        .overlay { if !isPhoneSheet { Rectangle().strokeBorder(.border) } }
        .background { if !isPhoneSheet { Rectangle().fill(.popover).shadow(color: .black.opacity(0.24), radius: 16, y: 8) } }
    }
}

/// A row of a dialog with cells beside each other.
struct WorkBar<Leading: View, Trailing: View>: View {
    @ViewBuilder let leading: () -> Leading
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ScrollView(.horizontal) { HStack(spacing: 0, content: leading).frame(maxHeight: .infinity) }.scrollIndicators(.never)
                trailing()
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
        }
        .background(.muted.faded(0.3))
    }
}

/// Draws with a mouse, a finger or a pen, on paper or on a picture.
struct DrawingDialog: View {
    /// Returns whether the drawing is kept.
    let onSave: (Drawing, DrawingInk.Pictures) async throws -> Void
    @State private var pad: DrawingPad
    @State private var isSigning = false
    @State private var isSaving = false
    @State private var isAsking = false
    @State private var isPicking = false
    @FocusState private var isFocused: Bool
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(_ drawing: Drawing?, photo: CGImage? = nil, onSave: @escaping (Drawing, DrawingInk.Pictures) async throws -> Void) {
        self.onSave = onSave
        _pad = State(initialValue: DrawingPad(drawing, photo: photo))
    }

    var body: some View {
        WorkFrame {
            DrawingBar(pad: pad) {
                BarIconButton(words("drawingPicture"), .imagePlus) { isPicking = true }
                BarIconButton(words("drawingSignature"), .signature) { isSigning = true }
                BarIconButton(words("undoStep"), .undo2) { pad.undo() }.disabled(!pad.isChanged)
                BarIconButton(words("redoStep"), .redo2) { pad.redo() }.disabled(!pad.canRedo)
            }
        } content: {
            ThinScroll { DrawingPaper(label: words("drawingPaper"), pad: pad) }
        } footer: {
            if pad.photo == nil { BoxButton(words("drawingPaperMore"), look: .ghost, size: .sm) { pad.extend() } }
            Spacer(minLength: 0)
            BoxButton(words("cancel"), look: .outline, size: .sm) { if pad.isChanged { isAsking = true } else { dismiss() } }.disabled(isSaving)
            BoxButton(words(pad.photo == nil ? "drawingSave" : "pictureKeep"), size: .sm, isBusy: isSaving, action: save)
                .disabled(!pad.isChanged || pad.photo == nil && pad.items.isEmpty)
        }
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { isFocused = true }
        .onKeyPress(keys: ["z"]) { press in
            guard press.modifiers.contains(.command) else { return .ignored }
            if press.modifiers.contains(.shift) { pad.redo() } else { pad.undo() }
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward, .leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            guard pad.writing == nil, !pad.selection.isEmpty else { return .ignored }
            let steps: [KeyEquivalent: (Double, Double)] = [.leftArrow: (-4, 0), .rightArrow: (4, 0), .upArrow: (0, -4), .downArrow: (0, 4)]
            if let step = steps[press.key] { pad.changeChosen { $0.moved(step.0, step.1) } } else { pad.removeChosen() }
            return .handled
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.image]) { if case .success(let url) = $0 { insert(url) } }
        .dialog(isPresented: $isSigning) { SignatureDialog { insert($0) } }
        .dialog(isPresented: $isAsking) {
            ConfirmDialog(
                title: words("drawingDiscardTitle"), description: words("drawingDiscardDescription"), confirmLabel: words("bodyDiscard"),
                cancelLabel: words("drawingContinue"), isDestructive: true, onConfirm: dismiss)
        }
    }

    private func save() {
        pad.finishWriting()
        isSaving = true
        Task {
            do {
                try await onSave(pad.drawing, pad.pictures)
                dismiss()
            } catch {
                toasts.fail(words("drawingSaveFailed"))
            }
            isSaving = false
        }
    }

    private var middle: Place { Place(Drawing.paperWidth / 2, min(pad.height / 2, 350)) }

    /// A picture that is put into a drawing is part of its file, so it is made smaller.
    private func insert(_ url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let picture = DrawingInk.open(data, maxPixels: 1600) else { return toasts.fail(words("drawingPictureFailed")) }
        let type = DrawingInk.type(for: data)
        guard let content = DrawingInk.encode(picture, as: type, quality: 0.85) else { return toasts.fail(words("drawingPictureFailed")) }
        let address = "data:\(type.preferredMIMEType ?? "image/png");base64,\(content.base64EncodedString())"
        let width = min(Double(picture.width), Drawing.paperWidth / 2)
        let height = Double(picture.height) * width / Double(picture.width)
        pad.pictures[address] = picture
        pad.place([DrawingItem(.picture(data: address, at: Place(middle.x - width / 2, max(0, middle.y - height / 2)), width: width, height: height))])
    }

    private func insert(_ strokes: [DrawingStroke]) {
        let items = strokes.map { DrawingItem(.stroke($0)) }
        guard let box = items.box else { return }
        let scale = 280 / max(1, box.width)
        let group = UUID().uuidString.lowercased()
        pad.place(
            items.map {
                DrawingItem($0.scaled(scale, from: Place(box.left, box.top)).moved(middle.x - 140 - box.left, middle.y - box.top).content, group: group)
            })
    }
}

/// The ways to draw, and below them what belongs to the chosen one.
private struct DrawingBar<Buttons: View>: View {
    @Bindable var pad: DrawingPad
    @ViewBuilder let buttons: () -> Buttons
    @Environment(\.words) private var words

    private static var modeIcons: [DrawingTool.Mode: IconName] {
        [.select: .lasso, .pen: .pencil, .eraser: .eraser, .shape: .shapes, .text: .type, .space: .moveVertical]
    }
    private static var penIcons: [DrawingPen: IconName] {
        [.pen: .pen, .fountain: .feather, .monoline: .penLine, .pencil: .pencil, .crayon: .paintbrush, .marker: .highlighter]
    }
    private static var shapeIcons: [DrawingShape: IconName] { [.line: .minus, .arrow: .moveUpRight, .rectangle: .square, .ellipse: .circle] }

    var body: some View {
        VStack(spacing: 0) {
            WorkBar {
                // A picture has no lines between which there could be more space.
                Segments(
                    label: words("drawingTool"),
                    options: DrawingTool.Mode.allCases.filter { pad.photo == nil || $0 != .space }.map {
                        ($0, .icon(Self.modeIcons[$0] ?? .pencil, words("drawingTools.\($0.rawValue)")))
                    }, value: pad.tool.mode, isFlush: true
                ) { pad.tool.mode = $0 }
            } trailing: {
                buttons()
            }
            WorkBar {
                kinds
                if [.pen, .shape, .text].contains(pad.tool.mode) {
                    Segments(
                        label: words("drawingSize"),
                        options: Drawing.sizes.map { ($0, .thickness($0, words("drawingSizeOption", ["size": .count(Int($0))]))) }, value: pad.tool.size,
                        isFlush: true
                    ) { pad.tool.size = $0 }
                    colors(pad.tool.color) { pad.tool.color = $0 }
                }
                if pad.tool.mode == .space { note(words("drawingSpaceHint")) }
                if pad.tool.mode == .select {
                    if pad.chosen.isEmpty { note(words("drawingSelectHint")) } else {
                        note(words("drawingChosen", ["count": .count(pad.chosen.count)]))
                        colors(nil) { color in pad.changeChosen { $0.colored(color) } }
                    }
                }
            } trailing: {
                if pad.tool.mode == .select, !pad.chosen.isEmpty {
                    BarIconButton(words(pad.isGroup ? "drawingUngroup" : "drawingGroup"), pad.isGroup ? .ungroup : .group) { pad.groupChosen() }
                        .disabled(pad.chosen.count < 2)
                    BarIconButton(words("drawingDuplicate"), .copy) { pad.duplicateChosen() }
                    BarIconButton(words("drawingRemove"), .trash2) { pad.removeChosen() }
                }
            }
        }
    }

    @ViewBuilder private var kinds: some View {
        switch pad.tool.mode {
        case .pen:
            Segments(
                label: words("drawingPen"), options: DrawingPen.allCases.map { ($0, .icon(Self.penIcons[$0] ?? .pen, words("drawingPens.\($0.rawValue)"))) },
                value: pad.tool.pen, isFlush: true
            ) { pad.tool.pen = $0 }
        case .eraser:
            Segments(
                label: words("drawingEraser"), options: DrawingTool.Eraser.allCases.map { ($0, .text(words("drawingErasers.\($0.rawValue)"))) },
                value: pad.tool.eraser, isFlush: true
            ) { pad.tool.eraser = $0 }
        case .shape:
            Segments(
                label: words("drawingShape"),
                options: DrawingShape.allCases.map { ($0, .icon(Self.shapeIcons[$0] ?? .square, words("drawingShapes.\($0.rawValue)"))) },
                value: pad.tool.shape, isFlush: true
            ) { pad.tool.shape = $0 }
        default: EmptyView()
        }
    }

    private func colors(_ value: DrawingColor?, _ onPick: @escaping (DrawingColor) -> Void) -> some View {
        HStack(spacing: 8) {
            ForEach(DrawingColor.allCases, id: \.self) { color in
                Button { onPick(color) } label: { Rectangle().fill(Color(cgColor: color.cgColor)).modifier(InkSwatch(isInk: pad.isInk)).swatchFrame(isOn: color == value) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(words("drawingColors.\(color.rawValue)"))
                    .accessibilityAddTraits(color == value ? .isSelected : [])
            }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("drawingColor"))
    }

    private func note(_ text: String) -> some View { Text(verbatim: text).text(.xxs).foregroundStyle(.mutedInk).fixedSize().padding(.horizontal, 12) }
}

private struct InkSwatch: ViewModifier {
    let isInk: Bool
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View { content.modifier(InkInvert(isOn: isInk && scheme == .dark)) }
}

/// Offers the signatures that this device keeps, and takes a new one. They stay on this device and are never sent on their own.
private struct SignatureDialog: View {
    let onInsert: ([DrawingStroke]) -> Void
    @State private var pad = DrawingPad(tool: DrawingTool(mode: .pen, pen: .fountain, size: 6), height: 360)
    @State private var signatures: [[DrawingStroke]] = []
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var key: String { "memo:signatures:\(session.account.id)" }

    var body: some View {
        DialogFrame(words("drawingSignature"), description: words("drawingSignatureHint")) {
            VStack(spacing: 16) {
                if !signatures.isEmpty {
                    VStack(spacing: 0) { ForEach(signatures.indices, id: \.self) { row($0) } }.overlay { Rectangle().strokeBorder(.border) }
                }
                DrawingPaper(label: words("drawingSignaturePaper"), pad: pad, canWrite: false).overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
            }
            .padding(16)
        } footer: {
            BoxButton(words("drawingSignatureClear"), look: .outline, size: .sm) { pad.clear() }.disabled(pad.items.isEmpty)
            BoxButton(words("drawingSignatureKeep"), size: .sm) {
                let strokes = pad.items.compactMap(\.stroke)
                store(Array(([strokes] + signatures).prefix(5)))
                insert(strokes)
            }
            .disabled(pad.items.isEmpty)
        }
        .onAppear {
            signatures = (session.defaults.stringArray(forKey: key) ?? []).compactMap { Drawing($0)?.items.compactMap(\.stroke) }.filter { !$0.isEmpty }
        }
    }

    private func insert(_ strokes: [DrawingStroke]) {
        dismiss()
        onInsert(strokes)
    }

    private func store(_ next: [[DrawingStroke]]) {
        signatures = next
        session.defaults.set(next.map { Drawing(width: 1, height: 1, items: $0.map { DrawingItem(.stroke($0)) }).text }, forKey: key)
    }

    private func row(_ index: Int) -> some View {
        VStack(spacing: 0) {
            if index > 0 { Hairline() }
            HStack(spacing: 0) {
                Button { insert(signatures[index]) } label: {
                    Hovering { isHovered in
                        StrokePreview(strokes: signatures[index]).frame(height: 40).frame(maxWidth: .infinity).padding(.horizontal, 12).padding(.vertical, 8)
                            .background(isHovered ? Tone.muted.faded(0.6) : .clear).contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(words("drawingSignatureInsert", ["index": .count(index + 1)]))
                Hairline(isVertical: true)
                IconButton(words("drawingSignatureRemove", ["index": .count(index + 1)]), .trash2, size: .sm) {
                    var next = signatures
                    next.remove(at: index)
                    store(next)
                }
            }
        }
    }
}

/// A small picture of strokes, in the color of the text around it.
private struct StrokePreview: View {
    let strokes: [DrawingStroke]

    var body: some View {
        Canvas { context, size in
            guard let box = strokes.map({ DrawingItem(.stroke($0)) }).box, box.width > 0, box.height > 0 else { return }
            let scale = min(size.width / box.width, size.height / box.height)
            context.translateBy(x: (size.width - box.width * scale) / 2, y: (size.height - box.height * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.left, y: -box.top)
            for stroke in strokes {
                context.stroke(
                    Path { $0.addLines(stroke.points.map { CGPoint($0.place) }) }, with: .foreground,
                    style: StrokeStyle(lineWidth: stroke.size, lineCap: .round, lineJoin: .round))
            }
        }
        .foregroundStyle(.ink)
    }
}

/// A drawing in the text. Pressing it goes on with it, as long as its strokes are there.
struct DrawingBlock: View {
    let model: BlockModel
    @State private var drawing: Drawing?
    @FileCommands private var actions
    @Environment(\.words) private var words

    var body: some View {
        PictureBlock(model: model, kind: .drawing, onDraw: model.attributes["sourceFileId"].string.map { id in { open(id) } })
            .dialog(item: $drawing) { drawing in
                DrawingDialog(drawing) { drawing, pictures in model.set(try await actions.keep(drawing, pictures, for: model.editor)) }
            }
    }

    private func open(_ sourceId: String) {
        Task {
            do {
                let text = String(decoding: try Data(contentsOf: try await actions.store.files.readContent(sourceId)), as: UTF8.self)
                drawing = Drawing(text)
                if drawing == nil { actions.toasts.fail(words("drawingUnknown")) }
            } catch {
                actions.toasts.fail(words("drawingFailed"))
            }
        }
    }
}

extension FileActions {
    private func add(_ files: [NewFile], for editor: BodyEditor?) async throws -> [String] {
        guard let pageId = editor?.body.pageId else { return try await store.addFiles(files).map(\.id) }
        return try await store.addFiles(files, to: pageId, of: store.pages[pageId]?.isOwn == false ? pageId : nil).map(\.id)
    }

    /// Keeps a drawing as files, and returns the attributes of its block. Drawing on makes new ones, so that an earlier text still shows the earlier
    /// picture.
    func keep(_ drawing: Drawing, _ pictures: DrawingInk.Pictures, for editor: BodyEditor?) async throws -> [String: JSON] {
        guard let files = DrawingFiles(drawing, pictures, name: words("blockCard.drawing")) else { throw HubError.invalidResponse }
        let ids = try await add([files.picture, files.source], for: editor)
        return ["fileId": .string(ids[0]), "sourceFileId": .string(ids[1]), "width": .number(files.width), "height": .number(files.height)]
    }

    /// Keeps what was made of a file as a new one. The old one stays for the history of the memo.
    func keep(_ data: Data, name: String, type: UTType, kind: FileKind? = nil, for editor: BodyEditor?) async throws -> String {
        try await add([MediaReader.read(data, name: name, type: type, kind: kind)], for: editor)[0]
    }
}
