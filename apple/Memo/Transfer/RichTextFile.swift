import MemoKit
import SwiftUI

/// Turns a file of TextEdit or of the sticky notes of a Mac into a page with its pictures, which the import reads.
enum RichTextFile {
    static let endings: Set = ["rtf", "rtfd"]
    private static let maxTitle = 60

    /// Writes the page and its pictures into `folder`. They are named after the page, so that they find each other.
    static func open(_ url: URL, into folder: URL) throws -> [ChosenFile] {
        let kind: NSAttributedString.DocumentType = url.pathExtension.lowercased() == "rtfd" ? .rtfd : .rtf
        let text = NSMutableAttributedString(attributedString: try NSAttributedString(url: url, options: [.documentType: kind], documentAttributes: nil))
        let modifiedAt = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        let title = title(url, text.string)

        var pictures: [(mark: String, name: String, data: Data)] = []
        var places: [(range: NSRange, mark: String)] = []
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let attachment = value as? NSTextAttachment, let data = attachment.fileWrapper?.regularFileContents ?? attachment.contents else { return }
            let mark = "picture-\(UUID().uuidString)"
            pictures.append((mark, "\(pictures.count + 1)-\(attachment.fileWrapper?.preferredFilename ?? "image.png")".replacing("/", with: "-"), data))
            places.append((range, mark))
        }
        for place in places.reversed() { text.replaceCharacters(in: place.range, with: place.mark) }

        let page = try text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html])
        var html = String(decoding: page, as: UTF8.self)
        var files: [ChosenFile] = []
        for (mark, name, data) in pictures {
            let path = "\(title)/\(name)"
            html = html.replacing(mark, with: "<img src=\"\(path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path)\">")
            files.append(try write(data, path, modifiedAt, into: folder))
        }
        return [try write(Data(html.utf8), "\(title).html", modifiedAt, into: folder)] + files
    }

    private static func write(_ data: Data, _ path: String, _ modifiedAt: Date?, into folder: URL) throws -> ChosenFile {
        let url = folder.appending(path: UUID().uuidString)
        try data.write(to: url)
        return ChosenFile(path: path, url: url, modifiedAt: modifiedAt, size: data.count)
    }

    /// Sticky notes have a number for a name. Their first line says more.
    private static func title(_ url: URL, _ text: String) -> String {
        let name = url.deletingPathExtension().lastPathComponent
        guard UUID(uuidString: name) != nil else { return name }
        let first = text.split(whereSeparator: \.isNewline).lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        return first.map { String($0.prefix(maxTitle)).replacing("/", with: "-") } ?? name
    }
}
