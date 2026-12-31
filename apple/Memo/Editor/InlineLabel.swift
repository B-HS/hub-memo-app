import MemoKit
import SwiftUI

/// Something between the letters of a line that is one letter for the caret: a tag, a date or the name of another memo.
nonisolated final class InlineLabel: NSTextAttachment {
    let atom: JSON
    private let label: String
    private let font: PlatformFont
    private let isBoxed: Bool
    private let isMissing: Bool
    private var hasBell = false
    /// The picture of a formula. Its letters stand here until that is drawn.
    private var art: Art?

    init(atom: JSON, names: InlineNames, scale: Double, size: Double) {
        self.atom = atom
        let values = atom["attrs"]
        switch atom["type"].string {
        case "tag": (label, isBoxed, isMissing) = ("#\(values["name"].string ?? "")", true, false)
        case "pageMention":
            let name = values["pageId"].string.flatMap(names.getPageName)
            (label, isBoxed, isMissing) = (name ?? names.missingPage, false, name == nil)
        case "dateMention":
            let date = MemoDate(values)
            (label, isBoxed, isMissing) = (date?.text(in: names.language) ?? names.missingDate, true, false)
            hasBell = date?.reminder != nil
        default:
            let latex = values["latex"].string ?? ""
            (label, isBoxed, isMissing) = (latex.isEmpty ? names.emptyFormula : latex, false, true)
            art = latex.isEmpty ? nil : names.getFormula(latex, size)
        }
        font = TextFace.sans.platformFont((isBoxed ? 12 : 14) * scale)
        super.init(data: nil, ofType: nil)
    }

    private static func drawBell(in rect: CGRect) {
        #if os(macOS)
            NSImage(named: "bell")?.painted(Tone.ink.platform, rect.size)
                .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #else
            UIImage(named: "bell")?.withTintColor(Tone.ink.platform, renderingMode: .alwaysOriginal).draw(in: rect)
        #endif
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

    private var text: NSAttributedString {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: (isMissing ? Tone.mutedInk : .ink).platform]
        if !isBoxed, !isMissing {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            attributes[.underlineColor] = Tone.border.platform
        }
        return NSAttributedString(string: label, attributes: attributes)
    }

    /// How wide the bell of a reminder is, with the space before it.
    private var bellWidth: Double { hasBell ? 16 : 0 }

    private var padding: Double { isBoxed ? 4 : 0 }

    /// The room that it takes, from the line that the letters stand on.
    var room: CGRect {
        if let art { return CGRect(x: 0, y: -art.depth, width: art.size.width, height: art.size.height) }
        let size = text.size()
        let height = isBoxed ? 18 : ceil(size.height)
        return CGRect(x: 0, y: font.descender - (height - size.height) / 2, width: ceil(size.width) + 2 * padding + bellWidth, height: height)
    }

    func draw(in rect: CGRect) {
        if let art { return art.draw(in: rect) }
        if isBoxed {
            Tone.muted.platform.setFill()
            PlatformPath.rounded(rect, 2).fill()
        }
        text.draw(at: CGPoint(x: rect.minX + padding, y: rect.minY + (rect.height - text.size().height) / 2))
        if hasBell { Self.drawBell(in: CGRect(x: rect.maxX - padding - 12, y: rect.midY - 6, width: 12, height: 12)) }
    }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect { room }

    override func image(
        for bounds: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?
    ) -> PlatformImage? {
        #if os(macOS)
            // The line draws it.
            return NSImage(size: bounds.size)
        #else
            if let art { return art.image }
            return UIGraphicsImageRenderer(size: bounds.size).image { _ in draw(in: CGRect(origin: .zero, size: bounds.size)) }
        #endif
    }
}

/// What the names between the letters are made with.
nonisolated struct InlineNames {
    var language = Language.preferred
    var missingPage = "?"
    var missingDate = "?"
    /// Names a memo that the text points to.
    var getPageName: (String) -> String? = { _ in nil }
    var emptyFormula = "?"
    /// Gives the picture of a formula for letters of a size, once there is one.
    var getFormula: (String, Double) -> Art? = { _, _ in nil }
}

nonisolated enum PlatformPath {
    #if os(macOS)
        static func rounded(_ rect: CGRect, _ radius: Double) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }
    #else
        static func rounded(_ rect: CGRect, _ radius: Double) -> UIBezierPath { UIBezierPath(roundedRect: rect, cornerRadius: radius) }
    #endif
}

#if os(macOS)
    extension NSImage {
        /// The shape in one color, as dots that any drawing can take.
        nonisolated func painted(_ color: NSColor, _ size: CGSize) -> NSImage {
            let image = NSImage(size: size)
            let dots = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(size.width * 4), pixelsHigh: Int(size.height * 4), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            guard let dots else { return image }
            dots.size = size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: dots)
            draw(in: CGRect(origin: .zero, size: size))
            color.set()
            CGRect(origin: .zero, size: size).fill(using: .sourceIn)
            NSGraphicsContext.restoreGraphicsState()
            image.addRepresentation(dots)
            return image
        }
    }
#endif
