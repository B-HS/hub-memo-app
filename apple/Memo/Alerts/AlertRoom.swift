import MemoKit
import SwiftUI
@preconcurrency import UserNotifications

/// Tells the user of reminders and of news while the app is closed. Reminders are set on this device, so that they ring without a connection.
/// Everything else comes from the hub through Apple.
@Observable final class AlertRoom {
    enum Status: String {
        /// The user has not been asked yet, or has turned it off in the app.
        case off
        /// The user has said no to the system, and only the settings of the system can change that.
        case denied
        case on
    }

    enum Act: String, CaseIterable { case complete, snooze, tomorrow }

    static let category = "reminder"
    private static let prefix = "reminder "

    private(set) var status = Status.off
    private(set) var isPending = false
    /// The browsers and apps of the user, when somebody looks at them.
    private(set) var devices: [MemoDevice]?
    private(set) var hasMissedDevices = false
    private(set) var deviceId: String

    @ObservationIgnored private let hub: HubClient
    @ObservationIgnored private let store: MemoStore
    @ObservationIgnored private let inbox: Inbox
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var arming: Task<Void, Never>?
    @ObservationIgnored private var address: DeviceNote.Address?
    @ObservationIgnored private var noted: DeviceNote?
    @ObservationIgnored private var words = Words(.preferred)

    init(hub: HubClient, store: MemoStore, inbox: Inbox, defaults: UserDefaults) {
        (self.hub, self.store, self.inbox, self.defaults) = (hub, store, inbox, defaults)
        deviceId = defaults.string(forKey: DeviceKey.device) ?? Self.renewId(defaults)
    }

    private static func renewId(_ defaults: UserDefaults) -> String {
        let id = UUID().uuidString.lowercased()
        defaults.set(id, forKey: DeviceKey.device)
        return id
    }

    private var center: UNUserNotificationCenter { .current() }
    private var isWanted: Bool { !defaults.bool(forKey: DeviceKey.refusesAlerts) }

    // MARK: - Allowing

    /// Looks at what the system allows, and sets everything again.
    func begin(_ words: Words) async {
        self.words = words
        if Sample.isAsked { return status = .on }
        setCategories()
        await readStatus()
        await arm()
    }

    private func readStatus() async {
        let allowed = await center.notificationSettings().authorizationStatus
        status = allowed == .denied ? .denied : allowed == .notDetermined || !isWanted ? .off : .on
        if status == .on { Self.register() }
    }

