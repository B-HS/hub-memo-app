import MemoKit
import PhotosUI
import SwiftUI

/// Takes photos of paper, lays the pages flat and puts them into one PDF.
struct ScanDialog: View {
    let onSave: (Data) async throws -> Void
    @State private var pages: [ScanPage] = []
    /// The page that is being put right.
    @State private var openId: UUID?
    @State private var filter = ScanPage.Filter.color
    @State private var isPicking = false
    @State private var isReading = false
    @State private var isSaving = false
    @State private var isAsking = false
    #if os(iOS)
        @State private var picked: [PhotosPickerItem] = []
    #endif
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var openIndex: Int? { pages.firstIndex { $0.id == openId } }

    var body: some View {
        WorkFrame {
            WorkBar {
                if let openIndex {
                    Segments(
                        label: words("scanFilter"), options: ScanPage.Filter.allCases.map { ($0, .text(words("scanFilters.\($0.rawValue)"))) }, value: pages[openIndex].filter,
                        isFlush: true
                    ) {
                        // The next pages get the same one.
                        filter = $0
                        pages[openIndex].filter = $0
                    }
                } else {
                    Text(verbatim: words("scan")).text(.sm, .semibold).foregroundStyle(.ink).padding(.horizontal, 16)
                }
            } trailing: {
                if let openIndex {
                    BarIconButton(words("pictureTurnRight"), .rotateCw) { pages[openIndex].quarters = (pages[openIndex].quarters + 1) % 4 }
                    BarIconButton(words("scanRemove"), .trash2) {
                        pages.remove(at: openIndex)
                        openId = pages.indices.contains(openIndex) ? pages[openIndex].id : pages.last?.id
                    }
                }
            }
        } content: {
            if let openIndex {
                ThinScroll {
                    let layout = width == .phone ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    layout {
                        ScanCorners(page: $pages[openIndex]).frame(maxWidth: .infinity)
                        ScanResult(page: pages[openIndex], side: 1000, label: words("scanResult")).frame(maxWidth: .infinity)
                    }
                    .padding(16)
                }
            } else if isReading {
                Spinner()
            } else {
                EmptyBox(words("scan"), description: words("scanDescription"), icon: .scanLine) { sources }
            }
        } footer: {
            if !pages.isEmpty {
                IconButton(words("scanPick"), .imagePlus, look: .outline) { isPicking = true }
                #if os(macOS)
                    PhoneScanButton(isWide: false, onScan: take)
                #endif
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                            Button { openId = page.id } label: {
                                ScanResult(page: page, side: 320, label: "").frame(height: 48).overlay { if page.id == openId { Rectangle().strokeBorder(.signal) } }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(words("scanOpen", ["page": .count(index + 1)]))
                            .accessibilityAddTraits(page.id == openId ? .isSelected : [])
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            Spacer(minLength: 0)
            BoxButton(words("cancel"), look: .outline, size: .sm) { if pages.isEmpty { dismiss() } else { isAsking = true } }.disabled(isSaving)
            BoxButton(words("scanSave", ["count": .count(pages.count)]), size: .sm, isBusy: isSaving, action: save).disabled(pages.isEmpty)
        }
        #if os(macOS)
            .fileImporter(isPresented: $isPicking, allowedContentTypes: [.image], allowsMultipleSelection: true) { if case .success(let urls) = $0 { read(urls) } }
        #else
            .photosPicker(isPresented: $isPicking, selection: $picked, matching: .images, preferredItemEncoding: .compatible)
            .onChange(of: picked) { _, items in
                guard !items.isEmpty else { return }
                picked = []
                Task {
                    isReading = pages.isEmpty
                    defer { isReading = false }
                    var photos: [CGImage] = []
                    for item in items {
                        if let data = try? await item.loadTransferable(type: Data.self), let photo = DrawingInk.open(data, maxPixels: ScanPage.maxSide) { photos.append(photo) }
                    }
                    await add(photos, of: items.count)
                }
            }
        #endif
        .dialog(isPresented: $isAsking) {
            ConfirmDialog(
                title: words("scanDiscardTitle"), description: words("scanDiscardDescription"), confirmLabel: words("bodyDiscard"), cancelLabel: words("scanContinue"),
                onConfirm: dismiss)
        }
        .task { if let photo = Sample.paper { await add([photo], of: 1) } }
    }

    private var sources: some View {
        HStack(spacing: 8) {
            BoxButton(words("scanPick"), icon: .imagePlus, size: .sm) { isPicking = true }
            #if os(macOS)
                PhoneScanButton(onScan: take)
            #endif
        }
    }

    private func read(_ urls: [URL]) {
        Task {
            isReading = pages.isEmpty
            defer { isReading = false }
            var photos: [CGImage] = []
            for url in urls {
                let isOpened = url.startAccessingSecurityScopedResource()
                defer { if isOpened { url.stopAccessingSecurityScopedResource() } }
                if let photo = await MediaReader.picture(url, maxPixels: ScanPage.maxSide) { photos.append(photo) }
            }
            await add(photos, of: urls.count)
        }
    }

    private func add(_ photos: [CGImage], of count: Int) async {
        if photos.count < count { toasts.fail(words("drawingPictureFailed")) }
        var added: [ScanPage] = []
        for photo in photos { added.append(await ScanPress.makePage(photo, filter)) }
        pages += added
        if let first = added.first { openId = first.id }
    }

    /// What the iPhone gives was laid flat there.
    private func take(_ content: Data) {
        guard pages.isEmpty else { return add(scanned: content) }
        keep { content }
    }

    /// Pages from the iPhone join those that are here.
    private func add(scanned content: Data) {
        guard let source = CGDataProvider(data: content as CFData), let document = CGPDFDocument(source) else { return toasts.fail(words("scanFailed")) }
        for number in 1...max(1, document.numberOfPages) {
            guard let page = document.page(at: number) else { continue }
            let box = page.getBoxRect(.mediaBox)
            let scale = Double(ScanPage.maxSide) / max(box.width, box.height)
            let photo = DrawingInk.render(width: box.width * scale, height: box.height * scale, isOpaque: true) { context in
                // The picture counts from the upper edge, and a PDF from the lower one.
                context.translateBy(x: 0, y: box.height * scale)
                context.scaleBy(x: scale, y: -scale)
                context.drawPDFPage(page)
            }
            guard let photo else { continue }
            pages.append(ScanPage(photo: photo, corners: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)], filter: .photo))
        }
    }

