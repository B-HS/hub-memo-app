import MemoKit
import SwiftUI

/// The tags above a list of tagged memos.
struct TagFilter: View {
    private static let several = 2

    let view: TagsView
    let onChange: (TagsView) -> Void
    @Environment(MemoStore.self) private var store
    @Environment(\.words) private var words

    var body: some View { if !store.pages.tags.isEmpty { choices } }

    private var choices: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                BoundedScroll(96) {
                    FlowLayout(spacing: 6, lineSpacing: Platform.isTouched ? 12 : 6) {
                        ForEach(store.pages.tags) { tag in
                            let isExcluded = view.excluded.contains { TagName.isSame($0, tag.name) }
                            ChoiceBadge(
                                text: "#\(tag.name)", isChosen: view.names.contains { TagName.isSame($0, tag.name) }, isExcluded: isExcluded,
                                label: isExcluded ? words("tagExcluded", ["name": .text(tag.name)]) : nil
                            ) { onChange(view.pressing(tag.name)) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if view.names.count >= Self.several {
                    Segments(
                        label: words("tagMode"), options: [(false, .text(words("tagModeAll"))), (true, .text(words("tagModeAny")))], value: view.isAny, isWide: false
                    ) { isAny in
                        var next = view
                        next.isAny = isAny
                        onChange(next)
                    }
                }
            }
            .padding(.horizontal, Hand.side)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.muted.faded(0.2))
            Hairline()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(words("tags"))
    }
}
