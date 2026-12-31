import MemoKit
import SwiftUI

enum PictureEditing: String { case crop, draw }

/// Opens the picture of a block to cut, turn or draw on it.
struct PictureEditor: View {
    let way: PictureEditing
    let fileId: String
    let name: String
    let editor: BodyEditor?
    /// Gets the name of the new file.
    let onChange: (String) -> Void
    @State private var opened: (content: Data, photo: CGImage, drawing: Drawing?)?
    @FileCommands private var actions
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        Group {
            if let opened {
                switch way {
                case .crop: CropDialog(photo: opened.photo) { try await keep(crop(opened.photo, $0, $1), of: opened.content) }
                case .draw:
                    DrawingDialog(opened.drawing, photo: opened.photo) { drawing, pictures in
                        let data = MarkedPicture(original: opened.content, drawing: drawing).write(opened.photo, pictures)
                        try await keep(data, of: opened.content)
                    }
                }
            } else {
                Spinner(size: 20).foregroundStyle(.mutedInk)
            }
        }
        .task { await open() }
    }

    /// What was drawn earlier lies beside the original in the file, so drawing goes on from there.
    private func open() async {
        do {
            let content = try Data(contentsOf: try await actions.store.files.readContent(fileId))
            let marked = way == .draw ? MarkedPicture(content) : nil
            let original = marked?.original ?? content
            guard let photo = DrawingInk.open(original) else { throw HubError.invalidResponse }
            opened = (original, photo, marked?.drawing)
        } catch {
            actions.toasts.fail(words("pictureOpenFailed"))
            dismiss()
        }
    }

    private func crop(_ photo: CGImage, _ quarters: Int, _ crop: Crop) -> CGImage? {
        guard let whole = Self.turned(photo, quarters) else { return nil }
        let (width, height) = (Double(whole.width), Double(whole.height))
        let (x, y) = ((crop.left * width).rounded(), (crop.top * height).rounded())
        return whole.cropping(to: CGRect(x: x, y: y, width: max(1, (crop.right * width).rounded() - x), height: max(1, (crop.bottom * height).rounded() - y)))
    }

    private func keep(_ picture: CGImage?, of original: Data) async throws {
        try await keep(picture.flatMap { DrawingInk.encode($0, as: DrawingInk.type(for: original)) }, of: original)
    }

    private func keep(_ data: Data?, of original: Data) async throws {
        guard let data else { throw HubError.invalidResponse }
        onChange(try await actions.keep(data, name: name, type: DrawingInk.type(for: data), for: editor))
    }

    /// The picture, turned by quarters to the right.
    nonisolated static func turned(_ photo: CGImage, _ quarters: Int) -> CGImage? {
        guard quarters % 4 != 0 else { return photo }
        let isUpright = quarters % 2 == 0
        let (width, height) = (Double(photo.width), Double(photo.height))
        return DrawingInk.render(width: isUpright ? width : height, height: isUpright ? height : width) { context in
            context.translateBy(x: (isUpright ? width : height) / 2, y: (isUpright ? height : width) / 2)
            context.rotate(by: Double(quarters) * .pi / 2)
            DrawingInk.draw(photo, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height), context)
        }
    }
}

/// Cuts off the edges of a picture and turns it.
private struct CropDialog: View {
    let photo: CGImage
    /// `quarters` is how often the picture was turned by a quarter to the right.
    let onSave: (_ quarters: Int, _ crop: Crop) async throws -> Void
    @State private var shown: CGImage
    @State private var quarters = 0
    @State private var crop = Crop.whole
    @State private var shape = Crop.Shape.free
    @State private var dragged: Crop?
    @State private var isSaving = false
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(photo: CGImage, onSave: @escaping (Int, Crop) async throws -> Void) {
        self.photo = photo
        self.onSave = onSave
        _shown = State(initialValue: photo)
    }

    private var ratio: Double { Double(shown.width) / Double(shown.height) }

    var body: some View {
        WorkFrame {
            WorkBar {
                Segments(
                    label: words("pictureShape"), options: Crop.Shape.allCases.map { ($0, .text(words("pictureShapes.\($0.rawValue)"))) }, value: shape,
                    isFlush: true
                ) { next in
                    shape = next
                    if next != .free { crop = Crop(fitting: next.ratio, in: ratio) }
                }
            } trailing: {
                BarIconButton(words("pictureTurnLeft"), .rotateCcw) { turn(-1) }
                BarIconButton(words("pictureTurnRight"), .rotateCw) { turn(1) }
            }
        } content: {
            Image(decorative: shown, scale: 1).resizable()
                .overlay { GeometryReader { room in area(room.size) } }
                .aspectRatio(ratio, contentMode: .fit)
                .padding(24)
        } footer: {
            Spacer(minLength: 0)
            BoxButton(words("cancel"), look: .outline, size: .sm, action: dismiss).disabled(isSaving)
            BoxButton(words("pictureKeep"), size: .sm, isBusy: isSaving, action: save).disabled(quarters == 0 && crop == .whole)
        }
    }

    private func turn(_ by: Int) {
        quarters = (quarters + by + 4) % 4
        shown = PictureEditor.turned(photo, quarters) ?? shown
        if shape == .free { for _ in 0..<(by + 4) % 4 { crop = crop.turned } } else { crop = Crop(fitting: shape.ratio, in: ratio) }
    }

    private func area(_ size: CGSize) -> some View {
        let frame = CGRect(
            x: crop.left * size.width, y: crop.top * size.height, width: (crop.right - crop.left) * size.width, height: (crop.bottom - crop.top) * size.height)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRect(frame)
            }
            .fill(.black.opacity(0.5), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)
            Rectangle().strokeBorder(.signal)
                .contentShape(.rect)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .gesture(drag(size) { $0.moved($1, $2) })
                .accessibilityElement()
                .accessibilityLabel(words("pictureCropArea"))
            ForEach(handles, id: \.self) { handle in grip(handle, frame, size) }
        }
    }

    private var handles: [Crop.Handle] { Crop.Handle.allCases.filter { shape == .free || $0.rawValue.count > 1 } }

    private func grip(_ handle: Crop.Handle, _ frame: CGRect, _ size: CGSize) -> some View {
        let sides = handle.rawValue
        let x = sides.contains("w") ? frame.minX : sides.contains("e") ? frame.maxX : frame.midX
        let y = sides.contains("n") ? frame.minY : sides.contains("s") ? frame.maxY : frame.midY
        return Rectangle().fill(Tone.background).overlay { Rectangle().strokeBorder(.signal) }.frame(width: 12, height: 12)
            .frame(width: 32, height: 32)
            .contentShape(.rect)
            .offset(x: x - 16, y: y - 16)
            .gesture(drag(size) { $0.resized(handle, $1, $2, ratio: shape.ratio, in: ratio) })
            .accessibilityElement()
            .accessibilityLabel(words("pictureHandles.\(sides)"))
    }

    private func drag(_ size: CGSize, _ change: @escaping (Crop, Double, Double) -> Crop) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { drag in
                let start = dragged ?? crop
                dragged = start
                crop = change(start, drag.translation.width / size.width, drag.translation.height / size.height)
            }
            .onEnded { _ in dragged = nil }
    }

    private func save() {
        isSaving = true
        Task {
            do {
                try await onSave(quarters, crop)
                dismiss()
            } catch {
                toasts.fail(words("drawingSaveFailed"))
            }
            isSaving = false
        }
    }
}
