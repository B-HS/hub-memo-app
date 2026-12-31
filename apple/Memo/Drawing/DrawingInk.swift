import CoreText
import ImageIO
import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// Draws the things of a drawing. The context counts from the upper left corner, in units of the paper.
nonisolated enum DrawingInk {
    typealias Pictures = [String: CGImage]

    static func draw(_ items: [DrawingItem], _ pictures: Pictures, in context: CGContext) {
        for item in items {
            context.saveGState()
            context.setLineCap(.round)
            context.setLineJoin(.round)
            switch item.content {
            case .stroke(let stroke):
                setColor(stroke.color, in: context)
                draw(stroke, in: context)
            case .shape(let shape, let color, let size, let place, let width, let height):
                setColor(color, in: context)
                context.setLineWidth(size)
                draw(shape, size, CGPoint(place), width, height, in: context)
            case .text(let text, let color, let size, let place): draw(text, color, size, CGPoint(place), in: context)
            case .picture(let data, let place, let width, let height):
                if let picture = pictures[data] { draw(picture, in: CGRect(x: place.x, y: place.y, width: width, height: height), context) }
            }
            context.restoreGState()
        }
    }

    private static func setColor(_ color: DrawingColor, in context: CGContext) {
        context.setStrokeColor(color.cgColor)
        context.setFillColor(color.cgColor)
    }

    /// Pictures stand on their head in a context that counts from above.
    static func draw(_ picture: CGImage, in rect: CGRect, _ context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(picture, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    // MARK: - Strokes

    /// How wide a stroke is at one of its points. The pressure counts for a pen, and the direction for a fountain pen.
    private static func width(of stroke: DrawingStroke, at point: InkPoint, to next: Place) -> Double {
        let pressed = 0.4 + 1.2 * point.pressure
        switch stroke.tool {
        case .fountain:
            let angle = atan2(next.y - point.place.y, next.x - point.place.x)
            return stroke.size * pressed * (0.35 + 1.6 * abs(sin(angle - .pi / 4)))
        case .pen, .pencil: return stroke.size * pressed
        default: return stroke.width
        }
    }

    private static func draw(_ stroke: DrawingStroke, in context: CGContext) {
        guard stroke.tool == .crayon else {
            context.setAlpha(stroke.tool == .marker ? 0.35 : stroke.tool == .pencil ? 0.7 : 1)
            return draw(stroke, stroke.points, isOneLine: stroke.tool == .marker || stroke.tool == .pencil, in: context)
        }
        context.setAlpha(0.45)
        // The same uneven edge each time that the stroke is drawn.
        func wobble(_ index: Int, _ pass: Int) -> Double { sin(Double(index + 1) * 12.9898 + Double(pass) * 78.233) * stroke.size * 0.4 }
        for pass in 0..<3 {
            let points = stroke.points.enumerated().map { index, point in
                InkPoint(point.place.x + wobble(index, pass), point.place.y + wobble(index, pass + 1), point.pressure)
            }
            draw(stroke, points, isOneLine: true, in: context)
        }
    }

    /// What shines through must be one line, because its parts would show where they meet.
    private static func draw(_ stroke: DrawingStroke, _ points: [InkPoint], isOneLine: Bool, in context: CGContext) {
        guard let first = points.first, let end = points.last else { return }
        guard points.count > 1 else {
            let radius = width(of: stroke, at: first, to: first.place) / 2
            context.fillEllipse(in: CGRect(x: first.place.x - radius, y: first.place.y - radius, width: 2 * radius, height: 2 * radius))
            return
        }
        var start = CGPoint(first.place)
        context.beginPath()
        context.move(to: start)
        for index in 1..<points.count {
            let (last, point) = (points[index - 1], points[index])
            let middle = CGPoint(x: (last.place.x + point.place.x) / 2, y: (last.place.y + point.place.y) / 2)
            context.setLineWidth(width(of: stroke, at: last, to: point.place))
            context.addQuadCurve(to: middle, control: CGPoint(last.place))
            start = middle
            guard !isOneLine else { continue }
            context.strokePath()
            context.beginPath()
            context.move(to: start)
        }
        context.addLine(to: CGPoint(end.place))
        context.strokePath()
    }

    // MARK: - Shapes and texts

    private static func draw(_ shape: DrawingShape, _ size: Double, _ place: CGPoint, _ width: Double, _ height: Double, in context: CGContext) {
        let rect = CGRect(x: place.x, y: place.y, width: width, height: height).standardized
        let end = CGPoint(x: place.x + width, y: place.y + height)
        switch shape {
        case .rectangle: context.stroke(rect)
        case .ellipse: context.strokeEllipse(in: rect)
        case .line, .arrow:
            context.move(to: place)
            context.addLine(to: end)
            if shape == .arrow {
                let angle = atan2(height, width)
                let length = min(hypot(width, height), 14 + size * 6)
                for turn in [-Double.pi / 7, .pi / 7] {
                    context.move(to: end)
                    context.addLine(to: CGPoint(x: end.x - length * cos(angle + turn), y: end.y - length * sin(angle + turn)))
                }
            }
            context.strokePath()
        }
    }

    static func font(_ size: Double) -> CTFont { TextFace.sans.platformFont(size, .regular) as CTFont }

    private static func draw(_ text: String, _ color: DrawingColor, _ size: Double, _ place: CGPoint, in context: CGContext) {
        let font = font(size)
        let rise = Double(CTFontGetAscent(font) - CTFontGetDescent(font)) / 2
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let letters = NSAttributedString(
                string: String(line),
                attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor,
                ])
            context.saveGState()
            context.textMatrix = .identity
            context.translateBy(x: place.x, y: place.y + (Double(index) + 0.5) * size * DrawingItem.textLine + rise)
            context.scaleBy(x: 1, y: -1)
            context.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(letters), context)
            context.restoreGState()
        }
    }

    // MARK: - Pictures

    /// Opens the pictures that stand in a drawing. One that cannot be opened is left out.
    static func open(_ items: [DrawingItem]) -> Pictures {
        var pictures: Pictures = [:]
        for case .picture(let address, _, _, _) in items.map(\.content) where pictures[address] == nil {
            guard let comma = address.firstIndex(of: ","), let data = Data(base64Encoded: String(address[address.index(after: comma)...])),
                let source = CGImageSourceCreateWithData(data as CFData, nil)
            else { continue }
            pictures[address] = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        return pictures
    }

    /// A picture of a size in pixels. `draw` counts from the upper left corner.
    static func render(width: Double, height: Double, isOpaque: Bool = false, _ draw: (CGContext) -> Void) -> CGImage? {
        guard
            let context = CGContext(
                data: nil, width: max(1, Int(width.rounded())), height: max(1, Int(height.rounded())), bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: (isOpaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
        else { return nil }
        context.interpolationQuality = .high
        context.translateBy(x: 0, y: Double(context.height))
        context.scaleBy(x: 1, y: -1)
        draw(context)
        return context.makeImage()
    }

    /// Draws everything onto the paper, which is white, a picture, or nothing at all.
    static func paper(_ items: [DrawingItem], _ pictures: Pictures, width: Double, height: Double, on background: Background = .white) -> CGImage? {
        render(width: width, height: height) { context in
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            switch background {
            case .white:
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(whole)
            case .picture(let picture): draw(picture, in: whole, context)
            case .none: break
            }
            context.scaleBy(x: width / Drawing.paperWidth, y: width / Drawing.paperWidth)
            draw(items, pictures, in: context)
        }
    }

    enum Background {
        case white, none
        case picture(CGImage)
    }

    static func encode(_ picture: CGImage, as type: UTType = .png, quality: Double = 0.92) -> Data? {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, picture, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(target) ? data as Data : nil
    }

    /// Photos stay photos. Anything else may have parts that shine through.
    static func type(for data: Data) -> UTType {
        let source = CGImageSourceCreateWithData(data as CFData, nil)
        let type = source.flatMap(CGImageSourceGetType).flatMap { UTType($0 as String) }
        return type.map { [.jpeg, .heic, .heif].contains($0) } == true ? .jpeg : .png
    }

    /// Opens a picture the way that it is meant to stand, as cameras note it, and in its own size.
    static func open(_ data: Data, maxPixels: Int = 16_000) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(
            source, 0,
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            ] as CFDictionary)
    }
}

