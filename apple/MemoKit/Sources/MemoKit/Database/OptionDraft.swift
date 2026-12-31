import Foundation

/// An option while the user writes it.
public struct OptionDraft: Hashable, Sendable, Identifiable {
    public let id: String
    public var name: String
    public var color: OptionColor?
    public var group: StatusGroup?
    public var position: String
    public let isNew: Bool

    public init(_ option: PropertyOption) {
        (id, name, color, group, position, isNew) = (option.id, option.name, option.color, option.group, option.position, false)
    }

    public init(name: String = "", color: OptionColor?, group: StatusGroup?, position: String) {
        (id, self.name, self.color, self.group, self.position, isNew) = (UUID().uuidString.lowercased(), name, color, group, position, true)
    }

    fileprivate var key: String { said.lowercased() }
    /// The name without what stands around it.
    public var said: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    public var json: JSON {
        ["id": .string(id), "name": .string(said), "color": .optional(color?.rawValue), "group": .optional(group?.rawValue), "position": .string(position)]
    }
}

/// What the hub has to do for the options of a property to become what the user has written.
public enum OptionStep: Hashable, Sendable {
    case remove(String)
    case change(String, [String: JSON])
    case add(JSON)
}

extension [OptionDraft] {
    /// The options that say how far something has come, with one for each group.
    public static func status(_ names: [StatusGroup: String]) -> [OptionDraft] {
        let colors: [StatusGroup: OptionColor] = [.todo: .gray, .inProgress: .blue, .complete: .green]
        return StatusGroup.allCases.enumerated().map { index, group in
            OptionDraft(name: names[group] ?? "", color: colors[group], group: group, position: "a\(index)")
        }
    }

    /// A new option comes last, in the color that follows the last one.
    public func adding(_ group: StatusGroup?) -> [OptionDraft] {
        let colors = OptionColor.allCases
        let index = last?.color.flatMap(colors.firstIndex).map { ($0 + 1) % colors.count } ?? 0
        return self + [OptionDraft(color: colors[index], group: group, position: Position.after(last?.position))]
    }

    /// Puts one option somewhere else. Only that one gets another place.
    public func placing(_ from: Int, at to: Int) -> [OptionDraft] {
        guard indices.contains(from) else { return self }
        var next = self
        var moved = next.remove(at: from)
        moved.position = Position.between(next.indices.contains(to - 1) ? next[to - 1].position : nil, next.indices.contains(to) ? next[to].position : nil)
        next.insert(moved, at: Swift.min(to, next.count))
        return next
    }

    /// Whether an earlier option has the same name, so that the two become one.
    public func hasEarlierNamesake(_ index: Int) -> Bool {
        let key = self[index].key
        return !key.isEmpty && prefix(index).contains { $0.key == key }
    }

    /// The options that are new and have a name of their own.
    public var new: [JSON] {
        indices.filter { self[$0].isNew && !self[$0].said.isEmpty && !hasEarlierNamesake($0) }.map { index in
            .object((self[index].json.object ?? [:]).filter { $0.key != "group" || !$0.value.isNull })
        }
    }

    /// In an order that lets a name change hands.
    public func steps(from options: [PropertyOption]) -> [OptionStep] {
        let removed = options.filter { option in !contains { $0.id == option.id } }.map { OptionStep.remove($0.id) }
        let changed = compactMap { draft -> OptionStep? in
            guard let option = options.first(where: { $0.id == draft.id }) else { return nil }
            var changes: [String: JSON] = [:]
            if draft.said != option.name { changes["name"] = .string(draft.said) }
            if draft.color != option.color { changes["color"] = .optional(draft.color?.rawValue) }
            if let group = draft.group, group != option.group { changes["group"] = .string(group.rawValue) }
            if draft.position != option.position { changes["position"] = .string(draft.position) }
            return changes.isEmpty ? nil : .change(draft.id, changes)
        }
        return removed + changed + new.map(OptionStep.add)
    }
}

extension PropertyType {
    /// Whether new rows can begin with something in a property of this type.
    public var hasDefault: Bool {
        [.text, .number, .select, .multiSelect, .status, .date, .person, .checkbox, .url, .email, .phone].contains(self)
    }

    /// Takes away a default that says nothing, and options that are not there any more, because the hub refuses both.
    public func cleanDefault(_ config: JSON, optionIds: Set<String>) -> JSON {
        guard let said = RowValue(config["default"]) else { return config.without("default") }
        let value: RowValue? =
            switch said {
            case .select(let id), .status(let id): optionIds.contains(id) ? said : nil
            case .multiSelect(let ids): ids.filter(optionIds.contains).isEmpty ? nil : .multiSelect(ids.filter(optionIds.contains))
            case .checkbox(let isOn): isOn ? said : nil
            case .person(let ids): ids.isEmpty ? nil : said
            case .text, .url, .email, .phone: said.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : said
            default: said
            }
        guard hasDefault, let value else { return config.without("default") }
        return config.merging(["default": value.json])
    }
}

extension JSON {
    /// The same object without one of its parts.
    public func without(_ name: String) -> JSON { object.map { .object($0.filter { $0.key != name }) } ?? self }
    /// Without the parts that say nothing, for a hub that wants them left out.
    public var withoutNulls: JSON { object.map { .object($0.filter { !$0.value.isNull }) } ?? self }
}
