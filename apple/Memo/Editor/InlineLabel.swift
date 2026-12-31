import MemoKit
import SwiftUI

/// Something between the letters of a line that is one letter for the caret: a tag, a date or the name of another memo.
nonisolated final class InlineLabel: NSTextAttachment {
    let atom: JSON
    private let label: String
    private let font: PlatformFont
    private let isBoxed: Bool
    private let isMissing: Bool

    init(atom: JSON, getPageName: (String) -> String?, scale: Double) {
        self.atom = atom
        let values = atom["attrs"]
        switch atom["type"].string {
        case "tag": (label, isBoxed, isMissing) = ("#\(values["name"].string ?? "")", true, false)
        case "pageMention":
            let name = values["pageId"].string.flatMap(getPageName)
            (label, isBoxed, isMissing) = (name ?? "?", false, name == nil)
        case "dateMention":
            let days = [values["from"].string, values["to"].string].compactMap { $0.map { Day.isDay($0) ? Moment.brief(day: $0) : Moment.whole($0) } }
            (label, isBoxed, isMissing) = ("@\(days.joined(separator: " - "))", true, false)
        default: (label, isBoxed, isMissing) = (values["latex"].string ?? "?", true, false)
        }
        font = TextFace.sans.platformFont((isBoxed ? 12 : 14) * scale)
        super.init(data: nil, ofType: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("init(coder:)") }

    private var text: NSAttributedString {
        NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: (isMissing ? Tone.mutedInk : .ink).platform])
    }

    private var padding: Double { isBoxed ? 4 : 0 }

    override func attachmentBounds(
        for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?, proposedLineFragment: CGRect,
        position: CGPoint
    ) -> CGRect {
        let size = text.size()
        let height = isBoxed ? 18 : ceil(size.height)
        return CGRect(x: 0, y: font.descender - (height - size.height) / 2, width: ceil(size.width) + 2 * padding, height: height)
    }

    override func image(
        for bounds: CGRect, attributes: [NSAttributedString.Key: Any], location: any NSTextLocation, textContainer: NSTextContainer?
    ) -> PlatformImage? {
        let text = text
        let draw = { [isBoxed, padding] (rect: CGRect) in
            if isBoxed {
                Tone.muted.platform.setFill()
                PlatformPath.rounded(rect, 2).fill()
            }
            text.draw(at: CGPoint(x: padding, y: (rect.height - text.size().height) / 2))
        }
        #if os(macOS)
            return NSImage(size: bounds.size, flipped: true) { rect in
                draw(rect)
                return true
            }
        #else
            return UIGraphicsImageRenderer(size: bounds.size).image { _ in draw(CGRect(origin: .zero, size: bounds.size)) }
        #endif
    }
}

nonisolated enum PlatformPath {
    #if os(macOS)
        static func rounded(_ rect: CGRect, _ radius: Double) -> NSBezierPath { NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius) }
    #else
        static func rounded(_ rect: CGRect, _ radius: Double) -> UIBezierPath { UIBezierPath(roundedRect: rect, cornerRadius: radius) }
    #endif
}
