import Foundation

public enum PageKind: String, Codable, Sendable {
    case page, folder
    case smartFolder = "smart_folder"
    case database
}

public enum SortField: String, Codable, CaseIterable, Sendable {
    case editedAt, createdAt, title
}

public enum SortDirection: String, Codable, Sendable, CaseIterable {
    case asc, desc
}

public struct MemoSort: Codable, Hashable, Sendable {
    public var field: SortField
    public var direction: SortDirection

    public init(field: SortField, direction: SortDirection) {
        self.field = field
        self.direction = direction
    }

    /// The direction that a user expects of a field: the newest first, and titles from the first letter.
    public init(_ field: SortField) {
        self.init(field: field, direction: field == .title ? .asc : .desc)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        field = try container.decode(SortField.self, forKey: .field)
        direction = container.read(.direction, or: .asc)
    }

    public var json: JSON { ["field": .string(field.rawValue), "direction": .string(direction.rawValue)] }
}

public enum PageFont: String, CaseIterable, Sendable {
    case standard = "default"
    case serif, mono
}

/// What is behind the text, as on the paper of a notebook.
public enum PagePaper: String, CaseIterable, Sendable {
    case none, lines, wideLines, grid, wideGrid
}

/// How the text of a memo looks, or the list of a folder. A change replaces all of it, so what the app does not know is kept.
public struct PageStyle: RawObject {
    public var raw: JSON
    public init(raw: JSON = [:]) { self.raw = raw }

    public var font: PageFont { raw["font"].string.flatMap(PageFont.init) ?? .standard }
    public var isSmall: Bool { raw["isSmall"].bool ?? false }
    /// The text takes the whole width of its column.
    public var isWide: Bool { raw["isWide"].bool ?? false }
    public var paper: PagePaper { raw["paper"].string.flatMap(PagePaper.init) ?? .none }
    public var sort: MemoSort? { raw["sort"].read() }
    public var groupsByDate: Bool? { raw["groupsByDate"].bool }
    /// Whether the memos in a folder show as cards.
    public var isGallery: Bool { raw["isGallery"].bool ?? false }
}

public enum OptionColor: String, Codable, CaseIterable, Sendable {
    case gray, brown, orange, yellow, green, blue, purple, pink, red
}

/// Stands before the name of a page.
public enum PageIcon: Hashable, Sendable {
    case emoji(String)
    case symbol(name: String, color: OptionColor?)
    /// The whole picture, so that nobody has to ask another server for it.
    case picture(Data)

    public init?(_ json: JSON) {
        switch json["type"].string {
        case "emoji":
            guard let value = json["value"].string else { return nil }
            self = .emoji(value)
        case "symbol":
            guard let name = json["name"].string else { return nil }
            self = .symbol(name: name, color: json["color"].string.flatMap(OptionColor.init))
        case "picture":
            guard let address = json["data"].string, address.hasPrefix("data:image/"), let comma = address.firstIndex(of: ","),
                let data = Data(base64Encoded: String(address[address.index(after: comma)...]))
            else { return nil }
            self = .picture(data)
        default: return nil
        }
    }

    public var json: JSON {
        switch self {
        case .emoji(let value): ["type": "emoji", "value": .string(value)]
        case .symbol(let name, let color): ["type": "symbol", "name": .string(name), "color": .optional(color?.rawValue)]
        case .picture(let data):
            ["type": "picture", "data": .string("data:\(Self.mediaType(of: data));base64,\(data.base64EncodedString())")]
        }
    }

    private static func mediaType(of data: Data) -> String {
        switch data.first {
        case 0x89: "image/png"
        case 0xFF: "image/jpeg"
        default: "image/webp"
        }
    }
}

/// The picture above a page. `offset` is the part of a high one that shows, from its top at 0 to its bottom at 1.
public enum PageCover: Hashable, Sendable {
    case color(String)
    case file(id: String, offset: Double)
    case address(String, offset: Double)

    public init?(_ json: JSON) {
        let offset = json["offset"].number ?? 0
        switch json["type"].string {
        case "color":
            guard let color = json["color"].string else { return nil }
            self = .color(color)
        case "file":
            guard let id = json["fileId"].string else { return nil }
            self = .file(id: id, offset: offset)
        case "url":
            guard let address = json["url"].string else { return nil }
            self = .address(address, offset: offset)
        default: return nil
        }
    }

    public var json: JSON {
        switch self {
        case .color(let color): ["type": "color", "color": .string(color)]
        case .file(let id, let offset): ["type": "file", "fileId": .string(id), "offset": .number(offset)]
        case .address(let address, let offset): ["type": "url", "url": .string(address), "offset": .number(offset)]
        }
    }
}

