import Foundation
import MemoCore

/// What several people can change at once, such as a table. It is kept as objects that name each other by their places.
struct NotesObjects {
    private let objects: [WireMessage]
    private let keys: [String]
    private let ids: [ArraySlice<UInt8>]

    init(packed data: Data) throws {
        guard let store = WireMessage(packed: data)?.message(2)?.message(3) else { throw ArchiveError.Unreadable }
        (objects, keys, ids) = (store.messages(3), store.texts(4), store.lists(6))
    }

    private func object(_ reference: WireMessage?) -> WireMessage? {
        guard let place = reference?.number(6), objects.indices.contains(place) else { return nil }
        return objects[place]
    }

    /// The names of what stands in a list, in its order.
    var names: [String] {
        func name(_ object: WireMessage?) -> String? { object?.message(13)?.messages(3).lazy.compactMap { $0.message(2)?.text(4) }.first }
        let listed = objects.lazy.compactMap { $0.message(5) }.first.map { list in list.messages(1).compactMap { name(object($0.message(2))) } } ?? []
        return listed.isEmpty ? objects.compactMap { name($0) } : listed
    }

    /// The id that an object stands for.
    private func id(_ reference: WireMessage?) -> ArraySlice<UInt8>? {
        guard let place = object(reference)?.message(13)?.messages(3).first?.message(2)?.number(2), ids.indices.contains(place) else { return nil }
        return ids[place]
    }

    /// Where each row or column stands.
    private func places(_ set: WireMessage?) -> (of: [ArraySlice<UInt8>: Int], count: Int) {
        let ordering = set?.message(16)?.message(1)
        let order = ordering?.message(1)?.messages(2).compactMap { $0.bytes(2) } ?? []
        let standing = Dictionary(order.enumerated().map { ($0.element, $0.offset) }) { first, _ in first }
        var places: [ArraySlice<UInt8>: Int] = [:]
        for one in ordering?.message(2)?.messages(1) ?? [] {
            if let key = id(one.message(1)), let value = id(one.message(2)), let place = standing[key] { places[value] = place }
        }
        return (places, order.count)
    }

    /// The cells of a table, row by row. There are none when this is no table.
    func readTable() -> [[NotesText?]] {
        func part(_ root: WireMessage, _ key: String) -> WireMessage? {
            root.messages(3).first { $0.number(1).map { keys.indices.contains($0) && keys[$0] == key } == true }.flatMap { object($0.message(2)) }
        }
        let root = objects.lazy.compactMap { $0.message(13) }.first { root in ["crRows", "crColumns", "cellColumns"].allSatisfy { part(root, $0) != nil } }
        guard let root, let cells = part(root, "cellColumns")?.message(6) else { return [] }
        let (rows, columns) = (places(part(root, "crRows")), places(part(root, "crColumns")))
        var table = [[NotesText?]](repeating: Array(repeating: nil, count: columns.count), count: rows.count)
        for column in cells.messages(1) {
            guard let place = id(column.message(1)).flatMap({ columns.of[$0] }) else { continue }
            for row in object(column.message(2))?.message(6)?.messages(1) ?? [] {
                guard let line = id(row.message(1)).flatMap({ rows.of[$0] }), let text = object(row.message(2))?.message(10) else { continue }
                table[line][place] = NotesText(text)
            }
        }
        return table
    }
}
