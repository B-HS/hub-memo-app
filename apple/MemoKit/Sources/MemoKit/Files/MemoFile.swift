import Foundation

public enum FileKind: String, Codable, CaseIterable, Sendable {
    case image, video, audio, pdf, scan, drawing, file

    public init(from decoder: any Decoder) throws {
        self = FileKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .file
    }

    public init(mimeType: String) {
        let group = mimeType.prefix { $0 != "/" }
        self = [.image, .video, .audio].first { $0.rawValue == group } ?? (mimeType == "application/pdf" ? .pdf : .file)
    }

    var isPicture: Bool { [.image, .scan, .drawing].contains(self) }
}

/// What a block shows of a file, also of one that only this device has.
public struct FileInfo: Codable, Hashable, Sendable {
    private static let maxNameLength = 255

    public var kind: FileKind
    public var name: String
    /// This and the size are missing when the content is gone.
    public var mimeType: String?
    public var sizeBytes: Int?
    public var width: Int?
    public var height: Int?
    public var durationMs: Int?

    public init(
        kind: FileKind, name: String, mimeType: String? = nil, sizeBytes: Int? = nil, width: Int? = nil, height: Int? = nil, durationMs: Int? = nil
    ) {
        self.kind = kind
        self.name = Self.shorten(name)
        self.mimeType = mimeType
        self.sizeBytes = sizeBytes
        self.width = width
        self.height = height
        self.durationMs = durationMs
    }

    private static func shorten(_ name: String) -> String {
        guard name.count > maxNameLength else { return name }
        let last = name.split(separator: ".", omittingEmptySubsequences: false).last ?? ""
        let ending = name.contains(".") && (1...16).contains(last.count) ? ".\(last)" : ""
        return name.prefix(maxNameLength - ending.count) + ending
    }

    public var isPDF: Bool { kind == .pdf || mimeType == "application/pdf" }

    /// The block for the file. A picture that this device cannot open is shown as a file.
    public func block(_ fileId: String) -> JSON {
        let id = JSON.string(fileId)
        return switch kind {
        case .image where width != nil: ["type": "image", "attrs": ["fileId": id]]
        case .video: ["type": "video", "attrs": ["fileId": id]]
        case .audio: ["type": "audio", "attrs": ["fileId": id]]
        default: ["type": "file", "attrs": ["fileId": id, "name": .string(name)]]
        }
    }

    /// Whether this device keeps what was seen.
    var isKept: Bool { (sizeBytes ?? .max) <= (kind.isPicture ? 20 : 2) * 1_048_576 }
}

/// A file as the hub knows it.
public struct MemoFile: Decodable, Identifiable, Sendable {
    public var id: String
    public var info: FileInfo
    /// `ready` once the content has arrived at the hub, and missing when it is gone.
    public var status: String?
    /// A small picture as a `data:` address.
    public var thumbnail: String?
    /// Whether a device has read or heard something in it.
    public var hasText: Bool
    public var pageIds: [String]
    public var createdAt: String
    /// Leads to the content for five minutes.
    public var url: String?

    private enum CodingKeys: CodingKey { case id, status, thumbnail, hasText, pageIds, createdAt, url }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        info = try FileInfo(from: decoder)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        thumbnail = try container.decodeIfPresent(String.self, forKey: .thumbnail)
        hasText = try container.decodeIfPresent(Bool.self, forKey: .hasText) ?? false
        pageIds = try container.decodeIfPresent([String].self, forKey: .pageIds) ?? []
        createdAt = try container.decodeIfPresent(String.self, forKey: .createdAt) ?? ""
        url = try container.decodeIfPresent(String.self, forKey: .url)
    }
}

/// A file that this device has. Its content lies beside the database.
struct StoredFile: Codable, Sendable {
    var id: String
    var info: FileInfo
    /// Of a memo of somebody else, who then has the file.
    var pageId: String?
    var isWaiting: Bool

    /// The ending tells players and viewers what they get.
    var fileName: String {
        let ending = info.name.contains(".") ? info.name.split(separator: ".").last.map(String.init) ?? "" : ""
        let isPlain = (1...16).contains(ending.count) && ending.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return isPlain ? "\(id).\(ending.lowercased())" : id
    }
}

/// What is said in a part of a sound.
public struct SpokenPart: Codable, Hashable, Sendable {
    public var startMs: Double
    public var endMs: Double
    public var text: String

    public init(startMs: Double, endMs: Double, text: String) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}
