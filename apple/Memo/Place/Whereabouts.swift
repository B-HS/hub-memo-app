import CoreLocation
import MemoKit
import SwiftUI

#if os(iOS)
    import WeatherKit
#endif

/// Finds out where the device is, once each time it is asked.
final class Whereabouts: NSObject {
    private static let patience = Duration.seconds(20)

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<MapPosition?, Never>] = []
    /// Hears of every change, also of one that the user makes in the settings of the system.
    var onPermission: () -> Void = {}

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    var isRefused: Bool { [.denied, .restricted].contains(manager.authorizationStatus) }

    /// The system asks the user the first time.
    func find() async -> MapPosition? {
        guard !isRefused else { return nil }
        let isFirst = waiting.isEmpty
        Task {
            try? await Task.sleep(for: Self.patience)
            // Whoever has not answered the question yet can take longer.
            if manager.authorizationStatus != .notDetermined { answer(nil) }
        }
        return await withCheckedContinuation { asked in
            waiting.append(asked)
            guard isFirst else { return }
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
        }
    }

    private func answer(_ position: MapPosition?) {
        for asked in waiting { asked.resume(returning: position) }
        waiting = []
    }
}

extension Whereabouts: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onPermission()
        guard !waiting.isEmpty, manager.authorizationStatus != .notDetermined else { return }
        if isRefused { answer(nil) } else { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let place = locations.last?.coordinate else { return }
        answer(MapPosition(latitude: place.latitude, longitude: place.longitude))
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        Log.error("있는 곳을 찾지 못했다", error)
        answer(nil)
    }
}

/// Notes where memos are written, and asks what the weather was there. Whatever has to do with places is for administrators only.
@Observable final class OriginRoom {
    /// Apple's page about where the weather comes from.
    static let weatherSource = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    /// Whether new memos get their place on this device.
    var isOn: Bool { didSet { defaults.set(!isOn, forKey: DeviceKey.hidesOrigin) } }
    /// Only as long as the app runs, since Apple lets nobody keep the weather.
    private(set) var weather: [PageOrigin: PlaceWeather] = [:]

    @ObservationIgnored private var asked: Set<PageOrigin> = []
    @ObservationIgnored private let whereabouts = Whereabouts()
    @ObservationIgnored private let store: MemoStore
    @ObservationIgnored private let hub: HubClient
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isAllowed: () -> Bool

    init(store: MemoStore, hub: HubClient, defaults: UserDefaults, isAllowed: @escaping () -> Bool) {
        (self.store, self.hub, self.defaults, self.isAllowed) = (store, hub, defaults, isAllowed)
        isOn = !defaults.bool(forKey: DeviceKey.hidesOrigin)
        isRefused = whereabouts.isRefused
        whereabouts.onPermission = { [weak self] in
            guard let self else { return }
            isRefused = whereabouts.isRefused
        }
    }

    func canHave(_ page: MemoPage) -> Bool { isAllowed() && page.kind == .page && page.isOwn && !page.isLocked && !page.isTemplate && page.trashedAt == nil }
    private(set) var isRefused: Bool

    /// Notes the place of a memo that was just begun.
    func note(_ pageId: String) {
        guard isOn, !Sample.isAsked, let page = store.pages[pageId], canHave(page) else { return }
        Task { _ = await noteHere(pageId, at: page.createdAt) }
    }

    /// Returns whether the device knew where it is.
    func noteHere(_ pageId: String, at moment: String) async -> Bool {
        guard let position = await whereabouts.find() else { return false }
        guard let page = store.pages[pageId], canHave(page) else { return true }
        set(PageOrigin(at: moment, spot: .position(position)), on: page)
        return true
    }

    func set(_ origin: PageOrigin?, on page: MemoPage) { store.change(.updatePage(id: page.id, changes: ["origin": origin?.json ?? .null])) }

    // MARK: - The weather

    private static func key(_ origin: PageOrigin) -> PageOrigin { PageOrigin(at: origin.at, spot: origin.spot) }

    func weather(of origin: PageOrigin) -> PlaceWeather? { weather[Self.key(origin)] }

    /// Asks once. Without an answer the weather stays away.
    func ask(_ origin: PageOrigin) async {
        let key = Self.key(origin)
        guard isAllowed(), asked.insert(key).inserted else { return }
        if Sample.isAsked { return weather[key] = PlaceWeather(at: origin.at, condition: "MostlyClear", temperature: -3.2, isDaylight: true) }
        if case .known(let id) = origin.spot { await PlaceFinder.shared.look(up: id) }
        guard let position = PlaceFinder.shared.position(of: origin.spot) else { return }
        weather[key] = await find(position, origin.at)
    }

    private func find(_ position: MapPosition, _ moment: String) async -> PlaceWeather? {
        #if os(iOS)
            if let found = await findHere(position, moment) { return found }
        #endif
        // Apple does not give the weather to Mac apps from outside of its store, so the hub asks.
        return try? await hub.readWeather(at: position, moment)
    }

    #if os(iOS)
        private func findHere(_ position: MapPosition, _ moment: String) async -> PlaceWeather? {
            guard let date = Moment.read(moment) else { return nil }
            let hour = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
            let place = CLLocation(latitude: position.latitude, longitude: position.longitude)
            guard let found = try? await WeatherService.shared.weather(for: place, including: .hourly(startDate: hour, endDate: hour.addingTimeInterval(3600))).forecast.first
            else { return nil }
            return PlaceWeather(
                at: moment, condition: found.condition.rawValue, temperature: found.temperature.converted(to: .celsius).value, isDaylight: found.isDaylight)
        }
    #endif
}
