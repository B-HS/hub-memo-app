import MemoKit
import SwiftUI

/// The memo that is open, or a word on why there is none.
struct BodyPane: View {
    let view: ListView
    let pageId: String?
    /// Whether it stands beside or over the screen that is open.
    var isBeside = false
    /// The way back to the database of a row that was opened from it.
    var databaseRoute: MemoRoute?
    /// Closes what stands beside a database.
    var onClose: (() -> Void)?
    @State private var memoBody: MemoBody?
    @State private var editor: BodyEditor?
    @State private var isFinding = Sample.words != nil
    @State private var isLookOpen = Sample.showsLook
    /// The others who have the memo open.
    @State private var peers: [Peer] = []
    @State private var bubbleId = UUID()
    @Commands private var commands
    @Environment(Floating.self) private var floating
    @Environment(\.people) private var people
    @Environment(\.hasSidePane) private var hasSidePane
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.self) private var surroundings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isPhoneScreen) private var isPhoneScreen
    @Environment(\.shellWidth) private var width
    @Environment(\.words) private var words

    private var page: MemoPage? { pageId.flatMap { store.pages[$0] } }

    var body: some View {
        Group {
            if let page {
                HStack(spacing: 0) {
                    memo(page)
                    if hasTalk, talk.isOpen, hasSidePane {
                        Hairline(isVertical: true)
                        CommentsPane(pageId: page.id).frame(width: SidePaneWidth.panel)
                    }
                }
            } else {
                nothing
            }
        }
        .withPeople(of: page)
        .task(id: companyId) { await watchCompany() }
        .task(id: pageId) {
            guard let pageId else { return }
            session.noteOpening(of: pageId)
            if hasTalk { if let threadId = openedThreadId { talk.open(threadId) } else { talk.close() } }
            memoBody = store.openBody(pageId)
        }
        .task(id: address) { await showPlace() }
        .onDisappear {
            floating.hide(bubbleId)
            if hasTalk, talk.marks === editor?.marks { talk.close() }
            editor?.close()
            if let memoBody { store.closeBody(memoBody) }
        }
    }

    // MARK: - Others

    /// The conversation that the address of the window names.
    private var openedThreadId: String? {
        guard case .page(let place) = navigator.route, place.pageId == pageId || place.rowId == pageId else { return nil }
        return place.threadId
    }

    private var talk: PageTalk { navigator.talk }
    /// A memo over or beside another one has no room for what people say about it.
    private var hasTalk: Bool { page != nil && (!isBeside || onClose != nil) }
    private func canTalk(_ page: MemoPage) -> Bool { hasTalk && page.hasComments && page.allows(.commenter) }

    /// The memo, while others may have it open too. The hub cannot tell who has a locked one.
    private var companyId: String? {
        guard let page, !page.isLocked, page.trashedAt == nil, store.pages.isShared(page) else { return nil }
        return page.id
    }

    private func watchCompany() async {
        guard let companyId else { return peers = [] }
        let id = store.presence.join(companyId) { peers = $0 }
        store.presence.setCursor(on: companyId) { [weak editor] in editor?.marks.cursor }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        store.presence.leave(companyId, id)
    }

    private var shownPeers: [ShownPeer] {
        peers.map { peer in
            let person = people.first { $0.id == peer.userId }
            let name = peer.userId == session.account.id ? words("presence.me") : person?.name ?? words("presence.somebody")
            return ShownPeer(peer: peer, name: name, image: person?.image)
        }
    }

    private struct Marked: Equatable {
        var threads: [MemoThread]
        var activeId: String?
        var draft: ThreadPlace?
        var editor: ObjectIdentifier?
    }

    private func marked(_ page: MemoPage) -> Marked {
        let isShown = hasTalk && talk.isOpen
        return Marked(
            threads: hasTalk && page.hasComments ? session.threads(of: page.id).open : [], activeId: isShown ? talk.activeId : nil, draft: isShown ? talk.draft : nil,
            editor: editor.map(ObjectIdentifier.init))
    }

    private func connectMarks(_ page: MemoPage) {
        guard let editor else { return }
        let marks = editor.marks
        if hasTalk { talk.marks = marks }
        marks.canTalk = canTalk(page)
        marks.onStart = { talk.start($0) }
        marks.onOpen = { if hasTalk { talk.open($0) } }
        let pageId = page.id
        marks.onCursorMove = {
            store.presence.move(on: pageId)
            showBubble()
        }
        if companyId == pageId { store.presence.setCursor(on: pageId) { [weak editor] in editor?.marks.cursor } }
        marks.show(shownPeers)
    }

    /// A button at the chosen text, for those who may talk about it but have no toolbar to change it.
    private func showBubble() {
        guard let editor, editor.marks.canTalk, !editor.isEditable, let range = editor.active.view.flatMap({ Range($0.chosen) }), !range.isEmpty,
            let frame = editor.active.view?.frame(of: range)
        else { return floating.hide(bubbleId) }
        let place = editor.marks.place
        let button = BoxButton(words("comment.add"), icon: .messageSquarePlus, look: .outline, size: .sm) {
            floating.hide(bubbleId)
            talk.start(place)
        }
        floating.show(FloatingItem(id: bubbleId, kind: .choices(anchor: frame), content: AnyView(button.background(.popover)), onDismiss: {}))
    }

    private struct Address: Equatable {
        var blockId: String?
        var fileId: String?
        var hasEditor: Bool
    }

    /// The part of the memo that the address of the window names.
    private var address: Address? {
        guard case .page(let place) = navigator.route, place.pageId == pageId, place.blockId != nil || place.fileId != nil else { return nil }
        return Address(blockId: place.blockId, fileId: place.fileId, hasEditor: editor != nil)
    }

    private func showPlace() async {
        guard let address, address.hasEditor else { return }
        // The lines have their heights once they were drawn.
        try? await Task.sleep(for: .milliseconds(150))
        if !Task.isCancelled { editor?.show(blockId: address.blockId, fileId: address.fileId) }
    }

    @ViewBuilder private var lead: some View {
        if let databaseRoute, !isBeside {
            BarIconButton(words("database.back"), .chevronLeft, line: .trailing) { navigator.goUp(to: databaseRoute) }
        } else if !width.hasList, !isBeside {
            BarIconButton(words("backToList"), .chevronLeft, line: .trailing) { navigator.goUp(to: .list(view)) }
        }
    }

    private var nothing: some View {
        MemoPane {
            lead
        } trail: {
        } end: {
        } status: {
            PaneStatus(text: nil)
        } actions: {
        } content: {
            VStack(spacing: 0) {
                if pageId == nil {
                    EmptyBox(words("notChosenTitle"), description: words("notChosenDescription"), icon: .fileText)
                } else if store.status == .loading || store.status == .ready && !store.isComplete {
                    RowSkeleton()
                } else {
                    EmptyBox(words("memoUnknownTitle"), description: words("memoUnknownDescription"), icon: .fileText) {
                        if let pageId { BoxButton(words("share.request"), icon: .userPlus, look: .outline) { navigator.dialog = .requestAccess(pageId: pageId) } }
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - The memo

    private func memo(_ page: MemoPage) -> some View {
        let isTrashed = page.trashedAt != nil
        let canEdit = !isTrashed && !page.isReadOnly && page.isEditable && store.vault.isOpen(page.encryption)
        let isWriting = width == .phone && editor?.isWriting == true

        return VStack(spacing: 0) {
            if !isPhoneScreen {
                PageBar {
                    lead
                } content: {
                    PageTrail(page: page, view: view, isBeside: isBeside)
                } end: {
                    bar(page, isTrashed: isTrashed)
                }
            }
            if canEdit, width != .phone, let editor { BodyToolbar(editor: editor.active) }
            if isFinding, let editor { FindBar(editor: editor) { isFinding = false }.id(ObjectIdentifier(editor)) }
            content(page, canEdit: canEdit)
            if isWriting, let editor { BodyKeyboardBar(editor: editor.active) } else if !isPhoneScreen { foot(page) }
        }
        .background { Rectangle().fill(Tone.background).ignoresSafeArea() }
        #if os(iOS)
            .modifier(MemoFrame(isOn: isPhoneScreen, heading: PhoneTitle(heading(page)), note: HStack(spacing: 8) { counts(page) }.environment(\.isBrief, true), end: phoneBar(page, isTrashed: isTrashed), actions: phoneActions(page, canEdit: canEdit, isWriting: isWriting)))
        #endif
        .focusedSceneValue(\.find) { isFinding = true }
        .onChange(of: page.id) { isFinding = false }
        .onChange(of: memoBody?.status, initial: true) { prepare(page) }
        .onChange(of: canEdit, initial: true) { editor?.isEditable = canEdit }
        .onChange(of: page.style, initial: true) { prepare(page) }
        .onChange(of: store.settings) { prepare(page) }
        .onChange(of: isDark(page)) { prepare(page) }
        .onChange(of: session.looks.scale(of: page)) { prepare(page) }
        .onChange(of: marked(page), initial: true) { _, marked in
            connectMarks(page)
            editor?.marks.show(marked.threads, activeId: marked.activeId, draft: marked.draft)
        }
        .onChange(of: canTalk(page)) { connectMarks(page) }
        .onChange(of: shownPeers) { _, shown in editor?.marks.show(shown) }
        .task(id: hasTalk && page.hasComments) { if hasTalk, page.hasComments { await session.threads(of: page.id).read(.open) } }
        .onChange(of: ArtRoom.shared.arrivals) { editor?.refreshFormulas() }
        .background {
            if let editor { InlineHost(editor: editor).id(ObjectIdentifier(editor)) }
            if canEdit, let editor {
                CursorMenu(editor: editor.active, page: page).id(ObjectIdentifier(editor.active))
                InsertHost(editor: editor, page: page).id(ObjectIdentifier(editor))
            }
        }
    }

    @ViewBuilder private func bar(_ page: MemoPage, isTrashed: Bool) -> some View {
        if isTrashed {
            BarMenu(words("more"), .ellipsis) { MenuRows(actions: commands.trashActions(page).filter { $0.id != "restore" }) }
            BarButton(words("restore"), icon: .archiveRestore) { commands.restore(page) }
        } else {
            PeerFaces(peers: shownPeers)
            if page.isLocked, store.vault.isOpen(page.encryption) { BarIconButton(words("lock.close"), .lockOpen) { Task { await store.closeVault() } } }
            if hasTalk, page.hasComments {
                let count = session.threads(of: page.id).open.count
                BarIconButton(count == 0 ? words("comment.title") : "\(words("comment.title")) \(count)", .messageSquare, isActive: talk.isOpen, hasMark: count > 0) { talk.toggle() }
            }
            if width == .phone, !isBeside, page.isOwn, !page.isLocked, !page.isDatabase {
                BarIconButton(words("ask"), .sparkles, isActive: navigator.sideAskId != nil) { navigator.toggleSideAsk() }
            }
            if isBeside {
                BarIconButton(words("database.openWhole"), .maximize2) { navigator.open(page.route()) }
            } else if page.kind == .page, !page.isLocked, page.isEditable, width != .phone {
                BarIconButton(words("history"), .history) {
                    navigator.open(.page(PagePlace(pageId: page.id, view: view, history: .list)))
                }
            }
            let isFavorite = page.favoritePosition != nil
            BarIconButton(words(isFavorite ? "favoriteRemove" : "favoriteAdd"), isFavorite ? .starFilled : .star) {
                commands.toggleFavorite(page)
            }
            BarMenu(words("more"), .ellipsis) {
                MenuRows(
                    actions: (editor == nil ? [] : [MenuAction("find", words("find.open"), .textSearch) { isFinding = true }])
                        + [MenuAction("look", words("look.title"), .palette) { isLookOpen = true }]
                        + actions(page))
            }
            .box(isPresented: $isLookOpen, alignsEnd: true) { PageLookForm(pageId: page.id, isEditable: page.isEditable && !page.isReadOnly) }
            if !isBeside, page.isShareable, width != .phone {
                BarButton(words(page.isPublished ? "published" : "share.title"), icon: page.isPublished ? .globe : .users) {
                    navigator.dialog = .share(page, page.isPublished ? .web : .people)
                }
            }
            if isBeside { BarIconButton(words("close"), .x) { if let onClose { onClose() } else { navigator.peek = nil } } }
        }
    }

    /// What belongs to the window itself goes before what takes the memo away.
    private func actions(_ page: MemoPage) -> [MenuAction] {
        var actions = commands.bodyActions(page, in: view)
        let end = actions.firstIndex(where: \.isDestructive) ?? actions.endIndex
        if editor != nil {
            let present = MenuAction("present", words("present.start"), .presentation) { navigator.presented = page }
            actions.insert(contentsOf: [present, MenuAction("print", words("print"), .printer) { printMemo(page) }], at: end)
        }
        return actions
    }

    private func printMemo(_ page: MemoPage) {
        guard let memoBody else { return }
        let styler = LineStyler.of(page, scale: 1, store: store, words: words, isDark: false)
        Task {
            do {
                try await PagePrinter.print(memoBody, titled: words.name(of: page), styler: styler, values: surroundings)
            } catch {
                toasts.fail(words("app.printFailed"))
            }
        }
    }

    @ViewBuilder private func counts(_ page: MemoPage) -> some View {
        if let editor { BodyCount(editor: editor) }
        SaveStatus(page: page)
    }

    #if os(iOS)
        /// Where the memo is, since its own name stands over the text.
        private func heading(_ page: MemoPage) -> String {
            if page.trashedAt != nil { return words("trash") }
            return page.parentId.flatMap { store.pages[$0] }.map(words.name(of:)) ?? words.title(of: view, in: store.pages)
        }

        @ViewBuilder private func phoneBar(_ page: MemoPage, isTrashed: Bool) -> some View {
            if isTrashed {
                BarMenu(words("more"), .ellipsis) { MenuRows(actions: commands.trashActions(page).filter { $0.id != "restore" }) }
            } else {
                PeerFaces(peers: shownPeers)
                if page.isLocked, store.vault.isOpen(page.encryption) { BarIconButton(words("lock.close"), .lockOpen) { Task { await store.closeVault() } } }
                if page.isShareable {
                    BarIconButton(words(page.isPublished ? "published" : "share.title"), page.isPublished ? .globe : .users) { navigator.dialog = .share(page, page.isPublished ? .web : .people) }
                }
                let isFavorite = page.favoritePosition != nil
                BarMenu(words("more"), .ellipsis) {
                    MenuRows(
                        actions: [MenuAction("favorite", words(isFavorite ? "favoriteRemove" : "favoriteAdd"), isFavorite ? .starOff : .star) { commands.toggleFavorite(page) }]
                            + (editor == nil ? [] : [MenuAction("find", words("find.open"), .textSearch) { isFinding = true }])
                            + [MenuAction("look", words("look.title"), .palette) { isLookOpen = true }] + actions(page))
                }
                .box(isPresented: $isLookOpen, alignsEnd: true) { PageLookForm(pageId: page.id, isEditable: page.isEditable && !page.isReadOnly) }
            }
        }

        /// What can be put into the memo or said about it. The bar over the keyboard takes its place while the user writes.
        @ViewBuilder private func phoneActions(_ page: MemoPage, canEdit: Bool, isWriting: Bool) -> some View {
            if page.trashedAt != nil { BarButton(words("restore"), icon: .archiveRestore, look: .strong) { commands.restore(page) } } else if !isWriting {
                let openCount = hasTalk && page.hasComments ? session.threads(of: page.id).open.count : 0
                let insert = { (kind: InsertKind, icon: IconName) in MenuAction(kind.rawValue, words("blockName.\(kind.rawValue)"), icon) { editor?.root.insertRequest = kind } }
                let choices =
                    (canEdit && editor != nil ? [insert(.recording, .mic), insert(.scan, .scanText), insert(.file, .paperclip), insert(.image, .camera)] : [])
                    + (hasTalk && page.hasComments ? [MenuAction("talk", openCount == 0 ? words("comment.title") : "\(words("comment.title")) \(openCount)", .messageSquare) { talk.toggle() }] : [])
                    + (page.isOwn && !page.isLocked ? [MenuAction("ask", words("ask"), .sparkles) { navigator.toggleSideAsk() }] : [])
                if !choices.isEmpty { FloatingMenu(label: words("insertMenu"), icon: .plus, actions: choices) }
            }
        }
    #endif

    private func foot(_ page: MemoPage) -> some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: 12) {
                counts(page)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Hand.side)
            .frame(height: BarHeight.bar - 1)
        }
        .background { Rectangle().fill(.card).ignoresSafeArea(edges: .bottom) }
    }

    private func styler(_ page: MemoPage) -> LineStyler {
        var styler = LineStyler.of(page, scale: session.looks.scale(of: page), store: store, words: words, isDark: isDark(page))
        styler.placeholder = words("bodyPlaceholder")
        return styler
    }

    private func prepare(_ page: MemoPage) {
        guard let memoBody, memoBody.status == .ready else {
            editor?.close()
            editor = nil
            return
        }
        defer {
            editor?.sortsChecked = store.settings.sortsCheckedItems
            editor?.detectsTags = store.settings.detectsTags
            editor?.mathResults = store.settings.mathResults
        }
        if let editor, editor.body === memoBody { editor.styler = styler(page) } else {
            editor?.close()
            let next = BodyEditor(body: memoBody, styler: styler(page))
            next.isEditable = page.trashedAt == nil && !page.isReadOnly && page.isEditable && store.vault.isOpen(page.encryption)
            editor = next
            if let kind = navigator.awaitedInsert, page.seq == 0 {
                navigator.awaitedInsert = nil
                // What asks for it stands on the screen only then.
                Task { next.insertRequest = kind }
            }
        }
    }

    @ViewBuilder private func content(_ page: MemoPage, canEdit: Bool) -> some View {
        let properties = properties(page, canEdit: canEdit)
        let layout = PageLayout(
            isWide: page.style?.isWide ?? false, hasSide: properties != nil && !isBeside && source(of: page)?.rowLayout.place == .side, isNarrow: width == .phone, paper: page.style?.paper ?? .none, scale: session.looks.scale(of: page))
        Group {
            if let editor {
                PageText(
                    editor: editor, layout: layout, shortcuts: store.settings.shortcuts, label: words("bodyLabel"),
                    parts: PageParts(
                        cover: page.cover.flatMap { $0.isShown ? AnyView(CoverView(cover: $0)) : nil }, head: AnyView(head(page, canEdit: canEdit)),
                        side: properties,
                        foot: page.trashedAt == nil && page.seq > 0 ? AnyView(PageBacklinks(pageId: page.id).id(page.id)) : nil)
                )
                .overlay { if store.settings.showsContents { PageContents(editor: editor) } }
                // The text goes on behind what floats at the lower end.
                .ignoresSafeArea(isPhoneScreen && !editor.isWriting ? .container : [], edges: .bottom)
                .id(ObjectIdentifier(editor))
            } else {
                empty(page, layout, canEdit: canEdit)
            }
        }
        .background(Tone.background)
        .environment(\.colorScheme, isDark(page) ? .dark : .light)
        .environment(\.propertyTalk, hasTalk && page.hasComments ? PropertyTalk(threads: session.threads(of: page.id), talk: talk, canTalk: canTalk(page)) : nil)
    }

    /// Whether the memo is dark on this device, which can be chosen for each one.
    private func isDark(_ page: MemoPage) -> Bool { (session.looks[page.id].theme.scheme ?? scheme) == .dark }

    private func empty(_ page: MemoPage, _ layout: PageLayout, canEdit: Bool) -> some View {
        ThinScroll {
            VStack(alignment: .leading, spacing: 16) {
                head(page, canEdit: canEdit)
                properties(page, canEdit: canEdit)
                missing(page)
            }
            .padding(.vertical, layout.top)
            .padding(.horizontal, layout.isNarrow ? 16 : 32)
            .frame(maxWidth: layout.isWide ? .infinity : PageLayout.maxWidth)
            .frame(maxWidth: .infinity)
        }
    }

    /// Stands where the text would be.
    @ViewBuilder private func missing(_ page: MemoPage) -> some View {
        switch memoBody?.status {
        case .missing:
            EmptyBox(words("bodyMissingTitle"), description: words("bodyMissingDescription")) {
                BoxButton(words("retry"), icon: .rotateCw, look: .outline) { Task { await store.sync() } }
            }
        case .outdated: NoticeBox(words("bodyOutdated"))
        case .locked: if let encryption = page.encryption { UnlockForm(encryption: encryption) }
        default: RowSkeleton(count: 4)
        }
    }

    // MARK: - Head

    private func source(of page: MemoPage) -> MemoSource? { page.sourceId.flatMap { store.sources[$0] } }

    /// Whether nobody changes how the database of a row is made.
    private func isStructureLocked(_ source: MemoSource, canEdit: Bool) -> Bool {
        guard canEdit, let database = store.pages[source.databaseId] else { return true }
        return database.isReadOnly || !database.isEditable
    }

    private func properties(_ page: MemoPage, canEdit: Bool) -> AnyView? {
        source(of: page).map { source in
            AnyView(RowProperties(page: page, source: source, isEditable: canEdit, isLocked: isStructureLocked(source, canEdit: canEdit)).id(page.id))
        }
    }

    private func head(_ page: MemoPage, canEdit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            title(page, canEdit: canEdit)
            if let source = source(of: page) {
                PinnedProperties(page: page, source: source, isEditable: canEdit, isLocked: isStructureLocked(source, canEdit: canEdit))
            }
            if page.trashedAt == nil { PageConnections(page: page) }
        }
    }

    private func title(_ page: MemoPage, canEdit: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if page.trashedAt == nil {
                PublicationNotice(page: page)
                ShareNotice(page: page)
            }
            if let icon = page.icon {
                Button { navigator.dialog = .pageIcon(page) } label: {
                    PageIconView(icon: icon, size: 36).frame(width: 48, height: 48).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .allowsHitTesting(canEdit)
                .accessibilityLabel(words("icon.choose"))
                .padding(.leading, -6)
            }
            if canEdit {
                TitleField(title: page.title, isNew: page.seq == 0 && page.title.isEmpty, isNarrow: width == .phone) { commands.rename(page, $0) } onEnter: {
                    editor?.start(store.settings.firstLine)
                }
                .id(page.id)
            } else {
                Text(verbatim: words.name(of: page)).text(width == .phone ? .xl : .xxl, .semibold).foregroundStyle(.ink).accessibilityAddTraits(.isHeader)
            }
            if page.isReadOnly, page.trashedAt == nil, !page.isLocked, page.kind == .page {
                HStack(spacing: 12) {
                    line(words("readOnly.notice"))
                    if page.isEditable {
                        Button { commands.toggleReadOnly(page) } label: { Text(verbatim: words("readOnly.take")).text(.xxs, .medium).foregroundStyle(.ink).underline() }
                            .buttonStyle(.plain)
                    }
                }
            }
            if page.archivedAt != nil, page.trashedAt == nil { line(words("archiveNotice")) }
            if page.trashedAt != nil { line(words("trashNotice")) }
            PageCheckLine(page: page, onOpen: page.trashedAt == nil && page.isEditable ? { navigator.dialog = .pageCheck(page) } : nil)
            OriginLine(page: page, isEditable: canEdit)
            if page.isTemplate {
                HStack(spacing: 12) {
                    line(words(page.isMemoTemplate ? "template.notice" : "database.templateNotice"))
                    if page.isMemoTemplate {
                        Button { Task { await commands.createMemo(from: page) } } label: {
                            Text(verbatim: words("template.use")).text(.xxs, .medium).foregroundStyle(.ink).underline().fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(.signal).frame(width: 1) }
            }
            if let memoBody, let refusal = memoBody.refusal { RefusalNotice(pageId: page.id, isTooLarge: refusal == "MEMO_DOCUMENT_TOO_LARGE") }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ text: String) -> some View { Text(verbatim: text).text(.xxs).foregroundStyle(.mutedInk) }
}

/// Says in the place of a text why it does not show.
struct NoticeBox: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk).padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .overlay { Rectangle().strokeBorder(.border) }
    }
}

