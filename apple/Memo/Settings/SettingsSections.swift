import MemoKit
import SwiftUI

struct GeneralSettings: View {
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let settings = store.settings
        SectionBar(words("settingsPage.lists"))
        SettingsLine(words("startPage.title"), hint: words("startPage.hint")) {
            OptionBox(
                label: words("startPage.title"), options: StartPage.allCases.map { ($0, words("startPage.\($0.rawValue)")) }, value: settings.startPage, width: 216
            ) { commands.changeSettings(["client": ["startPage": .string($0.rawValue)]]) }
        }
        SettingChoice(
            words("settingsSort"), hint: words("settingsSortHint"), options: SortField.allCases.map { ($0, words("sortField.\($0.rawValue)")) },
            value: settings.defaultSort
        ) { commands.changeSettings(["defaultSort": .string($0.rawValue)]) }
        SettingSwitch(words("settingsGroups"), hint: words("settingsPage.groupsHint"), isOn: settings.groupsLists ?? true) {
            commands.changeSettings(["client": ["groupsLists": .bool($0)]])
        }
        SettingSwitch(words("settingsPage.gallery"), hint: words("settingsPage.galleryHint"), isOn: settings.showsGallery) {
            commands.changeSettings(["client": ["showsGallery": .bool($0)]])
        }
        SectionBar(words("settingsPage.memos"))
        SettingChoice(
            words("look.textSize"), hint: words("look.textSizeHint"), options: TextScale.allCases.map { ($0, words("look.textSizeOf.\($0.rawValue)")) },
            value: session.looks.textScale
        ) { session.looks.textScale = $0 }
        SettingSwitch(words("look.contents"), hint: words("look.contentsHint"), isOn: settings.showsContents) {
            commands.changeSettings(["client": ["showsContents": .bool($0)]])
        }
        #if os(macOS)
            MacSettings()
        #endif
    }
}

/// What the editor does by itself.
struct WritingSettings: View {
    private static let firstLines: [FirstLine] = [.body, .heading, .subheading]

    @AppStorage(DeviceKey.keepsPhotos) private var keepsPhotos = false
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let settings = store.settings
        SettingChoice(
            words("firstLine.title"), hint: words("firstLine.hint"), options: Self.firstLines.map { ($0, words("firstLine.\($0.rawValue)")) },
            value: settings.firstLine == .title ? .body : settings.firstLine
        ) { commands.changeSettings(["firstLine": .string($0.rawValue)]) }
        SettingChoice(
            words("settingsResults"), hint: words("settingsResultsHint"), options: MathResults.allCases.map { ($0, words("mathResults.\($0.rawValue)")) },
            value: settings.mathResults
        ) { commands.changeSettings(["mathResults": .string($0.rawValue)]) }
        SettingChoice(
            words("settingsShortcuts"), hint: words("settingsShortcutsHint"), options: ShortcutSet.allCases.map { ($0, words("shortcutSet.\($0.rawValue)")) },
            value: settings.shortcuts
        ) { commands.changeSettings(["client": ["shortcuts": .string($0.rawValue)]]) }
        toggle("sortsCheckedItems", "settingsSortChecked", settings.sortsCheckedItems)
        toggle("detectsTags", "settingsTags", settings.detectsTags)
        toggle("continuesQuickNote", "settingsQuickNote", settings.continuesQuickNote)
        OriginSetting()
        #if os(iOS)
            SettingSwitch(words("app.camera.keep"), hint: words("app.camera.keepHint"), isOn: keepsPhotos) { keepsPhotos = $0 }
        #endif
    }

    private func toggle(_ name: String, _ key: String, _ isOn: Bool) -> some View {
        SettingSwitch(words(key), hint: words("\(key)Hint"), isOn: isOn) { commands.changeSettings([name: .bool($0)]) }
    }
}

struct CalendarSettings: View {
    @Commands private var commands
    @CalendarTools private var calendar
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let settings = store.settings
        SettingSwitch(words("event.setting"), hint: words("event.settingHint"), isOn: settings.showsCalendar ?? calendar.room.isOn) { isOn in Task { await calendar.choose(isOn) } }
        SettingChoice(
            words("settingsWeek"), hint: words("settingsWeekHint"), options: WeekStart.allCases.map { ($0, words("weekStart.\($0.rawValue)")) },
            value: settings.weekStartsOn
        ) { commands.changeSettings(["weekStartsOn": .string($0.rawValue)]) }
        SettingsLine(words("settingsPage.timeZone"), hint: words("settingsPage.timeZoneHint"), controlWidth: 288) {
            TimeZoneBox(value: settings.timeZone) { commands.changeSettings(["timeZone": .string($0)]) }
        }
    }
}

/// The time zones of the world, with a line to find one of them.
private struct TimeZoneBox: View {
    let value: String
    let onChange: (String) -> Void
    @State private var isOpen = false
    @State private var text = ""
    @Environment(\.words) private var words

