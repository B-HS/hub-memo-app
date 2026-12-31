/// Rows that a relation is to lead to, and rows that it is not to lead to anymore.
public struct RelationChange: Codable, Hashable, Sendable {
    public var add: [String]
    public var remove: [String]

    public init(add: [String] = [], remove: [String] = []) {
        self.add = add
        self.remove = remove
    }

    /// What has to change so that a relation leads to `after`.
    public init(from before: [String], to after: [String]) {
        self.init(add: after.filter { !before.contains($0) }, remove: before.filter { !after.contains($0) })
    }

    public var json: JSON { ["add": .array(add.map(JSON.string)), "remove": .array(remove.map(JSON.string))] }
}

extension SourceMap {
    func property(_ id: String) -> MemoProperty? { values.lazy.flatMap(\.properties).first { $0.id == id } }

    /// The same relation as the rows on its other side show it.
    public func otherSide(of relation: MemoProperty) -> MemoProperty? {
        values.lazy.flatMap(\.properties).first { $0.deletedAt == nil && ($0.id == relation.mirrorOf || $0.mirrorOf == relation.id) }
    }
}

extension MemoPage {
    public func related(by propertyId: String) -> [String] { values[propertyId]?["relation"].strings ?? [] }

    fileprivate mutating func relate(_ propertyId: String, to ids: [String]) {
        values[propertyId] = ids.isEmpty ? nil : ["relation": .array(ids.map(JSON.string))]
    }
}

extension PageMap {
    /// Lets relations of a row lead to other rows, and shows it on both sides, as the hub will.
    mutating func changeRelations(of pageId: String, _ changes: [String: RelationChange], in sources: SourceMap) {
        for (propertyId, change) in changes.sorted(by: { $0.key < $1.key }) { changeRelation(of: pageId, propertyId, change, in: sources) }
    }

    private mutating func changeRelation(of pageId: String, _ propertyId: String, _ change: RelationChange, in sources: SourceMap) {
        let relation = sources.property(propertyId)
        let other = relation.flatMap(sources.otherSide)
        let before = self[pageId]?.related(by: propertyId) ?? []
        let wanted = before.filter { !change.remove.contains($0) } + change.add.filter { !before.contains($0) }
        let after = relation?.config["isSingle"].bool == true ? Array(wanted.suffix(1)) : wanted
        self[pageId]?.relate(propertyId, to: after)
        guard let other else { return }

        let moved = RelationChange(from: before, to: after)
        for id in moved.remove { unrelate(id, other.id, from: pageId) }
        for id in moved.add {
            let former = (self[id]?.related(by: other.id) ?? []).filter { $0 != pageId }
            guard other.config["isSingle"].bool == true else {
                self[id]?.relate(other.id, to: former + [pageId])
                continue
            }
            for formerId in former { unrelate(formerId, propertyId, from: id) }
            self[id]?.relate(other.id, to: [pageId])
        }
    }

    private mutating func unrelate(_ pageId: String, _ propertyId: String, from otherId: String) {
        let left = (self[pageId]?.related(by: propertyId) ?? []).filter { $0 != otherId }
        self[pageId]?.relate(propertyId, to: left)
    }
}
