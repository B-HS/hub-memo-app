import MemoKit
import SwiftUI

/// Shows what the screens of a window ask for.
struct MemoDialogs: ViewModifier {
    @State private var id = UUID()
    @Environment(Floating.self) private var floating
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content.onChange(of: navigator.dialogNumber, initial: true) {
            guard let request = navigator.dialog else { return floating.hide(id) }
            let number = navigator.dialogNumber
            floating.show(
                FloatingItem(id: id, kind: .dialog, content: AnyView(DialogView(request: request).id(number))) {
                    if navigator.dialogNumber == number { navigator.dialog = nil }
                })
        }
    }
}

private struct DialogView: View {
    let request: DialogRequest
    @Commands private var commands
    @FileCommands private var fileCommands
    @DatabaseTools private var tools
    @AskTools private var askTools
    @AutomationTools private var automationTools
    @WebhookTools private var webhookTools
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.words) private var words

    private static let maxTitle = 1000
    private static let maxVersionName = 100
    private static let maxFileName = 255
    private static let maxViewName = 100

    var body: some View {
        switch request {
        case .search: SearchDialog()
        case .createFolder(let parentId):
            PromptDialog(title: words("createFolder"), label: words("folderName"), confirmLabel: words("createFolderSubmit"), maxLength: Self.maxTitle) { name in
                if let parentId { session.setFolder(parentId, isOpen: true) }
                navigator.open(.list(.pages(.folder(commands.createFolder(in: parentId, name)))))
            }
        case .createDatabase(let parentId):
            PromptDialog(title: words("database.create"), label: words("database.name"), confirmLabel: words("createFolderSubmit"), maxLength: Self.maxTitle) { name in
                if let parentId { session.setFolder(parentId, isOpen: true) }
                navigator.open(.page(commands.createDatabase(in: parentId, name)))
            }
        case .renameFolder(let folder):
            PromptDialog(
                title: words("rename"), label: words("folderName"), text: folder.title, confirmLabel: words("renameSubmit"), maxLength: Self.maxTitle
            ) { commands.rename(folder, $0) }
        case .move(let moved): MoveDialog(moved: moved)
        case .moveIntoShared(let moved, let folder): MoveIntoSharedDialog(moved: moved, folder: folder)
        case .share(let page, let tab): ShareDialog(page: page, tab: tab)
        case .acceptInvite(let invite):
            let invited = words("share.invitedBy", ["name": .text(invite.from.name), "title": .text(invite.title.isEmpty ? words("nameless") : invite.title)])
            AcceptDialog(description: "\(invited) \(words.rights(invite.role)). \(words("share.acceptDescription"))") { try await session.hub.acceptInvite(id: invite.id) }
        case .acceptLink(let token):
            AcceptDialog(
                description: words(token == nil ? "share.acceptBroken" : "share.acceptDescription"),
                accept: token.map { token in { try await session.hub.acceptInvite(token: token) } })
        case .requestAccess(let pageId): RequestAccessDialog(pageId: pageId)
        case .leave(let page): LeaveDialog(page: page)
        case .emptyTrash:
            ConfirmDialog(
                title: words("trashEmptying"),
                description: words("trashEmptyingDescription", ["count": .count(store.pages.list(.trash).count + store.pages.expiredCount)]),
                confirmLabel: words("trashEmptyingSubmit")
            ) { purge { try await session.hub.emptyTrash() } }
        case .removeForGood(let page):
            let count = store.pages.values.count { $0.kind == .page && $0.trashRootId == page.id }
            ConfirmDialog(
                title: words("purgeTitle", ["name": .text(words.name(of: page))]),
                description: page.kind == .page ? words("purgeDescription") : words("purgeFolderDescription", ["count": .count(count)]),
                confirmLabel: words("purge")
            ) { purge { try await session.hub.removeForGood(page.id) } }
        case .renameTag(let name): RenameTagDialog(name: name)
        case .removeTag(let name): RemoveTagDialog(name: name)
        case .smartFolder(let folder, let draft): SmartFolderDialog(folder: folder, draft: draft)
        case .renameFile(let file):
            PromptDialog(
                title: words("rename"), label: words("fileName"), text: file.info.name, confirmLabel: words("renameSubmit"), maxLength: Self.maxFileName
            ) { fileCommands.rename(file.id, $0) }
        case .removeFile(let file):
            ConfirmDialog(
                title: words("fileRemoveTitle", ["name": .text(file.info.name)]),
                description: words("fileRemoveDescription", ["count": .count(file.pageIds.count)]), confirmLabel: words("purge")
            ) { Task { _ = await fileCommands.removeEverywhere(file.id) } }
        case .quickNote(let note): QuickNoteDialog(note: note)
        case .pageIcon(let page): PageIconDialog(page: page)
        case .pageCheck(let page): PageCheckDialog(page: page)
        case .keepVersion(let pageId):
            PromptDialog(
                title: words("versionKeep"), description: words("versionKeepDescription"), label: words("versionName"),
                confirmLabel: words("versionKeepSubmit"), maxLength: Self.maxVersionName
            ) { name in Task { await commands.keepVersion(of: pageId, as: name) } }
        case .renameVersion(let version, let pageId):
            PromptDialog(
                title: words("versionRename"), description: words("versionRenameDescription"), label: words("versionName"), text: version.name ?? "",
                confirmLabel: words("renameSubmit"), maxLength: Self.maxVersionName, isEmptyAllowed: true
            ) { name in Task { await commands.renameVersion(version.id, of: pageId, to: name) } }
        case .removeVersion(let version, let pageId, let next):
            ConfirmDialog(
                title: words("versionRemove"),
                description: words("versionRemoveDescription", ["name": .text(version.name ?? Moment.whole(version.createdAt))]), confirmLabel: words("remove")
            ) { Task { if await commands.removeVersion(version.id, of: pageId) { navigator.replace(next) } } }
        case .convertFolder(let folder):
            ConfirmDialog(
                title: words("database.convertTitle", ["name": .text(words.name(of: folder))]),
                description: words("database.convertDescription", ["count": .count(store.pages.list(.folder(folder.id)).count)]),
                confirmLabel: words("database.convertSubmit"), isDestructive: false
            ) { Task { if await tools.convertFolder(folder.id) { navigator.open(.page(folder.id)) } } }
        case .renameView(let view, let name):
            PromptDialog(
                title: words("database.viewRename"), label: words("database.viewName"), text: name, confirmLabel: words("renameSubmit"), maxLength: Self.maxViewName,
                isEmptyAllowed: true
            ) { next in if next != name { tools.changeView(view, ["name": .string(next)]) } }
        case .sources(let databaseId): SourcesDialog(databaseId: databaseId)
        case .templates(let sourceId, let viewId): TemplatesDialog(sourceId: sourceId, viewId: viewId).withPeople(of: store.sources[sourceId].flatMap { store.pages[$0.databaseId] })
        case .templateRepeat(let template, let sourceId, let viewId):
            TemplateRepeatDialog(template: template).onDisappear { if navigator.dialog == nil { navigator.dialog = .templates(sourceId: sourceId, viewId: viewId) } }
        case .viewColors(let viewId):
            if let view = store.views[viewId], let source = view.sourceId.flatMap({ store.sources[$0] }) {
                ViewColorsDialog(view: view, properties: session.seen.reader(for: source.id).see(source).shownProperties)
            }
        case .chartStyle(let viewId): if let view = store.views[viewId] { ChartStyleDialog(view: view) }
        case .fill(let sourceId, let propertyId, let rowIds):
            if let source = store.sources[sourceId], let property = source.property(propertyId) {
                AIFillDialog(source: source, property: property, rows: rowIds.compactMap { store.pages[$0] })
            }
        case .automations(let page): AutomationsDialog(page: page)
        case .automation(let automation, let page, let sourceId, let isFromList):
            AutomationDialog(automation: automation, pageId: page.id, source: sourceId.flatMap { store.sources[$0] }, sources: store.sources).withPeople(of: page)
                .onDisappear { if isFromList, navigator.dialog == nil { navigator.dialog = .automations(page) } }
        case .removeAutomation(let automation, let page):
            ConfirmDialog(
                title: words("automation.removeTitle", ["name": .text(automation.name)]),
                description: words(automation.isButton ? "automation.removeButtonDescription" : "automation.removeDescription"), confirmLabel: words("automation.remove")
            ) { Task { await automationTools.remove(automation) } }
            .onDisappear { if navigator.dialog == nil { navigator.dialog = .automations(page) } }
        case .question(let question):
            ConfirmDialog(title: words("automation.confirmTitle"), description: question.text, confirmLabel: words("automation.goOn"), isDestructive: false) { question.close(true) }
                .onDisappear { question.close(false) }
        case .newEvent(let day, let page): NewEventDialog(day: day, page: page)
        case .event(let event): EventDialog(event: event)
        case .moveEvent(let event, let changes): MoveEventDialog(event: event, changes: changes)
        case .removeEvent(let event): RemoveEventDialog(event: event)
        case .connectMemo(let event): ConnectMemoDialog(event: event)
        case .connect(let page): ConnectDialog(page: page)
        case .storedFile(let file): StoredFileDialog(file: file)
        case .blogDraft(let page): BlogDraftDialog(page: page)
        case .webhook(let webhook): WebhookDialog(webhook: webhook)
        case .renewWebhookSecret(let webhook): RenewSecretDialog(webhook: webhook)
        case .removeWebhook(let webhook):
            ConfirmDialog(
                title: words("webhookRemove"), description: words("webhookRemoveDescription", ["name": .text(webhook.name)]), confirmLabel: words("remove")
            ) {
                Task { if await webhookTools.run({ try await session.webhooks.remove(webhook.id) }) != nil { navigator.replace(.settings(.webhooks, webhookId: nil)) } }
            }
        case .lock(let page): LockDialog(page: page)
        case .removeLock(let page): RemoveLockDialog(page: page)
        case .removeLocked(let chosen): RemoveLockedDialog(chosen: chosen)
        case .changeLockPassword: ChangeLockPasswordDialog()
        case .resetLock: ResetLockDialog()
        case .connectAI(let provider): ConnectAIDialog(provider: provider)
        case .localAI: LocalAIDialog(model: session.asks.localModel)
        case .disconnectAI(let connection):
            ConfirmDialog(
                title: words("aiDisconnectTitle", ["name": .text(connection.provider.title)]), description: words("aiDisconnectDescription"), confirmLabel: words("aiDisconnect")
            ) { askTools.disconnect(connection) }
        case .indexing(let isStart): IndexDialog(isStart: isStart)
        case .renameAsk(let ask):
            PromptDialog(title: words("askRename"), label: words("askName"), text: ask.title ?? "", confirmLabel: words("renameSubmit"), maxLength: 255) { title in
                Task { _ = await askTools.rename(ask, to: title) }
            }
        case .removeAsk(let ask, let isOpen):
            ConfirmDialog(
                title: words("askRemove"), description: words("askRemoveDescription", ["name": .text(ask.title ?? words("askUntitled"))]), confirmLabel: words("remove")
            ) { Task { if await askTools.remove(ask), isOpen { navigator.replace(.asks(id: nil)) } } }
        case .addWidget(let viewId): if let view = store.views[viewId] { AddWidgetDialog(dashboard: view, store: store) }
        case .property(let sourceId, let propertyId, let viewId):
            if let source = store.sources[sourceId] { PropertyDialog(source: source, property: source.property(propertyId), viewId: viewId, sources: store.sources).withPeople(of: store.pages[source.databaseId]) }
        case .pageLayout(let sourceId): if let source = store.sources[sourceId] { PageLayoutDialog(source: source) }
        case .rowLinks(let sourceId): if let source = store.sources[sourceId] { RowLinksDialog(source: source) }
        case .importCsv(let sourceId): if let source = store.sources[sourceId] { CsvDialog(source: source) }
        case .importMemos: ImportDialog()
        case .export(let root): ExportDialog(root: root)
        case .newSprint(let sourceId):
            if let parts = store.sources[sourceId]?.sprintParts(in: store.sources) { NewSprintDialog(parts: parts, run: SprintRun(store.pages, parts), name: words("database.sprints")) }
        case .finishSprint(let sourceId):
            if let source = store.sources[sourceId], let parts = source.sprintParts(in: store.sources) {
                let run = SprintRun(store.pages, parts)
                if let sprint = run.current { FinishSprintDialog(source: source, parts: parts, run: run, sprint: sprint).withPeople(of: store.pages[source.databaseId]) }
            }
        }
    }

    private func purge(_ work: @escaping () async throws -> Removal) {
        Task {
            do {
                await store.sync()
                let removal = try await work()
                await store.sync()
                toasts.show(Toast(text: words("purged", ["count": .count(removal.pageCount)]), kind: .success))
                navigator.replace(.list(.pages(.trash)))
            } catch {
                toasts.fail(words("purgeFailed"))
            }
        }
    }
}

