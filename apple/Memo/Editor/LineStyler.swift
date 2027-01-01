import MemoCore
import MemoKit
import SwiftUI

/// What the look of lines depends on beside the text itself, on this device only.
struct LineStates {
    /// How high the views of blocks have turned out to be, by the name of their slot.
    var heights: [String: Double] = [:]
    /// The blocks that fold and show what is in them.
    var openDetails: Set<String> = []
    var foldedHeadings: Set<String> = []
    /// Codes of which only the picture that they describe shows.
    var hiddenCodes: Set<String> = []
    /// Nothing can be folded, so that everything of an earlier version shows.
    var isUnfolded = false
    /// The heading under the pointer.
    var hoveredHeading: String?
    /// The lines that nothing of is shown.
    var hidden: Set<String> = []
    /// The letter behind which the handle of a number stands.
    var gap: Gap?

    /// Where the words of a search stand, by the name of the line.
    var matches: [String: [Match]] = [:]

    /// What people talk about, and where the others on the page are, by the name of the line.
    var talks: [String: [Talk]] = [:]
    var company: [String: [Company]] = [:]
    /// The buttons that are at work.
    var runningButtons: Set<String> = []

    struct Match: Equatable {
        var range: Range<Int>
        var isCurrent: Bool
    }

    struct Gap: Equatable {
        static let width = 28.0
        var key: String
        var at: Int
    }

    /// Finds the lines that lie in something that is folded.
    static func findHidden(in lines: [BodyLine], openDetails: Set<String>, foldedHeadings: Set<String>) -> Set<String> {
        var hidden: Set<String> = []
        var foldedLevel: Int?
        for line in lines {
            if line.path.isEmpty, line.isHeading {
                if let level = foldedLevel, line.level <= level { foldedLevel = nil }
                if foldedLevel == nil, foldedHeadings.contains(line.key) {
                    foldedLevel = line.level
                    continue
                }
            }
            let isInClosed = line.path.contains { container in
                container.kind == "details" && !openDetails.contains(container.key) && line.key != "\(container.key):summary"
            }
            if foldedLevel != nil || isInClosed { hidden.insert(line.key) }
        }
        return hidden
    }
}

/// Makes letters with their look out of the lines of a text, at the sizes of the web app.
struct LineStyler {
    static let gap = 6.0
    private static let listIndent = 24.0

    var font = PageFont.standard
    /// How large letters are, 1 being the usual size.
    var scale = 1.0
    var placeholder: String?
    /// The text stands in the cell of a table, where letters are smaller.
    var isCell = false
    var isHeaderCell = false
    /// The text lies in a block that an earlier version still had.
    var isRemoved = false
    var states = LineStates()
    var names = InlineNames()

    private var face: TextFace {
        switch font {
        case .standard: .sans
        case .serif: .serif
        case .mono: .mono
        }
    }

    // MARK: - The line

