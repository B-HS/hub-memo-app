import MemoKit
import SwiftUI

/// The order of a folder, or without one that of every list that has none of its own.
struct ListOrderMenu: View {
    let folder: MemoPage?
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View {
        let settings = store.settings
        let order = ListOrder(folder: folder, settings: settings)
        let isByTitle = order.sort.field == .title
        let isGallery = settings.isGallery(folder)

        BarMenu(words("sort"), .slidersHorizontal) {
            MenuHeading(words("sort"))
            MenuRows(
                actions: SortField.allCases.map { field in
                    MenuAction(field.rawValue, words("sortField.\(field.rawValue)"), isOn: field == order.sort.field) {
                        if let folder { commands.changeStyle(folder, ["sort": MemoSort(field).json]) } else {
                            commands.changeSettings(["defaultSort": .string(field.rawValue)])
                        }
                    }
                })
            if let folder {
                MenuDivider()
                MenuRows(actions: [
                    direction(folder, order.sort, isByTitle ? .asc : .desc, words(isByTitle ? "sortFirstLetter" : "sortNewest")),
                    direction(folder, order.sort, isByTitle ? .desc : .asc, words(isByTitle ? "sortLastLetter" : "sortOldest")),
                ])
            }
            MenuDivider()
            MenuRows(actions: [
                MenuAction("groups", words("sortGroups"), isDisabled: isByTitle, isOn: order.isGrouped && !isByTitle) {
                    let isGrouped = JSON.bool(!order.isGrouped)
                    if let folder { commands.changeStyle(folder, ["groupsByDate": isGrouped]) } else {
                        commands.changeSettings(["client": ["groupsLists": isGrouped]])
                    }
                },
                MenuAction("gallery", words("look.gallery"), isOn: isGallery) {
                    if let folder { commands.changeStyle(folder, ["isGallery": isGallery ? .null : true]) } else {
                        commands.changeSettings(["client": ["showsGallery": .bool(!isGallery)]])
                    }
                },
            ])
            if let folder, folder.style?.sort != nil || folder.style?.groupsByDate != nil {
                MenuDivider()
                MenuRows(actions: [
                    MenuAction("reset", words("sortDefault")) { commands.changeStyle(folder, ["sort": .null, "groupsByDate": .null]) }
                ])
            }
        }
    }

    private func direction(_ folder: MemoPage, _ sort: MemoSort, _ direction: SortDirection, _ label: String) -> MenuAction {
        MenuAction(direction.rawValue, label, isOn: sort.direction == direction) {
            commands.changeStyle(folder, ["sort": MemoSort(field: sort.field, direction: direction).json])
        }
    }
}

/// What can be done with all chosen memos at once.
struct ChoiceBar: View {
    let chosen: [MemoPage]
    @Commands private var commands
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.barPlace) private var place
    @Environment(\.words) private var words

    var body: some View {
        let isPinned = !chosen.isEmpty && chosen.allSatisfy(\.isPinned)
        let canPin = !chosen.isEmpty && chosen.allSatisfy { $0.isEditable && !$0.isReadOnly }
        let canLeave = !chosen.isEmpty && chosen.allSatisfy(store.pages.canLeavePlace)
        let hasOneSpace = Set(chosen.map { $0.share?.spaceId }).count == 1

        HStack(spacing: place == .floating ? 10 : 0) {
            BarIconButton(words(isPinned ? "choice.unpin" : "choice.pin"), isPinned ? .pinOff : .pin, width: 56) {
                commands.pin(chosen.filter { $0.isPinned == isPinned }, !isPinned)
            }
            .disabled(!canPin)
            BarIconButton(words("choice.move"), .folderInput, width: 56) { navigator.dialog = .move(chosen) }.disabled(!canLeave || !hasOneSpace)
            BarIconButton(words("choice.remove"), .trash2, width: 56) { commands.removeAsking(chosen) }.disabled(!canLeave)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("choice.bar"))
    }
}
