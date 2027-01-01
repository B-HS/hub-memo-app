import AVFoundation
import MemoKit
import PDFKit
import SwiftUI

/// A file in the text. A PDF opens right here, and any other file is saved.
struct FileBlock: View {
    let model: BlockModel
    @State private var isRenaming = false
    @State private var isEditing = false
    @State private var viewed: URL?
    @FileCommands private var actions
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    private static let preview = "preview"

    var body: some View {
        if let fileId = model.attributes["fileId"].string {
            WithFile(fileId) { file in
                card(fileId, file).onChange(of: file.status, initial: true) { session.letters.read(file, of: model.editor.flatMap { store.pages[$0.body.pageId] }) }
            }
            .id(fileId)
        }
    }

    private func name(_ file: OpenFile) -> String {
        [model.attributes["name"].string ?? "", file.info?.name ?? ""].first { !$0.isEmpty } ?? words("blockCard.file")
    }

    private func card(_ fileId: String, _ file: OpenFile) -> some View {
        let isPDF = file.info?.isPDF == true
        let isOpen = isPDF && model.attributes["view"].string == Self.preview && file.isShown
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Button { if isPDF { view(fileId) } else { actions.download(fileId, name(file)) } } label: {
                    Hovering { isHovered in
                        HStack(spacing: 8) {
                            Icon(.paperclip, size: 14).foregroundStyle(.mutedInk)
                            Text(verbatim: name(file)).text(.xs, lineHeight: 20).foregroundStyle(.ink).multilineTextAlignment(.leading)
                            if let size = file.info?.sizeBytes {
                                Text(verbatim: FileSize.format(size)).text(.xxs, .regular, .mono, lineHeight: 20).foregroundStyle(.mutedInk).fixedSize()
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(isHovered && file.isShown ? Tone.muted.faded(0.6) : .clear)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .disabled(!file.isShown)
                let menu = menu(fileId, file, isPDF, isOpen)
                if !menu.isEmpty { FileMenu(words("fileMenu", ["name": .text(name(file))]), actions: menu) }
            }
            .background(.card)
            .overlay { Rectangle().strokeBorder(.border) }
            if isOpen { PDFPages(fileId: fileId, name: name(file)) }
            FileNote(file: file)
        }
        .padding(.vertical, 2)
        .dialog(isPresented: $isRenaming) {
            PromptDialog(title: words("rename"), label: words("fileName"), text: name(file), confirmLabel: words("renameSubmit"), maxLength: 255) { next in
                model.set(["name": .string(next)])
                if file.status == .ready { actions.rename(fileId, next) }
            }
        }
        .dialog(item: $viewed) { url in PDFViewer(url: url, name: name(file)) }
        .dialog(isPresented: $isEditing) {
            PDFEditor(fileId: fileId, name: file.info?.name ?? name(file), kind: file.info?.kind ?? .pdf, editor: model.editor) {
                model.set(["fileId": .string($0)])
            }
        }
    }

    private func view(_ fileId: String) {
        Task { do { viewed = try await actions.store.files.readContent(fileId) } catch { actions.toasts.fail(words("pdfFailed")) } }
    }

    private func menu(_ fileId: String, _ file: OpenFile, _ isPDF: Bool, _ isOpen: Bool) -> [MenuAction] {
        var menu: [MenuAction] = []
        if isPDF, model.isEditable {
            menu.append(
                MenuAction("view", words(isOpen ? "fileFold" : "fileUnfold"), isOpen ? .chevronsDownUp : .chevronsUpDown) {
                    model.set(["view": isOpen ? .null : .string(Self.preview)])
                })
            if file.isShown { menu.append(MenuAction("pages", words("pdfEdit"), .files) { isEditing = true }) }
        }
        if model.isEditable { menu.append(MenuAction("rename", words("rename"), .pencilLine) { isRenaming = true }) }
        if file.isShown { menu.append(MenuAction("download", words("fileDownload"), .download) { actions.download(fileId, name(file)) }) }
        if model.isEditable { menu.append(MenuAction("remove", words("remove"), .trash2, isDestructive: true) { model.remove() }) }
        return menu
    }
}

/// One page of a PDF. It is drawn once it comes onto the screen.
struct PDFPageView: View {
    let page: PDFPage
    let label: String
    @State private var picture: PlatformImage?

    private var size: CGSize {
        let box = page.bounds(for: .cropBox).size
        return page.rotation % 180 == 0 ? box : CGSize(width: box.height, height: box.width)
    }

    var body: some View {
        Color.white
            .aspectRatio(size.width / max(size.height, 1), contentMode: .fit)
            .overlay { if let picture { Image(platform: picture).resizable() } }
            .overlay { Rectangle().strokeBorder(.border) }
            .onGeometryChange(for: Double.self) { $0.size.width } action: { width in
                guard width > 0, picture == nil else { return }
                picture = page.thumbnail(of: CGSize(width: width * 2, height: width * 2 * size.height / max(size.width, 1)), for: .cropBox)
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(.isImage)
    }
}

/// All pages of a PDF, one below the other.
private struct PDFPages: View {
    let fileId: String
    let name: String
    @State private var document: PDFDocument?
    @State private var hasFailed = false
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        Group {
            if let document {
                VStack(spacing: 0) {
                    ThinScroll {
                        LazyVStack(spacing: 12) {
                            ForEach(0..<document.pageCount, id: \.self) { index in
                                if let page = document.page(at: index) { PDFPageView(page: page, label: words("pdfPage", ["page": .count(index + 1)])) }
                            }
                        }
                        .padding(12)
                    }
                    .frame(height: 640)
                    Hairline()
                    Text(verbatim: words("pdfPageCount", ["count": .count(document.pageCount)])).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk)
                        .padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).background(.card)
                }
            } else if hasFailed {
                Text(verbatim: words("pdfFailed")).text(.xs).foregroundStyle(.mutedInk).padding(.horizontal, 12).padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading).background(.card)
            } else {
                Color.clear.frame(height: 96).accessibilityLabel(words("fileLoading"))
            }
        }
        .background(.muted.faded(0.3))
        .overlay { Rectangle().strokeBorder(.border) }
        .task {
            document = (try? await store.files.readContent(fileId)).flatMap(PDFDocument.init(url:))
            hasFailed = document == nil
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// A PDF over the window, with the ways of the system to look through it, search it and choose its words.
struct PDFViewer: View {
    let url: URL
    let name: String
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text(verbatim: name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1).padding(.horizontal, 16)
                Spacer(minLength: 0)
                IconButton(words("close"), .x, action: dismiss)
            }
            .frame(height: 40)
            Hairline()
            SystemPDFView(url: url)
        }
        .background(Tone.background)
        .overlay { Rectangle().strokeBorder(.border) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(macOS)
    private struct SystemPDFView: NSViewRepresentable {
        let url: URL

        func makeNSView(context: Context) -> PDFView { makePDFView(url) }
        func updateNSView(_ view: PDFView, context: Context) {}
    }
#else
    private struct SystemPDFView: UIViewRepresentable {
        let url: URL

        func makeUIView(context: Context) -> PDFView { makePDFView(url) }
        func updateUIView(_ view: PDFView, context: Context) {}
    }
#endif

private func makePDFView(_ url: URL) -> PDFView {
    let view = PDFView()
    view.document = PDFDocument(url: url)
    view.autoScales = true
    view.backgroundColor = Tone.muted.platform
    return view
}
