import MemoKit
import SwiftUI

extension PlaceWeather {
    var icon: IconName {
        let isNight = isDaylight == false
        return switch sky {
        case .clear: isNight ? .moon : .sun
        case .partlyCloudy: isNight ? .cloudMoon : .cloudSun
        case .cloudy, nil: .cloud
        case .fog: .cloudFog
        case .wind: .wind
        case .drizzle: .cloudDrizzle
        case .rain: .cloudRain
        case .thunder: .cloudLightning
        case .snow: .cloudSnow
        case .sleet, .hail: .cloudHail
        case .storm: .tornado
        case .hot: .thermometerSun
        case .cold: .thermometerSnowflake
        }
    }

    var degrees: String { "\(Int(temperature.rounded()))°" }
}

/// Says below the title where a memo was written and what the weather was.
struct OriginLine: View {
    let page: MemoPage
    let isEditable: Bool
    @State private var isOpen = false
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    private var room: OriginRoom { session.origins }

    var body: some View {
        if let origin = page.origin, room.canHave(page) {
            HStack(spacing: 10) {
                Button { isOpen = true } label: {
                    Hovering { isHovered in
                        HStack(spacing: 10) {
                            HStack(spacing: 6) {
                                Icon(.mapPin, size: 14)
                                Text(verbatim: origin.name.isEmpty ? words("app.origin.title") : origin.name).text(.xxs).lineLimit(1)
                            }
                            if let weather = room.weather(of: origin) {
                                HStack(spacing: 6) {
                                    Icon(weather.icon, size: 14)
                                    Text(verbatim: weather.degrees).text(.xxs, .regular, .mono)
                                    if let sky = weather.sky { Text(verbatim: words("app.sky.\(sky.rawValue)")).text(.xxs) }
                                }
                            }
                        }
                        .foregroundStyle(isHovered ? .ink : .mutedInk)
                        .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .box(isPresented: $isOpen, alignsEnd: false) { OriginForm(page: page, origin: origin, isEditable: isEditable) }
                if room.weather(of: origin) != nil { WeatherSource() }
            }
            .task(id: origin) { await room.ask(origin) }
        }
    }
}

/// Apple wants its sign and a way to its sources beside every weather that it gives.
private struct WeatherSource: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button { openURL(OriginRoom.weatherSource) } label: {
            Hovering { isHovered in Text(verbatim: "\u{F8FF} Weather").text(.xxs).foregroundStyle(isHovered ? .ink : .mutedInk).fixedSize().contentShape(.rect) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Apple Weather")
    }
}

/// Shows the place on a map, and lets the user name it, choose another one or take it away.
private struct OriginForm: View {
    let page: MemoPage
    let origin: PageOrigin
    let isEditable: Bool
    @State private var draft: PlaceDraft
    @Environment(MemoSession.self) private var session
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    init(page: MemoPage, origin: PageOrigin, isEditable: Bool) {
        (self.page, self.origin, self.isEditable) = (page, origin, isEditable)
        _draft = State(initialValue: PlaceDraft(MapPlace(spot: origin.spot, name: origin.name)))
    }

    var body: some View {
        ThinScroll {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(verbatim: words("app.origin.title")).text(.xs, .medium).foregroundStyle(.ink)
                    Spacer(minLength: 0)
                    Text(verbatim: Moment.whole(origin.at)).text(.xxs, .regular, .mono).foregroundStyle(.mutedInk)
                }
                if isEditable {
                    PlaceFields(draft: $draft)
                    HStack(spacing: 8) {
                        BoxButton(words("app.origin.remove"), look: .outline, size: .sm) {
                            session.origins.set(nil, on: page)
                            dismiss()
                        }
                        Spacer(minLength: 0)
                        BoxButton(words("map.done"), size: .sm) {
                            save()
                            dismiss()
                        }
                        .disabled(draft.spot == nil)
                    }
                } else {
                    PlaceMap(spot: origin.spot, name: origin.name).frame(height: 192).overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
                }
            }
            .padding(12)
        }
        .frame(width: 320)
        .frame(maxHeight: 560)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        guard let spot = draft.spot else { return }
        let next = PageOrigin(at: origin.at, spot: spot, name: draft.savedName)
        if next != origin { session.origins.set(next, on: page) }
    }
}

/// Whether new memos on this device get their place.
struct OriginSetting: View {
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        if session.account.isAdmin {
            SettingSwitch(words("app.origin.setting"), hint: words(session.origins.isRefused ? "app.origin.refused" : "app.origin.settingHint"), isOn: session.origins.isOn) {
                session.origins.isOn = $0
            }
        }
    }
}