extension LineStyler {
    /// How the text of a memo looks, with the names of what it points to.
    static func of(_ page: MemoPage, scale: Double, store: MemoStore, words: Words, isDark: Bool) -> LineStyler {
        var names = InlineNames(language: words.language, missingPage: words("memoUnknownTitle"), missingDate: words("dateUnknown"))
        names.getPageName = { [store, words] id in MainActor.assumeIsolated { store.pages[id].map { words.name(of: $0) } } }
        names.emptyFormula = words("math.empty")
        names.getFormula = { latex, size in
            MainActor.assumeIsolated { ArtRoom.shared.ask(.formula(latex, isBlock: false, size: size, isDark: isDark)) }
        }
        return LineStyler(font: page.style?.font ?? .standard, scale: scale, names: names)
    }
}

/// The head and the text of a memo, with the thin thumb beside them.
struct PageText: View {
    let editor: BodyEditor
    let layout: PageLayout
    let shortcuts: ShortcutSet
    let label: String
    var parts = PageParts()
    @State private var metrics = ThumbMetrics()
    @State private var scroller = PageScroller()

    var body: some View {
        PageScroll(editor: editor, parts: parts, layout: layout, shortcuts: shortcuts, label: label, metrics: $metrics, scroller: scroller)
            .overlay(alignment: .topTrailing) { ScrollThumb(metrics: metrics) { scroller.scroll($0) } }
    }
}

