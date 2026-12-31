import MemoKit
import SwiftUI

/// The rows of a list that are chosen. What is not in the list anymore is not chosen either.
@Observable final class RowChoice {
    private(set) var isChoosing = false
    private var ids: Set<String> = []
    private var lastId: String?

    func chosen(of shown: [MemoPage]) -> [MemoPage] { isChoosing ? shown.filter { ids.contains($0.id) } : [] }
    func contains(_ id: String) -> Bool { isChoosing && ids.contains(id) }

    func start(_ ids: Set<String> = [], lastId: String? = nil) {
        isChoosing = true
        self.ids = ids
        self.lastId = lastId
    }

    /// From the row that is open to the one that was pressed.
    func startRange(from id: String?, to other: String, in shown: [MemoPage]) { start(Self.range(shown, id, other), lastId: other) }

    func toggle(_ id: String, isRange: Bool, in shown: [MemoPage]) {
        let changed = isRange ? Self.range(shown, lastId, id) : [id]
        if ids.contains(id) { ids.subtract(changed) } else { ids.formUnion(changed) }
        lastId = id
    }

    func finish() {
        isChoosing = false
        ids = []
        lastId = nil
    }

    private static func range(_ shown: [MemoPage], _ from: String?, _ to: String) -> Set<String> {
        guard let start = shown.firstIndex(where: { $0.id == from }), let end = shown.firstIndex(where: { $0.id == to }) else { return [to] }
        return Set(shown[min(start, end)...max(start, end)].map(\.id))
    }
}
