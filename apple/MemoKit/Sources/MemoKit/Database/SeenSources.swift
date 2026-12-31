import Foundation
import Observation

/// Rows with what rollups and formulas come to.
///
/// The app works out most rollups by itself. Formulas and what reads them come from the hub, whose last answer stays on this device for the time
/// without a connection.
@MainActor @Observable public final class SeenSources {
    private struct Request: Hashable {
        let sourceId: String
        let propertyIds: [String]
        /// Goes up with every change that the hub knows of. What the hub works out can be another one from then on.
        let version: Int
    }

    /// Formulas can depend on the time.
    private static let lifetime: TimeInterval = 60

    private let store: MemoStore
    private let hub: HubClient
    private var values: [String: HubValues] = [:]
    @ObservationIgnored private var answered: [String: (request: Request, at: Date)] = [:]
    @ObservationIgnored private var running: [String: Request] = [:]
    @ObservationIgnored private var remembered: Set<String> = []

    public init(store: MemoStore, hub: HubClient) {
        self.store = store
        self.hub = hub
    }

    /// Reads what is known now. `refresh` is what makes it known.
    public func reader(for sourceId: String) -> MadeReader {
        MadeReader(pages: store.pages, sources: store.sources, hubValues: values[sourceId] ?? [:])
    }

    /// What `refresh` has to run again for.
    public func version(of source: MemoSource) -> Int {
        MadeReader.hubProperties(of: source, in: store.sources).isEmpty || store.waitingCount > 0 ? 0 : store.lastSeq
    }

    /// Asks the hub when it can have come to something else. Until it answers, the last answer stays.
    public func refresh(_ source: MemoSource) async {
        let propertyIds = MadeReader.hubProperties(of: source, in: store.sources).map(\.id)
        guard !propertyIds.isEmpty else { return }
        if remembered.insert(source.id).inserted, values[source.id] == nil, let kept = try? await store.database.readHubValues(source.id)?.object {
            values[source.id] = values[source.id] ?? kept.compactMapValues(\.object)
        }
        let request = Request(sourceId: source.id, propertyIds: propertyIds, version: store.lastSeq)
        if let last = answered[source.id], last.request == request, last.at.timeIntervalSinceNow > -Self.lifetime { return }
        guard store.waitingCount == 0, running[source.id] != request else { return }
        running[source.id] = request
        defer { if running[source.id] == request { running[source.id] = nil } }
        do {
            let found = try await hub.readMadeValues(of: source.id, propertyIds)
            guard running[source.id] == request else { return }
            values[source.id] = found
            answered[source.id] = (request, Date())
            try? await store.database.writeHubValues(.object(found.mapValues(JSON.object)), of: source.id)
        } catch is CancellationError {
        } catch { Log.error("수식의 결과를 받지 못했다", error) }
    }
}