    func look(of index: Int, in lines: [BodyLine]) -> LineLook {
        let line = lines[index]
        let (above, below) = (index > 0 ? lines[index - 1] : nil, index + 1 < lines.count ? lines[index + 1] : nil)
        let look = LineLook()
        var (left, right) = (0.0, 0.0)
        var opened: [(kind: LineLook.Box.Kind, left: Double, right: Double, fill: Tone, inset: Double, isFirst: Bool, isLast: Bool)] = []

        func addMark(_ values: JSON, isFirst: Bool, isLast: Bool) {
            guard let mark = BodyChangeMark(values), let tone = mark.tone else { return }
            opened.append((.mark(tone, mark.width), left, right, tone.faded(mark.share), 4, isFirst, isLast))
            (left, right) = (left + 12, right + 12)
        }

        let marked = BodyChangeMark(line.values) == nil ? nil : line.path.last { $0.list != nil }?.key
        for container in line.path {
            let isFirst = !(above?.path.contains { $0.key == container.key } ?? false)
            let isLast = !(below?.path.contains { $0.key == container.key } ?? false)
            addMark(container.values, isFirst: isFirst, isLast: isLast)
            if container.key == marked { addMark(line.values, isFirst: true, isLast: true) }
            if container.kind != "callout", let paint = OptionColor(container.values["background"])?.paint {
                opened.append((.paint, left, right, paint.faded(0.18), 0, isFirst, isLast))
                (left, right) = (left + 8, right + 8)
            }
            switch container.kind {
            case "blockquote":
                opened.append((.quote, left, right, .muted.faded(0.3), 9, isFirst, isLast))
                (left, right) = (left + 16, right + 13)
            case "callout":
                let paint = OptionColor(container.values["background"])?.paint ?? .muted
                opened.append((.callout, left, right, paint.mixed(0.14, with: .card), 11, isFirst, isLast))
                if isFirst { look.slots.append(LineLook.Slot(kind: .calloutIcon, key: container.key, left: left + 13, right: 0, top: 0, height: 24, width: 24)) }
                (left, right) = (left + 47, right + 13)
            case "details":
                if isFirst { (look.marker, look.markerKey) = (.fold(isOpen: states.openDetails.contains(container.key)), container.key) }
                left += 18
            case _ where container.list != nil:
                left += Self.listIndent
                if container.key == line.key { (look.marker, look.markerKey) = (marker(of: container), container.key) }
            default: break
            }
        }
        if marked == nil { addMark(line.values, isFirst: true, isLast: true) }
        let codeFoot = states.heights["codeFoot \(line.key)"] ?? 0
        if line.isCode {
            let isHidden = states.hiddenCodes.contains(line.key)
            opened.append((.code, left, right, .muted.faded(0.3), 9, true, true))
            look.slots.append(LineLook.Slot(kind: .codeHead, key: line.key, left: left + 1, right: right + 1, top: isHidden ? -28 : -37, height: 28))
            look.slots.append(
                LineLook.Slot(kind: .codeFoot, key: line.key, left: left + 1, right: right + 1, top: isHidden ? 0 : 8, height: codeFoot, isBelow: true))
            (left, right) = (left + 13, right + 13)
        } else if let paint = OptionColor(line.values["background"])?.paint {
            opened.append((.paint, left, right, paint.faded(0.18), 0, true, true))
            (left, right) = (left + 8, right + 8)
        }

        var (above0, below0) = (0.0, 0.0)
        for box in opened.reversed() {
            if box.isFirst { above0 += box.inset + (box.kind == .code ? 28 : 0) }
            if box.isLast { below0 += box.inset + (box.kind == .code ? codeFoot : 0) }
            look.boxes.insert(
                LineLook.Box(
                    kind: box.kind, left: box.left, right: box.right, fill: box.fill, top: box.isFirst ? above0 : nil, bottom: box.isLast ? below0 : nil),
                at: 0)
        }

        for talk in states.talks[line.key] ?? [] where talk.range == nil {
            let isSame = { (other: BodyLine?) in other.map { states.talks[$0.key]?.contains(talk) ?? false } ?? false }
            let fill = Tone.signal.faded(talk.isActive ? 0.16 : 0.08)
            look.boxes.insert(LineLook.Box(kind: .paint, left: 0, right: 0, fill: fill, top: isSame(above) ? nil : 0, bottom: isSame(below) ? nil : 0), at: 0)
        }
        look.cursors = (states.company[line.key] ?? []).filter { $0.cursor != nil }

        let isQuoted = line.path.contains { $0.kind == "blockquote" }
        switch line.kind {
        case "heading":
            let level = line.level
            look.lineHeight = (level == 1 ? 24.75 : level == 2 ? 22 : 19.25) * scale
            if above != nil { above0 += level < 3 ? 12 : 6 }
            if level == 1 {
                look.hasRule = true
                below0 += 7
            }
            if line.path.isEmpty, !isCell, !states.isUnfolded {
                let isFolded = states.foldedHeadings.contains(line.key)
                if isFolded || Platform.isTouched || states.hoveredHeading == line.key { look.foldEnd = isFolded }
                right += 24
            }
        case "codeBlock":
            let isHidden = states.hiddenCodes.contains(line.key)
            look.lineHeight = isHidden ? 0.01 : 20 * scale
            if isHidden { (above0, below0) = (above0 - 9, below0 - 8) }
        case "horizontalRule":
            look.isDivider = true
            look.lineHeight = 23
        default:
            look.lineHeight = (isQuoted || isCell ? 20 : 24) * scale
            if line.isObject {
                let height = states.heights["block \(line.key)"] ?? Self.usualHeight(of: line.kind)
                look.slots.append(LineLook.Slot(kind: .block, key: line.key, left: left, right: right, top: 0, height: height))
                look.lineHeight = height
            }
        }

        (look.left, look.right) = (left, right)
        look.before = above0 + (above == nil ? 0 : Self.gap)
        look.after = below0
        look.isHidden = states.hidden.contains(line.key)
        if lines.count == 1, line.length == 0, line.kind == "paragraph", line.path.isEmpty { look.placeholder = placeholder }
        return look
    }

