import MemoCore

/// What can be done with the items of a checklist and of the lists in them.
public enum ChecklistAction: String, CaseIterable, Sendable {
    case checkAll, uncheckAll, moveChecked, removeChecked

    /// Changes a list. `nil` stands for one without items left.
    public func change(_ list: JSON) -> JSON? {
        var items = list["content"].array ?? []
        let isChecked = { (item: JSON) in item["attrs"]["checked"].bool == true }
        switch self {
        case .checkAll, .uncheckAll:
            items = items.map { item in item.merging(["attrs": (item["attrs"].isNull ? [:] : item["attrs"]).merging(["checked": .bool(self == .checkAll)])]) }
        case .moveChecked: items = items.filter { !isChecked($0) } + items.filter(isChecked)
        case .removeChecked: items = items.filter { !isChecked($0) }
        }
        guard !items.isEmpty else { return nil }
        let changed = items.map { item in
            let children = (item["content"].array ?? []).compactMap { $0["type"].string == "taskList" ? change($0) : $0 }
            return item.merging(["content": .array(children)])
        }
        return list.merging(["content": .array(changed)])
    }
}

extension BodyText {
    /// The items of the list that a line lies in at some depth, each with all of its lines.
    public func items(at index: Int, depth: Int) -> [Range<Int>] {
        guard lines[index].path.count > depth, let list = lines[index].path[depth].list else { return [] }
        /// Whether the line is in the same list as the line below it.
        func isJoined(_ upper: Int, _ lower: Int) -> Bool {
            guard lines.indices.contains(upper), lines.indices.contains(lower) else { return false }
            guard lines[upper].path.count > depth, lines[lower].path.count > depth else { return false }
            let (above, below) = (lines[upper].path, lines[lower].path)
            guard above[..<depth].map(\.key) == below[..<depth].map(\.key), below[depth].list == list else { return false }
            return above[depth].key == below[depth].key || above[depth].list == list && below[depth].place > 0
        }
        var start = index
        while isJoined(start - 1, start) { start -= 1 }
        var items: [Range<Int>] = []
        var place = start
        repeat {
            let item = range(within: lines[place].path[depth].key, from: place)
            items.append(item)
            place = item.upperBound
        } while isJoined(place - 1, place)
        return items
    }

    /// The whole block of a line among those that a memo, a quote or something else like it holds. A list is one of them with all its items.
    public func block(at index: Int) -> BodyUnit {
        let path = lines[index].path
        let depth = (path.lastIndex { $0.list == nil } ?? -1) + 1
        let items = items(at: index, depth: depth)
        return BodyUnit(lines: (items.first?.lowerBound ?? index)..<(items.last?.upperBound ?? index + 1), depth: depth)
    }
}
