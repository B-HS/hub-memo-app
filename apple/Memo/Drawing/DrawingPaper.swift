import MemoKit
import SwiftUI

/// The paper of a drawing with what stands on it.
struct DrawingPaper: View {
    let label: String
    let pad: DrawingPad
    var canWrite = true
    @FocusState private var isWriting: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.words) private var words

    var body: some View {
        GeometryReader { room in
            let scale = room.size.width / Drawing.paperWidth
            ZStack(alignment: .topLeading) {
                paper(scale).modifier(InkInvert(isOn: pad.isInk && scheme == .dark))
                if let lasso = pad.lasso {
                    Path { path in path.addLines(lasso.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }) }
                        .stroke(.signal, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
                }
                if let box = pad.chosenBox {
                    Rectangle().strokeBorder(.signal, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .overlay(alignment: .bottomTrailing) {
                            Rectangle().fill(Tone.background).overlay { Rectangle().strokeBorder(.signal) }.frame(width: 12, height: 12).offset(x: 6, y: 6)
                        }
                        .frame(width: box.width * scale, height: box.height * scale)
                        .offset(x: box.left * scale, y: box.top * scale)
                }
                PaperInputView(
                    input: PaperInput(
                        begin: { pad.begin(scaled($0, scale)) }, move: { pad.move(scaled($0, scale)) },
                        end: { pad.end($0.map { scaled([$0], scale)[0] }) })
                )
                .accessibilityElement()
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isImage)
                if canWrite, let writing = pad.writing { field(writing, scale) }
            }
        }
        .aspectRatio(Drawing.paperWidth / pad.height, contentMode: .fit)
    }

    private func scaled(_ points: [InkPoint], _ scale: Double) -> [InkPoint] {
        points.map { InkPoint(($0.place.x / scale * 10).rounded() / 10, ($0.place.y / scale * 10).rounded() / 10, ($0.pressure * 100).rounded() / 100) }
    }

    /// While something is added, what was there before stays drawn as it is.
    private func paper(_ scale: Double) -> some View {
        let isAdding = pad.draft != nil && (pad.tool.mode == .pen || pad.tool.mode == .shape)
        return ZStack {
            Color.white
            if let photo = pad.photo { Image(decorative: photo, scale: 1).resizable() }
            InkCanvas(items: isAdding ? pad.items : pad.shown, pictures: pad.pictures, scale: scale).equatable()
            if isAdding, let last = pad.draft?.last { InkCanvas(items: [last], pictures: [:], scale: scale) }
        }
    }

    private func field(_ writing: DrawingPad.Writing, _ scale: Double) -> some View {
        TextField("", text: Binding(get: { pad.writing?.text ?? "" }, set: { pad.writing?.text = $0 }), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.memo(writing.size * scale))
            .foregroundStyle(Color(cgColor: writing.color.cgColor))
            .lineSpacing(writing.size * scale * 0.1)
            .fixedSize()
            .frame(minWidth: 96, alignment: .leading)
            .overlay { Rectangle().strokeBorder(.signal, style: StrokeStyle(lineWidth: 1, dash: [4, 3])).padding(-2) }
            .modifier(InkInvert(isOn: pad.isInk && scheme == .dark))
            .offset(x: writing.place.x * scale, y: writing.place.y * scale)
            .focused($isWriting)
            .onAppear { isWriting = true }
            .onChange(of: isWriting) { _, isWriting in if !isWriting { pad.finishWriting() } }
            .accessibilityLabel(words("drawingText"))
            .id("\(writing.place.x) \(writing.place.y)")
    }
}

private struct InkCanvas: View, Equatable {
    let items: [DrawingItem]
    let pictures: DrawingInk.Pictures
    let scale: Double

    nonisolated static func == (one: InkCanvas, other: InkCanvas) -> Bool {
        one.scale == other.scale && one.pictures.count == other.pictures.count && one.items == other.items
    }

    var body: some View {
        Canvas { context, _ in
            context.withCGContext { context in
                context.scaleBy(x: scale, y: scale)
                DrawingInk.draw(items, pictures, in: context)
            }
        }
    }
}

/// Turns ink on white paper around for the dark.
struct InkInvert: ViewModifier {
    let isOn: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if isOn { content.colorInvert().hueRotation(.degrees(180)) } else { content }
    }
}

extension View {
    /// A cell of a bar with nothing but a color.
    func swatchFrame(isOn: Bool) -> some View {
        frame(width: 18, height: 18).overlay { if isOn { Rectangle().strokeBorder(.ink).padding(-3) } }.frame(width: 24, height: 24).contentShape(.rect)
    }
}
