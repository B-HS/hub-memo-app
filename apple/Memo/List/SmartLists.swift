import MemoKit
import SwiftUI

/// What the hub has found for conditions that this device cannot check. A sidebar shows the number of the last visit and asks for nothing.
@Observable final class SmartLists {
    enum Status { case ready, loading, failed }

    private var ids: [MemoFilter: [String]] = [:]
    private var failed: Set<MemoFilter> = []
    private let hub: HubClient

    init(hub: HubClient) { self.hub = hub }

    /// The memos that fit some conditions.
    func list(_ filter: MemoFilter, in store: MemoStore) -> (pages: [MemoPage], status: Status) {
        let local = store.pages.list(filter, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn))
        if local.isCertain { return (local.pages, .ready) }
        guard let found = ids[filter] else { return ([], failed.contains(filter) || store.connection != .online ? .failed : .loading) }
        return (found.compactMap { store.pages[$0] }.filter(\.isListed), .ready)
    }

    /// `nil` where only the hub knows and has not been asked yet.
    func count(_ filter: MemoFilter, in store: MemoStore) -> Int? {
        let found = list(filter, in: store)
        return found.status == .ready ? found.pages.count : nil
    }

    func refresh(_ filter: MemoFilter, in store: MemoStore) async {
        guard store.connection == .online, !store.pages.list(filter, in: MemoCalendar(weekStartsOn: store.settings.weekStartsOn)).isCertain else { return }
        do {
            ids[filter] = try await hub.listPages(filter)
            failed.remove(filter)
        } catch {
            if !Task.isCancelled { failed.insert(filter) }
        }
    }
}
