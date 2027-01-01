import MemoKit
import SwiftUI

/// What a row of the list or the tree offers for its page, in the order of the web app.
extension MemoCommands {
    private func favoriteAction(_ page: MemoPage) -> MenuAction {
        let isFavorite = page.favoritePosition != nil
        return MenuAction("favorite", words(isFavorite ? "favoriteRemove" : "favoriteAdd"), isFavorite ? .starOff : .star) { toggleFavorite(page) }
    }

    private func moveAction(_ page: MemoPage) -> MenuAction {
        MenuAction("move", words("move"), .folderInput) { navigator.dialog = .move([page]) }
    }

    private func removeAction(_ page: MemoPage) -> MenuAction {
        MenuAction("remove", words("remove"), .trash2, isDestructive: true) { removeAsking([page]) }
    }

    private func archiveAction(_ page: MemoPage) -> MenuAction {
        let isAway = page.archivedAt != nil
        return MenuAction("archive", words(isAway ? "archiveTake" : "archivePut"), isAway ? .archiveRestore : .archive) {
            if isAway { unarchive(page) } else { archive(page) }
        }
    }

    private func keepAction(_ page: MemoPage) -> MenuAction {
        let isKept = session.keptPages.contains(page.id)
        return MenuAction("keep", words(isKept ? "keep.take" : "keep.put"), isKept ? .hardDriveUpload : .hardDriveDownload) {
            session.setKept(page.id, !isKept)
            if !isKept { toasts.show(Toast(text: words("keep.done"), kind: .success)) }
        }
    }

    private func idActions(_ page: MemoPage) -> [MenuAction] {
        guard store.settings.copiesIds else { return [] }
        return [
            MenuAction("copy-id", words("pageId.copy"), .fingerprintPattern) {
                Clipboard.copy(page.id)
                toasts.show(Toast(text: words("pageId.done"), kind: .success))
            }
        ]
    }

    /// Whoever was invited to a page gives it up instead of deleting it.
    private func goingActions(_ page: MemoPage) -> [MenuAction] {
        if page.isInvited { return [MenuAction("leave", words("share.leave"), .logOut, isDestructive: true) { navigator.dialog = .leave(page) }] }
        return store.pages.canLeavePlace(page) ? [removeAction(page)] : []
    }

    private func shareActions(_ page: MemoPage) -> [MenuAction] {
        page.isShareable ? [MenuAction("share", words("share.title"), .users) { navigator.dialog = .share(page, .people) }] : []
    }

    func publishAction(_ page: MemoPage) -> MenuAction { MenuAction("publish", words("publish"), .globe) { navigator.dialog = .share(page, .web) } }

    /// The three of the swipe. The first is short, since its cell is 56 points wide.
    func memoActions(_ page: MemoPage) -> [MenuAction] {
        var actions: [MenuAction] = []
        if page.isEditable, !page.isReadOnly {
            actions.append(MenuAction("pin", words(page.isPinned ? "unpin" : "pin"), page.isPinned ? .pinOff : .pin) { togglePin(page) })
        }
        if store.pages.canLeavePlace(page) { actions.append(moveAction(page)) }
        return actions + goingActions(page)
    }

    /// Only where a page can be made beside the original.
    private func copyActions(_ page: MemoPage) -> [MenuAction] {
        guard !page.isLocked, store.pages.canLeavePlace(page), !page.isNotesFolder else { return [] }
        return [MenuAction("duplicate", words("copy.start"), .copyPlus) { Task { await duplicate(page) } }]
    }

    /// Other ways to open a memo than in the place of the one that is open.
    func openActions(_ page: MemoPage) -> [MenuAction] {
        var actions = [
            MenuAction("open-side", words("peek.side"), .panelRight) { navigator.peek = Peek(pageId: page.id, place: .side) },
            MenuAction("open-middle", words("peek.middle"), .appWindow) { navigator.peek = Peek(pageId: page.id, place: .middle) },
        ]
        if let openWindow { actions.append(MenuAction("open-window", words("app.openInWindow"), .squareArrowOutUpRight) { openWindow(page.route()) }) }
        return actions
    }

    func rowMenuActions(_ page: MemoPage) -> [MenuAction] {
        let actions = memoActions(page)
        return actions.filter { !$0.isDestructive } + copyActions(page) + (store.pages.canLeavePlace(page) ? [archiveAction(page)] : []) + [keepAction(page)]
            + shareActions(page) + idActions(page) + actions.filter(\.isDestructive)
    }