extension CGPoint {
    nonisolated init(_ place: Place) { self.init(x: place.x, y: place.y) }
}

extension DrawingColor {
    nonisolated var cgColor: CGColor {
        CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
    }
}

/// The two files of a drawing: the picture that every screen can show, and what it was made of, with which it goes on.
nonisolated struct DrawingFiles {
    let picture: NewFile
    let source: NewFile
    let width: Double
    let height: Double

    /// The size is that of the paper, or twice as large when there are pictures in it: the dark theme leaves the colors of such a drawing alone.
    init?(_ drawing: Drawing, _ pictures: DrawingInk.Pictures, name: String) {
        // The empty paper below the last thing is cut off.
        let height = min(drawing.height, max(200, (drawing.items.box?.bottom ?? 0) + 40)).rounded()
        guard let image = DrawingInk.paper(drawing.items, pictures, width: Drawing.paperWidth * 2, height: height * 2), let data = DrawingInk.encode(image)
        else { return nil }
        let source = Data(Drawing(height: height, items: drawing.items).text.utf8)
        let scale = drawing.items.contains(where: \.isPicture) ? 2.0 : 1
        picture = NewFile(
            .data(data), FileInfo(kind: .drawing, name: "\(name).png", mimeType: "image/png", sizeBytes: data.count, width: image.width, height: image.height))
        self.source = NewFile(.data(source), FileInfo(kind: .drawing, name: "\(name).json", mimeType: "application/json", sizeBytes: source.count))
        width = Drawing.paperWidth * scale
        self.height = height * scale
    }
}

