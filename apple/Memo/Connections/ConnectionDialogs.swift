import MemoKit
import SwiftUI

/// Finds a memo for an event.
struct ConnectMemoDialog: View {
    let event: CalendarEvent
    @CalendarTools private var tools
    @Environment(\.words) private var words

    var body: some View {
        MemoPicker(title: words("event.pickMemo"), description: words("event.pickMemoHint"), ownId: "", takesAny: true) { page in
            Task { _ = await tools.connect(page.id, to: .event(uid: event.uid, occurrenceDate: event.repeats ? event.occurrenceDate : nil)) }
        }
    }
}

/// Finds something of the other apps for a memo.
struct ConnectDialog: View {
    private enum Kind: String, CaseIterable { case event, mail, file }

    private struct Choice: Identifiable {
        let id: String
        let title: String
        let detail: String
        let icon: IconName
        let target: ConnectionTarget
    }

    private struct Question: Hashable {
        let kind: Kind
        let text: String
        let isOn: Bool
    }

    private static let limit = 30
    private static let daysBack = 14

    let page: MemoPage
    @State private var kind = Kind.event
    @State private var text = ""
    /// `nil` until there is an answer.
    @State private var found: [Choice]?
    @State private var isBusy = false
    @CalendarTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var isWithoutCalendar: Bool { kind == .event && !tools.room.isOn }

    var body: some View {
        DialogFrame(words("connection.add"), description: words("connection.addHint")) {
            Segments(
                label: words("connection.kind"), options: Kind.allCases.map { ($0, .text(words("connection.kinds.\($0.rawValue)"))) }, value: kind, isFlush: true, fillsWidth: true
            ) { next in
                guard next != kind else { return }
                (kind, text, found) = (next, "", nil)
            }
            .frame(height: BarHeight.section - 1)
            Hairline()
            if isWithoutCalendar { CalendarQuestion() } else {
                PickerSearch(label: words("connection.\(kind.rawValue)Search"), text: $text).id(kind)
                list
            }
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            if kind == .event, tools.room.isOn {
                BoxButton(words("connection.eventNew"), icon: .plus, look: .outline) { navigator.dialog = .newEvent(day: tools.room.today, for: page) }
            }
        }
        .task(id: Question(kind: kind, text: text, isOn: tools.room.isOn)) { await search() }
    }

    private var list: some View {
        ThinScroll {
            LazyVStack(spacing: 0) {
                if let found {
                    ForEach(found) { choice in
                        PickedRow(title: choice.title, detail: choice.detail, icon: choice.icon) { choose(choice.target) }
                        Hairline()
                    }
                    if found.isEmpty { Text(verbatim: words("connection.\(kind.rawValue)None")).text(.xs).foregroundStyle(.mutedInk).padding(.vertical, 24) }
                } else {
                    RowSkeleton(count: 5)
                }
            }
        }
        .frame(height: 320)
        .opacity(isBusy ? 0.5 : 1)
        .allowsHitTesting(!isBusy)
    }

    private func choose(_ target: ConnectionTarget) {
        isBusy = true
        Task {
            if await tools.connect(page.id, to: target) { dismiss() }
            isBusy = false
        }
    }

    private func search() async {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
        }
        let choices: [Choice]? =
            switch kind {
            case .event: await events(words)
            case .mail: await mail(words)
            case .file: await files(words)
            }
        if !Task.isCancelled { found = choices ?? [] }
    }

    /// Without words they are those around today. Of one that repeats a search finds only the whole, so the next of its times is meant.
    private func events(_ said: String) async -> [Choice]? {
        let room = tools.room
        await room.readUse()
        guard room.isOn else { return [] }
        var events: [CalendarEvent]?
        if said.isEmpty {
            let range = DayRange(from: Day.adding(-7, to: room.today), to: Day.adding(30, to: room.today))
            await room.read(range)
            events = room.events(in: range)?.sorted { ($0.startDate, $0.startTime ?? "", $0.id) < ($1.startDate, $1.startTime ?? "", $1.id) }
        } else {
            events = try? await room.find(said, limit: Self.limit).map { event in event.repeats ? event.nextOccurrence.map(event.moved(to:)) ?? event : event }
        }
        return events?.prefix(Self.limit).map { event in
            Choice(
                id: event.id, title: event.title, detail: "\(DayText.period(event.startDate, event.endDate)), \(event.times(words))", icon: .calendarDays,
                target: .event(uid: event.uid, occurrenceDate: event.repeats ? event.occurrenceDate : nil))
        }
    }

    private func mail(_ said: String) async -> [Choice]? {
        let from = Moment.write(Date(timeIntervalSinceNow: -Double(Self.daysBack * Day.secondsOfDay)))
        return try? await session.hub.readMail(said, since: from, limit: Self.limit).map { mail in
            Choice(
                id: String(mail.id), title: mail.subject.flatMap { $0.isEmpty ? nil : $0 } ?? words("connection.mailUntitled"),
                detail: [mail.sender, mail.moment.map { Moment.brief(day: Moment.day($0)) }].compactMap(\.self).joined(separator: ", "), icon: .mail, target: .mail(mail.id))
        }
    }

    private func files(_ said: String) async -> [Choice]? {
        try? await session.hub.readAssets(said, limit: Self.limit).map { file in
            Choice(
                id: String(file.id), title: file.originalName, detail: "\(FileSize.format(file.sizeBytes)), \(Moment.brief(day: Moment.day(file.createdAt)))",
                icon: file.kind == "image" ? .image : .file, target: .file(file.id))
        }
    }
}