    private func save() { keep { [pages] in await ScanPress.makePDF(pages) } }

    private func keep(_ make: @escaping () async -> Data?) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                guard let content = await make() else { throw CocoaError(.fileReadCorruptFile) }
                try await onSave(content)
                dismiss()
            } catch {
                toasts.fail(words("scanFailed"))
            }
        }
    }
}

/// A page the way it will be in the file, but smaller.
private struct ScanResult: View {
    let page: ScanPage
    let side: Int
    let label: String
    @State private var result: CGImage?

    var body: some View {
        Group {
            if let result {
                Image(decorative: result, scale: 1).resizable().aspectRatio(contentMode: .fit).overlay { Rectangle().strokeBorder(.border) }
            } else {
                Rectangle().fill(.white).aspectRatio(0.7, contentMode: .fit).overlay { Rectangle().strokeBorder(.border) }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(label)
        .task(id: page) { result = await ScanPress.flatten(page, side: side) ?? result }
    }
}

/// The photo of a page with its four corners, which can be put right by hand.
private struct ScanCorners: View {
    private static let names = ["nw", "ne", "se", "sw"]
    private static let step = 0.005

    @Binding var page: ScanPage
    @State private var draft: [CGPoint]?
    @FocusState private var focused: Int?
    @Environment(\.words) private var words

    var body: some View {
        Image(page.photo, scale: 1, label: Text(verbatim: words("scanPhoto"))).resizable()
            .overlay { GeometryReader { room in area(draft ?? page.corners, room.size) } }
            .aspectRatio(contentMode: .fit)
    }

    private func area(_ corners: [CGPoint], _ size: CGSize) -> some View {
        let places = corners.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        let paper = Path { path in
            path.addLines(places)
            path.closeSubpath()
        }
        return ZStack(alignment: .topLeading) {
            paper.fill(.signal.faded(0.15)).allowsHitTesting(false)
            paper.stroke(.signal, lineWidth: 2).allowsHitTesting(false)
            ForEach(places.indices, id: \.self) { index in
                Rectangle().fill(focused == index ? .signal : Tone.background).overlay { Rectangle().strokeBorder(.signal, lineWidth: 2) }.frame(width: 16, height: 16)
                    .frame(width: 40, height: 40)
                    .contentShape(.rect)
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focused, equals: index)
                    .offset(x: places[index].x - 20, y: places[index].y - 20)
                    .gesture(drag(index, size))
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                        let steps: [KeyEquivalent: (Double, Double)] = [.leftArrow: (-1, 0), .rightArrow: (1, 0), .upArrow: (0, -1), .downArrow: (0, 1)]
                        guard let step = steps[press.key] else { return .ignored }
                        page.corners = moved(page.corners, index, step.0 * Self.step, step.1 * Self.step)
                        return .handled
                    }
                    .accessibilityElement()
                    .accessibilityLabel(words("pictureHandles.\(Self.names[index])"))
            }
        }
    }

    private func moved(_ corners: [CGPoint], _ index: Int, _ x: Double, _ y: Double) -> [CGPoint] {
        var corners = corners
        corners[index] = CGPoint(x: min(max(corners[index].x + x, 0), 1), y: min(max(corners[index].y + y, 0), 1))
        return corners
    }

    private func drag(_ index: Int, _ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { draft = moved(page.corners, index, $0.translation.width / size.width, $0.translation.height / size.height) }
            .onEnded { _ in
                if let draft { page.corners = draft }
                draft = nil
            }
    }
}
