import Foundation

/// A state of a memo that the hub has kept.
public struct MemoVersion: Decodable, Hashable, Identifiable, Sendable {
    public enum Reason: String, Sendable {
        /// Left when somebody stopped writing.
        case auto
        case manual
        /// Left before another version took its place.
        case restore
    }

    public var id: String
    public var reason: Reason
    public var name: String?
    public var title: String
    public var userName: String?
    public var createdAt: String

    private enum CodingKeys: String, CodingKey { case id, reason, name, title, userName, createdAt }

    public init(id: String, reason: Reason = .auto, name: String? = nil, title: String = "", userName: String? = nil, createdAt: String) {
        self.id = id
        self.reason = reason
        self.name = name
        self.title = title
        self.userName = userName
        self.createdAt = createdAt
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        reason = Reason(rawValue: container.read(.reason, or: "")) ?? .auto
        name = container.read(.name)
        title = container.read(.title, or: "")
        userName = container.read(.userName)
        createdAt = try container.decode(String.self, forKey: .createdAt)
    }
}

/// Something that was done with a page.
public struct MemoActivity: Decodable, Hashable, Sendable {
    /// What the app has words for. The hub may tell of more, which the list leaves out.
    public enum Kind: String, Sendable {
        case created, edited, renamed, moved, trashed, restored, archived, unarchived, published, unpublished
        case versionRestored = "version_restored"
    }

    public var kind: Kind?
    public var source: String
    /// The program that did it.
    public var tokenName: String?
    public var userName: String?
    public var startedAt: String
    public var endedAt: String

    private enum CodingKeys: String, CodingKey { case kind, source, tokenName, userName, startedAt, endedAt }

    public init(kind: Kind, source: String = "app", tokenName: String? = nil, userName: String? = nil, at moment: String) {
        self.kind = kind
        self.source = source
        self.tokenName = tokenName
        self.userName = userName
        (startedAt, endedAt) = (moment, moment)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = Kind(rawValue: container.read(.kind, or: ""))
        source = container.read(.source, or: "")
        tokenName = container.read(.tokenName)
        userName = container.read(.userName)
        startedAt = try container.decode(String.self, forKey: .startedAt)
        endedAt = try container.decode(String.self, forKey: .endedAt)
    }
}

public enum HistoryEntry: Decodable, Hashable, Sendable {
    case version(MemoVersion)
    case activity(MemoActivity)

    private enum CodingKeys: String, CodingKey { case type }

    public init(from decoder: any Decoder) throws {
        let type = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .type)
        self = type == "version" ? .version(try MemoVersion(from: decoder)) : .activity(try MemoActivity(from: decoder))
    }

    public var version: MemoVersion? {
        guard case .version(let version) = self else { return nil }
        return version
    }
}

/// One line of the list of what was done with a memo.
public struct HistoryRow: Hashable, Identifiable, Sendable {
    public enum Kind: Hashable, Sendable {
        case now
        case version(MemoVersion)
        case activity(MemoActivity, MemoActivity.Kind)
    }

    public var id: String
    public var time: String
    public var kind: Kind
}

public struct HistoryDay: Hashable, Identifiable, Sendable {
    public var day: String
    public var rows: [HistoryRow]
    public var id: String { rows.first?.id ?? day }
}

extension [HistoryEntry] {
    public var versions: [MemoVersion] { compactMap(\.version) }

    /// The version that a version is compared with.
    public func versionBefore(_ id: String) -> MemoVersion? {
        let versions = versions
        guard let index = versions.firstIndex(where: { $0.id == id }), index + 1 < versions.count else { return nil }
        return versions[index + 1]
    }

    /// What the list shows, with the memo as it is now at the top. Writing in the app is told by the versions that it leaves, so only programs
    /// that write are named.
    public func days(editedAt: String) -> [HistoryDay] {
        let rows = compactMap { entry -> HistoryRow? in
            switch entry {
            case .version(let version): return HistoryRow(id: version.id, time: version.createdAt, kind: .version(version))
            case .activity(let activity):
                guard let kind = activity.kind, kind != .edited || activity.source != "app" else { return nil }
                return HistoryRow(id: "\(kind.rawValue)-\(activity.startedAt)", time: activity.endedAt, kind: .activity(activity, kind))
            }
        }
        let last = rows.first?.time ?? ""
        let isLater = (Moment.read(last) ?? .distantPast) > (Moment.read(editedAt) ?? .distantPast)
        let now = HistoryRow(id: "now", time: isLater ? last : editedAt, kind: .now)

        var days: [HistoryDay] = []
        for row in [now] + rows {
            let day = Moment.day(row.time)
            if days.last?.day == day { days[days.count - 1].rows.append(row) } else { days.append(HistoryDay(day: day, rows: [row])) }
        }
        return days
    }
}
