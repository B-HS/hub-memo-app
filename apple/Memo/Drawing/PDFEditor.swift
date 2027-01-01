import MemoKit
import PDFKit
import SwiftUI

/// What was drawn on a page lies on it as a stamp, as other programs leave theirs, so that it can be taken off again.
nonisolated final class MarksAnnotation: PDFAnnotation {
    static let noteName = "memo-marks"
    static let marksKey = PDFAnnotationKey(rawValue: "/MemoMarks")
    static let turnKey = PDFAnnotationKey(rawValue: "/MemoTurn")

    private let picture: CGImage?
    private let turn: Int

    init(_ marks: PageMarks, bounds: CGRect) {
        let isUpright = marks.turn % 180 == 0
        let width = 1800.0
        let height = width * (isUpright ? bounds.height / bounds.width : bounds.width / bounds.height)
        picture = DrawingInk.paper(marks.drawing.items, DrawingInk.open(marks.drawing.items), width: width, height: height, on: .none)
        turn = marks.turn
        super.init(bounds: bounds, forType: .stamp, withProperties: nil)
        setValue(Self.noteName, forAnnotationKey: .name)
        setValue(marks.drawing.text, forAnnotationKey: Self.marksKey)
        setValue(String(marks.turn), forAnnotationKey: Self.turnKey)
        shouldPrint = true
    }

    required init?(coder: NSCoder) { nil }

    /// The picture was made of the turned page, and lies on the page itself.
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let picture else { return }
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: Double(turn) * .pi / 180)
        let size = turn % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        context.draw(picture, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }
}

/// What was drawn on a page. `turn` is how the page stood then.
nonisolated struct PageMarks: Hashable {
    var drawing: Drawing
    var turn: Int
}

/// A page of a PDF while its pages are being put in order.
nonisolated struct PageDraft: Identifiable, Hashable {
    var id = UUID()
    /// Its place in the file, or nothing for a new empty page.
    var source: Int?
    var turn: Int
    /// Without a turn.
    var size: CGSize
    var marks: PageMarks?

    /// The page the way it stands.
    var shownSize: CGSize { turn % 180 == 0 ? size : CGSize(width: size.height, height: size.width) }
}

nonisolated enum PageOrder {
    /// Takes what this app has drawn off the pages. The content of the pages stays as it is.
    static func open(_ document: PDFDocument) -> [PageDraft] {
        (0..<document.pageCount).compactMap { index in
            guard let page = document.page(at: index) else { return nil }
            let note = page.annotations.first { $0.value(forAnnotationKey: .name) as? String == MarksAnnotation.noteName }
            var marks: PageMarks?
            if let note, let drawing = (note.value(forAnnotationKey: MarksAnnotation.marksKey) as? String).flatMap(Drawing.init) {
                let turn = (note.value(forAnnotationKey: MarksAnnotation.turnKey) as? String).flatMap(Int.init) ?? 0
                marks = PageMarks(drawing: drawing, turn: turn)
                page.removeAnnotation(note)
            }
            return PageDraft(source: index, turn: (page.rotation % 360 + 360) % 360, size: page.bounds(for: .cropBox).size, marks: marks)
        }
    }

    /// The pages in their new order, each as it stands and with what was drawn on it.
    static func write(_ document: PDFDocument, _ drafts: [PageDraft]) -> Data? {
        let next = PDFDocument()
        for draft in drafts {
            guard let page = page(of: draft, in: document) else { return nil }
            if let marks = draft.marks { page.addAnnotation(MarksAnnotation(marks, bounds: page.bounds(for: .cropBox))) }
            next.insert(page, at: next.pageCount)
        }
        next.documentAttributes = document.documentAttributes
        return next.dataRepresentation()
    }

    /// A copy of a page in the way it stands now, without what was drawn on it.
    static func page(of draft: PageDraft, in document: PDFDocument) -> PDFPage? {
        guard let source = draft.source else {
            let page = PDFPage()
            page.setBounds(CGRect(origin: .zero, size: draft.size), for: .mediaBox)
            page.rotation = draft.turn
            return page
        }
        let page = document.page(at: source)?.copy() as? PDFPage
        page?.rotation = draft.turn
        return page
    }
}

/// Moves, turns, adds and removes the pages of a PDF, and draws on them.
struct PDFEditor: View {
    private struct Drawn: Identifiable {
        let id: UUID
        let photo: CGImage
        let turn: Int
        let drawing: Drawing?
    }

    let fileId: String
    let name: String
    let kind: FileKind
    let editor: BodyEditor?
    let onChange: (String) -> Void
    @State private var document: PDFDocument?
    @State private var steps: [[PageDraft]] = [[]]
    @State private var index = 0
    @State private var drawn: Drawn?
    @State private var isSaving = false
    @State private var isAsking = false
    @FileCommands private var actions
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var drafts: [PageDraft] { steps[index] }

