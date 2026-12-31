import Foundation
import UniformTypeIdentifiers

/// Reads what the other app gives. The files go into the folder of the handoff at once.
enum ShareReader {
    static func read(_ items: [NSExtensionItem]) async -> Handoff {
        var handoff = Handoff()
        for item in items {
            for provider in item.attachments ?? [] { await read(provider, into: &handoff) }
            if let title = item.attributedTitle?.string ?? (handoff.url == nil ? nil : item.attributedContentText?.string), handoff.title.isEmpty {
                handoff.title = String(title.split(separator: "\n").first?.prefix(300) ?? "")
            }
            if handoff.text.isEmpty, handoff.url == nil, handoff.files.isEmpty { handoff.text = item.attributedContentText?.string ?? "" }
        }
        return handoff
    }

    private static func read(_ provider: NSItemProvider, into handoff: inout Handoff) async {
        let types = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        // A file comes with its address, and a page of the web with nothing but that.
        if types.contains(where: { $0.conforms(to: .fileURL) }), let url = await loadUrl(provider), url.isFileURL {
            if let name = handoff.keep(url, named: provider.suggestedName, ending: nil) { handoff.files.append(name) }
        } else if types.contains(where: { $0.conforms(to: .url) }), let url = await loadUrl(provider), !url.isFileURL {
            handoff.url = handoff.url ?? url.absoluteString
        } else if types.contains(where: { $0.conforms(to: .plainText) }) {
            guard let text = await loadText(provider) else { return }
            handoff.text += handoff.text.isEmpty ? text : "\n\n\(text)"
        } else if let type = types.first(where: { $0.conforms(to: .data) }), let name = await loadFile(provider, type, handoff) {
            handoff.files.append(name)
        }
    }

    private static func loadUrl(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: URL.self) { url, _ in continuation.resume(returning: url) }
        }
    }

    private static func loadText(_ provider: NSItemProvider) async -> String? {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: String.self) { text, _ in continuation.resume(returning: text) }
        }
    }

    private static func loadFile(_ provider: NSItemProvider, _ type: UTType, _ handoff: Handoff) async -> String? {
        let name = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                continuation.resume(returning: url.flatMap { handoff.keep($0, named: name, ending: type.preferredFilenameExtension) })
            }
        }
    }
}