    private func readOnlyActions(_ page: MemoPage) -> [MenuAction] {
        guard page.isEditable else { return [] }
        return [
            MenuAction("read-only", words(page.isReadOnly ? "readOnly.take" : "readOnly.put"), page.isReadOnly ? .penLine : .penOff) {
                toggleReadOnly(page)
            }
        ]
    }

    func templateActions(_ template: MemoPage) -> [MenuAction] {
        [
            MenuAction("use-template", words("template.use"), .squarePen) { Task { await createMemo(from: template) } },
            MenuAction("turn-back", words("template.turnBack"), .fileText) { turnBack(template) },
        ] + goingActions(template)
    }

    private func historyActions(_ page: MemoPage, _ view: ListView) -> [MenuAction] {
        guard page.isEditable else { return [] }
        return [
            MenuAction("history", words("history"), .history) { navigator.open(.page(PagePlace(pageId: page.id, view: view, history: .list))) },
            MenuAction("keep-version", words("versionKeep"), .bookmark) { navigator.dialog = .keepVersion(pageId: page.id) },
            MenuAction("buttons", words("automation.buttons"), .circlePlay) { navigator.dialog = .automations(page) },
        ]
    }

    private func originActions(_ page: MemoPage) -> [MenuAction] {
        guard page.originSource.isNull, session.origins.canHave(page) else { return [] }
        return [MenuAction("origin", words("app.origin.add"), .mapPin) { addOrigin(page) }]
    }

    private func connectAction(_ page: MemoPage) -> MenuAction { MenuAction("connect", words("connection.add"), .link2) { navigator.dialog = .connect(page) } }

    /// Only those who write the blog can.
    private func blogActions(_ page: MemoPage) -> [MenuAction] {
        session.account.isAdmin ? [MenuAction("blog-draft", words("connection.blog"), .newspaper) { navigator.dialog = .blogDraft(page) }] : []
    }

    private func checkActions(_ page: MemoPage) -> [MenuAction] {
        guard page.isEditable, !page.isTemplate else { return [] }
        return [MenuAction("check", words("check.title"), .badgeCheck) { navigator.dialog = .pageCheck(page) }]
    }

    /// The hub copies the text, so one that it cannot read is no template.
    private func saveAsTemplateActions(_ page: MemoPage) -> [MenuAction] {
        guard page.isOwn, page.isMemo, !page.isTemplate, !page.isLocked else { return [] }
        return [MenuAction("save-template", words("template.save"), .layoutTemplate) { Task { await saveAsTemplate(page) } }]
    }

    private func markdownActions(_ page: MemoPage) -> [MenuAction] {
        [
            MenuAction("copy-markdown", words("markdownCopy"), .copy) { Task { await copyMarkdown(page) } },
            MenuAction("download-markdown", words("markdownDownload"), .download) { Task { await saveMarkdown(page) } },
            MenuAction("send", words("app.send"), .share) { Task { await send(page) } },
        ]
    }

    /// Everything that can be done with the memo that is open.
    func bodyActions(_ page: MemoPage, in view: ListView) -> [MenuAction] {
        if page.isMemoTemplate { return templateActions(page) }
        let actions = rowMenuActions(page)
        // The hub knows neither the text nor versions of a locked memo.
        let more = page.isLocked
            ? lockActions(page) : (page.isOwn ? [publishAction(page)] + blogActions(page) + lockActions(page) : []) + historyActions(page, view) + readOnlyActions(page) + checkActions(page) + saveAsTemplateActions(page) + markdownActions(page)
        return actions.filter { !$0.isDestructive } + [connectAction(page)] + originActions(page) + more + actions.filter(\.isDestructive)
    }