    /// How much room a block gets until its view is there.
    private static func usualHeight(of kind: String) -> Double {
        switch kind {
        case "image", "video", "drawing", "map", "embed": 280
        case "table", "columnList", "tabList": 120
        default: 40
        }
    }

    private func marker(of item: BodyContainer) -> LineLook.Marker {
        let style = item.listValues["style"].string
        switch item.list {
        case "taskList": return .checkbox(isChecked: item.values["checked"].bool ?? false)
        case "orderedList":
            let number = Int(item.place) + (item.listValues["start"].int ?? 1)
            return .number("\(style == "alpha" ? Self.letters(number) : style == "roman" ? Self.roman(number) : String(number)).")
        default: return style == "disc" ? .disc : style == "dash" ? .dash : .square
        }
    }

    private static func letters(_ number: Int) -> String {
        guard number > 0 else { return String(number) }
        var (rest, text) = (number, "")
        while rest > 0 {
            text = String(UnicodeScalar(UInt8(97 + (rest - 1) % 26))) + text
            rest = (rest - 1) / 26
        }
        return text
    }

    private static func roman(_ number: Int) -> String {
        guard (1..<4000).contains(number) else { return String(number) }
        let signs = [(1000, "m"), (900, "cm"), (500, "d"), (400, "cd"), (100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")]
        var (rest, text) = (number, "")
        for (value, sign) in signs { while rest >= value { (rest, text) = (rest - value, text + sign) } }
        return text
    }

    // MARK: - The letters

    /// The letters of a line with the line feed at its end.
    func text(of index: Int, in lines: [BodyLine]) -> NSAttributedString {
        let line = lines[index]
        let look = look(of: index, in: lines)
        let base = attributes(of: line, look, isFirst: index == 0)
        let text = NSMutableAttributedString()
        if line.isObject {
            text.append(NSAttributedString(string: BodyRun.object, attributes: base.merging([.foregroundColor: Tone.clear.platform]) { $1 }))
        }
        for run in line.runs {
            let attributes = attributes(of: run.marks, on: base, line)
            if let atom = run.atom, run.shown == BodyRun.object {
                let label = InlineLabel(atom: JSON(stored: atom), names: names, scale: scale, size: size(of: line).size * scale)
                text.append(NSAttributedString(string: BodyRun.object, attributes: attributes.merging([.attachment: label]) { $1 }))
            } else {
                text.append(NSAttributedString(string: run.shown, attributes: attributes))
            }
        }
        text.append(NSAttributedString(string: "\n", attributes: base))
        frameButtons(text, line)
        if let gap = states.gap, gap.key == line.key, gap.at < line.length {
            text.addAttribute(.kern, value: LineStates.Gap.width, range: NSRange(location: gap.at, length: 1))
        }
        if line.isCode { color(text, line) } else if !line.isObject { markDetected(text, line) }
        for talk in states.talks[line.key] ?? [] {
            guard let range = talk.range, range.upperBound < text.length else { continue }
            text.addAttribute(.backgroundColor, value: Tone.signal.faded(talk.isActive ? 0.32 : 0.16).platform, range: NSRange(range))
        }
        for one in states.company[line.key] ?? [] {
            guard let range = one.range, range.upperBound < text.length else { continue }
            text.addAttribute(.backgroundColor, value: Tone.people[one.tone].faded(0.24).platform, range: NSRange(range))
        }
        for match in states.matches[line.key] ?? [] where match.range.upperBound < text.length {
            text.addAttribute(.backgroundColor, value: (match.isCurrent ? Tone.signal : .signal.faded(0.24)).platform, range: NSRange(match.range))
            if match.isCurrent { text.addAttribute(.foregroundColor, value: Tone.onSignal.platform, range: NSRange(match.range)) }
        }
        return text
    }

    /// A button is a link whose name stands in a frame. The letters around it make room for that.
    private func frameButtons(_ text: NSMutableAttributedString, _ line: BodyLine) {
        var at = 0
        for run in line.runs {
            let range = NSRange(location: at, length: run.length)
            at += run.length
            guard range.length > 0, let id = run.marks.lazy.compactMap({ $0.kind == "link" ? BodyLink.buttonId($0.values["href"].string) : nil }).first else { continue }
            text.addAttribute(.buttonBox, value: states.runningButtons.contains(id), range: range)
            text.removeAttribute(.underlineStyle, range: range)
            let font = Self.font(12 * scale, .medium, .sans)
            text.addAttribute(.font, value: font, range: range)
            if let look = text.attribute(.lineLook, at: range.location, effectiveRange: nil) as? LineLook { text.addAttribute(.baselineOffset, value: Self.lift(font, look.lineHeight), range: range) }
            if states.runningButtons.contains(id) { text.addAttribute(.foregroundColor, value: Tone.mutedInk.platform, range: range) }
            text.addAttribute(.kern, value: LineFragment.buttonPadding, range: NSRange(location: range.upperBound - 1, length: 1))
            if range.location > 0 {
                text.addAttribute(.kern, value: LineFragment.buttonPadding, range: NSRange(location: range.location - 1, length: 1))
            } else if let style = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                style.firstLineHeadIndent += LineFragment.buttonPadding
                text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
            }
        }
    }

    /// Dates and phone numbers can be pressed.
    private func markDetected(_ text: NSMutableAttributedString, _ line: BodyLine) {
        for part in Detected.find(in: line.shown, today: Day.today) {
            var at = 0
            let isPlain = line.runs.allSatisfy { run in
                defer { at += run.length }
                return !(at..<(at + run.length)).overlaps(part.range) || !run.marks.contains { ["link", "code"].contains($0.kind) }
            }
            guard isPlain else { continue }
            let looks: [NSAttributedString.Key: Any] = [
                .underlineStyle: NSUnderlineStyle([.single, .patternDot]).rawValue, .underlineColor: Tone.mutedInk.platform,
            ]
            text.addAttributes(looks, range: NSRange(part.range))
        }
    }

    private func color(_ text: NSMutableAttributedString, _ line: BodyLine) {
        if states.hiddenCodes.contains(line.key) { return text.addAttribute(.foregroundColor, value: Tone.clear.platform, range: NSRange(location: 0, length: text.length)) }
        let code = line.shown.replacingOccurrences(of: BodyRun.lineBreak, with: "\n")
        for (range, word) in CodeColors.read(code, line.values["language"].string) where range.upperBound < text.length {
            let tone: Tone = switch word {
            case .comment: .mutedInk
            case .keyword: OptionColor.purple.ink
            case .string: OptionColor.green.ink
            case .number: OptionColor.orange.ink
            case .name: OptionColor.blue.ink
            case .removed: OptionColor.red.ink
            }
            text.addAttribute(.foregroundColor, value: tone.platform, range: NSRange(range))
        }
    }

    private func size(of line: BodyLine) -> (size: Double, weight: TextWeight, face: TextFace) {
        switch line.kind {
        case "heading": (line.level == 1 ? 18 : line.level == 2 ? 16 : 14, .semibold, face)
        case "codeBlock": (12, .regular, .mono)
        case "detailsSummary": (14, .medium, face)
        case _ where isCell: (12, .regular, face)
        default: (line.path.contains { $0.kind == "blockquote" } ? 12 : 14, .regular, face)
        }
    }

    private func attributes(of line: BodyLine, _ look: LineLook, isFirst: Bool) -> [NSAttributedString.Key: Any] {
        let (size, weight, face) = size(of: line)
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = look.lineHeight
        paragraph.maximumLineHeight = look.lineHeight
        if hasTallFormula(line, size * scale, look.lineHeight) { paragraph.maximumLineHeight = 0 }
        paragraph.firstLineHeadIndent = look.left
        paragraph.headIndent = look.left
        paragraph.tailIndent = -look.right
        paragraph.paragraphSpacingBefore = isFirst ? 0 : look.before
        paragraph.paragraphSpacing = look.after
        paragraph.lineBreakStrategy = [.hangulWordPriority, .pushOut]
        switch line.values["textAlign"].string {
        case "center": paragraph.alignment = .center
        case "right": paragraph.alignment = .right
        case "justify": paragraph.alignment = .justified
        default: paragraph.alignment = .natural
        }
        switch line.values["dir"].string {
        case "rtl": paragraph.baseWritingDirection = .rightToLeft
        case "ltr": paragraph.baseWritingDirection = .leftToRight
        default: break
        }

        let ink = OptionColor(line.values["color"]) ?? line.path.reversed().lazy.compactMap { OptionColor($0.values["color"]) }.first
        let isRemoved = isRemoved || ([line.values] + line.path.map(\.values)).contains { BodyChangeMark($0) == .removed }
        let isMuted = isRemoved || isHeaderCell || line.path.contains { $0.kind == "blockquote" } || line.isChecked || line.isHeading && states.foldedHeadings.contains(line.key)
        let font = Self.font(size * scale, weight, face)
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font, .paragraphStyle: paragraph, .lineLook: look,
            .foregroundColor: (ink?.ink ?? (isMuted ? .mutedInk : .ink)).platform,
            .baselineOffset: Self.lift(font, look.lineHeight),
        ]
        if line.isChecked || isRemoved { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if line.isHeading { attributes[.kern] = -0.025 * size * scale }
        return attributes
    }

    /// Whether a formula needs more room than a line of letters has.
    private func hasTallFormula(_ line: BodyLine, _ size: Double, _ lineHeight: Double) -> Bool {
        line.runs.contains { run in
            guard run.isFormula, let latex = run.atom.flatMap({ JSON(stored: $0)["attrs"]["latex"].string }) else { return false }
            return names.getFormula(latex, size).map { $0.size.height > lineHeight } ?? false
        }
    }

    /// Letters stand in the middle of their line, as in a browser, and not on its floor.
    private static func lift(_ font: PlatformFont, _ lineHeight: Double) -> Double {
        let natural = font.ascender - font.descender + font.leading
        return max(0, (lineHeight - natural) / 2)
    }

    func attributes(of marks: [BodyMark], on base: [NSAttributedString.Key: Any], _ line: BodyLine) -> [NSAttributedString.Key: Any] {
        guard !marks.isEmpty, !line.isCode else { return base }
        var attributes = base
        var (size, weight, face) = size(of: line)
        var isItalic = false
        for mark in marks {
            let values = mark.values
            switch mark.kind {
            case "bold": weight = .semibold
            case "italic": isItalic = true
            case "code":
                (face, size) = (.mono, 12)
                attributes[.codeBox] = true
            case "underline": attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
            case "strike": attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            case "link":
                attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                attributes[.underlineColor] = Tone.border.platform
            case "highlight":
                attributes[.backgroundColor] = (OptionColor(values["color"])?.paint ?? .signal).faded(0.28).platform
            case "textStyle":
                if let color = OptionColor(values["color"]) { attributes[.foregroundColor] = color.ink.platform }
                if let pixels = values["fontSize"].string?.dropLast(2), let value = Double(pixels) { size = value }
                switch values["fontFamily"].string {
                case "serif": face = .serif
                case "mono": face = .mono
                default: break
                }
            default: break
            }
        }
        let font = Self.font(size * scale, weight, face, isItalic: isItalic)
        attributes[.font] = font
        if let look = base[.lineLook] as? LineLook { attributes[.baselineOffset] = Self.lift(font, look.lineHeight) }
        return attributes
    }

    nonisolated static func font(_ size: Double, _ weight: TextWeight, _ face: TextFace, isItalic: Bool = false) -> PlatformFont {
        let font = face.platformFont(size, weight)
        guard isItalic || face == .mono else { return font }
        // The mono font has no Korean letters, and none of the fonts leans by itself.
        let spare = CTFontDescriptorCreateWithNameAndSize("\(TextFace.sans.rawValue)-\(weight.rawValue)" as CFString, size)
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontCascadeListAttribute: [spare]] as CFDictionary)
        var lean = CGAffineTransform(a: 1, b: 0, c: isItalic ? 0.249 : 0, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(font as CTFont, size, &lean, face == .mono ? descriptor : nil) as PlatformFont
    }
}
