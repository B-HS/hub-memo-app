import MemoKit
import SwiftUI

/// Draws a line of a memo with what belongs to it: the box it stands in, its bullet or checkbox, its rule.
nonisolated final class LineFragment: NSTextLayoutFragment {
    var look: LineLook? {
        guard let text = (textElement as? NSTextParagraph)?.attributedString, text.length > 0 else { return nil }
        return text.attribute(.lineLook, at: 0, effectiveRange: nil) as? LineLook
    }

    /// Paper keeps pictures only as they are, and cannot color them.
    var isOnPaper = false

    private var width: Double { Double(textLayoutManager?.textContainer?.size.width ?? layoutFragmentFrame.width) }

    /// Where the letters are, without the spaces above and below. The place where the last line of a text would go on does not count.
    var letters: (top: Double, bottom: Double) {
        let lines = textLineFragments.filter { $0.characterRange.length > 0 }
        return (Double(lines.first?.typographicBounds.minY ?? 0), Double(lines.last?.typographicBounds.maxY ?? 0))
    }

    override var renderingSurfaceBounds: CGRect {
        guard let look else { return super.renderingSurfaceBounds }
        let (top, bottom) = letters
        let label = look.cursors.contains { $0.name != nil } ? Self.labelHeight : 0
        let whole = CGRect(x: -layoutFragmentFrame.minX, y: top - look.before - 2 - label, width: width, height: bottom - top + look.before + look.after + 4 + label)
        return super.renderingSurfaceBounds.union(whole)
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        guard let look else { return super.draw(at: point, in: context) }
        let (top, bottom) = letters
        let place = Place(look: look, origin: point.x - layoutFragmentFrame.minX, width: width, top: point.y + top, bottom: point.y + bottom)

        inContext(context) {
            for box in look.boxes { draw(box, place) }
            drawCodeBoxes(at: point)
            drawButtonBoxes(at: point)
            if look.hasRule { fill(.border, CGRect(x: place.origin + look.left, y: place.bottom + 6, width: width - look.left - look.right, height: 1)) }
            if look.isDivider {
                fill(.border, CGRect(x: place.origin + look.left, y: place.top + 11, width: width - look.left - look.right, height: 1))
            }
            if let marker = look.marker { draw(marker, place) }
            if let isFolded = look.foldEnd {
                draw(isFolded ? .chevronRight : .chevronDown, .mutedInk, CGRect(x: place.origin + width - 17, y: place.top + 5, width: 14, height: 14))
            }
            if let placeholder = look.placeholder { draw(placeholder, 14, .sans, .mutedInk, x: place.origin + look.left, place, alignsEnd: false) }
        }
        super.draw(at: point, in: context)
        #if os(macOS)
            inContext(context) { drawLabels(at: point) }
        #endif
        if !look.cursors.isEmpty { inContext(context) { for cursor in look.cursors { drawCursor(cursor, at: point) } } }
    }

    #if os(macOS)
        /// The text system of the Mac keeps the room for what stands between the letters, but does not draw it.
        private func drawLabels(at point: CGPoint) {
            for line in textLineFragments {
                line.attributedString.enumerateAttribute(.attachment, in: line.characterRange) { value, range, _ in
                    guard let label = value as? InlineLabel else { return }
                    let (corner, room) = (line.typographicBounds.origin, label.room)
                    let left = point.x + corner.x + line.locationForCharacter(at: range.location).x
                    label.draw(in: CGRect(x: left, y: point.y + corner.y + line.glyphOrigin.y - room.maxY, width: room.width, height: room.height))
                }
            }
        }
    #endif

    private struct Place {
        let look: LineLook
        let origin: Double
        let width: Double
        let top: Double
        let bottom: Double
        var middle: Double { top + look.lineHeight / 2 }
    }

    private func inContext(_ context: CGContext, _ work: () -> Void) {
        #if os(macOS)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            work()
            NSGraphicsContext.restoreGraphicsState()
        #else
            UIGraphicsPushContext(context)
            work()
            UIGraphicsPopContext()
        #endif
    }

    private func fill(_ tone: Tone, _ rect: CGRect) {
        tone.platform.setFill()
        #if os(macOS)
            rect.fill(using: .sourceOver)
        #else
            UIRectFillUsingBlendMode(rect, .normal)
        #endif
    }

    // MARK: - The others

    private static let labelHeight = 18.0

    /// Draws the caret of somebody else, with their name over it for a while.
    private func drawCursor(_ cursor: LineStates.Company, at point: CGPoint) {
        guard let at = cursor.cursor, let line = textLineFragments.last(where: { $0.characterRange.location <= at }) else { return }
        let bounds = line.typographicBounds
        let left = point.x + bounds.minX + line.locationForCharacter(at: at).x - 1
        let top = point.y + bounds.minY
        let tone = Tone.people[cursor.tone]
        fill(tone, CGRect(x: left, y: top, width: 2, height: bounds.height))
        guard let name = cursor.name else { return }
        let text = NSAttributedString(string: name, attributes: [.font: LineStyler.font(11, .medium, .sans), .foregroundColor: Tone.onPeople.platform])
        let size = text.size()
        fill(tone, CGRect(x: left, y: top - Self.labelHeight, width: size.width + 12, height: Self.labelHeight))
        text.draw(at: CGPoint(x: left + 6, y: top - Self.labelHeight + (Self.labelHeight - size.height) / 2))
    }

    // MARK: - Boxes

    private func draw(_ box: LineLook.Box, _ place: Place) {
        let top = place.top - (box.top ?? place.look.before)
        let bottom = place.bottom + (box.bottom ?? place.look.after)
        let frame = CGRect(x: place.origin + box.left, y: top, width: place.width - box.left - box.right, height: bottom - top)
        fill(box.fill, frame)
        switch box.kind {
        case .paint: break
        case .mark(let tone, let width): fill(tone, CGRect(x: frame.minX, y: top, width: width, height: frame.height))
        case .quote, .callout, .code:
            fill(.border, CGRect(x: frame.minX, y: top, width: box.kind == .quote ? 4 : 1, height: frame.height))
            fill(.border, CGRect(x: frame.maxX - 1, y: top, width: 1, height: frame.height))
            if box.top != nil { fill(.border, CGRect(x: frame.minX, y: top, width: frame.width, height: 1)) }
            if box.bottom != nil { fill(.border, CGRect(x: frame.minX, y: bottom - 1, width: frame.width, height: 1)) }
        }
    }

    static let buttonPadding = 10.0
    private static let buttonHeight = 24.0

    private func drawButtonBoxes(at point: CGPoint) {
        for line in textLineFragments {
            line.attributedString.enumerateAttribute(.buttonBox, in: line.characterRange) { value, range, _ in
                guard value != nil else { return }
                let (start, end) = (line.locationForCharacter(at: range.lowerBound).x, line.locationForCharacter(at: range.upperBound).x)
                let bounds = line.typographicBounds
                let left = point.x + bounds.minX + start - Self.buttonPadding
                let right = point.x + bounds.minX + (end > start ? end : bounds.width)
                let frame = CGRect(x: left, y: point.y + bounds.midY - Self.buttonHeight / 2, width: max(0, right - left), height: Self.buttonHeight)
                fill(.background, frame)
                Tone.border.platform.setStroke()
                PlatformPath.rounded(frame.insetBy(dx: 0.5, dy: 0.5), 0).stroke()
            }
        }
    }

    /// Code within a line stands in a small box of its own.
    private func drawCodeBoxes(at point: CGPoint) {
        for line in textLineFragments {
            let text = line.attributedString
            text.enumerateAttribute(.codeBox, in: line.characterRange) { value, range, _ in
                guard value != nil else { return }
                let (start, end) = (line.locationForCharacter(at: range.lowerBound).x, line.locationForCharacter(at: range.upperBound).x)
                let bounds = line.typographicBounds
                let frame = CGRect(
                    x: point.x + bounds.minX + start - 2, y: point.y + bounds.midY - 9, width: max(0, (end > start ? end : bounds.width) - start) + 4, height: 18)
                fill(.muted.faded(0.45), frame)
                Tone.border.platform.setStroke()
                PlatformPath.rounded(frame.insetBy(dx: 0.5, dy: 0.5), 0).stroke()
            }
        }
    }

    // MARK: - Markers

    private func draw(_ marker: LineLook.Marker, _ place: Place) {
        let left = place.origin + place.look.left
        switch marker {
        case .square: fill(.mutedInk, CGRect(x: left - 14, y: place.middle - 2, width: 4, height: 4))
        case .disc:
            Tone.mutedInk.platform.setFill()
            PlatformPath.rounded(CGRect(x: left - 14.5, y: place.middle - 2.5, width: 5, height: 5), 2.5).fill()
        case .dash: draw("\u{2013}", 11, .mono, .mutedInk, x: left - 8, place, alignsEnd: true)
        case .number(let number): draw(number, 11, .mono, .mutedInk, x: left - 8, place, alignsEnd: true)
        case .checkbox(let isChecked):
            let frame = CGRect(x: left - 24, y: place.middle - 8, width: 16, height: 16)
            let path = PlatformPath.rounded(frame.insetBy(dx: 0.5, dy: 0.5), 2)
            (isChecked ? Tone.strong : .field).platform.setStroke()
            if isChecked {
                Tone.strong.platform.setFill()
                path.fill()
            }
            path.stroke()
            if isChecked { draw(.check, .onStrong, CGRect(x: frame.minX + 2, y: frame.minY + 2, width: 12, height: 12)) }
        case .fold(let isOpen): draw(isOpen ? .chevronDown : .chevronRight, .mutedInk, CGRect(x: left - 18, y: place.middle - 7, width: 14, height: 14))
        }
    }

    private func draw(_ text: String, _ size: Double, _ face: TextFace, _ tone: Tone, x: Double, _ place: Place, alignsEnd: Bool) {
        let text = NSAttributedString(string: text, attributes: [.font: LineStyler.font(size, .regular, face), .foregroundColor: tone.platform])
        let bounds = text.size()
        text.draw(at: CGPoint(x: alignsEnd ? x - bounds.width : x, y: place.middle - bounds.height / 2))
    }

    private func draw(_ icon: IconName, _ tone: Tone, _ rect: CGRect) {
        #if os(macOS)
            guard let image = NSImage(named: icon.rawValue) else { return }
            if isOnPaper {
                return image.painted(tone.platform, rect.size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            NSImage(size: rect.size, flipped: true) { frame in
                image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                tone.platform.setFill()
                frame.fill(using: .sourceIn)
                return true
            }
            .draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #else
            UIImage(named: icon.rawValue)?.withTintColor(tone.platform, renderingMode: .alwaysOriginal).draw(in: rect)
        #endif
    }
}