    private func renameActions(_ folder: MemoPage) -> [MenuAction] {
        guard folder.isEditable else { return [] }
        return [
            MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameFolder(folder) },
            MenuAction("icon", words("icon.choose"), .smile) { navigator.dialog = .pageIcon(folder) },
        ]
    }

    /// Does what the mouse does by dragging, for a finger and the keyboard.
    private func orderActions(_ page: MemoPage) -> [MenuAction] {
        var actions: [MenuAction] = []
        if let up = store.pages.step(of: page, isDown: false) { actions.append(MenuAction("up", words("folderUp"), .arrowUp) { place(up) }) }
        if let down = store.pages.step(of: page, isDown: true) { actions.append(MenuAction("down", words("folderDown"), .arrowDown) { place(down) }) }
        return actions
    }

    private func exportAction(_ root: MemoPage) -> [MenuAction] {
        root.isOwn ? [MenuAction("export", words("transfer.export"), .folderDown) { navigator.dialog = .export(root) }] : []
    }

    func folderActions(_ folder: MemoPage) -> [MenuAction] {
        var actions: [MenuAction] = []
        if folder.takesPages {
            actions.append(MenuAction("create-folder", words("createFolderInside"), .folderPlus) { navigator.dialog = .createFolder(parentId: folder.id) })
            actions.append(MenuAction("create-database", words("database.createInside"), .table2) { navigator.dialog = .createDatabase(parentId: folder.id) })
        }
        actions += [favoriteAction(folder), keepAction(folder)] + exportAction(folder)
        guard !folder.isNotesFolder else { return actions }
        let canLeave = store.pages.canLeavePlace(folder)
        let convert = MenuAction("convert", words("database.convert"), .database) { navigator.dialog = .convertFolder(folder) }
        return actions + renameActions(folder) + (folder.isOwn ? [convert] : []) + (canLeave ? [moveAction(folder)] : []) + orderActions(folder) + copyActions(folder)
            + shareActions(folder) + (folder.isOwn ? [publishAction(folder)] : [])
            + (canLeave ? [archiveAction(folder)] : []) + idActions(folder) + goingActions(folder)
    }

    func databaseActions(_ database: MemoPage) -> [MenuAction] {
        let canLeave = store.pages.canLeavePlace(database)
        let lock = MenuAction("lock", words(database.isReadOnly ? "database.unlock" : "database.lock"), database.isReadOnly ? .lockOpen : .lock) {
            toggleReadOnly(database)
        }
        return [favoriteAction(database)] + renameActions(database) + (canLeave ? [moveAction(database)] : []) + orderActions(database) + copyActions(database)
            + shareActions(database) + (database.isEditable ? [lock] : []) + [keepAction(database)] + exportAction(database) + idActions(database) + (canLeave ? [archiveAction(database)] : [])
            + goingActions(database)
    }

    func smartFolderActions(_ folder: MemoPage) -> [MenuAction] {
        let edit = MenuAction("edit", words("smartFolderEdit"), .slidersHorizontal) {
            navigator.dialog = .smartFolder(folder, draft: SmartFolderDraft(name: folder.title, filter: folder.filter ?? MemoFilter()))
        }
        return [favoriteAction(folder), edit, removeAction(folder)]
    }

    func placeActions(_ page: MemoPage) -> [MenuAction] {
        page.isDatabase ? databaseActions(page) : page.isSmartFolder ? smartFolderActions(page) : folderActions(page)
    }

    func archiveActions(_ page: MemoPage) -> [MenuAction] {
        (store.pages.canLeavePlace(page) ? [archiveAction(page)] : []) + goingActions(page)
    }

    func trashActions(_ page: MemoPage) -> [MenuAction] {
        [
            MenuAction("restore", words("restore"), .archiveRestore) { restore(page) },
            MenuAction("remove-for-good", words("purge"), .trash2, isDestructive: true) { navigator.dialog = .removeForGood(page) },
        ]
    }

    func tagActions(_ name: String) -> [MenuAction] {
        [
            MenuAction("rename", words("rename"), .pencilLine) { navigator.dialog = .renameTag(name) },
            MenuAction("remove", words("remove"), .trash2, isDestructive: true) { navigator.dialog = .removeTag(name) },
        ]
    }

    /// `next` is where to go once the version is removed.
    func versionActions(_ version: MemoVersion, of pageId: String, next: MemoRoute) -> [MenuAction] {
        [
            MenuAction("rename", words("versionRename"), .pencilLine) { navigator.dialog = .renameVersion(version, pageId: pageId) },
            MenuAction("remove", words("versionRemove"), .trash2, isDestructive: true) {
                navigator.dialog = .removeVersion(version, pageId: pageId, next: next)
            },
        ]
    }

    func pinAction(_ route: MemoRoute) -> MenuAction {
        let isOn = isPinned(route)
        return MenuAction("pin-view", words(isOn ? "pinView.take" : "pinView.put"), isOn ? .pinOff : .pin) { togglePinned(route) }
    }
}
