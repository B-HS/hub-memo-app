import Foundation

/// What stands in the text for a page of another site.
public struct EmbedSource: Hashable, Sendable {
    public var service: String
    public var address: String
    /// `nil` for a film, which keeps its shape.
    public var height: Double?

    public static let services = ["YouTube", "Vimeo", "Google Maps", "Figma", "Spotify", "CodePen"]
    public static let heights = 80.0...1200.0

    private static let pageHeight = 450.0
    private static let trackHeight = 152.0
    private static let listHeight = 352.0

    /// `nil` when the site has nothing to show inside another.
    public static func read(_ address: String) -> EmbedSource? {
        guard let parts = URLComponents(string: address), let host = parts.host?.lowercased(), ["http", "https"].contains(parts.scheme?.lowercased())
        else { return nil }
        switch host.hasPrefix("www.") ? String(host.dropFirst(4)) : host {
        case "youtube.com", "m.youtube.com", "music.youtube.com", "youtube-nocookie.com": return readYouTube(parts, isShort: false)
        case "youtu.be": return readYouTube(parts, isShort: true)
        case "vimeo.com", "player.vimeo.com": return readVimeo(parts)
        case "google.com", "google.co.kr", "maps.google.com": return readGoogleMaps(parts, address)
        case "open.spotify.com": return readSpotify(parts)
        case "codepen.io": return readCodePen(parts)
        case "figma.com":
            guard parts.path.firstMatch(of: /^\/(?:file|design|board|proto|slides|deck)\/\w+/) != nil else { return nil }
            return EmbedSource(service: "Figma", address: make("https://www.figma.com/embed", [("embed_host", "gumyo"), ("url", address)]), height: pageHeight)
        default: return nil
        }
    }

    private static func make(_ address: String, _ search: [(name: String, value: String?)]) -> String {
        guard var parts = URLComponents(string: address) else { return address }
        let items = search.compactMap { item in item.value.map { URLQueryItem(name: item.name, value: $0) } }
        if !items.isEmpty { parts.queryItems = (parts.queryItems ?? []) + items }
        return parts.string?.replacingOccurrences(of: "+", with: "%2B") ?? address
    }

    private static func isName(_ text: String) -> Bool { text.wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil }

    private static func seconds(_ text: String?) -> Int {
        guard let match = (text ?? "").wholeMatch(of: /(?:(\d{1,9})h)?(?:(\d{1,9})m)?(?:(\d{1,9})s?)?/) else { return 0 }
        func number(_ part: Substring?) -> Int { part.flatMap { Int($0) } ?? 0 }
        return number(match.1) * 3600 + number(match.2) * 60 + number(match.3)
    }

    private static func readYouTube(_ parts: URLComponents, isShort: Bool) -> EmbedSource? {
        let path = parts.path.split(separator: "/").map(String.init)
        let search = { (name: String) in parts.queryItems?.first { $0.name == name }?.value }
        let id = isShort ? path.first : ["embed", "shorts", "live"].contains(path.first) ? path.dropFirst().first : search("v")
        let list = search("list").flatMap { isName($0) ? $0 : nil }
        let start = seconds(search("t") ?? search("start"))
        if let id, isName(id) {
            let address = make("https://www.youtube-nocookie.com/embed/\(id)", [("start", start > 0 ? String(start) : nil), ("list", list)])
            return EmbedSource(service: "YouTube", address: address)
        }
        guard path.first == "playlist", let list else { return nil }
        return EmbedSource(service: "YouTube", address: make("https://www.youtube-nocookie.com/embed/videoseries", [("list", list)]))
    }

    private static func readVimeo(_ parts: URLComponents) -> EmbedSource? {
        guard let match = parts.path.firstMatch(of: /^\/(?:video\/|channels\/[\w\-]+\/)?(\d+)(?:\/([\da-f]+))?/) else { return nil }
        let secret = match.2.map(String.init) ?? parts.queryItems?.first { $0.name == "h" }?.value
        return EmbedSource(service: "Vimeo", address: make("https://player.vimeo.com/video/\(match.1)", [("h", secret), ("dnt", "1")]))
    }

    private static func readGoogleMaps(_ parts: URLComponents, _ address: String) -> EmbedSource? {
        let path = parts.path
        guard path.firstMatch(of: /^\/maps(?:\/|$)/) != nil else { return nil }
        if path.hasPrefix("/maps/embed") { return EmbedSource(service: "Google Maps", address: address, height: pageHeight) }
        let search = { (name: String) in parts.queryItems?.first { $0.name == name }?.value }
        let place = path.firstMatch(of: /^\/maps\/(?:place|search)\/([^\/]+)/).map { $0.1.replacingOccurrences(of: "+", with: " ") }
        let center = path.firstMatch(of: /@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)(?:,(\d+(?:\.\d+)?)z)?/)
        let middle = center.map { "\($0.1),\($0.2)" }
        guard let wanted = place ?? search("q") ?? search("query") ?? middle else { return nil }
        let zoom = center?.3.flatMap { Double($0) }.map { String(Int($0.rounded())) }
        let shown = make("https://www.google.com/maps", [("q", wanted), ("ll", middle), ("z", zoom), ("output", "embed")])
        return EmbedSource(service: "Google Maps", address: shown, height: pageHeight)
    }

    private static func readSpotify(_ parts: URLComponents) -> EmbedSource? {
        guard let match = parts.path.firstMatch(of: /^\/(?:intl-[\w\-]+\/)?(?:embed\/)?(track|album|playlist|episode|show|artist)\/(\w+)/) else { return nil }
        let isSingle = match.1 == "track" || match.1 == "episode"
        return EmbedSource(service: "Spotify", address: "https://open.spotify.com/embed/\(match.1)/\(match.2)", height: isSingle ? trackHeight : listHeight)
    }

    private static func readCodePen(_ parts: URLComponents) -> EmbedSource? {
        guard let match = parts.path.firstMatch(of: /^\/([\w\-]+)\/(?:pen|embed|full|details)\/(\w+)/) else { return nil }
        return EmbedSource(service: "CodePen", address: "https://codepen.io/\(match.1)/embed/\(match.2)?default-tab=result", height: pageHeight)
    }
}
