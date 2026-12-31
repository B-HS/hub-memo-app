import Foundation

/// What the app shares with its widgets and with what it adds to other apps.
nonisolated enum AppGroup {
    static let id = "group.net.gumyo.memo"
    static let scheme = "gumyomemo"

    /// A build that nobody has signed has no group, and keeps its things for itself.
    static var folder: URL { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) ?? .applicationSupportDirectory }

    /// The session of the user.
    static var cookies: HTTPCookieStorage {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: id) == nil ? .shared : .sharedCookieStorage(forGroupContainerIdentifier: id)
    }

    /// An address that opens the app. `path` is that of the web, such as `/app/all`.
    static func url(_ path: String) -> URL { URL(string: "\(scheme):\(path)") ?? URL(filePath: "/") }
}
