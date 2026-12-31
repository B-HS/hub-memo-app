import Foundation

/// How the rows of a database are made. A change replaces its settings as a whole, so what the app does not know is kept.
public struct MemoSource: RawObject, Identifiable {
    public var raw: JSON { didSet { properties = Self.readProperties(raw) } }
    public private(set) var properties: [MemoProperty]

    public init(raw: JSON) {
        self.raw = raw
        properties = Self.readProperties(raw)
    }

    private static func readProperties(_ raw: JSON) -> [MemoProperty] {
        (raw["properties"].array ?? []).map(MemoProperty.init).filter { $0.type != nil }
    }

    public var id: String { raw["id"].string ?? "" }
    public var databaseId: String { raw["databaseId"].string ?? "" }
    public var title: String { raw["title"].string ?? "" }
    public var position: String { raw["position"].string ?? "" }
    public var trashedAt: String? { raw["trashedAt"].string }
    public var settings: JSON { raw["settings"] }
}

public struct MemoProperty: RawObject, Identifiable {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var id: String { raw["id"].string ?? "" }
    public var name: String { raw["name"].string ?? "" }
    public var type: PropertyType? { raw["type"].string.flatMap(PropertyType.init) }
    public var description: String? { raw["description"].string }
    public var config: JSON { raw["config"] }
    /// Only the app sets this, for a property that it shows as the type of what it comes to. Nobody writes into it.
    public var madeBy: PropertyType? { raw["madeBy"].string.flatMap(PropertyType.init) }
    public var position: String { raw["position"].string ?? "" }
    /// The relation of another source that this one shows from the other side.
    public var mirrorOf: String? { raw["mirrorOf"].string }
    /// Deleted ones can be brought back for a while.
    public var deletedAt: String? { raw["deletedAt"].string }
    public var options: [PropertyOption] { (raw["options"].array ?? []).map(PropertyOption.init) }
}

public enum PropertyType: String, CaseIterable, Sendable {
    case title, text, number, select
    case multiSelect = "multi_select"
    case status, date, person, files, checkbox, url, email, phone, place, relation, rollup, formula
    case uniqueId = "unique_id"
    case createdTime = "created_time"
    case createdBy = "created_by"
    case editedTime = "edited_time"
    case editedBy = "edited_by"
    case button, verification
}

public enum StatusGroup: String, CaseIterable, Sendable {
    case todo
    case inProgress = "in_progress"
    case complete
}

public struct PropertyOption: RawObject, Identifiable {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var id: String { raw["id"].string ?? "" }
    public var name: String { raw["name"].string ?? "" }
    public var color: OptionColor? { raw["color"].string.flatMap(OptionColor.init) }
    /// Only options of a status have this.
    public var group: StatusGroup? { raw["group"].string.flatMap(StatusGroup.init) }
    public var position: String { raw["position"].string ?? "" }
}

/// One way to look at the rows of a source.
public struct MemoView: RawObject, Identifiable {
    public var raw: JSON
    public init(raw: JSON) { self.raw = raw }

    public var id: String { raw["id"].string ?? "" }
    /// The database, or the page with the view in its text.
    public var pageId: String { raw["pageId"].string ?? "" }
    public var sourceId: String? { raw["sourceId"].string }
    public var blockId: String? { raw["blockId"].string }
    public var name: String { raw["name"].string ?? "" }
    public var config: JSON { raw["config"] }
    public var position: String { raw["position"].string ?? "" }
    /// What the user has chosen only for themselves. It takes the place of what the view says.
    public var preference: JSON { raw["preference"] }
}

public typealias SourceMap = [String: MemoSource]
public typealias ViewMap = [String: MemoView]