/// The way from the top to a memo, with the other memos of its folder behind its name.
private struct PageTrail: View {
    private static let shownCount = 60

    let page: MemoPage
    let view: ListView
    let isBeside: Bool
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let pages = store.pages
        HStack(spacing: 6) {
            if isBeside {
            } else if page.trashedAt != nil {
                crumb(words("trash"), .list(.pages(.trash)))
            } else {
                ForEach(pages.wayUp(from: page.parentId).reversed()) { place in crumb(words.name(of: place), place.route(in: view)) }
            }
            Text(verbatim: words.name(of: page)).text(.xs, .semibold).foregroundStyle(.ink).lineLimit(1).layoutPriority(1).accessibilityAddTraits(.isHeader)
            if !isBeside { siblings }
        }
    }

    private func crumb(_ name: String, _ route: MemoRoute) -> some View {
        HStack(spacing: 6) {
            Button { navigator.open(route) } label: { Text(verbatim: name).text(.xs).foregroundStyle(.mutedInk).lineLimit(1) }.buttonStyle(.plain)
            Icon(.chevronRight, size: 14).foregroundStyle(.mutedInk)
        }
    }

    @ViewBuilder private var siblings: some View {
        let pages = store.pages
        let siblings = pages.siblings(of: page).sorted(by: ListOrder(folder: pages.folder(of: page), settings: store.settings).sort) { words.name(of: $0) }
        if siblings.count > 1, let index = siblings.firstIndex(where: { $0.id == page.id }) {
            let start = max(0, min(index - Self.shownCount / 2, siblings.count - Self.shownCount))
            BoxMenu(alignsEnd: false, width: 256) {
                MenuHeading(words("siblings"))
                MenuRows(
                    actions: siblings.dropFirst(start).prefix(Self.shownCount).map { sibling in
                        MenuAction(sibling.id, words.name(of: sibling), isOn: sibling.id == page.id) { navigator.open(sibling.route(in: view)) }
                    })
            } label: { _ in
                Icon(.chevronsUpDown, size: 14).foregroundStyle(.mutedInk).frame(width: 28).frame(maxHeight: .infinity).contentShape(.rect)
            }
            .accessibilityLabel(words("siblings"))
        }
    }
}

