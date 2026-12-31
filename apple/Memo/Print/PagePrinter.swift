import MemoCore
import MemoKit
import PDFKit
import SwiftUI

/// Puts a memo on paper: dark on white, with everything unfolded.
///
/// The memo is laid out once more out of sight, as wide as the paper. Letters go to the paper as letters, and blocks as pictures of how they look.
final class PagePrinter {
    /// Where a memo stands on a sheet, in points.
    private struct Sheet {
        static let margin = 48.0

        let size: CGSize = Locale.current.measurementSystem == .us ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
        var inner: CGSize { CGSize(width: size.width - 2 * Self.margin, height: size.height - 2 * Self.margin) }
    }

    /// What a page of paper shows of the text. Its first page has the title above it.
    private struct Part {
        var top: Double
        var bottom: Double
    }

    private struct Room {
        let editor: BodyEditor
        let text: MemoTextView
        let close: () -> Void
    }

    private static let shortestWait = Duration.milliseconds(600)
    private static let step = Duration.milliseconds(150)
    private static let mostSteps = 40
    private static let titleGap = 20.0

    private let sheet = Sheet()

    /// Asks the user for a printer. `values` is what the views of the memo know of their window.
    static func print(_ body: MemoBody, titled title: String, styler: LineStyler, values: EnvironmentValues) async throws {
        let data = await PagePrinter().draw(body, titled: title, styler: styler, values: values)
        #if os(macOS)
            guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            let info = NSPrintInfo.shared
            (info.topMargin, info.bottomMargin, info.leftMargin, info.rightMargin) = (0, 0, 0, 0)
            guard let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: false) else { return }
            operation.jobTitle = title
            if let window = NSApplication.shared.keyWindow {
                operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
            } else {
                operation.run()
            }
        #else
            let info = UIPrintInfo.printInfo()
            info.jobName = title
            let controller = UIPrintInteractionController.shared
            controller.printInfo = info
            controller.printingItem = data
            controller.present(animated: true)
        #endif
    }

    /// The memo as a PDF.
    func draw(_ body: MemoBody, titled title: String, styler: LineStyler, values: EnvironmentValues) async -> Data {
        var values = values
        (values.colorScheme, values.isOnPaper) = (.light, true)
        let room = open(BodyEditor(body: body, styler: styler, isUnfolded: true), values)
        defer { room.close() }
        await settle(room)

        return inDaylight {
            let title = makeTitle(title)
            let titleHeight = title.string.isEmpty
                ? 0 : ceil(title.boundingRect(with: CGSize(width: sheet.inner.width, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin, context: nil).height)
            let first = titleHeight == 0 ? 0 : titleHeight + Self.titleGap
            let parts = divide(room, roomOnFirst: sheet.inner.height - first)
            let pictures = room.text.slots.takePictures()
            return makePDF(parts.count) { index, context in
                if index == 0, titleHeight > 0 {
                    title.draw(with: CGRect(x: Sheet.margin, y: Sheet.margin, width: sheet.inner.width, height: titleHeight), options: .usesLineFragmentOrigin, context: nil)
                }
                draw(parts[index], of: room, pictures, at: Sheet.margin + (index == 0 ? first : 0), in: context)
            }
        }
    }

    private func makeTitle(_ title: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineHeightMultiple = 1.2
        return NSAttributedString(
            string: title, attributes: [.font: LineStyler.font(24, .semibold, .sans), .foregroundColor: Tone.ink.platform, .paragraphStyle: paragraph])
    }

    // MARK: - Out of sight

    private func open(_ editor: BodyEditor, _ values: EnvironmentValues) -> Room {
        let text = MemoTextView(editor: editor)
        let frame = CGRect(x: 0, y: 0, width: sheet.inner.width, height: sheet.inner.height)
        text.showsEverything = true
        text.isEditable = false
        text.slots.surroundings.values = values
        editor.isEditable = false
        text.frame = frame
        editor.view = text
        #if os(macOS)
            let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: frame.width, height: frame.height), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            window.isExcludedFromWindowsMenu = true
            window.contentView?.addSubview(text)
            window.orderBack(nil)
            let close = { window.close() }
        #else
            text.overrideUserInterfaceStyle = .light
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            scene?.keyWindow?.insertSubview(text, at: 0)
            let close = { text.removeFromSuperview() }
        #endif
        editor.showEverything()
        return Room(editor: editor, text: text) {
            close()
            editor.close()
        }
    }

    /// Pictures, formulas and the heights of blocks come after a while.
    private func settle(_ room: Room) async {
        try? await Task.sleep(for: Self.shortestWait)
        var (last, calm) = (-1.0, 0)
        for _ in 0..<Self.mostSteps where calm < 3 {
            let height = measure(room)
            calm = height == last && !ArtRoom.shared.isBusy ? calm + 1 : 0
            last = height
            room.editor.refreshFormulas()
            try? await Task.sleep(for: Self.step)
        }
        _ = measure(room)
    }

    private func measure(_ room: Room) -> Double {
        room.text.placeBlocks()
        let height = max(sheet.inner.height, frames(room).last.map { Double($0.frame.maxY) } ?? 0)
        if abs(Double(room.text.frame.height) - height) > 0.5 {
            room.text.frame.size.height = height
            room.text.placeBlocks()
        }
        return height
    }

    private func frames(_ room: Room) -> [(line: BodyLine, frame: CGRect)] {
        room.editor.text.lines.indices.compactMap { index in room.text.frame(ofLine: index).map { (room.editor.text.lines[index], $0.frame) } }
    }

    // MARK: - Pages

    /// Breaks between lines. A heading goes with the line below it, and only what is higher than a page is cut.
    private func divide(_ room: Room, roomOnFirst: Double) -> [Part] {
        let frames = frames(room)
        var parts = [Part(top: 0, bottom: 0)]
        for (index, entry) in frames.enumerated() {
            let height = parts.count == 1 ? roomOnFirst : sheet.inner.height
            guard Double(entry.frame.maxY) - parts[parts.count - 1].top > height else {
                parts[parts.count - 1].bottom = Double(entry.frame.maxY)
                continue
            }
            var start = Double(entry.frame.minY)
            if index > 0, frames[index - 1].line.isHeading, Double(frames[index - 1].frame.minY) > parts[parts.count - 1].top {
                start = Double(frames[index - 1].frame.minY)
            }
            if start > parts[parts.count - 1].top {
                parts[parts.count - 1].bottom = start
                parts.append(Part(top: start, bottom: start))
            }
            while Double(entry.frame.maxY) - parts[parts.count - 1].top > (parts.count == 1 ? roomOnFirst : sheet.inner.height) {
                let cut = parts[parts.count - 1].top + (parts.count == 1 ? roomOnFirst : sheet.inner.height)
                parts[parts.count - 1].bottom = cut
                parts.append(Part(top: cut, bottom: cut))
            }
            parts[parts.count - 1].bottom = Double(entry.frame.maxY)
        }
        return parts
    }

    private func draw(_ part: Part, of room: Room, _ pictures: [SlotPicture], at top: Double, in context: CGContext) {
        guard let manager = room.text.textLayoutManager else { return }
        let left = Sheet.margin
        context.saveGState()
        context.clip(to: CGRect(x: 0, y: top, width: sheet.size.width, height: part.bottom - part.top))
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if Double(frame.maxY) > part.top, Double(frame.minY) < part.bottom {
                (fragment as? LineFragment)?.isOnPaper = true
                fragment.draw(at: CGPoint(x: left + frame.minX, y: top + frame.minY - part.top), in: context)
            }
            return Double(frame.minY) < part.bottom
        }
        for picture in pictures where Double(picture.frame.maxY) > part.top && Double(picture.frame.minY) < part.bottom {
            picture.draw(at: CGPoint(x: left + picture.frame.minX, y: top + picture.frame.minY - part.top))
        }
        context.restoreGState()
    }

    private func inDaylight<Value>(_ work: () -> Value) -> Value {
        var value: Value?
        #if os(macOS)
            NSAppearance(named: .aqua)?.performAsCurrentDrawingAppearance { value = work() }
        #else
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent { value = work() }
        #endif
        return value ?? work()
    }

    /// Draws pages whose top left corner is the origin.
    private func makePDF(_ count: Int, _ draw: (Int, CGContext) -> Void) -> Data {
        #if os(macOS)
            let data = NSMutableData()
            var box = CGRect(origin: .zero, size: sheet.size)
            guard let consumer = CGDataConsumer(data: data), let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
            for index in 0..<count {
                context.beginPDFPage(nil)
                context.translateBy(x: 0, y: sheet.size.height)
                context.scaleBy(x: 1, y: -1)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
                draw(index, context)
                NSGraphicsContext.restoreGraphicsState()
                context.endPDFPage()
            }
            context.closePDF()
            return data as Data
        #else
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: sheet.size)).pdfData { renderer in
                for index in 0..<count {
                    renderer.beginPage()
                    draw(index, renderer.cgContext)
                }
            }
        #endif
    }
}

/// How a block looks, and where it is in the text.
struct SlotPicture {
    let frame: CGRect
    let image: PlatformImage

    func draw(at point: CGPoint) {
        let place = CGRect(origin: point, size: frame.size)
        #if os(macOS)
            image.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #else
            image.draw(in: place)
        #endif
    }

    init?(_ view: PlatformView, frame: CGRect) {
        self.frame = frame
        guard frame.width > 0, frame.height > 0 else { return nil }
        #if os(macOS)
            guard let picture = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(frame.width * 3), pixelsHigh: Int(frame.height * 3), bitsPerSample: 8, samplesPerPixel: 4,
                hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            else { return nil }
            picture.size = frame.size
            view.cacheDisplay(in: view.bounds, to: picture)
            image = NSImage(size: frame.size)
            image.addRepresentation(picture)
        #else
            let format = UIGraphicsImageRendererFormat()
            format.scale = 3
            image = UIGraphicsImageRenderer(size: frame.size, format: format).image { _ in view.drawHierarchy(in: CGRect(origin: .zero, size: frame.size), afterScreenUpdates: true) }
        #endif
    }
}