    private static func register() {
        #if os(macOS)
            NSApplication.shared.registerForRemoteNotifications()
        #else
            UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    /// Asks the user, which the system does once. Somebody who has made a first reminder wants to hear of it.
    func offer() async {
        guard !Sample.isAsked, status == .off, isWanted else { return }
        await start()
    }

    func start() async {
        isPending = true
        defer { isPending = false }
        defaults.set(false, forKey: DeviceKey.refusesAlerts)
        _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        await readStatus()
        await arm()
    }

    func stop() async {
        isPending = true
        defer { isPending = false }
        defaults.set(true, forKey: DeviceKey.refusesAlerts)
        status = .off
        await forget()
    }

    /// Leaves nothing behind for the next user of this device.
    func forget() async {
        arming?.cancel()
        guard !Sample.isAsked else { return }
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
        await AlarmClock.set([], words: words)
        noted = nil
        try? await hub.forgetDevice(deviceId)
        deviceId = Self.renewId(defaults)
    }

    // MARK: - Setting

    /// Sets what comes next in place of what was set before, and tells the hub how far that goes. What follows on each other quickly is done once.
    func arm() async {
        arming?.cancel()
        let task = Task {
            try? await Task.sleep(for: .milliseconds(300))
            if !Task.isCancelled { await setAll() }
        }
        arming = task
        await task.value
    }

    private func setAll() async {
        guard !Sample.isAsked else { return }
        // The widgets show them as well.
        guard status == .on else { return await inbox.readSchedules() }
        // Read before the reminders, so that the hub never takes this device for one that knows more than it does.
        let seq = store.changeSeq
        await inbox.readSchedules()
        guard !inbox.hasMissedSchedules, let schedules = inbox.schedules, !Task.isCancelled else { return }
        let plan = AlertPlan(schedules) { [store, words] id in store.pages[id].map(words.name(of:)) ?? "" }
        let rung = plan.alerts.filter { !$0.isAlarm || !AlarmClock.isAllowed }
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix(Self.prefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)
        for alert in rung { try? await center.add(makeRequest(alert)) }
        await AlarmClock.set(store.settings.hidesTitles ? plan.alerts.filter(\.isAlarm).map(hide) : plan.alerts.filter(\.isAlarm), words: words)
        await tellHub(DeviceNote(platform: Self.platform, name: Self.name, apns: address, armedSeq: seq, armedUntil: plan.until))
    }

    private func hide(_ alert: PlannedAlert) -> PlannedAlert {
        PlannedAlert(scheduleId: alert.scheduleId, pageId: alert.pageId, title: "", at: alert.at, isAlarm: alert.isAlarm)
    }

    private func makeRequest(_ alert: PlannedAlert) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = store.settings.hidesTitles || alert.title.isEmpty ? words("pushApp") : alert.title
        content.body = words("pushKind.reminder")
        content.sound = .default
        content.categoryIdentifier = Self.category
        content.threadIdentifier = alert.pageId
        content.userInfo = ["scheduleId": alert.scheduleId, "pageId": alert.pageId]
        var moment = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: alert.at)
        moment.timeZone = .current
        return UNNotificationRequest(
            identifier: Self.prefix + alert.id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: moment, repeats: false))
    }

    private func setCategories() {
        let names = [Act.complete: "reminderComplete", .snooze: "snooze.minutes", .tomorrow: "snooze.morning"]
        let actions = Act.allCases.map { UNNotificationAction(identifier: $0.rawValue, title: words(names[$0] ?? ""), options: []) }
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: actions, intentIdentifiers: [], options: [])])
    }

    // MARK: - The hub

    #if os(macOS)
        private static let platform = "macos"
        private static var name: String { Host.current().localizedName ?? "Mac" }
    #else
        private static let platform = "ios"
        private static var name: String { UIDevice.current.name }
    #endif

    /// Apple has said where it brings what the hub sends.
    func take(_ token: Data) {
        #if DEBUG
            let isSandbox = true
        #else
            let isSandbox = false
        #endif
        let text = token.map { String($0 >> 4, radix: 16) + String($0 & 15, radix: 16) }.joined()
        address = DeviceNote.Address(token: text, topic: Bundle.main.bundleIdentifier ?? "net.gumyo.memo", isSandbox: isSandbox)
        Task { await arm() }
    }

    private func tellHub(_ note: DeviceNote) async {
        guard note != noted else { return }
        do {
            do { try await hub.note(note, as: deviceId) } catch let error as HubError where error.code == "MEMO_ID_TAKEN" {
                deviceId = Self.renewId(defaults)
                try await hub.note(note, as: deviceId)
            }
            noted = note
            // Whoever looks at the devices sees this one only now.
            if devices != nil { await readDevices() }
        } catch { Log.error("이 기기의 알림 상태를 알리지 못했다", error) }
    }

    func readDevices() async {
        hasMissedDevices = false
        do { devices = try await hub.readDevices() } catch { if !Task.isCancelled { hasMissedDevices = true } }
    }

    func remove(_ device: MemoDevice) async throws {
        if device.id == deviceId { await stop() } else { try await hub.forgetDevice(device.id) }
        await readDevices()
    }

    func test(_ device: MemoDevice) async throws -> Bool { try await hub.tryDevice(device.id) }

    // MARK: - What the user does with one

    /// Does what the user has pressed in a notification, without opening the app.
    func perform(_ act: Act, on scheduleId: String) async {
        do {
            switch act {
            case .complete: try await inbox.complete(scheduleId)
            case .snooze: try await inbox.snooze(scheduleId, until: Snooze.minutes.end(from: Date()))
            case .tomorrow: try await inbox.snooze(scheduleId, until: Snooze.morning.end(from: Date()))
            }
            await arm()
        } catch {
            let content = UNMutableNotificationContent()
            content.title = words("pushApp")
            content.body = words("pushActionFailed")
            content.userInfo = ["scheduleId": scheduleId]
            try? await center.add(UNNotificationRequest(identifier: "failed \(scheduleId)", content: content, trigger: nil))
        }
    }

    /// Takes away what still shows of reminders that the user has dealt with on another device.
    func clean() async {
        guard !Sample.isAsked, let notices = inbox[.inbox].notices else { return }
        let isWhole = inbox[.inbox].cursor == nil
        let known = Dictionary(notices.compactMap { notice in notice.scheduleId.map { ($0, notice.readAt != nil) } }) { $0 && $1 }
        let shown = await center.deliveredNotifications()
        let done = shown.filter { notification in
            guard let id = notification.request.content.userInfo["scheduleId"] as? String else { return false }
            // The hub tells of it a moment after the device has rung.
            return known[id] ?? (isWhole && notification.date.timeIntervalSinceNow < -120)
        }
        center.removeDeliveredNotifications(withIdentifiers: done.map(\.request.identifier))
        try? await center.setBadgeCount(inbox.unreadCount)
    }
}

/// Keeps what rings in step with what the hub says, while the app is there.
struct AlertUpkeep: ViewModifier {
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    func body(content: Content) -> some View {
        content
            .task(id: words.language) { await session.alerts.begin(words) }
            .onChange(of: store.scheduleNews) { Task { await session.alerts.arm() } }
            .onChange(of: store.settings.hidesTitles) { Task { await session.alerts.arm() } }
            .onChange(of: session.inbox.unreadCount) { Task { await session.alerts.clean() } }
            .onReturn { Task { await session.alerts.begin(words) } }
    }
}
