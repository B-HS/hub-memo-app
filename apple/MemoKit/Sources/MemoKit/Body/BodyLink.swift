import Foundation

/// Which addresses a text may point to. Others, such as scripts, are neither stored nor opened.
public enum BodyLink {
    /// Stands before the id of a memo.
    public static let page = "/app/p/"
    /// Stands before the id of somebody who is mentioned. Nothing opens there.
    public static let user = "/app/u/"
    /// A button in a text. Nothing opens there.
    public static let button = "/app/b/"
    private static let schemes: Set<String> = ["http", "https", "mailto", "tel"]

    public static func isAllowed(_ address: String) -> Bool {
        [page, user, button].contains { address.hasPrefix($0) } || isSafe(address)
    }

    /// Whether an address may leave the app. What others have written can point to another program of this device, which a press on it should not start.
    public static func isOpened(_ url: URL) -> Bool { isSafe(url.absoluteString) }

    private static func isSafe(_ address: String) -> Bool {
        guard let url = URL(string: address), let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return false }
        return !scheme.hasPrefix("http") || url.host?.isEmpty == false
    }

    /// The button that an address stands for.
    public static func buttonId(_ address: String?) -> String? {
        guard let address, address.hasPrefix(button), address.count > button.count else { return nil }
        return String(address.dropFirst(button.count))
    }

    /// Makes an address of what the user has typed. That of a memo loses its site, so that the hub finds what points to the memo.
    public static func read(_ text: String) -> String? {
        let isHost = text.range(of: #"^[^\s/?#:@]+\.[^\s/?#:@.]{2,}([/?#:].*)?$"#, options: .regularExpression) != nil
        let address = isHost ? "https://\(text)" : text
        guard isAllowed(address) else { return nil }
        let memo = MemoRoute.site.absoluteString + page
        return address.hasPrefix(memo) ? String(address.dropFirst(MemoRoute.site.absoluteString.count)) : address
    }
}