/// A picture as it was before somebody drew on it, with what they drew.
nonisolated struct MarkedPicture {
    private static let mark = Data("MEMOMARK".utf8)

    let original: Data
    let drawing: Drawing

    init(original: Data, drawing: Drawing) { (self.original, self.drawing) = (original, drawing) }

    /// Reads what lies behind the end of a picture. `nil` for any other picture.
    init?(_ data: Data) {
        let data = Data(data)
        let footer = data.count - 16
        guard footer > 0, data[(footer + 8)...] == Self.mark else { return nil }
        func length(at place: Int) -> Int { data[place..<place + 4].reduce(0) { $0 << 8 | Int($1) } }
        let start = footer - length(at: footer + 4)
        let marks = start - length(at: footer)
        guard marks >= 0, start <= footer, marks <= start, let drawing = Drawing(String(decoding: data[marks..<start], as: UTF8.self)) else { return nil }
        self.init(original: Data(data[start..<footer]), drawing: drawing)
    }

    /// Draws onto the picture in its own size, and puts the original and the drawing behind the end. Nothing that opens pictures reads on there, so
    /// the block of a picture stays one file, and what was drawn can be changed later. Without anything drawn it is the original again.
    func write(_ photo: CGImage, _ pictures: DrawingInk.Pictures) -> Data? {
        guard !drawing.items.isEmpty else { return original }
        guard let image = DrawingInk.paper(drawing.items, pictures, width: Double(photo.width), height: Double(photo.height), on: .picture(photo)),
            var data = DrawingInk.encode(image, as: DrawingInk.type(for: original))
        else { return nil }
        let marks = Data(drawing.text.utf8)
        data.append(marks)
        data.append(original)
        for length in [marks.count, original.count] { data.append(contentsOf: (0..<4).reversed().map { UInt8(truncatingIfNeeded: length >> ($0 * 8)) }) }
        data.append(Self.mark)
        return data
    }
}
