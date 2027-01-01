import Foundation

/// Where and when a memo was written. Only its owner sees it. What the weather was is asked anew each time, because Apple lets nobody keep it.
public struct PageOrigin: Hashable, Sendable {
    private static let maxName = 200

    public var at: String
    public var spot: MapPlace.Spot
    /// What the user calls the place.
    public var name: String

    public init(at: String, spot: MapPlace.Spot, name: String = "") { (self.at, self.spot, self.name) = (at, spot, name) }

    public init?(_ source: JSON) {
        guard let at = source["at"].string, let place = MapPlace(source) else { return nil }
        self.init(at: at, spot: place.spot, name: place.name)
    }

    /// Three digits, which is about a hundred meters. The hub keeps no more.
    public var json: JSON {
        var values: [String: JSON] = ["at": .string(at)]
        switch spot {
        case .known(let id): values["placeId"] = .string(id)
        case .position(let position):
            values["latitude"] = .number((position.latitude * 1000).rounded() / 1000)
            values["longitude"] = .number((position.longitude * 1000).rounded() / 1000)
        }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { values["name"] = .string(String(name.prefix(Self.maxName))) }
        return .object(values)
    }
}

/// The weather at a place at some time.
public struct PlaceWeather: Decodable, Hashable, Sendable {
    public var at: String
    /// As WeatherKit names it.
    public var condition: String
    /// In degrees Celsius.
    public var temperature: Double
    public var isDaylight: Bool?

    public init(at: String, condition: String, temperature: Double, isDaylight: Bool?) {
        (self.at, self.condition, self.temperature, self.isDaylight) = (at, condition, temperature, isDaylight)
    }

    public var sky: Sky? { Sky(condition: condition) }
}

/// The weather in so many kinds as there are pictures and words for.
public enum Sky: String, CaseIterable, Sendable {
    case clear, partlyCloudy, cloudy, fog, wind, drizzle, rain, thunder, snow, sleet, hail, storm, hot, cold

    /// The hub and the device write the same names with another first letter.
    public init?(condition: String) {
        switch condition.lowercased() {
        case "clear", "mostlyclear": self = .clear
        case "partlycloudy": self = .partlyCloudy
        case "cloudy", "mostlycloudy": self = .cloudy
        case "foggy", "haze", "smoky", "blowingdust": self = .fog
        case "breezy", "windy": self = .wind
        case "drizzle", "sunshowers", "freezingdrizzle": self = .drizzle
        case "rain", "heavyrain", "freezingrain": self = .rain
        case "isolatedthunderstorms", "scatteredthunderstorms", "strongstorms", "thunderstorms", "thunderstorm", "severethunderstorm": self = .thunder
        case "snow", "heavysnow", "flurries", "sunflurries", "blizzard", "blowingsnow": self = .snow
        case "sleet", "wintrymix": self = .sleet
        case "hail": self = .hail
        case "hurricane", "tropicalstorm", "tornado": self = .storm
        case "hot": self = .hot
        case "frigid": self = .cold
        default: return nil
        }
    }
}

extension HubClient {
    /// The place goes in the body, so that no address and no log has it.
    public func readWeather(at position: MapPosition, _ moment: String) async throws -> PlaceWeather {
        try await send(
            .post, "/api/memo/weather", body: ["latitude": .number(position.latitude), "longitude": .number(position.longitude), "at": .string(moment)])
    }
}
