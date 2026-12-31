extension PageMap {
    /// Finds what this device takes from the spaces of others, and which pages the user may not see anymore. The hub does not name those, so
    /// they are the ones that it has left out.
    func take(_ received: [ReceivedSpace], leaving leftSpaceIds: [String]) -> (pages: [MemoPage], deletedIds: Set<String>) {
        let pages = received.flatMap(\.pages)
        let sentIds = Set(pages.map(\.id))
        let removedIds = Set(received.flatMap(\.removed))
        let replacedIds = Set(leftSpaceIds + received.filter(\.isReset).map(\.spaceId))
        guard !received.isEmpty || !leftSpaceIds.isEmpty else { return ([], []) }

        let all = merging(pages.map { ($0.id, $0) }) { $1 }
        let gone = all.values.filter { page in
            guard let share = page.share else { return false }
            if replacedIds.contains(share.spaceId), !sentIds.contains(page.id) { return true }
            return !removedIds.isEmpty && all.wayUp(from: page.id).contains { removedIds.contains($0.id) }
        }
        return (pages, removedIds.union(gone.map(\.id)))
    }
}
