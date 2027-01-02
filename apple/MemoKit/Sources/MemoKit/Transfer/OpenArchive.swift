import Foundation
import MemoCore

/// Why something of an archive is not in the memos, or not all of it.
public enum ImportReason: String, Codable, Sendable {
    case unreadable, encrypted, refused
    case tooLong = "too-long"
    case fileRefused = "file-refused"
    case unusedFile = "unused-file"
    /// The table came, but not what is written on the pages of its rows.
    case rowsUnmatched = "rows-unmatched"
    /// So many cells say something that their property cannot say.
    case cellsLost = "cells-lost"
    /// Only the other application can open it.
    case locked
    /// It is in the cloud of the other application, and not on this device.
    case notHere = "not-here"
    /// The same for a file of a memo that came.
    case fileNotHere = "file-not-here"
    /// A table of a memo that came.
    case tableUnreadable = "table-unreadable"
}

public struct ImportLeft: Codable, Hashable, Sendable {
    public var name: String
    public var reason: ImportReason
    public var count: Int?

    init(_ name: String, _ reason: ImportReason, count: Int? = nil) { (self.name, self.reason, self.count) = (name, reason, count) }
}

/// What a file has. It stays where it is until somebody needs it.
enum FileContent: Sendable {
    case disk(URL)
    case packed(ArchiveReader, UInt64)
    /// Letters of Evernote.
    case encoded(Substring)

    func read() throws -> Data {
        switch self {
        case .disk(let url): try Data(contentsOf: url, options: .mappedIfSafe)
        case .packed(let archive, let index): try archive.read(index: index)
        case .encoded(let letters):
            try Data(base64Encoded: String(letters), options: .ignoreUnknownCharacters) ?? { throw ArchiveError.Unreadable }()
        }
    }

    /// Gives a file on this device. One that was made for it is in `folder`.
    func place(in folder: URL, _ name: String) throws -> URL {
        if case .disk(let url) = self { return url }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appending(path: "\(UUID().uuidString)-\(ArchivePath.safeName(name))")
        if case .packed(let archive, let index) = self { try archive.unpack(index: index, path: target.path) } else { try read().write(to: target) }
        return target
    }
}

struct ArchiveFile: Sendable {
    var path: String
    var modifiedAt: Date?
    /// Whether it came in an archive.
    var isPacked: Bool
    var content: FileContent
    var role: ChosenFile.Role?

    /// What the id of the memo or the file is made of.
    var key: String {
        switch role {
        case .memo(let id), .part(let id): id
        case nil: path
        }
    }
}

struct OpenedArchive: Sendable {
    var files: [ArchiveFile] = []
    var left: [ImportLeft] = []

    /// Notion puts archives into its archive.
    private static let maxDepth = 2

    /// What systems and applications keep for themselves.
    private static func isHidden(_ path: String) -> Bool {
        path.split(separator: "/").contains { $0.hasPrefix(".") || $0.lowercased() == "__macosx" }
            || ["thumbs.db", "desktop.ini"].contains(ArchivePath.name(path).lowercased())
    }

    /// Lists what is in the files that somebody has chosen, also in archives. Several archives get a folder of their own each.
    init(_ chosen: [ChosenFile]) {
        for file in chosen {
            let path = ArchivePath.tidy(file.path)
            if let role = file.role {
                files.append(ArchiveFile(path: path, modifiedAt: file.modifiedAt, isPacked: false, content: .disk(file.url), role: role))
            } else if ArchivePath.ending(path) == "zip" {
                open(path, in: chosen.count > 1 ? ArchivePath.withoutEnding(path) : "", 1) { try ArchiveReader.openFile(path: file.url.path) }
            } else if !Self.isHidden(path) {
                files.append(ArchiveFile(path: path, modifiedAt: file.modifiedAt, isPacked: false, content: .disk(file.url)))
            }
        }
    }

    private mutating func open(_ path: String, in folder: String, _ depth: Int, _ read: () throws -> ArchiveReader) {
        do {
            let archive = try read()
            for entry in try archive.entries() {
                let name = Self.decode(entry.name).replacing("\\", with: "/")
                if Self.isHidden(name) { continue }
                let entryPath = ArchivePath.tidy("\(folder)/\(name)")
                if ArchivePath.ending(entryPath) == "zip", depth < Self.maxDepth {
                    open(entryPath, in: ArchivePath.folder(entryPath), depth + 1) { try ArchiveReader.openData(data: archive.read(index: entry.index)) }
                } else {
                    files.append(ArchiveFile(path: entryPath, modifiedAt: entry.modifiedAt?.date, isPacked: true, content: .packed(archive, entry.index)))
                }
            }
        } catch ArchiveError.Encrypted {
            left.append(ImportLeft(ArchivePath.name(path), .encrypted))
        } catch {
            left.append(ImportLeft(ArchivePath.name(path), .unreadable))
        }
    }

    /// Archives from a Korean computer do not say in which letters the names are.
    private static func decode(_ name: Data) -> String { CsvTable.decode(name) ?? String(decoding: name, as: UTF8.self) }
}

extension ArchiveTime {
    init(_ date: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        self.init(
            year: UInt16(clamping: parts.year ?? 1980), month: UInt8(clamping: parts.month ?? 1), day: UInt8(clamping: parts.day ?? 1),
            hour: UInt8(clamping: parts.hour ?? 0), minute: UInt8(clamping: parts.minute ?? 0), second: UInt8(clamping: parts.second ?? 0))
    }

    /// In the time of this device, because the archive does not say in which it is.
    var date: Date? {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: Int(year), month: Int(month), day: Int(day), hour: Int(hour), minute: Int(minute), second: Int(second)))
    }
}
