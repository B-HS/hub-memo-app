import MemoKit
import SwiftUI

enum ShareTab: String, CaseIterable { case people, web }

/// Who may see a page: the people that were let in, and everybody on the web. Only its owner can publish it.
struct ShareDialog: View {
    let page: MemoPage
    @State private var tab: ShareTab
    @Environment(\.words) private var words

    init(page: MemoPage, tab: ShareTab) {
        self.page = page
        _tab = State(initialValue: page.isOwn ? tab : .people)
    }

    var body: some View {
        DialogFrame(words("share.title"), description: words.name(of: page), width: 512) {
            VStack(spacing: 0) {
                if page.isOwn {
                    Segments(label: words("share.tabs"), options: ShareTab.allCases.map { ($0, .text(words("share.tab.\($0.rawValue)"))) }, value: tab, isFlush: true, fillsWidth: true) { tab = $0 }
                        .frame(height: BarHeight.section - 1)
                    Hairline()
                }
                switch tab {
                case .people: PeoplePanel(page: page)
                case .web: PublishPanel(page: page)
                }
            }
        }
    }
}

/// Somebody with their picture, and with what can be done about them.
struct PersonLine<Trailing: View>: View {
    let person: MemoPerson
    var description: String?
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Avatar(name: person.name, address: person.image)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: person.name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                    if let description, !description.isEmpty { Text(verbatim: description).text(.xxs).foregroundStyle(.mutedInk).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) { trailing() }.text(.xxs).foregroundStyle(.mutedInk).fixedSize()
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            Hairline()
        }
    }
}

/// A list that the hub has to tell first.
struct LoadingBox<Content: View>: View {
    enum State { case loading, failed, ready }

    let state: State
    let title: String
    let onRetry: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.words) private var words

    var body: some View {
        switch state {
        case .ready: content()
        case .loading: RowSkeleton(count: 4)
        case .failed: EmptyBox(title, description: words("publishLoadFailedDescription")) { BoxButton(words("retry"), icon: .rotateCw, look: .outline, action: onRetry) }
        }
    }
}

/// Who may see a page and what they may do with it. Only those who manage it can change that.
private struct PeoplePanel: View {
    let page: MemoPage
    @State private var email = ""
    @State private var role = MemoRole.editor
    @State private var linkRole = MemoRole.viewer
    /// The hub tells the address of an invite only once.
    @State private var address: String?
    /// What waits for the hub: a person, an invite, a request, or a part of the panel.
    @State private var busyKey: String?
    @State private var hasFailed = false
    @SharingTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var me: String { session.account.id }
    private var roles: [(value: MemoRole, name: String)] { words.roles(for: page.kind) }
    private var trimmed: String { email.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let access = session.sharing.access[page.id]
        LoadingBox(state: access != nil ? .ready : hasFailed ? .failed : .loading, title: words("share.loadFailed"), onRetry: { Task { await read() } }) {
            if let access { BoundedScroll(520) { VStack(spacing: 0) { list(access) } } }
        }
        .task { await read() }
    }

    private func read() async {
        hasFailed = false
        hasFailed = await !session.sharing.readAccess(to: page.id, isFresh: true)
    }

    private func run(_ key: String, _ task: @escaping () async -> Void) {
        guard busyKey == nil else { return }
        busyKey = key
        Task {
            await task()
            busyKey = nil
        }
    }

    // MARK: - Inviting

    private func invite(_ key: String, email: String?, as role: MemoRole) {
        run(key) {
            guard let invite = await tools.invite(to: page.id, email: email, as: role) else { return }
            address = invite.address.absoluteString
            if email != nil { self.email = "" }
            copy(invite.address.absoluteString, email == nil ? "share.linkMade" : "share.invited")
        }
    }

    private func copy(_ text: String, _ message: String) {
        Clipboard.copy(text)
        toasts.show(Toast(text: words(message), kind: .success))
    }

    private func submit() { if !trimmed.isEmpty { invite("email", email: trimmed, as: role) } }