/// What the hub has counted in the text.
public struct PageDigest: Codable, Hashable, Sendable {
    public var taskCount: Int
    public var doneCount: Int
    public var fileCount: Int
    /// The first picture.
    public var imageId: String?

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        taskCount = container.read(.taskCount, or: 0)
        doneCount = container.read(.doneCount, or: 0)
        fileCount = container.read(.fileCount, or: 0)
        imageId = container.read(.imageId)
    }
}

/// Somebody has looked whether what a memo says is still right. `until` is missing where that has no end.
public struct PageVerification: Codable, Hashable, Sendable {
    public var until: String?
    public var by: String?
    public var at: String?

    public init(until: String?, by: String?, at: String?) {
        self.until = until
        self.by = by
        self.at = at
    }
}

/// Which conversations about a page the user hears of. `replies` are those that the user is in, and `mentions` only those in which they are called.
public enum PageNotify: String, Codable, CaseIterable, Sendable {
    case all, replies, mentions, none
}

/// With what a memo is locked: the key of the vault that has wrapped the one of the memo.
public struct PageEncryption: Codable, Hashable, Sendable {
    public var keyId: String
    public var wrappedKey: String

    public init(keyId: String, wrappedKey: String) {
        self.keyId = keyId
        self.wrappedKey = wrappedKey
    }
}

/// Each of them may do what those before it may.
public enum MemoRole: String, Codable, CaseIterable, Sendable, Comparable {
    case none, viewer, commenter
    case contentEditor = "content_editor"
    case editor, manager, owner

    public static func < (left: Self, right: Self) -> Bool { left.rank < right.rank }
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }

    /// What others can be given.
    public static let granted: [MemoRole] = [.viewer, .commenter, .contentEditor, .editor, .manager]
}

public struct MemoPerson: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var image: String?

    public init(id: String, name: String, image: String?) {
        self.id = id
        self.name = name
        self.image = image
    }
}

/// Whose page it is, and what the user may do with it.
public struct PageShare: Codable, Hashable, Sendable {
    public var spaceId: String
    public var owner: MemoPerson
    public var role: MemoRole
}

/// A memo, a folder, a smart folder or a database, without the text.
public struct MemoPage: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var kind: PageKind = .page
    public var systemName: String?
    public var parentId: String?
    /// The source of a database whose row it is.
    public var sourceId: String?
    /// Counts the rows of the source. The hub gives it, so a new row waits for it.
    public var itemNumber: Int?
    /// Rows are made of it. It is no row itself.
    public var isTemplate = false
    /// What a row has in the properties of its source.
    public var values: [String: JSON] = [:]
    public var position: String
    public var title: String
    public var iconSource: JSON = .null
    public var coverSource: JSON = .null
    /// Where it was written, which only its owner sees.
    public var originSource: JSON = .null
    public var style: PageStyle?
    /// What a smart folder shows.
    public var filter: MemoFilter?
    public var favoritePosition: String?
    public var isPinned = false
    public var isReadOnly = false
    public var archivedAt: String?
    public var trashedAt: String?
    /// From then on the trash hides it. The hub deletes nothing by itself.
    public var expiresAt: String?
    public var trashRootId: String?
    /// The memo has an address of its own that others can open.
    public var isPublished = false
    /// The user has let others into the page itself.
    public var isShared = false
    /// Missing for the pages of the user.
    public var share: PageShare?
    /// Missing for a memo that is not locked. Of a locked one the hub knows no text.
    public var encryption: PageEncryption?
    public var documentRevision: Int?
    public var snippet: String?
    public var digest: PageDigest?
    /// The names of the tags in the text.
    public var tags: [String] = []
    /// Who has made it, and who has last changed it. Missing when the account is gone.
    public var createdBy: String?
    public var updatedBy: String?
    /// Who takes care of it.
    public var ownerId: String?
    public var verification: PageVerification?
    /// When the user last had it open, on any device.
    public var visitedAt: String?
    /// Missing for what is usual: everything for the owner, and the own conversations for others.
    public var notify: PageNotify?
    public var seq = 0
    public var createdAt: String
    public var updatedAt: String

    public init(id: String, kind: PageKind = .page, parentId: String? = nil, position: String, title: String, createdAt: String) {
        self.id = id
        self.kind = kind
        self.parentId = parentId
        self.position = position
        self.title = title
        self.createdAt = createdAt
        updatedAt = createdAt
    }

    public var icon: PageIcon? {
        get { PageIcon(iconSource) }
        set { iconSource = newValue?.json ?? .null }
    }

    public var cover: PageCover? {
        get { PageCover(coverSource) }
        set { coverSource = newValue?.json ?? .null }
    }

    public var origin: PageOrigin? { PageOrigin(originSource) }

    enum CodingKeys: String, CodingKey {
        case id, kind, systemName, parentId, sourceId, itemNumber, isTemplate, values, position, title
        case iconSource = "icon"
        case coverSource = "cover"
        case originSource = "origin"
        case style, filter, favoritePosition, isPinned, isReadOnly, archivedAt, trashedAt, expiresAt, trashRootId, isPublished, isShared
        case share, encryption, documentRevision, snippet, digest, tags, createdBy, updatedBy, ownerId, verification, visitedAt, notify, seq
        case createdAt, updatedAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = container.read(.kind, or: .page)
        systemName = container.read(.systemName)
        parentId = container.read(.parentId)
        sourceId = container.read(.sourceId)
        itemNumber = container.read(.itemNumber)
        isTemplate = container.read(.isTemplate, or: false)
        values = container.read(.values, or: [String: JSON]()).filter { !$0.value.isNull }
        position = try container.decode(String.self, forKey: .position)
        title = try container.decode(String.self, forKey: .title)
        iconSource = container.read(.iconSource, or: .null)
        coverSource = container.read(.coverSource, or: .null)
        originSource = container.read(.originSource, or: .null)
        style = container.read(.style)
        filter = container.read(.filter)
        favoritePosition = container.read(.favoritePosition)
        isPinned = container.read(.isPinned, or: false)
        isReadOnly = container.read(.isReadOnly, or: false)
        archivedAt = container.read(.archivedAt)
        trashedAt = container.read(.trashedAt)
        expiresAt = container.read(.expiresAt)
        trashRootId = container.read(.trashRootId)
        isPublished = container.read(.isPublished, or: false)
        isShared = container.read(.isShared, or: false)
        share = container.read(.share)
        encryption = container.read(.encryption)
        documentRevision = container.read(.documentRevision)
        snippet = container.read(.snippet)
        digest = container.read(.digest)
        tags = container.read(.tags, or: [])
        createdBy = container.read(.createdBy)
        updatedBy = container.read(.updatedBy)
        ownerId = container.read(.ownerId)
        verification = container.read(.verification)
        visitedAt = container.read(.visitedAt)
        notify = container.read(.notify)
        seq = container.read(.seq, or: 0)
        createdAt = try container.decode(String.self, forKey: .createdAt)
        updatedAt = try container.decode(String.self, forKey: .updatedAt)
    }
}

