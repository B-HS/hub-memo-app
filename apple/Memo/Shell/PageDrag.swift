import MemoKit
import SwiftUI
import UniformTypeIdentifiers

/// The pages that the pointer takes along, in this app only.
struct DraggedPages: Codable, Transferable {
    static let type = UTType(exportedAs: "net.gumyo.memo.pages")
    var ids: [String]

    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: type) }
}

/// Takes pages onto a row of the tree. A line or a frame shows where they would go.
private struct PageDrop: DropDelegate {
    let folder: MemoPage
    let height: Double
    let commands: MemoCommands
    @Binding var spot: PageSpot?

    private func find(_ info: DropInfo) -> PageSpot? {
        let pages = commands.store.pages
        return PageSpot(ratio: info.location.y / height, canGoBeside: folder.isPlace && !folder.isNotesFolder, canGoInside: folder.takesPages && pages[folder.id] != nil)
    }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [DraggedPages.type]) }
    func dropEntered(info: DropInfo) { spot = find(info) }
    func dropExited(info: DropInfo) { spot = nil }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        spot = find(info)
        return DropProposal(operation: spot == nil ? .forbidden : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        let found = find(info)
        spot = nil
        guard let found, let provider = info.itemProviders(for: [DraggedPages.type]).first else { return false }
        let (folder, commands) = (folder, commands)
        _ = provider.loadTransferable(type: DraggedPages.self) { result in
            guard case .success(let dragged) = result else { return }
            Task { @MainActor in commands.drop(dragged.ids, found, folder) }
        }
        return true
    }
}

extension MemoCommands {
    /// Puts pages where they were let go. Others may see them there, and then the user is asked first.
    func drop(_ ids: [String], _ spot: PageSpot, _ folder: MemoPage) {
        let pages = store.pages
        let moved = ids.compactMap { pages[$0] }
        if spot != .inside {
            guard let page = moved.first, let placement = pages.placement(of: page, beside: folder, isAfter: spot == .after) else { return }
            return place(placement)
        }
        moveAsking(moved.filter { pages.canMove($0, into: folder.id) && $0.parentId != folder.id }, into: folder.id)
    }

    /// Moves pages, and asks first when that lets others see them.
    func moveAsking(_ moved: [MemoPage], into folderId: String?) {
        guard !moved.isEmpty else { return }
        if let shared = moved.lazy.compactMap({ store.pages.newlyShared($0, in: folderId) }).first {
            navigator.dialog = .moveIntoShared(moved, shared)
        } else {
            move(moved, into: folderId)
        }
    }
}

private struct PageDropArea: ViewModifier {
    let folder: MemoPage
    let height: Double
    @State private var spot: PageSpot?
    @Commands private var commands

    func body(content: Content) -> some View {
        content
            .overlay {
                switch spot {
                case .inside: Rectangle().strokeBorder(.ink)
                case .before: Rectangle().fill(.ink).frame(height: 2).frame(maxHeight: .infinity, alignment: .top)
                case .after: Rectangle().fill(.ink).frame(height: 2).frame(maxHeight: .infinity, alignment: .bottom)
                case nil: EmptyView()
                }
            }
            .onDrop(of: [DraggedPages.type], delegate: PageDrop(folder: folder, height: height, commands: commands, spot: $spot))
    }
}

extension View {
    /// Lets the pointer take pages along. A finger has the menu for that, because a long press opens it.
    @ViewBuilder func pageDrag(_ ids: [String]) -> some View {
        #if os(macOS)
            if ids.isEmpty { self } else { draggable(DraggedPages(ids: ids)) }
        #else
            self
        #endif
    }

    func pageDrop(on folder: MemoPage, height: Double) -> some View { modifier(PageDropArea(folder: folder, height: height)) }
}