    @ViewBuilder private var inviting: some View {
        let isNarrow = width == .phone
        VStack(alignment: .leading, spacing: 8) {
            FormField(words("share.invite"), hint: words(page.kind == .page ? "share.inviteHint" : "share.inviteHintFolder")) {
                let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    TextBox(label: words("share.invite"), text: $email, placeholder: words("share.email"), onSubmit: submit)
                        #if os(iOS)
                            .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                        #endif
                    HStack(spacing: 8) {
                        OptionBox(label: words("share.inviteRole"), options: roles, value: role, width: 128) { role = $0 }
                        BoxButton(words("share.inviteSubmit"), isBusy: busyKey == "email", action: submit).disabled(trimmed.isEmpty).fixedSize()
                    }
                }
            }
        }
        .padding(.horizontal, Hand.side)
        .padding(.vertical, 12)
        Hairline()
        let layout = isNarrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: words("share.link")).text(.xs, .medium).foregroundStyle(.ink)
                Text(verbatim: words("share.linkHint")).text(.xxs, lineHeight: 15).foregroundStyle(.mutedInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                OptionBox(label: words("share.linkRole"), options: roles, value: linkRole, width: 128) { linkRole = $0 }
                BoxButton(words("share.linkMake"), icon: .link2, look: .outline, isBusy: busyKey == "link") { invite("link", email: nil, as: linkRole) }.fixedSize()
            }
        }
        .padding(.horizontal, Hand.side)
        .padding(.vertical, 12)
        Hairline()
        if let address {
            HStack(spacing: 8) {
                CopyField(label: words("share.address"), text: address)
                BoxButton(words("publishCopy"), icon: .copy, look: .outline) { copy(address, "publishCopied") }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 12)
            .background(Tone.muted.faded(0.3))
            Hairline()
        }
    }

    // MARK: - Who is there

    @ViewBuilder private func list(_ access: PageAccess) -> some View {
        if access.canManage { inviting }
        if !access.requests.isEmpty {
            SectionBar(words("share.requests"), count: access.requests.count)
            ForEach(access.requests, content: request)
        }
        SectionBar(words("share.people"), count: access.people.count)
        PersonLine(person: access.owner, description: access.owner.id == me ? words("share.me") : nil) { Text(verbatim: words.role(.owner)) }
        ForEach(access.members) { member in
            PersonLine(person: member.person, description: member.id == me ? "\(words("share.me")) · \(words.rights(member.role))" : describe(member)) { end(of: member, access) }
        }
        if !access.invites.isEmpty {
            SectionBar(words("share.invites"), count: access.invites.count)
            ForEach(access.invites, content: row)
        }
        if access.canManage, page.parentId != nil {
            SwitchField(words("share.inherits"), hint: words("share.inheritsHint"), isOn: access.inherits) { next in run("inherits") { await tools.setInheritance(of: page.id, next) } }
                .disabled(busyKey != nil)
                .padding(.horizontal, Hand.side)
                .padding(.vertical, 12)
        }
    }

    private func describe(_ member: PageAccess.Member) -> String {
        let place = member.isInherited ? words("share.from", ["name": .text(member.pageTitle.flatMap { $0.isEmpty ? nil : $0 } ?? words("share.above"))]) : nil
        return [member.email, place].compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private func end(of member: PageAccess.Member, _ access: PageAccess) -> some View {
        if member.id == me {
            Text(verbatim: words.role(member.role))
            if !member.isInherited {
                BoxButton(words("share.leave"), look: .outline, size: .sm, isBusy: busyKey == "leave") { run("leave") { if await tools.leave(page.id) { dismiss() } } }
            }
        } else if !access.canManage {
            Text(verbatim: words.role(member.role))
        } else if member.role == .none {
            Text(verbatim: words.role(.none))
            BoxButton(words("share.letIn"), look: .outline, size: .sm, isBusy: busyKey == member.id) { run(member.id) { await tools.removeMember(member.id, from: page.id) } }
        } else {
            // What was given above can only grow here.
            OptionBox(label: words("share.roleOf", ["name": .text(member.name)]), options: roles.filter { !member.isInherited || $0.value >= member.role }, value: member.role, width: 112) { next in
                run(member.id) { await tools.changeRole(of: member.id, in: page.id, to: next) }
            }
            .disabled(busyKey != nil)
            IconButton(words("share.remove", ["name": .text(member.name)]), .x, size: .sm) {
                run(member.id) {
                    if member.isInherited { await tools.changeRole(of: member.id, in: page.id, to: .none) } else { await tools.removeMember(member.id, from: page.id) }
                }
            }
            .disabled(busyKey != nil)
        }
    }

    private func request(_ request: PageAccess.Request) -> some View {
        let wants = words("share.wants", ["role": .text(words.role(request.role))])
        return PersonLine(person: request.person, description: [request.email, wants, request.message].compactMap { $0 }.joined(separator: " · ")) {
            BoxButton(words("share.refuse"), look: .ghost, size: .sm) { run(request.id) { await tools.answer(request.id, of: page.id, as: nil) } }.disabled(busyKey != nil)
            BoxButton(words("share.allow"), size: .sm, isBusy: busyKey == request.id) {
                let granted = roles.contains { $0.value == request.role } ? request.role : .viewer
                run(request.id) { await tools.answer(request.id, of: page.id, as: granted) }
            }
        }
    }

    private func row(_ invite: PageAccess.Invite) -> some View {
        let name = invite.email ?? words("share.linkInvite")
        let until = invite.expiresAt.map { words("share.until", ["date": .text(Moment.brief(day: Moment.day($0)))]) }
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: name).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                    Text(verbatim: [words.role(invite.role), until].compactMap { $0 }.joined(separator: " · ")).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                BoxButton(words("share.takeBack"), look: .ghost, size: .sm, isBusy: busyKey == invite.id) { run(invite.id) { await tools.takeBack(invite.id, of: page.id) } }
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(minHeight: 44)
            Hairline()
        }
    }
}

