import MemoKit
import SwiftUI

/// Something that a screen asks for over the window.
enum DialogRequest {
    case search
    case createFolder(parentId: String?)
    case createDatabase(parentId: String?)
    case renameFolder(MemoPage)
    case move([MemoPage])
    case moveIntoShared([MemoPage], MemoPage)
    case emptyTrash
    case removeForGood(MemoPage)
    case renameTag(String)
    case removeTag(String)
    /// Without a folder it makes a new one of the draft.
    case smartFolder(MemoPage?, draft: SmartFolderDraft)
    case renameFile(MemoFile)
    case removeFile(MemoFile)
    case quickNote(QuickNote)
    case pageIcon(MemoPage)
    case pageCheck(MemoPage)
    case keepVersion(pageId: String)
    case renameVersion(MemoVersion, pageId: String)
    /// `next` is where to go once it is removed.
    case removeVersion(MemoVersion, pageId: String, next: MemoRoute)
    case convertFolder(MemoPage)
    case share(MemoPage, ShareTab)
    case acceptInvite(ReceivedInvite)
    /// Without a token the link was cut off.
    case acceptLink(token: String?)
    case requestAccess(pageId: String)
    case leave(MemoPage)
    /// Without a property it makes a new one, which the view shows from the beginning.
    case property(sourceId: String, String?, viewId: String?)
    case renameView(MemoView, name: String)
    case viewColors(viewId: String)
    case chartStyle(viewId: String)
    case pageLayout(sourceId: String)
    case rowLinks(sourceId: String)
    case templates(sourceId: String, viewId: String)
    /// Lets a template make rows by itself.
    case templateRepeat(MemoPage, sourceId: String, viewId: String)
    case sources(databaseId: String)
    case importCsv(sourceId: String)
    case importMemos
    /// Everything, or what is in one folder or database.
    case export(MemoPage?)
    case newSprint(sourceId: String)
    case finishSprint(sourceId: String)
    case addWidget(dashboardId: String)
    /// Has an AI fill in a property of the rows that show.
    case fill(sourceId: String, propertyId: String, rowIds: [String])
    /// The buttons and automations of a database, or the buttons in the text of a memo.
    case automations(MemoPage)
    /// Without an automation it makes a new one. Without a source it is about a button in a text.
    case automation(Automation?, MemoPage, sourceId: String?, isFromList: Bool)
    case removeAutomation(Automation, MemoPage)
    case question(PressQuestion)
    case webhook(Webhook?)
    case renewWebhookSecret(Webhook)
    case removeWebhook(Webhook)
    case newEvent(day: String, for: MemoPage?)
    case event(CalendarEvent)
    /// Asks how much of an event that repeats goes to another day.
    case moveEvent(CalendarEvent, [String: JSON])
    case removeEvent(CalendarEvent)
    /// Finds a memo for an event.
    case connectMemo(CalendarEvent)
    /// Finds something of the other apps for a memo.
    case connect(MemoPage)
    case storedFile(Connection)
    case blogDraft(MemoPage)
    case lock(MemoPage)
    case removeLock(MemoPage)
    /// Asks for the password before locked memos go to the trash.
    case removeLocked([MemoPage])
    case changeLockPassword
    case resetLock
    case connectAI(AIProvider.Name)
    case localAI
    case disconnectAI(AIProvider)
    /// Whether the memos begin or cease to be found by their meaning.
    case indexing(Bool)
    case renameAsk(Ask)
    case removeAsk(Ask, isOpen: Bool)
}

/// What a smart folder begins with.
struct SmartFolderDraft {
    var name = ""
    var filter = MemoFilter()
}

/// Where one window is, and where it was before.
@Observable final class Navigator {
    private(set) var route = MemoRoute.home
    /// The window stays over those of other apps.
    var isFloating = false
    private(set) var past: [MemoRoute] = []
    private(set) var future: [MemoRoute] = []
    /// What stands over the window. `dialogNumber` tells one request from the next.
    var dialog: DialogRequest? { didSet { dialogNumber += 1 } }
    private(set) var dialogNumber = 0
    /// The memo beside or over what is open. It goes when another screen opens.
    var peek: Peek?
    /// What people say about the memo that is open.
    let talk = PageTalk()
    var isInboxOpen = false
    /// The memo that is shown to others, over the whole window.
    var presented: MemoPage?
    /// What goes into the new memo that opens next.
    var awaitedInsert: InsertKind?
    /// The conversation with an AI beside the memo.
    var sideAskId: String?
    /// The conversation that the list of them begins with. It has no address of its own until something is asked.
    private(set) var draftAskId = Navigator.newAskId

    private static let maxPast = 100

    init(route: MemoRoute = .home) { self.route = route }

    func open(_ next: MemoRoute) {
        if isAskedBeside, case .page(let place) = next, place.history == nil {
            peek = Peek(pageId: place.pageId, place: .side)
            return
        }
        peek = nil
        guard next != route else { return }
        past = past.suffix(Self.maxPast - 1) + [route]
        future = []
        route = next
    }

    /// Whether the user presses something with the Option key.
    private var isAskedBeside: Bool {
        #if os(macOS)
            guard let event = NSApplication.shared.currentEvent, event.type == .leftMouseUp || event.type == .leftMouseDown else { return false }
            return event.modifierFlags.intersection([.option, .command, .control, .shift]) == .option
        #else
            false
        #endif
    }

    /// Takes the place of the screen that is open.
    func replace(_ next: MemoRoute) { route = next }

    static var newAskId: String { UUID().uuidString.lowercased() }

    func beginDraftAsk() {
        replace(.asks(id: draftAskId))
        draftAskId = Self.newAskId
    }

    /// Opens a memo at the part that an answer is from, and keeps the conversation beside it.
    func open(_ source: AskSource, from askId: String) {
        talk.close()
        if case .page(let place) = route, place.pageId == source.pageId { replace(.page(PagePlace(pageId: source.pageId, view: place.view, blockId: source.blockId))) } else {
            open(.page(PagePlace(pageId: source.pageId, view: .all, blockId: source.blockId)))
        }
        sideAskId = askId
    }

    func toggleSideAsk() {
        talk.close()
        peek = nil
        sideAskId = sideAskId == nil ? Self.newAskId : nil
    }

    func goBack() {
        guard let last = past.popLast() else { return }
        peek = nil
        future.append(route)
        route = last
    }

    func goForward() {
        guard let next = future.popLast() else { return }
        peek = nil
        past.append(route)
        route = next
    }

    /// Goes to the screen above, for the arrow of a phone. When the user came from there, that is one step back.
    func goUp(to parent: MemoRoute) {
        if past.last == parent { return goBack() }
        open(parent)
    }
}
