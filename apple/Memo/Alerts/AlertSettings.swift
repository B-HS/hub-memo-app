import MemoKit
import SwiftUI

/// Where the user is told of something while the app is closed, and what such a notification shows.
struct AlertSettings: View {
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private var alerts: AlertRoom { session.alerts }

    var body: some View {
        let settings = store.settings
        VStack(spacing: 0) {
            Text(verbatim: words("notificationSettingsDescription")).text(.xs, lineHeight: 19.5).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side)
                .padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            Hairline()
        }
        if alerts.status == .denied {
            SettingButton(words("app.alerts.here"), hint: words("app.alerts.status.denied"), action: words("settingsPage.open"), onPress: openSystem)
        } else {
            SettingSwitch(words("app.alerts.here"), hint: words("app.alerts.status.\(alerts.status.rawValue)"), isOn: alerts.status == .on) { isOn in
                Task {
                    if isOn { await alerts.start() } else { await alerts.stop() }
                    await alerts.readDevices()
                }
            }
            .disabled(alerts.isPending)
        }
        SettingSwitch(words("pushHidesTitles"), hint: words("pushHidesTitlesHint"), isOn: settings.hidesTitles) { commands.changeSettings(["hidesTitles": .bool($0)]) }
        SettingSwitch(words("mutesMentions"), hint: words("mutesMentionsHint"), isOn: settings.mutesMentions) { commands.changeSettings(["mutesMentions": .bool($0)]) }
        SectionBar(words("devices"))
        deviceList.task { await alerts.readDevices() }
    }

    private func openSystem() {
        #if os(macOS)
            let address = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        #else
            let address = UIApplication.openNotificationSettingsURLString
        #endif
        if let url = URL(string: address) { openURL(url) }
    }

    @ViewBuilder private var deviceList: some View {
        if let devices = alerts.devices {
            if devices.isEmpty {
                VStack(spacing: 0) {
                    Text(verbatim: words("devicesEmpty")).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk).padding(.horizontal, Hand.side).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Hairline()
                }
            } else {
                VStack(spacing: 0) { ForEach(devices, content: row) }.accessibilityElement(children: .contain).accessibilityLabel(words("devices"))
            }
        } else if alerts.hasMissedDevices {
            EmptyBox(words("devicesFailed"), description: words("publishLoadFailedDescription")) {
                BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await alerts.readDevices() } }
            }
        } else {
            RowSkeleton(count: 2)
        }
    }

    private func row(_ device: MemoDevice) -> some View {
        let isOwn = device.id == alerts.deviceId
        let name = device.name.isEmpty ? words("nameless") : device.name
        let used = isOwn ? words("app.alerts.thisDevice") : words("deviceUsedAt", ["time": .text(Moment.whole(device.lastUsedAt))])
        // An app rings by itself, also where the hub does not reach it.
        let notes = [used] + (device.isReachable || isOwn ? [] : [words("deviceIsOff")])
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).text(.xs, lineHeight: 18).foregroundStyle(.ink).lineLimit(1)
                    Text(verbatim: notes.joined(separator: ", ")).text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(words("deviceTest", ["name": .text(name)]), .bellRing, size: .sm) {
                    run { toasts.show(try await alerts.test(device) ? Toast(text: words("deviceTestSent"), kind: .success) : Toast(text: words("deviceTestFailed"), kind: .error)) }
                }
                .disabled(!device.isReachable)
                IconButton(words("deviceRemove", ["name": .text(name)]), .trash2, size: .sm) { run { try await alerts.remove(device) } }.disabled(isOwn && alerts.isPending)
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .frame(minHeight: 47)
            Hairline()
        }
    }

    private func run(_ task: @escaping () async throws -> Void) {
        Task { do { try await task() } catch { toasts.fail(words("deviceFailed")) } }
    }
}
