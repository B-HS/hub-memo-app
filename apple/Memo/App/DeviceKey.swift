import SwiftUI

/// What this device remembers by itself.
enum DeviceKey {
    static let account = "memo-account"
    static let theme = "memo-theme"
    static let language = "memo-locale"
    static let sidebarWidth = "memo-nav-width"
    static let isSidebarCollapsed = "memo-sidebar"
    static let openFolders = "memo-open-folders"
    static let recentPages = "memo-recent-pages"
    static let keptPages = "memo-kept-pages"
    static let lastAddress = "memo-last-address"
    static let foldedRows = "memo-folded-rows"
    static let foldedHeadings = "memo-folded-headings"
    static let markerColor = "memo-marker-color"
    static let pageLooks = "memo-page-looks"
    static let textScale = "memo-text-size"
    static let askModel = "memo-ask-model"
    static let opensWithBody = "memo-lock-biometry"
    static let device = "memo-device-id"
    static let refusesAlerts = "memo-alerts-off"
    /// The user knows that Apple hears what is said, where the device cannot write it down by itself.
    static let agreesToListening = "memo-listening"
    /// What the camera takes for a memo also goes to the photos of the user.
    static let keepsPhotos = "memo-keeps-photos"
    static let hidesMenuBar = "memo-menu-bar-off"
    static let quickNoteKeys = "memo-keys-quick-note"
    static let searchKeys = "memo-keys-search"
    /// The files whose letters this device has looked for.
    static let readFiles = "memo-read-files"
    /// New memos do not get the place where they are written.
    static let hidesOrigin = "memo-origin-off"
    /// Up to when Spotlight knows the memos.
    static let indexedUntil = "memo-indexed-until"
    static let exchangeRates = "memo-exchange-rates"
}

enum Theme: String, CaseIterable, Codable {
    case system, light, dark

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
