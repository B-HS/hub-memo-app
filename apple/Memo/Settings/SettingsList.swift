import MemoKit
import SwiftUI

extension SettingsSection {
    /// The sections that this app has.
    static let shown: [SettingsSection] = [.general, .writing, .calendar, .notifications, .lock, .offline, .ai, .connect, .transfer, .webhooks, .developer]

    var icon: IconName {
        switch self {
        case .general: .settings2
        case .writing: .pencilLine
        case .calendar: .calendarDays
        case .notifications: .bell
        case .lock: .lock
        case .offline: .hardDriveDownload
        case .ai: .sparkles
        case .connect: .plug
        case .transfer: .arrowLeftRight
        case .webhooks: .webhook
        case .developer: .code
        }
    }
}

/// Everything that can be set for the whole app, in the place of the list.
struct SettingsList: View {
    let section: SettingsSection?
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        MemoPane(title: words("settings")) {
            if width == .phone { BarIconButton(words("backToFolders"), .chevronLeft, line: .trailing) { navigator.goUp(to: .home) } }
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: nil)
        } actions: {
        } content: {
            ThinScroll {
                VStack(spacing: 0) {
                    ForEach(SettingsSection.shown, id: \.self) { other in
                        ListLine(
                            words("settingsPage.name.\(other.rawValue)"), description: words("settingsPage.hint.\(other.rawValue)"),
                            isCurrent: other == section || section == nil && width.hasList && other == SettingsSection.shown.first,
                            action: { navigator.open(.settings(other, webhookId: nil)) }
                        ) {
                            Icon(other.icon).foregroundStyle(.mutedInk)
                        }
                    }
                }
            }
        }
    }
}

/// One part of the settings.
struct SettingsPane: View {
    private nonisolated static let wideWidth = 768.0

    let section: SettingsSection
    @State private var isWide = false
    @Environment(Navigator.self) private var navigator
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    var body: some View {
        MemoPane(title: words("settingsPage.name.\(section.rawValue)")) {
            if !width.hasList {
                BarIconButton(words("settingsPage.back"), .chevronLeft, line: .trailing) { navigator.goUp(to: .settings(nil, webhookId: nil)) }
            }
        } trail: {
        } end: {
        } status: {
        } actions: {
        } content: {
            ThinScroll { VStack(spacing: 0) { content }.frame(maxWidth: .infinity, alignment: .topLeading) }
                .environment(\.hasWideSettings, isWide)
                .onGeometryChange(for: Bool.self) { $0.size.width >= Self.wideWidth } action: { isWide = $0 }
        }
    }

    @ViewBuilder private var content: some View {
        switch section {
        case .general: GeneralSettings()
        case .writing: WritingSettings()
        case .calendar: CalendarSettings()
        case .offline: OfflineSettings()
        case .connect: ConnectGuide()
        case .developer: DeveloperSettings()
        case .ai: AISettings()
        case .transfer: TransferSettings()
        case .lock: LockSettings()
        case .notifications: AlertSettings()
        case .webhooks: EmptyView()
        }
    }
}
