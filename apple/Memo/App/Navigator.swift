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
    case sources(databaseId: String)
    case importCsv(sourceId: String)
    case newSprint(sourceId: String)
    case finishSprint(sourceId: String)
    case addWidget(dashboardId: String)
}

/// What a smart folder begins with.
struct SmartFolderDraft {
    var name = ""
    var filter = MemoFilter()
}

/// Where one window is, and where it was before.
@Observable final class Navigator {
    private(set) var route = MemoRoute.home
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
