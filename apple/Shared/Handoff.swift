import Foundation

/// Something that another app has given to the memos. It lies in the folder of the group until it is a memo, so that nothing is lost without a
/// connection.
nonisolated struct Handoff: Codable, Sendable, Identifiable {
    /// Names the memo as well, so that the same thing never comes twice.
    var id = UUID().uuidString.lowercased()
    var text = ""
    var url: String?
    /// What the page at `url` is called.
    var title = ""
    /// The names of the files beside it.
    var files: [String] = []
    var madeAt = Date()

    static var box: URL { AppGroup.folder.appending(path: "Handoff", directoryHint: .isDirectory) }
    var folder: URL { Self.box.appending(path: id, directoryHint: .isDirectory) }
    private var note: URL { folder.appending(path: ".handoff.json") }

    func write() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: note, options: .atomic)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }

    /// Those that nobody has taken yet, the oldest first.
    static func waiting() -> [Handoff] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: box, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            (try? Data(contentsOf: folder.appending(path: ".handoff.json"))).flatMap { try? JSONDecoder().decode(Handoff.self, from: $0) }
        }.sorted { $0.madeAt < $1.madeAt }
    }

    /// Copies a file, because the other app takes it back. Returns its name there.
    func keep(_ file: URL, named name: String?, ending: String?) -> String? {
        var wanted = (name ?? file.lastPathComponent).replacing("/", with: "-")
        if URL(filePath: wanted).pathExtension.isEmpty, let ending = file.pathExtension.isEmpty ? ending : file.pathExtension { wanted += ".\(ending)" }
        if wanted.hasPrefix(".") { wanted = "_" + wanted }
        let (base, rest) = (URL(filePath: wanted).deletingPathExtension().lastPathComponent, URL(filePath: wanted).pathExtension)
        var free = wanted
        var count = 1
        while FileManager.default.fileExists(atPath: folder.appending(path: free).path) {
            count += 1
            free = rest.isEmpty ? "\(base) \(count)" : "\(base) \(count).\(rest)"
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: folder.appending(path: free))
            return free
        } catch { return nil }
    }
}