// MARK: - Moving

/// Picks the folder to move pages into. Nothing is picked at first.
private struct MoveDialog: View {
    private struct Place: Identifiable {
        let folderId: String?
        let name: String
        let depth: Int
        let icon: PageIcon?
        let isDisabled: Bool
        var id: String { folderId ?? "" }
    }

    let moved: [MemoPage]
    @State private var pickedId: String?
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    /// Every folder that the pages can go to together. Only folders and databases can go to the top, and none goes into itself. A page of
    /// somebody else stays with its owner.
    private var places: [Place] {
        let pages = store.pages
        let share = moved.first?.share
        let canGoUp = moved.allSatisfy { $0.isOwn && $0.isPlace }
        let groups = share.map { pages.folders(ofSpace: $0.spaceId) } ?? pages.foldersByParent
        func isPlaceOfAll(_ id: String?) -> Bool { moved.allSatisfy { pages.folder(of: $0)?.id == id } }
        let folders = listFolderRows(groups, isOpen: { _ in true }, depth: canGoUp ? 1 : 0).map { row in
            Place(
                folderId: row.id, name: words.name(of: row.folder), depth: row.depth, icon: row.folder.icon,
                isDisabled: isPlaceOfAll(row.id) || !moved.allSatisfy { pages.canMove($0, into: row.id) })
        }
        return canGoUp ? [Place(folderId: nil, name: words("foldersTop"), depth: 0, icon: nil, isDisabled: isPlaceOfAll(nil))] + folders : folders
    }