    private var found: [String] {
        let parts = text.lowercased().split(separator: " ")
        return Set(TimeZone.knownTimeZoneIdentifiers + [value]).sorted().filter { zone in
            let name = Self.name(zone).lowercased()
            return parts.allSatisfy { name.contains($0) }
        }
    }

    private static func name(_ zone: String) -> String { zone.replacing("_", with: " ") }

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: 8) {
                Text(verbatim: Self.name(value)).text(.xs).foregroundStyle(.ink).lineLimit(1)
                Spacer(minLength: 0)
                Icon(.chevronDown, size: 14).foregroundStyle(.mutedInk)
            }
            .padding(.horizontal, 10)
            .frame(width: 272, height: Hand.field)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(words("settingsPage.timeZone"))
        .accessibilityValue(Self.name(value))
        .box(isPresented: $isOpen, alignsEnd: false) {
            VStack(spacing: 0) {
                TextBox(label: words("settingsPage.timeZone"), text: $text, icon: .search).padding(8)
                Hairline()
                ThinScroll {
                    LazyVStack(spacing: 0) {
                        ForEach(found, id: \.self) { zone in
                            MenuRow(
                                action: MenuAction(zone, Self.name(zone), isOn: zone == value) {
                                    isOpen = false
                                    onChange(zone)
                                })
                        }
                    }
                    .padding(4)
                }
                .frame(height: 240)
            }
            .frame(width: 272)
        }
    }
}

/// What the user wants on this device, and how much of it is there. It only asks this device.
struct OfflineSettings: View {
    private static let lookAgain = Duration.seconds(5)

    @State private var sizes: [String: Int]?
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let kept = session.keptPages.compactMap { store.pages[$0] }.sorted { words.name(of: $0) < words.name(of: $1) }
        note(words("keep.description"), .xs)
        SectionBar(words("keep.chosen"), count: kept.isEmpty ? nil : kept.count) {
            BarButton(words("keep.sync"), icon: .refreshCw) { Task { await store.sync() } }.disabled(store.connection != .online)
        }
        if kept.isEmpty { note(words("keep.chosenEmpty"), .xxs) }
        ForEach(kept) { page in
            ListLine(words.name(of: page), description: describe(page)) {
                PageIconView(icon: page.icon, fallback: page.fallbackIcon, size: 16).foregroundStyle(.mutedInk)
            } trailing: {
            } side: {
                BarIconButton("\(words.name(of: page)): \(words("keep.take"))", .x) { session.setKept(page.id, false) }
            }
        }
        HStack(spacing: 12) {
            Text(verbatim: words("keep.stored")).foregroundStyle(.mutedInk)
            Spacer(minLength: 0)
            if let sizes {
                Text(verbatim: words("keep.storedValue", ["count": .count(sizes.count), "size": .text(FileSize.format(sizes.values.reduce(0, +)))]))
                    .monospacedDigit().foregroundStyle(.ink)
            }
        }
        .text(.xs)
        .padding(.horizontal, Hand.side)
        .padding(.vertical, 12)
        Hairline()
        note(words("keep.rule"), .xxs, isLast: true)
            .task {
                while !Task.isCancelled {
                    sizes = try? await store.database.measureBodies()
                    try? await Task.sleep(for: Self.lookAgain)
                }
            }
    }

    private func note(_ text: String, _ size: TextSize, isLast: Bool = false) -> some View {
        VStack(spacing: 0) {
            Text(verbatim: text).text(size, lineHeight: size == .xs ? 19.5 : 16.5).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !isLast { Hairline() }
        }
    }

    /// A memo that nobody has written into has no text to keep.
    private func isHere(_ page: MemoPage) -> Bool { sizes?[page.id] != nil || (page.documentRevision ?? 0) == 0 }

    private func describe(_ page: MemoPage) -> String {
        guard sizes != nil else { return "" }
        if page.kind == .page { return words(isHere(page) ? "keep.isHere" : "keep.isWaiting") }
        let inside = store.pages.chosen([page.id])
        return words("keep.countHere", ["total": .count(inside.count), "count": .count(inside.count(where: isHere))])
    }
}

struct DeveloperSettings: View {
    static let tokens = URL(string: "https://gumyo.net/manage/api-tokens")!

    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        SettingSwitch(words("pageId.setting"), hint: words("pageId.settingHint"), isOn: store.settings.copiesIds) {
            commands.changeSettings(["client": ["copiesIds": .bool($0)]])
        }
        SettingButton(words("settingsPage.tokens"), hint: words("settingsPage.tokensHint"), action: words("settingsPage.open"), icon: .externalLink) {
            openURL(Self.tokens)
        }
    }
}

extension MemoPage {
    /// The sign of a page that has no icon of its own.
    var fallbackIcon: IconName { kind == .page ? .fileText : isDatabase ? .table2 : isSmartFolder ? .slidersHorizontal : .folder }
}
