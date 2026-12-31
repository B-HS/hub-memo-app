import AVFoundation
import ImageIO
import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// Finds out what a file of the user is before it goes into a memo.
nonisolated enum MediaReader {
    private static let maxPicture = 2400

    static func read(_ url: URL, kind: FileKind? = nil) async throws -> NewFile {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentTypeKey, .nameKey])
        let type = values.contentType?.preferredMIMEType ?? UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        var info = FileInfo(
            kind: kind ?? type.map(FileKind.init(mimeType:)) ?? .file, name: values.name ?? url.lastPathComponent, mimeType: type, sizeBytes: values.fileSize ?? 0)
        if type?.hasPrefix("image/") == true, let source = CGImageSourceCreateWithURL(url as CFURL, nil) { measure(source, &info) }
        if info.kind == .video || info.kind == .audio { await measure(AVURLAsset(url: url), &info) }
        return NewFile(.file(url), info)
    }

    static func read(_ data: Data, name: String, type: UTType, kind: FileKind? = nil) -> NewFile {
        let mimeType = type.preferredMIMEType
        var info = FileInfo(kind: kind ?? mimeType.map(FileKind.init(mimeType:)) ?? .file, name: name, mimeType: mimeType, sizeBytes: data.count)
        if type.conforms(to: .image), let source = CGImageSourceCreateWithData(data as CFData, nil) { measure(source, &info) }
        return NewFile(.data(data), info)
    }

    private static func measure(_ source: CGImageSource, _ info: inout FileInfo) {
        guard let found = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = found[kCGImagePropertyPixelWidth] as? Int, let height = found[kCGImagePropertyPixelHeight] as? Int
        else { return }
        // The first four stand upright. The others lie on their side.
        let isTurned = (found[kCGImagePropertyOrientation] as? Int ?? 1) > 4
        (info.width, info.height) = isTurned ? (height, width) : (width, height)
    }

    private static func measure(_ asset: AVURLAsset, _ info: inout FileInfo) async {
        if let duration = try? await asset.load(.duration), duration.isNumeric, duration.seconds > 0 {
            info.durationMs = Int((duration.seconds * 1000).rounded())
        }
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
            let (size, transform) = try? await track.load(.naturalSize, .preferredTransform)
        else { return }
        let turned = size.applying(transform)
        (info.width, info.height) = (Int(abs(turned.width)), Int(abs(turned.height)))
    }

    /// Opens a picture as large as a screen needs it.
    @concurrent static func picture(_ url: URL, maxPixels: Int = maxPicture) async -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels, kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// Lets the user keep a file outside of the app.
enum FileSaver {
    /// Gives a copy the name that the user knows.
    static func named(_ url: URL, _ name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: name.replacing("/", with: "-"))
        try FileManager.default.copyItem(at: url, to: copy)
        return copy
    }

    static func save(_ url: URL, _ name: String) throws {
        #if os(macOS)
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            guard panel.runModal() == .OK, let target = panel.url else { return }
            if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
            try FileManager.default.copyItem(at: url, to: target)
        #else
            let copy = try named(url, name)
            front?.present(UIDocumentPickerViewController(forExporting: [copy], asCopy: true), animated: true)
        #endif
    }

    /// Shows the apps that take files.
    static func send(_ files: [URL]) {
        #if os(macOS)
            guard let window = NSApp.keyWindow, let view = window.contentView else { return }
            let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
            NSSharingServicePicker(items: files).show(relativeTo: CGRect(origin: point, size: CGSize(width: 1, height: 1)), of: view, preferredEdge: .minY)
        #else
            guard let front else { return }
            let sheet = UIActivityViewController(activityItems: files, applicationActivities: nil)
            sheet.popoverPresentationController?.sourceView = front.view
            sheet.popoverPresentationController?.sourceRect = CGRect(x: front.view.bounds.midX, y: front.view.bounds.midY, width: 1, height: 1)
            sheet.popoverPresentationController?.permittedArrowDirections = []
            front.present(sheet, animated: true)
        #endif
    }

    #if os(iOS)
        /// The controller that the user sees.
        private static var front: UIViewController? {
            let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
            guard var controller = scene?.keyWindow?.rootViewController else { return nil }
            while let next = controller.presentedViewController { controller = next }
            return controller
        }
    #endif
}
