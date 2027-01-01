import MemoKit
import PDFKit
import SwiftUI
import Vision

/// Finds the letters in pictures, drawings and documents on this device.
nonisolated enum LetterFinder {
    private static let maxSide = 3000
    private static let maxPages = 200
    /// Pages without letters of their own, as of a scan, take longer.
    private static let maxScannedPages = 30
    private static let maxLength = 200_000
    private static let languages = ["ko-KR", "en-US", "ja-JP"]

    @concurrent static func read(_ url: URL, isDocument: Bool) async -> String? {
        if isDocument { return readDocument(url) }
        guard let picture = await MediaReader.picture(url, maxPixels: maxSide) else { return nil }
        return read(picture)
    }

    private static func read(_ picture: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        (request.recognitionLevel, request.usesLanguageCorrection, request.recognitionLanguages) = (.accurate, true, languages)
        do { try VNImageRequestHandler(cgImage: picture).perform([request]) } catch { return nil }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    private static func readDocument(_ url: URL) -> String? {
        guard let document = PDFDocument(url: url), !document.isLocked else { return nil }
        var texts: [String] = []
        var scannedCount = 0
        for index in 0..<min(document.pageCount, maxPages) {
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let own = page.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !own.isEmpty { return texts.append(own) }
                guard scannedCount < maxScannedPages else { return }
                scannedCount += 1
                let box = page.bounds(for: .mediaBox)
                let scale = Double(maxSide) / 1.5 / max(box.width, box.height, 1)
                let picture = DrawingInk.render(width: box.width * scale, height: box.height * scale, isOpaque: true) { context in
                    context.setFillColor(CGColor(gray: 1, alpha: 1))
                    context.fill(CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale))
                    context.translateBy(x: 0, y: box.height * scale)
                    context.scaleBy(x: scale, y: -scale)
                    page.draw(with: .mediaBox, to: context)
                }
                if let picture, let text = read(picture), !text.isEmpty { texts.append(text) }
            }
        }
        return String(texts.joined(separator: "\n\n").prefix(maxLength))
    }
}

/// Tells the hub what stands in the files of the user, so that the search finds them. Every file is read once, by the first device that shows it.
final class TextReader {
    private static let maxKnown = 3000
    private static let kinds: Set<FileKind> = [.image, .drawing, .scan, .pdf]

    private let hub: HubClient
    private let store: MemoStore
    private let defaults: UserDefaults
    /// The files that have been looked at, or are about to be.
    private var known: [String]
    private var working: Task<Void, Never>?

    init(hub: HubClient, store: MemoStore, defaults: UserDefaults) {
        (self.hub, self.store, self.defaults) = (hub, store, defaults)
        known = defaults.stringArray(forKey: DeviceKey.readFiles) ?? []
    }

    /// Nothing of a locked memo leaves the device as plain text, and the files of others are theirs to read.
    func read(_ file: OpenFile, of page: MemoPage?) {
        guard !Sample.isAsked, let page, page.isOwn, !page.isLocked, file.status == .ready, let info = file.info, Self.kinds.contains(info.kind) || info.isPDF,
            !known.contains(file.id)
        else { return }
        known = known.suffix(Self.maxKnown - 1) + [file.id]
        let last = working
        working = Task(priority: .utility) {
            await last?.value
            if await !tell(file.id, isDocument: info.isPDF) { known.removeAll { $0 == file.id } }
            defaults.set(known, forKey: DeviceKey.readFiles)
        }
    }

    /// Returns whether the file is done.
    private func tell(_ id: String, isDocument: Bool) async -> Bool {
        do {
            if try await hub.readFile(id).hasText { return true }
            guard let text = await LetterFinder.read(try await store.files.readContent(id), isDocument: isDocument) else { return true }
            try await hub.writeText(id, text)
            return true
        } catch { return false }
    }
}
