import Foundation

/// Where something is on the earth.
public struct MapPosition: Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init?(latitude: Double?, longitude: Double?) {
        guard let latitude, let longitude, abs(latitude) <= 90, abs(longitude) <= 180 else { return nil }
        (self.latitude, self.longitude) = (latitude, longitude)
    }

    /// Six digits, which is less than a step.
    public var rounded: MapPosition {
        var next = self
        next.latitude = (latitude * 1_000_000).rounded() / 1_000_000
        next.longitude = (longitude * 1_000_000).rounded() / 1_000_000
        return next
    }

    public var text: String { "\(Self.write(latitude)), \(Self.write(longitude))" }

    private static func write(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...6)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))) }

    private static let patterns: [NSRegularExpression] = {
        let number = #"(-?\d{1,3}(?:\.\d+)?)"#
        return [
            "!3d\(number)!4d\(number)", "[?&#]mlat=\(number)&mlon=\(number)",
            "[?&](?:q|query|ll|center|coordinate|destination)=(?:loc:)?\(number)(?:,|%2C)\\s*\(number)", "[?&]lat=\(number)&(?:lng|lon)=\(number)",
            "/link/(?:map|to)/[^/?#]*,\(number),\(number)", "@\(number),\(number)", "#map=\\d+/\(number)/\(number)", "^\\s*\(number)\\s*[,\\s]\\s*\(number)\\s*$",
        ].compactMap { try? NSRegularExpression(pattern: $0, options: .caseInsensitive) }
    }()

    /// Reads a latitude and a longitude, or the address of a map with those in it.
    public static func read(_ text: String) -> MapPosition? {
        for pattern in patterns {
            guard let found = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            let numbers = (1...2).map { Range(found.range(at: $0), in: text).flatMap { Double(text[$0]) } }
            return MapPosition(latitude: numbers[0], longitude: numbers[1])
        }
        return nil
    }
}

/// A place that somebody has chosen: a position on the map, or the name that Apple has for a place that was searched.
public struct MapPlace: Hashable, Sendable {
    public enum Spot: Hashable, Sendable {
        case position(MapPosition)
        case known(String)
    }

    public var spot: Spot
    public var name: String
    public var zoom: Double?
    public var height: Double?

    public static let heights = 120.0...1200.0

    public init(spot: Spot, name: String, zoom: Double? = nil, height: Double? = nil) {
        (self.spot, self.name, self.zoom, self.height) = (spot, name, zoom, height)
    }

    /// The place of a map block. `nil` as long as nobody has chosen one.
    public init?(_ attributes: JSON) {
        if let id = attributes["placeId"].string, !id.isEmpty {
            spot = .known(id)
        } else if let position = MapPosition(latitude: attributes["latitude"].number, longitude: attributes["longitude"].number) {
            spot = .position(position)
        } else {
            return nil
        }
        name = attributes["name"].string ?? ""
        zoom = attributes["zoom"].number
        height = attributes["height"].number.map { min(max($0, Self.heights.lowerBound), Self.heights.upperBound) }
    }

    public var label: String {
        if !name.isEmpty { return name }
        if case .position(let position) = spot { return position.text }
        return ""
    }

    /// Where the place opens in Apple Maps.
    public var address: String {
        switch spot {
        case .known(let id): "https://maps.apple.com/place?place-id=\(id)"
        case .position(let position):
            "https://maps.apple.com/?ll=\(position.latitude),\(position.longitude)&q=\(label.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
        }
    }

    /// What a map block keeps of it.
    public var attributes: [String: JSON] {
        var values: [String: JSON] = ["name": name.isEmpty ? .null : .string(name), "latitude": .null, "longitude": .null, "placeId": .null]
        switch spot {
        case .known(let id): values["placeId"] = .string(id)
        case .position(let position): (values["latitude"], values["longitude"]) = (.number(position.latitude), .number(position.longitude))
        }
        return values
    }
}
