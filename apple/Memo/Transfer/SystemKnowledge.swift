import MemoKit
import PDFKit
import SwiftUI

extension FileKnowledge {
    /// What this system can find out about files.
    nonisolated static let system = FileKnowledge(readPdf: { url in PdfLines.read(url) }) { url, name, type in
        var info = (try? await MediaReader.read(url))?.info ?? FileInfo(kind: FileKind(mimeType: type), name: name)
        // The copy has another name than the file had.
        info = FileInfo(
            kind: FileKind(mimeType: type), name: name, mimeType: type, sizeBytes: info.sizeBytes ?? 0, width: info.width, height: info.height, durationMs: info.durationMs)
        return info
    }
}

nonisolated enum PdfLines {
    /// Lists the lines of every page in the order in which the file has them. There are none for a scanned one.
    static func read(_ url: URL) -> [[PdfLine]] {
        guard let document = PDFDocument(url: url), !document.isLocked else { return [] }
        return (0..<document.pageCount).map { index in
            autoreleasepool {
                guard let page = document.page(at: index), let all = page.selection(for: page.bounds(for: .mediaBox)) else { return [] }
                return all.selectionsByLine().compactMap { line in
                    let text = (line.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    if text.isEmpty { return nil }
                    let place = line.bounds(for: page)
                    return PdfLine(text: text, size: size(of: line) ?? Double(place.height * 2).rounded() / 2, right: place.maxX, bottom: place.minY)
                }
            }
        }
    }

    /// The largest letters of a line.
    private static func size(of line: PDFSelection) -> Double? {
        guard let text = line.attributedString else { return nil }
        var largest = 0.0
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { font, _, _ in
            #if os(macOS)
                largest = max(largest, Double((font as? NSFont)?.pointSize ?? 0))
            #else
                largest = max(largest, Double((font as? UIFont)?.pointSize ?? 0))
            #endif
        }
        return largest > 0 ? (largest * 2).rounded() / 2 : nil
    }
}