extension EnvironmentValues {
    /// Whether there is only room for the numbers.
    @Entry fileprivate var isBrief = false
}

/// Says where the last edit is while the hub does not have it, and otherwise when the memo was edited. A press shows when it was made.
private struct SaveStatus: View {
    let page: MemoPage
    @State private var isMade = false
    @Environment(MemoStore.self) private var store
    @Environment(\.isBrief) private var isBrief
    @Environment(\.words) private var words

    var body: some View {
        if let text {
            Text(verbatim: text).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
        } else {
            Button { isMade.toggle() } label: {
                HStack(spacing: 6) {
                    if !isBrief { Text(verbatim: words(isMade ? "made" : "lastEdited")).text(.xxs).foregroundStyle(.mutedInk) }
                    MemoTime(moment: isMade ? page.createdAt : page.updatedAt, isWhole: isMade)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(words("timeSwitch"))
        }
    }

    private var text: String? {
        switch store.connection {
        case .offline: words("savedOffline")
        case .unavailable: words("savedWithoutServer")
        case .online: store.isSlow && store.waitingCount > 0 ? words("saving") : nil
        }
    }
}

/// How many letters the text has.
private struct BodyCount: View {
    let editor: BodyEditor
    @Environment(\.isBrief) private var isBrief
    @Environment(\.words) private var words

    var body: some View {
        let _ = editor.changeCount
        let count = editor.text.lines.reduce(0) { sum, line in sum + line.runs.reduce(0) { $0 + ($1.atom == nil ? $1.text.count : 0) } }
        HStack(spacing: 0) {
            if !isBrief { Text(verbatim: "\(words("characters")) ").text(.xxs).foregroundStyle(.mutedInk) }
            Text(count, format: .number).text(.xxs, .regular, .mono).monospacedDigit().foregroundStyle(count == 0 || isBrief ? .mutedInk : .ink)
            Text(verbatim: words("charactersUnit")).text(.xxs).foregroundStyle(.mutedInk)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The hub does not take the changes of a text. They wait on this device until the user tries again or gives them up.
private struct RefusalNotice: View {
    let pageId: String
    let isTooLarge: Bool
    @Environment(MemoStore.self) private var store
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(verbatim: words(isTooLarge ? "bodyRefusedLarge" : "bodyRefused")).text(.xs, lineHeight: 18).foregroundStyle(.ink)
            HStack(spacing: 8) {
                BoxButton(words("retry"), look: .outline, size: .sm) { Task { await store.retryBody(pageId) } }
                BoxButton(words("bodyDiscard"), look: .ghost, size: .sm) {
                    Task {
                        try? await store.discardBody(pageId)
                        toasts.show(words("bodyDiscarded"))
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay { Rectangle().strokeBorder(.border) }
    }
}

#if os(iOS)
    /// The bar of the system over a memo, for one that stands in the navigation of a phone.
    private struct MemoFrame<Heading: View, Note: View, End: View, Actions: View>: ViewModifier {
        let isOn: Bool
        let heading: Heading
        let note: Note
        let end: End
        let actions: Actions

        func body(content: Content) -> some View {
            if isOn { content.modifier(PhoneFrame(heading: { heading }, note: { note }, end: { end }, actions: { actions })) } else { content }
        }
    }
#endif