/// A file of the storage that a memo is connected to. It stays in the storage.
struct StoredFileDialog: View {
    let file: Connection
    @State private var picture: CGImage?
    @State private var hasFailed = false
    @State private var isBusy = false
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private var assetId: Int? { if case .file(let id) = file.target { id } else { nil } }
    private var isImage: Bool { file.detail["type"].string == "image" }

    var body: some View {
        DialogFrame(file.title, description: [file.detail["sizeBytes"].int.map(FileSize.format), words("connection.fileKept")].compactMap(\.self).joined(separator: ", ")) {
            ZStack {
                Rectangle().fill(.sidebar)
                if let picture { Image(decorative: picture, scale: 1).resizable().aspectRatio(contentMode: .fit) } else if isImage, !hasFailed {
                    Spinner(size: 20).foregroundStyle(.mutedInk)
                } else {
                    Icon(.file, size: 40).foregroundStyle(.mutedInk)
                }
            }
            .aspectRatio(16 / 10, contentMode: .fit)
            .clipped()
        } footer: {
            BoxButton(words("connection.fileFolder"), icon: .externalLink, look: .ghost) { if let url = HubSite.folder(file.detail["folderId"].string) { openURL(url) } }
            BoxButton(words("connection.fileDownload"), icon: .download, isBusy: isBusy, action: download)
        }
        .task {
            guard isImage, let assetId else { return }
            do {
                let (url, _) = try await session.hub.session.download(from: try await session.hub.assetAddress(assetId))
                defer { try? FileManager.default.removeItem(at: url) }
                picture = await MediaReader.picture(url, maxPixels: 1200)
            } catch {}
            hasFailed = picture == nil
        }
    }

    private func download() {
        guard let assetId else { return }
        isBusy = true
        Task {
            do {
                let (url, _) = try await session.hub.session.download(from: try await session.hub.downloadAddress(ofAsset: assetId))
                defer { try? FileManager.default.removeItem(at: url) }
                try FileSaver.save(url, file.title)
            } catch { toasts.fail(words("connection.fileFailed")) }
            isBusy = false
        }
    }
}

/// Sends a memo to the blog as a draft, or once more to the post that it was sent to before.
struct BlogDraftDialog: View {
    private static let namedFiles = 3

    let page: MemoPage
    @State private var requestId = UUID().uuidString.lowercased()
    @State private var isNew = false
    @State private var hasConflict = false
    @CalendarTools private var tools
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    private var post: Connection? { tools.connections[page.id].last { if case .post = $0.target { !$0.isGone } else { false } } }

    var body: some View {
        let isAgain = post != nil && !isNew
        let isScheduled = isAgain && post?.detail["status"].string == "scheduled"
        SubmitDialog(
            title: words("connection.blog"), description: words("connection.blogHint"), submitLabel: words(isAgain && hasConflict ? "connection.blogOverwrite" : "connection.blogSend"),
            canSubmit: !isScheduled, onSubmit: send
        ) {
            VStack(alignment: .leading, spacing: 16) {
                if let post {
                    FormField(words("connection.blogWay")) {
                        RadioChoices(
                            label: words("connection.blogWay"), options: [(false, words("connection.blogAgain", ["title": .text(post.title)])), (true, words("connection.blogNew"))], value: isNew
                        ) { (isNew, hasConflict) = ($0, false) }
                    }
                }
                Text(verbatim: words("connection.blogLeftOut")).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk)
                if isScheduled { warning("connection.blogScheduledTitle", "connection.blogScheduled") } else if hasConflict { warning("connection.blogConflictTitle", "connection.blogConflict") }
            }
            .padding(16)
        }
        .task { await tools.connections.read(page.id) }
    }

    private func warning(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: words(title)).text(.xs, .semibold).foregroundStyle(.ink)
            Text(verbatim: words(text)).text(.xs, lineHeight: 17).foregroundStyle(.mutedInk)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) { Rectangle().fill(.warning).frame(width: 2) }
        .overlay { Rectangle().strokeBorder(.border) }
    }

    private func send() async -> Bool {
        let isAgain = post != nil && !isNew
        do {
            switch try await tools.connections.sendToBlog(page.id, id: requestId, isNew: !isAgain, overwrites: isAgain && hasConflict) {
            case .conflict:
                hasConflict = true
                return false
            case .done(let draft):
                toasts.show(
                    Toast(text: words("connection.blogSent"), detail: missing(draft), kind: .success, actionLabel: words("connection.open")) {
                        if let url = HubSite.post(draft.postId) { openURL(url) }
                    })
                return true
            }
        } catch {
            toasts.fail(words((error as? HubError)?.code == "MEMO_NOT_ALLOWED" ? "connection.blogRefused" : "connection.blogFailed"))
            return false
        }
    }

    /// The hub does not copy everything.
    private func missing(_ draft: BlogDraft) -> String? {
        guard draft.missingCount > 0 else { return nil }
        let named = draft.missing.prefix(Self.namedFiles).map { "\($0.name) (\(words("connection.blogMissingReason.\($0.reason)")))" }.joined(separator: ", ")
        return [words("connection.blogMissing", ["count": .count(draft.missingCount)]), named].filter { !$0.isEmpty }.joined(separator: " ")
    }
}
