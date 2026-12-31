import Foundation

/// How the rows of a source look when they are open as pages.
public struct RowLayout: Hashable, Sendable {
    /// Where the other properties stand.
    public enum Place: String, Sendable, CaseIterable { case top, side }
    /// Whether an open row shows a property.
    public enum Visibility: String, Sendable, CaseIterable {
        case shown
        case hiddenWhenEmpty = "hidden_when_empty"
        case hidden
    }

    /// How many properties can stand large below the title.
    public static let maxPinned = 4

    public var pinned: [String]
    public var place: Place

    public init(pinned: [String], place: Place) { (self.pinned, self.place) = (pinned, place) }

    init(_ json: JSON) {
        pinned = json["pinned"].strings ?? []
        place = json["place"].string.flatMap(Place.init) ?? .top
    }

    public var json: JSON { ["pinned": .array(pinned.map(JSON.string)), "place": .string(place.rawValue)] }
}

/// What a template leaves open until somebody makes a row of it.
public enum TemplateFilling: String, Sendable, CaseIterable {
    case today, now, me

    public static func choices(for type: PropertyType?) -> [TemplateFilling] {
        switch type {
        case .date: [.today, .now]
        case .person: [.me]
        default: []
        }
    }
}

extension MemoSource {
    public var rowLayout: RowLayout { RowLayout(settings["page"]) }
    /// What can stand below the title. The title does already.
    public var pageProperties: [MemoProperty] { shownProperties.filter { $0.type != .title } }

    /// What stands below the title, in the order that the user has chosen.
    public var pinnedProperties: [MemoProperty] {
        let properties = pageProperties
        return rowLayout.pinned.compactMap { id in properties.first { $0.id == id } }
    }

    public func visibility(of propertyId: String) -> RowLayout.Visibility {
        settings["layout"][propertyId].string.flatMap(RowLayout.Visibility.init) ?? .shown
    }

    /// Whether an open row shows a property without a press.
    public func shows(_ property: MemoProperty, in page: MemoPage) -> Bool {
        switch visibility(of: property.id) {
        case .shown: true
        case .hidden: false
        case .hiddenWhenEmpty: page.value(of: property) != nil
        }
    }

    public func filling(of propertyId: String, in templateId: String) -> TemplateFilling? {
        settings["templates"][templateId][propertyId].string.flatMap(TemplateFilling.init)
    }

    /// The fillings of all templates once one of them has changed. `nil` leaves a property as the template has it.
    public func fillings(setting propertyId: String, of templateId: String, to filling: TemplateFilling?) -> JSON {
        let all = settings["templates"].object ?? [:]
        var own = all[templateId]?.object ?? [:]
        own[propertyId] = filling.map { .string($0.rawValue) }
        return JSON.object(all).merging([templateId: .object(own)])
    }
}