/// Text that can only be copied.
struct CopyField: View {
    let label: String
    let text: String

    var body: some View {
        Text(verbatim: text).text(.xs, .regular, .mono).foregroundStyle(.ink).lineLimit(1).textSelection(.enabled)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: Hand.field, maxHeight: Hand.field, alignment: .leading)
            .background(.card)
            .overlay { RoundedRectangle(cornerRadius: 2).strokeBorder(.field) }
            .accessibilityLabel(label)
            .accessibilityValue(text)
    }
}

// MARK: - Notices and invites

/// Says above a page whose it is, or that others see it too. A press shows who they are.
struct ShareNotice: View {
    let page: MemoPage
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let sharedAt = page.isOwn ? store.pages.wayUp(from: page.id).first(where: \.isShared) : nil
        if !page.isOwn || sharedAt != nil {
            HStack(spacing: 6) {
                Icon(.users, size: 14)
                Button { navigator.dialog = .share(page, .people) } label: {
                    Text(verbatim: page.share.map { words("share.isOf", ["name": .text($0.owner.name)]) } ?? words(sharedAt?.id == page.id ? "share.isShared" : "share.isSharedAbove"))
                        .underline().lineLimit(1)
                }
                .buttonStyle(.plain)
                if !page.isOwn { Text(verbatim: words.rights(page.role)).fixedSize() }
            }
            .text(.xxs)
            .foregroundStyle(.mutedInk)
        }
    }
}

/// Says above a memo that others can read it.
struct PublicationNotice: View {
    let page: MemoPage
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(\.openURL) private var openURL
    @Environment(\.words) private var words

    var body: some View {
        let isMaybeShown = store.pages.wayUp(from: page.id).contains(where: \.isPublished)
        Group {
            if isMaybeShown, let publication = session.sharing.publications.flatMap({ store.pages.publication(of: page, in: $0) }) {
                let isOwn = publication.pageId == page.id
                if !publication.hasEnded() {
                    HStack(spacing: 6) {
                        Icon(.globe, size: 14)
                        Text(verbatim: words(isOwn ? "published" : "publishedAbove")).fixedSize()
                        Button { openURL(publication.address(of: isOwn ? nil : page.id)) } label: {
                            Text(verbatim: "/p/\(publication.slug)").text(.xxs, .regular, .mono).underline().foregroundStyle(.ink).lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                } else if isOwn {
                    Text(verbatim: words("publishEnded"))
                }
            }
        }
        .text(.xxs)
        .foregroundStyle(.mutedInk)
        .task(id: isMaybeShown) { if isMaybeShown { await session.sharing.readPublications(isFresh: false) } }
    }
}

/// The invites that wait for an answer of the user.
struct ReceivedInvites: View {
    @State private var refusedId: String?
    @SharingTools private var tools
    @Environment(MemoSession.self) private var session
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let invites = session.sharing.received
        VStack(spacing: 0) {
            if !invites.isEmpty { SectionBar(words("share.received"), count: invites.count) }
            ForEach(invites) { invite in
                PersonLine(person: invite.from, description: "\(invite.title.isEmpty ? words("nameless") : invite.title) · \(words.role(invite.role))") {
                    BoxButton(words("share.refuse"), look: .ghost, size: .sm, isBusy: refusedId == invite.id) {
                        refusedId = invite.id
                        Task {
                            await tools.refuse(invite.id)
                            refusedId = nil
                        }
                    }
                    BoxButton(words("share.accept"), size: .sm) { navigator.dialog = .acceptInvite(invite) }
                }
            }
        }
        .background(.card)
        .task { await session.sharing.readReceived() }
    }
}

/// Lets the user into a page that somebody has invited them to, by a link or by name.
struct AcceptDialog: View {
    let description: String
    /// `nil` for a link that holds no invite.
    let accept: (() async throws -> String)?
    @State private var isBusy = false
    @SharingTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        if Platform.isPhone {
            SystemQuestion(
                title: words("share.acceptTitle"), description: description, cancelLabel: accept == nil ? words("close") : nil,
                answers: accept == nil ? [] : [Answer(label: words("share.accept"), action: submit)])
        } else {
            DialogFrame(words("share.acceptTitle"), description: description) {
            } footer: {
                BoxButton(words("cancel"), look: .outline, action: dismiss)
                BoxButton(words("share.accept"), isBusy: isBusy, action: submit).disabled(accept == nil)
            }
        }
    }