    private var title: String {
        guard moved.count == 1, let page = moved.first else { return words("choice.moveTitle") }
        return words(page.isDatabase ? "database.moveTitle" : page.isFolder ? "moveFolderTitle" : "moveMemoTitle")
    }

    var body: some View {
        let places = places
        let description = moved.count == 1 ? moved.first.map(words.name(of:)) : words("choice.count", ["count": .count(moved.count)])

        DialogFrame(title, description: description) {
            if places.isEmpty {
                Text(verbatim: words("moveEmpty")).text(.xs).foregroundStyle(.mutedInk).frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                ThinScroll { LazyVStack(spacing: 0) { ForEach(places, content: row) } }.frame(height: min(320, Double(places.count) * 36))
            }
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("move")) {
                let target = pickedId.flatMap { $0.isEmpty ? nil : $0 }
                dismiss()
                commands.moveAsking(moved, into: target)
            }
            .disabled(pickedId == nil)
        }
    }

    private func row(_ place: Place) -> some View {
        let isPicked = place.id == pickedId
        return Button { pickedId = place.id } label: {
            Hovering { isHovered in
                HStack(spacing: 10) {
                    PageIconView(icon: place.icon, fallback: .folder, size: 16).foregroundStyle(.mutedInk)
                    Text(verbatim: place.name).text(.xs, isPicked ? .medium : .regular).foregroundStyle(.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    if isPicked { Icon(.check, size: 14) }
                }
                .padding(.leading, 16 + Double(min(place.depth, 6)) * 16)
                .padding(.trailing, 16)
                .frame(height: 36)
                .background(isPicked ? .muted : isHovered ? .muted.faded(0.6) : Tone.clear)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .disabled(place.isDisabled)
        .opacity(place.isDisabled ? 0.4 : 1)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

// MARK: - Tags

private struct RenameTagDialog: View {
    let name: String
    @State private var text = ""
    @State private var error: String?
    @State private var isBusy = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    var body: some View {
        DialogFrame(words("tagRename"), description: words("tagRenameDescription")) {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: words("tagName")).text(.xs, .medium).foregroundStyle(.ink)
                TextBox(label: words("tagName"), text: $text, hasError: error != nil, onSubmit: submit)
                if let error { Text(verbatim: error).text(.xxs).foregroundStyle(.destructive) }
            }
            .padding(16)
        } footer: {
            BoxButton(words("cancel"), look: .outline, action: dismiss)
            BoxButton(words("renameSubmit"), isBusy: isBusy, action: submit)
        }
        .onAppear { text = name }
        .onChange(of: text) { error = nil }
    }

    private func submit() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let newName = typed.hasPrefix("#") ? String(typed.dropFirst()) : typed
        guard TagName.isValid(newName) else { return error = words("tagInvalid") }
        isBusy = true
        Task {
            defer { isBusy = false }
            do { try await session.hub.renameTag(name, to: newName) } catch { return self.error = words("tagFailed") }
            await store.sync()
            dismiss()
            navigator.replace(.list(.pages(.tags(TagsView(names: [newName])))))
        }
    }
}

private struct RemoveTagDialog: View {
    let name: String
    @State private var removal: TagRemoval?
    @State private var hasFailed = false
    @State private var isBusy = false
    @Environment(MemoSession.self) private var session
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(Toasts.self) private var toasts
    @Environment(\.dismissFloating) private var dismiss
    @Environment(\.words) private var words

    private var description: String {
        if hasFailed { return words("tagFailed") }
        return removal.map { words("tagRemoveDescription", ["count": .count($0.pageCount)]) } ?? words("tagRemoveChecking")
    }

    /// The smart folders that look for the tag.
    private var folders: String? {
        guard let folders = removal?.smartFolders, !folders.isEmpty else { return nil }
        return words("tagRemoveSmartFolders", ["names": .text(folders.map(\.title).joined(separator: ", "))])
    }

    var body: some View {
        let title = words("tagRemove", ["name": .text(name)])
        Group {
            if Platform.isPhone {
                SystemQuestion(
                    title: title, description: [description, folders].compactMap(\.self).joined(separator: "\n\n"), cancelLabel: hasFailed ? words("close") : nil,
                    isReady: removal != nil || hasFailed, answers: removal == nil ? [] : [Answer(label: words("remove"), isDestructive: true, action: submit)])
            } else {
                DialogFrame(title, description: description) {
                    if let folders { Text(verbatim: folders).text(.xs, lineHeight: 18).foregroundStyle(.mutedInk).padding(16) }
                } footer: {
                    BoxButton(words("cancel"), look: .outline, action: dismiss)
                    BoxButton(words("remove"), look: .destructive, isBusy: isBusy, action: submit).disabled(removal == nil)
                }
            }
        }
        .task {
            do { removal = try await session.hub.removeTag(name, isTrial: true) } catch { hasFailed = true }
        }
    }

    private func submit() {
        isBusy = true
        Task {
            defer { isBusy = false }
            do { _ = try await session.hub.removeTag(name, isTrial: false) } catch { return toasts.fail(words("tagFailed")) }
            await store.sync()
            dismiss()
            navigator.replace(.list(.pages(.all)))
        }
    }
}