extension MemoPage {
    static let notesFolderName = "notes"

    public var isFolder: Bool { kind == .folder }
    public var isDatabase: Bool { kind == .database }
    public var isSmartFolder: Bool { kind == .smartFolder }
    /// Whether a page is in the space of the user, and not in that of somebody who shares it.
    public var isOwn: Bool { share == nil }
    /// A memo of its own, which belongs in the lists of memos. The rows of a database only belong there.
    public var isMemo: Bool { kind == .page && sourceId == nil }
    /// A memo that others are made of. Those of a database only make its rows.
    public var isMemoTemplate: Bool { isMemo && isTemplate && trashedAt == nil }
    /// Whether a page belongs in the lists, which is neither in the trash nor in the archive, and no template for others.
    public var isListed: Bool { trashedAt == nil && archivedAt == nil && !isTemplate }
    /// The folder that takes new memos. Every user has it, and it cannot be renamed, moved or deleted.
    public var isNotesFolder: Bool { systemName == Self.notesFolderName }
    public var isPlace: Bool { isFolder || isDatabase }
    public var isLocked: Bool { encryption != nil }

    /// What the user may do with a page. Whoever may change the content of a database may change its rows as a whole.
    public var role: MemoRole {
        guard let share else { return .owner }
        return share.role == .contentEditor && sourceId != nil ? .editor : share.role
    }

    public func allows(_ needed: MemoRole) -> Bool { role >= needed }
    public var isEditable: Bool { allows(.editor) }
    /// Whether the user can fill in rows, also without changing how a database is made.
    public var isFillable: Bool { allows(.contentEditor) }
    /// Whether the user may put pages into this one and take them out.
    public var takesPages: Bool { isEditable || (isDatabase && allows(.contentEditor)) }
    /// Whether others can be let into a page. Those that only the owner can read, and those that show other pages, are not for them.
    public var isShareable: Bool { systemName == nil && !isTemplate && !isSmartFolder && !isLocked }
    /// The page of somebody else that the user was invited to. What is below it came along.
    public var isInvited: Bool { !isOwn && parentId == nil }
    /// A page that the owner has let others into, or a page of somebody else.
    public var isSharedRoot: Bool { isOwn ? isShared : isInvited }

    /// Whether somebody else has changed a page since the user last had it open.
    public func hasNews(for userId: String?) -> Bool {
        guard let userId, let updatedBy, updatedBy != userId, trashedAt == nil, kind == .page else { return false }
        guard let visitedAt else { return true }
        return visitedAt < updatedAt
    }

    /// The day that a sorted list goes by. A list of titles still shows when they were edited.
    public func time(for field: SortField) -> String { field == .createdAt ? createdAt : updatedAt }
}

extension MemoPage {
    /// Whether the day until which a memo was checked has passed. That day itself still counts.
    public func isCheckOver(on today: String) -> Bool { verification?.until.map { $0.prefix(10) < today } ?? false }
}