    private func submit() {
        guard let accept, !isBusy else { return }
        isBusy = true
        Task {
            if let pageId = await tools.accept(accept) {
                dismiss()
                navigator.open(.page(pageId, in: .pages(.shared)))
            }
            isBusy = false
        }
    }
}

/// Says who will see pages before they go into a folder that others see.
struct MoveIntoSharedDialog: View {
    private static let listed = 3

    let moved: [MemoPage]
    let folder: MemoPage
    @State private var isAsked = false
    @Commands private var commands
    @Environment(MemoSession.self) private var session
    @Environment(\.words) private var words

    var body: some View {
        ConfirmDialog(title: words("share.moveTitle"), description: description, confirmLabel: words("move"), isDestructive: false, isBusy: !isAsked) { commands.move(moved, into: folder.id) }
            .task {
                await session.sharing.readAccess(to: folder.id)
                isAsked = true
            }
    }

    private var description: String {
        let names = session.sharing.access[folder.id]?.people.dropFirst().map(\.name) ?? []
        let place = WordValue.text(words.name(of: folder))
        if names.isEmpty { return words("share.moveSomebody", ["folder": place]) }
        let shown = WordValue.text(names.prefix(Self.listed).joined(separator: ", "))
        if names.count <= Self.listed { return words("share.moveNames", ["folder": place, "names": shown]) }
        return words("share.moveMany", ["folder": place, "names": shown, "count": .count(names.count - Self.listed)])
    }
}

/// Gives up a page of somebody else. Its owner keeps it.
struct LeaveDialog: View {
    let page: MemoPage
    @State private var isBusy = false
    @SharingTools private var tools
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        ConfirmDialog(
            title: words("share.leaveTitle", ["name": .text(words.name(of: page))]), description: words("share.leaveDescription"), confirmLabel: words("share.leave"), isBusy: isBusy
        ) {
            isBusy = true
            Task {
                if await tools.leave(page.id) {
                    toasts.show(Toast(text: words("share.left"), kind: .success))
                    dismiss()
                    navigator.replace(.home)
                }
                isBusy = false
            }
        }
    }
}

/// Asks whoever manages a page to let the user in. Nothing tells whether there is such a page.
struct RequestAccessDialog: View {
    let pageId: String
    @State private var role = MemoRole.viewer
    @State private var message = ""
    @SharingTools private var tools
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        SubmitDialog(title: words("share.request"), description: words("share.requestDescription"), submitLabel: words("share.requestSubmit")) {
            guard await tools.requestAccess(to: pageId, as: role, message.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
            toasts.show(Toast(text: words("share.requested"), kind: .success))
            return true
        } content: {
            VStack(alignment: .leading, spacing: 12) {
                FormField(words("share.requestRole")) { OptionBox(label: words("share.requestRole"), options: words.roles(for: .page), value: role) { role = $0 } }
                FormField(words("share.requestMessage")) { TextArea(label: words("share.requestMessage"), text: $message) }
            }
            .padding(16)
        }
    }
}
