import MemoKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Files that come from another app, by the clipboard or by a drag.
struct PastedFiles {
    private var urls: [URL] = []
    private var pictures: [(data: Data, type: UTType)] = []
    private var providers: [NSItemProvider] = []

    #if os(macOS)
        init?(_ board: NSPasteboard) {
            urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
            if !urls.isEmpty { return }
            // Letters that were copied from a table or a document also come as a picture of them.
            guard board.string(forType: .string)?.isEmpty != false else { return nil }
            if let data = board.data(forType: .pdf) {
                pictures = [(data, .pdf)]
            } else if let data = board.data(forType: .png) {
                pictures = [(data, .png)]
            } else if let data = board.data(forType: .tiff), let picture = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) {
                pictures = [(picture, .png)]
            } else {
                return nil
            }
        }
    #endif

    init(_ providers: [NSItemProvider]) { self.providers = providers }

    /// Gives every file as the store takes it. Folders and links stay out.
    func read() async -> [NewFile] {
        var files: [NewFile] = []
        for url in urls where !url.hasDirectoryPath { if let file = try? await MediaReader.read(url) { files.append(file) } }
        for (data, type) in pictures { files.append(MediaReader.read(data, name: "\(type == .pdf ? "scan" : "image").\(type.preferredFilenameExtension ?? "png")", type: type)) }
        for provider in providers { if let file = await Self.read(provider) { files.append(file) } }
        return files
    }

    private static func read(_ provider: NSItemProvider) async -> NewFile? {
        guard let identifier = provider.registeredTypeIdentifiers.first(where: { UTType($0)?.conforms(to: .data) == true }), let type = UTType(identifier) else { return nil }
        let name = provider.suggestedName
        let copy: URL? = await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: identifier) { url, _ in continuation.resume(returning: url.flatMap { PickedMedia.copy($0, name, type) }) }
        }
        guard let copy else { return nil }
        return try? await MediaReader.read(copy)
    }
}

/// A picture or a film from the library of the user.
nonisolated struct PickedMedia: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedMedia(url: copy($0.file, nil, .movie) ?? $0.file) }
        FileRepresentation(importedContentType: .image) { PickedMedia(url: copy($0.file, nil, .image) ?? $0.file) }
    }

    /// The system takes the file back as soon as it was handed over.
    static func copy(_ url: URL, _ name: String?, _ type: UTType) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var fileName = name ?? url.lastPathComponent
        if URL(filePath: fileName).pathExtension.isEmpty {
            let ending = url.pathExtension.isEmpty ? type.preferredFilenameExtension : url.pathExtension
            if let ending { fileName += ".\(ending)" }
        }
        let copy = folder.appending(path: fileName)
        do { try FileManager.default.copyItem(at: url, to: copy) } catch { return nil }
        return copy
    }

    #if os(iOS)
        @MainActor static func load(_ items: [PhotosPickerItem]) async -> [NewFile] {
            var files: [NewFile] = []
            for item in items {
                if let media = try? await item.loadTransferable(type: PickedMedia.self), let file = try? await MediaReader.read(media.url) { files.append(file) }
            }
            return files
        }
    #endif
}
