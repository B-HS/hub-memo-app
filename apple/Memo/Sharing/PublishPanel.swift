import MemoKit
import SwiftUI

/// Publishes a memo, and changes how it is published. Once it is, a change is there at once.
struct PublishPanel: View {
    private enum Work { case save, publish, stop }

    let page: MemoPage
    @State private var slug: String?
    @State private var draft = Publication()
    @State private var isMoreOpen = false
    @State private var busy: Work?
    @State private var hasFailed = false
    @SharingTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        let known = session.sharing.publications
        LoadingBox(state: known != nil ? .ready : hasFailed ? .failed : .loading, title: words("publishLoadFailed"), onRetry: { Task { await read() } }) {
            let publication = known?.first { $0.pageId == page.id }
            VStack(spacing: 0) {
                BoundedScroll(480) { VStack(spacing: 0) { settings(publication) } }
                foot(publication)
            }
        }
        .task { await read() }
    }

    private func read() async {
        hasFailed = false
        hasFailed = await !session.sharing.readPublications()
    }

    private func run(_ work: Work, _ task: @escaping () async -> Void) {
        guard busy == nil else { return }
        busy = work
        Task {
            await task()
            busy = nil
        }
    }

    private func copy(_ text: String, _ message: String) {
        Clipboard.copy(text)
        toasts.show(Toast(text: words(message), kind: .success))
    }

    /// The hub takes all settings together, so those that are not shown here go back as they were.
    private func change(_ publication: Publication?, _ change: @escaping (inout Publication) -> Void) {
        guard var next = publication else { return change(&draft) }
        change(&next)
        run(.save) { if await tools.publish(page.id, next) != nil, next.slug != publication?.slug { slug = nil } }
    }

    // MARK: - Settings

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            content().frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 12)
            Hairline()
        }
    }

    private func toggle(_ name: String, _ hint: String, _ publication: Publication?, _ path: WritableKeyPath<Publication, Bool>, isDisabled: Bool = false) -> some View {
        row {
            SwitchField(words(name), hint: hint, isOn: !isDisabled && (publication ?? draft)[keyPath: path]) { next in change(publication) { $0[keyPath: path] = next } }.disabled(isDisabled)
        }
    }

    @ViewBuilder private func settings(_ publication: Publication?) -> some View {
        let shown = publication ?? draft
        let childCount = store.pages.values.count { $0.kind == .page && $0.isListed && $0.id != page.id && store.pages.wayUp(from: $0.parentId).contains { $0.id == page.id } }
        address(publication)
        if publication != nil { PublishVisits(pageId: page.id) }
        if childCount > 0 || page.isFolder { toggle("publishChildren", words("publishChildrenHint", ["count": .count(childCount)]), publication, \.includesChildren) }
        toggle("publishIndex", words(shown.isForEverybody ? "publishIndexHint" : "publishIndexClosed"), publication, \.isIndexed, isDisabled: !shown.isForEverybody)
        row {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: words("publishExpiry")).text(.xs, .medium).foregroundStyle(.ink)
                    Text(verbatim: words("publishExpiryHint")).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 4) {
                    DayBox(label: words("publishExpiry"), day: shown.lastDay) { day in if day >= Day.today { change(publication) { $0.lastDay = day } } }.frame(width: 144)
                    if shown.expiresAt != nil { IconButton(words("publishExpiryClear"), .x, size: .sm) { change(publication) { $0.lastDay = nil } } }
                }
            }
        }
        Button { isMoreOpen.toggle() } label: {
            HStack {
                Text(verbatim: words("publishMore")).text(.xs, .medium)
                Spacer()
                Icon(.chevronDown, size: 14).rotationEffect(.degrees(isMoreOpen ? 180 : 0))
            }
            .foregroundStyle(.ink)
            .padding(.horizontal, 16)
            .frame(height: 36)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        if isMoreOpen {
            Hairline()
            more(publication, shown)
        }
    }

    @ViewBuilder private func more(_ publication: Publication?, _ shown: Publication) -> some View {
        row {
            SwitchField(words("publishSignedIn"), hint: words("publishSignedInHint"), isOn: !shown.isForEverybody) { isClosed in change(publication) { $0.isForEverybody = !isClosed } }
        }
        toggle("publishDuplicate", words("publishDuplicateHint"), publication, \.allowsDuplicate)
        toggle("publishPath", words("publishPathHint"), publication, \.showsPath)
        row {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: words("publishTheme")).text(.xs, .medium).foregroundStyle(.ink)
                Segments(label: words("publishTheme"), options: Publication.Theme.allCases.map { ($0, .text(words("publicTheme.\($0.rawValue)"))) }, value: shown.theme) { theme in
                    change(publication) { $0.theme = theme }
                }
            }
        }
        row { PublishPreview(page: page, publication: shown) { next in change(publication, next) }.id(publication?.createdAt) }
        if let publication, publication.isForEverybody {
            let code = publication.embedCode(title: publication.title ?? words.name(of: page))
            row {
                FormField(words("publishEmbed"), hint: words("publishEmbedHint")) {
                    HStack(spacing: 8) {
                        CopyField(label: words("publishEmbed"), text: code)
                        BoxButton(words("publishEmbedCopy"), icon: .copy, look: .outline) { copy(code, "publishEmbedCopied") }
                    }
                }
            }
        }
    }

    private func address(_ publication: Publication?) -> some View {
        let text = slug ?? (publication ?? draft).slug
        let isWrong = text.isEmpty ? publication != nil : !Publication.isSlug(text)
        return row {
            FormField(words("publishAddress"), hint: words(publication == nil ? "publishAddressHint" : "publishAddressKeep"), error: isWrong ? words("publishSlugInvalid") : nil) {
                HStack(spacing: 8) {
                    HStack(spacing: 0) {
                        Text(verbatim: "\(MemoRoute.site.host() ?? "")/p/").foregroundStyle(.mutedInk).fixedSize()
                        TextField("", text: Binding(get: { text }, set: { slug = Publication.slug(from: $0) }), prompt: Text(verbatim: words("publishAddressEmpty")).foregroundStyle(.mutedInk))
                            .textFieldStyle(.plain)
                            .autocorrectionDisabled()
                            #if os(iOS)
                                .textInputAutocapitalization(.never)
                            #endif
                            .foregroundStyle(.ink)
                            .accessibilityLabel(words("publishAddress"))
                    }
                    .text(.xs, .regular, .mono)
                    .padding(.horizontal, 10)
                    .frame(height: Hand.field)
                    .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(isWrong ? Tone.destructive : .field) }
                    if let publication {
                        if text != publication.slug {
                            BoxButton(words("publishAddressChange"), isBusy: busy == .save) { change(publication) { $0.slug = text } }.disabled(isWrong)
                        } else {
                            BoxButton(words("publishCopy"), icon: .copy, look: .outline) { copy(publication.address().absoluteString, "publishCopied") }
                        }
                    }
                }
            }
        }
    }

    private func foot(_ publication: Publication?) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 8) {
                if let publication {
                    HStack(spacing: 4) {
                        Text(verbatim: words("published"))
                        Text(verbatim: Moment.whole(publication.createdAt)).text(.xxs, .regular, .mono)
                    }
                    .text(.xxs)
                    .foregroundStyle(.mutedInk)
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    BoxButton(words("publishStop"), look: .destructive, isBusy: busy == .stop) {
                        run(.stop) {
                            guard await tools.stopPublishing(page.id) else { return }
                            (draft, slug) = (publication, nil)
                        }
                    }
                    BoxButton(words("publishOpen")) { openURL(publication.address()) }
                } else {
                    Spacer(minLength: 0)
                    BoxButton(words("publishSubmit"), isBusy: busy == .publish) {
                        run(.publish) {
                            var next = draft
                            next.slug = slug ?? draft.slug
                            guard let saved = await tools.publish(page.id, next) else { return }
                            slug = nil
                            copy(saved.address().absoluteString, "publishDone")
                        }
                    }
                    .disabled(slug.map { !$0.isEmpty && !Publication.isSlug($0) } ?? false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

/// How often a published page was opened. Only its owner sees that, and nobody sees who it was.
private struct PublishVisits: View {
    let pageId: String
    @State private var visits: Visits?
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            if let visits {
                let days = visits.days(upTo: Day.today)
                let most = Double(max(days.map(\.count).max() ?? 1, 1))
                HStack(alignment: .bottom, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: words("publishViews")).text(.xs, .medium).foregroundStyle(.ink)
                        Text(visits.total, format: .number).text(.lg, .regular, .mono).foregroundStyle(.ink)
                        Text(verbatim: words("publishViewsRecent", ["days": .count(Visits.dayCount), "count": .count(days.reduce(0) { $0 + $1.count })])).text(.xxs).foregroundStyle(.mutedInk)
                    }
                    .fixedSize()
                    HStack(alignment: .bottom, spacing: 1) {
                        ForEach(days, id: \.date) { day in
                            Rectangle().fill(day.count == 0 ? Tone.border : .ink).frame(maxWidth: 8).frame(height: max(1, Double(day.count) / most * 48))
                                .help("\(Moment.brief(day: day.date)) \(day.count)")
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .bottomTrailing)
                    .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                Hairline()
            }
        }
        .task { visits = try? await session.hub.readVisits(of: pageId) }
    }
}

/// What an address shows when somebody puts it into a message. Without a choice that is what the page has itself.
private struct PublishPreview: View {
    private static let maxTitle = 200
    private static let maxDescription = 500

    let page: MemoPage
    let publication: Publication
    let onChange: (@escaping (inout Publication) -> Void) -> Void
    @State private var title: String
    @State private var description: String
    @State private var isPicking = false
    @State private var isSending = false
    @FileCommands private var files
    @Environment(\.words) private var words

    init(page: MemoPage, publication: Publication, onChange: @escaping (@escaping (inout Publication) -> Void) -> Void) {
        self.page = page
        self.publication = publication
        self.onChange = onChange
        _title = State(initialValue: publication.title ?? "")
        _description = State(initialValue: publication.description ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: words("publishPreview")).text(.xs, .medium).foregroundStyle(.ink)
                Text(verbatim: words("publishPreviewHint")).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk)
            }
            FormField(words("publishPreviewTitle")) {
                TextBox(label: words("publishPreviewTitle"), text: $title, placeholder: words.name(of: page), onSubmit: { save(title, \.title, Self.maxTitle) }, onLeave: { save(title, \.title, Self.maxTitle) })
            }
            FormField(words("publishPreviewDescription")) {
                TextBox(
                    label: words("publishPreviewDescription"), text: $description, placeholder: words("publishPreviewDescriptionEmpty"),
                    onSubmit: { save(description, \.description, Self.maxDescription) }, onLeave: { save(description, \.description, Self.maxDescription) })
            }
            HStack(spacing: 12) {
                if let fileId = publication.imageFileId {
                    WithFile(fileId) { file in CoverPicture(file: file, offset: 0.5).frame(width: 112, height: 64).clipped().overlay { Rectangle().strokeBorder(.border) } }.id(fileId)
                }
                BoxButton(words(publication.imageFileId == nil ? "publishPreviewPick" : "publishPreviewPickOther"), icon: .imagePlus, look: .outline, isBusy: isSending) { isPicking = true }
                if publication.imageFileId != nil { IconButton(words("publishPreviewPictureRemove"), .x, size: .sm) { onChange { $0.imageFileId = nil } } }
            }
        }
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.image]) { result in
            guard case .success(let url) = result else { return }
            isSending = true
            Task {
                // The publication can only name a picture that the hub has.
                if let fileId = await files.add([url], toRow: page.id).first { onChange { $0.imageFileId = fileId } }
                isSending = false
            }
        }
    }

    /// The hub takes no empty text.
    private func save(_ text: String, _ path: WritableKeyPath<Publication, String?>, _ limit: Int) {
        let next = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit))
        guard next != publication[keyPath: path] ?? "" else { return }
        onChange { $0[keyPath: path] = next.isEmpty ? nil : next }
    }
}