    var body: some View {
        WorkFrame {
            WorkBar {
                Text(verbatim: words("pdfEdit")).text(.sm, .semibold).foregroundStyle(.ink).padding(.horizontal, 16)
            } trailing: {
                Text(verbatim: words("pdfPageCount", ["count": .count(drafts.count)])).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side)
                BarIconButton(words("undoStep"), .undo2) { index -= 1 }.disabled(index == 0)
                BarIconButton(words("redoStep"), .redo2) { index += 1 }.disabled(index == steps.count - 1)
            }
        } content: {
            if document == nil {
                Spinner(size: 20).foregroundStyle(.mutedInk)
            } else {
                ThinScroll {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 176), spacing: 12)], spacing: 12) {
                        ForEach(Array(drafts.enumerated()), id: \.element.id) { place, draft in tile(draft, place) }
                    }
                    .padding(16)
                }
            }
        } footer: {
            Spacer(minLength: 0)
            BoxButton(words("cancel"), look: .outline, size: .sm) { if index > 0 { isAsking = true } else { dismiss() } }.disabled(isSaving)
            BoxButton(words("pictureKeep"), size: .sm, isBusy: isSaving, action: save).disabled(index == 0)
        }
        .task { await open() }
        .dialog(item: $drawn) { drawn in
            DrawingDialog(drawn.drawing, photo: drawn.photo) { drawing, _ in
                update(drawn.id) { $0.marks = drawing.items.isEmpty ? nil : PageMarks(drawing: drawing, turn: drawn.turn) }
            }
        }
        .dialog(isPresented: $isAsking) {
            ConfirmDialog(
                title: words("drawingDiscardTitle"), description: words("drawingDiscardDescription"), confirmLabel: words("bodyDiscard"),
                cancelLabel: words("drawingContinue"), isDestructive: true, onConfirm: dismiss)
        }
    }

    private func open() async {
        guard let url = try? await actions.store.files.readContent(fileId), let found = PDFDocument(url: url), !found.isLocked, found.pageCount > 0 else {
            actions.toasts.fail(words("pdfLocked"))
            return dismiss()
        }
        steps = [PageOrder.open(found)]
        document = found
    }

    private func change(_ next: [PageDraft]) {
        steps = Array(steps[...index]) + [next]
        index += 1
    }

    private func update(_ id: UUID, _ work: (inout PageDraft) -> Void) {
        var next = drafts
        guard let place = next.firstIndex(where: { $0.id == id }) else { return }
        work(&next[place])
        change(next)
    }

    /// What was drawn before is shown the way the page stood then, so that it fits.
    private func draw(on draft: PageDraft) {
        var shown = draft
        shown.turn = draft.marks?.turn ?? draft.turn
        guard let document, let page = PageOrder.page(of: shown, in: document) else { return }
        let size = shown.shownSize
        let picture = page.thumbnail(of: CGSize(width: 1800, height: 1800 * size.height / size.width), for: .cropBox)
        #if os(macOS)
            let photo = picture.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
            let photo = picture.cgImage
        #endif
        guard let photo else { return actions.toasts.fail(words("pdfFailed")) }
        drawn = Drawn(id: draft.id, photo: photo, turn: shown.turn, drawing: draft.marks?.drawing)
    }

    private func save() {
        guard let document else { return }
        isSaving = true
        Task {
            do {
                guard let data = PageOrder.write(document, drafts) else { throw HubError.invalidResponse }
                onChange(try await actions.keep(data, name: name, type: .pdf, kind: kind == .scan ? .scan : nil, for: editor))
                dismiss()
            } catch {
                actions.toasts.fail(words("drawingSaveFailed"))
            }
            isSaving = false
        }
    }

    private func tile(_ draft: PageDraft, _ place: Int) -> some View {
        let name = words("pdfPage", ["page": .count(place + 1)])
        return VStack(spacing: 0) {
            ZStack {
                if let document { DraftPageView(draft: draft, document: document, label: name).id(draft) }
            }
            .padding(12)
            .frame(height: 208)
            .frame(maxWidth: .infinity)
            .background(.muted.faded(0.3))
            Hairline()
            HStack(spacing: 0) {
                Icon(.gripVertical, size: 14).foregroundStyle(.mutedInk).frame(width: 28, height: 28).contentShape(.rect)
                    .draggable(draft.id.uuidString)
                    .accessibilityLabel(words("database.drag", ["name": .text(name)]))
                Text(verbatim: "\(place + 1)").text(.xxs, .regular, .mono).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                IconButton(words("pdfDraw", ["name": .text(name)]), .pencilLine, size: .xs) { draw(on: draft) }
                IconButton(words("pdfTurn", ["name": .text(name)]), .rotateCw, size: .xs) { update(draft.id) { $0.turn = ($0.turn + 90) % 360 } }
                IconButton(words("pdfInsert", ["name": .text(name)]), .filePlus, size: .xs) {
                    var next = drafts
                    next.insert(PageDraft(turn: draft.turn, size: draft.size), at: place + 1)
                    change(next)
                }
                IconButton(words("pdfRemove", ["name": .text(name)]), .trash2, size: .xs) { change(drafts.filter { $0.id != draft.id }) }
                    .disabled(drafts.count == 1)
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
        .dropDestination(for: String.self) { names, _ in
            guard let from = drafts.firstIndex(where: { $0.id.uuidString == names.first }), from != place else { return false }
            var next = drafts
            next.insert(next.remove(at: from), at: place)
            change(next)
            return true
        }
    }
}

private struct DraftPageView: View {
    let draft: PageDraft
    let document: PDFDocument
    let label: String

    var body: some View { if let page { PDFPageView(page: page, label: label) } }

    private var page: PDFPage? {
        let page = PageOrder.page(of: draft, in: document)
        if let page, let marks = draft.marks { page.addAnnotation(MarksAnnotation(marks, bounds: page.bounds(for: .cropBox))) }
        return page
    }
}
