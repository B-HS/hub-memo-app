import MemoKit
import SwiftUI

/// Where the other apps of the hub show what a memo is connected to.
enum HubSite {
    static func post(_ id: Int) -> URL? { URL(string: "https://blog.gumyo.net/edit/\(id)") }
    static func article(_ id: Int) -> URL? { URL(string: "https://trend.gumyo.net/article/\(id)") }

    static func mail(_ id: Int, accountId: Int?, _ language: Language) -> URL? {
        var parts = URLComponents(string: "https://mail.gumyo.net/\(language == .en ? "en" : "ko")/mail")
        parts?.queryItems = (accountId.map { [URLQueryItem(name: "accountId", value: String($0))] } ?? []) + [URLQueryItem(name: "messageId", value: String(id))]
        return parts?.url
    }

    static func folder(_ id: String?) -> URL? {
        var parts = URLComponents(string: "https://storage.gumyo.net/storage")
        if let id { parts?.queryItems = [URLQueryItem(name: "folder", value: id)] }
        return parts?.url
    }
}

/// What the user has connected a memo to, above its text. Nobody else sees it.
struct PageConnections: View {
    let page: MemoPage
    @CalendarTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private struct Key: Hashable {
        let pageId: String
        let isKnown: Bool
        let news: Int
        let isReachable: Bool
    }

    var body: some View {
        let connections = tools.connections[page.id]
        VStack(spacing: 0) {
            if !connections.isEmpty {
                FlowLayout(spacing: 6, lineSpacing: 6) { ForEach(connections, content: chip) }
                    .accessibilityElement(children: .contain).accessibilityLabel(words("connection.title")).help(words("connection.isPrivate"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: Key(pageId: page.id, isKnown: page.seq > 0, news: tools.connections.news, isReachable: tools.room.isReachable)) { await tools.connections.read(page.id) }
        .task(id: connections.contains { $0.days != nil }) { if connections.contains(where: { $0.days != nil }) { await tools.room.readUse() } }
    }

    private func chip(_ connection: Connection) -> some View {
        HStack(spacing: 0) {
            if case .event = connection.target, !connection.isGone { Rectangle().fill(EventColor.tone(color(of: connection))).frame(width: 4) }
            Button { open(connection) } label: {
                Hovering { isHovered in
                    HStack(spacing: 8) {
                        Icon(connection.icon, size: 14).foregroundStyle(.mutedInk)
                        Text(verbatim: connection.title).text(.xs, .medium).foregroundStyle(connection.isGone ? Tone.mutedInk : .ink).strikethrough(connection.isGone).lineLimit(1)
                        Text(verbatim: describe(connection)).text(.xxs).monospacedDigit().foregroundStyle(.mutedInk).lineLimit(1).fixedSize()
                    }
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .background(isHovered && !connection.isGone ? Tone.muted.faded(0.4) : .clear)
                    .contentShape(.rect)
                }
            }
            .buttonStyle(.plain)
            .allowsHitTesting(!connection.isGone)
            if tools.room.isReachable {
                Hairline(isVertical: true)
                Button { tools.disconnect(connection.id) } label: { Icon(.x, size: 14).foregroundStyle(.mutedInk).frame(width: 28).frame(maxHeight: .infinity).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(connection.title): \(words("connection.remove"))")
            }
        }
        .frame(height: 32)
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
    }

    private func color(of connection: Connection) -> EventColor? {
        EventColor(name: connection.detail["color"].string ?? tools.room.groups.first { $0.id == connection.detail["groupId"].string }?.color)
    }

    private func day(_ moment: String?) -> String { moment.map { DayText(words: words).brief(Moment.day($0)) } ?? "" }

    private func describe(_ connection: Connection) -> String {
        let detail = connection.detail
        if connection.isGone { return words("connection.gone") }
        switch connection.target {
        case .event:
            guard let days = connection.days else { return "" }
            let times = detail["isAllDay"].bool == true ? words("event.allDay") : [detail["startTime"].string, detail["endTime"].string].compactMap(\.self).joined(separator: " – ")
            return "\(DayText.period(days.from, days.to)) \(times)"
        case .mail: return [detail["from"]["name"].string ?? detail["from"]["address"].string ?? "", day(detail["receivedAt"].string)].filter { !$0.isEmpty }.joined(separator: ", ")
        case .article: return day(detail["publishedAt"].string)
        case .file: return FileSize.format(detail["sizeBytes"].int ?? 0)
        case .post: return words("connection.post.\(detail["status"].string ?? "draft")")
        }
    }

    private func open(_ connection: Connection) {
        let address: URL?
        switch connection.target {
        case .event(let uid, _):
            let day = connection.detail["startDate"].string ?? Day.today
            return navigator.open(.list(.calendar(day: day, event: EventPlace(uid: uid, date: day))))
        case .file: return navigator.dialog = .storedFile(connection)
        case .mail(let id): address = HubSite.mail(id, accountId: connection.detail["accountId"].int, words.language)
        case .article(let id): address = HubSite.article(id)
        case .post(let id): address = HubSite.post(id)
        }
        if let address { openURL(address) }
    }
}

extension Connection {
    var icon: IconName {
        if isGone { return .link2Off }
        switch target {
        case .event: return .calendarDays
        case .mail: return .mail
        case .article: return .newspaper
        case .file: return detail["type"].string == "image" ? .image : .file
        case .post: return .squarePen
        }
    }
}
