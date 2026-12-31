import MemoCore

/// A block that is moved as a whole: a paragraph, a table, or an item with everything below it.
public struct BodyUnit: Hashable, Sendable {
    public var lines: Range<Int>
    /// How many things the block lies in.
    public var depth: Int

    public init(lines: Range<Int>, depth: Int) {
        self.lines = lines
        self.depth = depth
    }
}

extension BodyText {
    /// The innermost block that a line belongs to. The first line of an item stands for the item, and the name of a block that folds for all of it.
    public func unit(at index: Int) -> BodyUnit {
        let line = lines[index]
        let isHead = line.item != nil || line.kind == "detailsSummary"
        guard isHead, let own = line.path.last else { return BodyUnit(lines: index..<(index + 1), depth: line.path.count) }
        return BodyUnit(lines: range(within: own.key, from: index), depth: line.path.count - 1)
    }

    /// The lines that lie in something, around one of them.
    public func range(within key: String, from index: Int) -> Range<Int> {
        let isInside = { (index: Int) in lines[index].path.contains { $0.key == key } }
        var (start, end) = (index, index + 1)
        while start > 0, isInside(start - 1) { start -= 1 }
        while end < lines.count, isInside(end) { end += 1 }
        return start..<end
    }

    /// Every block, in the order of the text.
    public var units: [BodyUnit] { lines.indices.map(unit(at:)) }

    /// The blocks that a selection reaches over, as one: the biggest blocks beside each other that have all of it.
    public func group(at selection: Range<Int>) -> BodyUnit {
        let chosen = lines(in: selection)
        guard chosen.count > 1 else { return unit(at: chosen.lowerBound) }
        let paths = lines[chosen].map { $0.path.map(\.key) }
        var depth = 0
        while let key = paths[0].dropFirst(depth).first, paths.allSatisfy({ $0.count > depth && $0[depth] == key }) { depth += 1 }
        // The text of an item does not go without the item.
        if depth > 0, let container = lines[chosen.lowerBound].path.dropFirst(depth - 1).first, container.list != nil, container.key == lines[chosen.lowerBound].key {
            depth -= 1
        }
        var (start, end) = (chosen.lowerBound, chosen.upperBound)
        if let first = lines[start].path.dropFirst(depth).first { start = range(within: first.key, from: start).lowerBound }
        if let last = lines[end - 1].path.dropFirst(depth).first { end = range(within: last.key, from: end - 1).upperBound }
        return BodyUnit(lines: start..<end, depth: depth)
    }

    /// The block that blocks change places with when they go one step up or down.
    public func neighbor(of unit: BodyUnit, isDown: Bool) -> BodyUnit? {
        let index = isDown ? unit.lines.upperBound : unit.lines.lowerBound - 1
        guard lines.indices.contains(index) else { return nil }
        let own = lines[unit.lines.lowerBound].path.prefix(unit.depth).map(\.key)
        let other = lines[index].path.map(\.key)
        guard other.count >= own.count, Array(other.prefix(own.count)) == own else { return nil }
        guard let container = lines[index].path.dropFirst(unit.depth).first else {
            // Above the first block in an item is the text of the item, which stays there.
            return !isDown && lines[index].item != nil ? nil : BodyUnit(lines: index..<(index + 1), depth: unit.depth)
        }
        return BodyUnit(lines: range(within: container.key, from: index), depth: unit.depth)
    }
}
