import MemoKit
import SwiftUI

/// A memo that stands beside or over what is open.
struct Peek: Equatable {
    enum Place { case side, middle }

    let pageId: String
    let place: Place

    /// Below this there is no room for another column.
    nonisolated static let minWidth = 1024.0
    static let maxWidth = 576.0
}

/// Stands beside the memo that is open.
struct PeekColumn: View {
    let page: MemoPage

    var body: some View {
        HStack(spacing: 0) {
            Hairline(isVertical: true)
            BodyPane(view: .all, pageId: page.id, isBeside: true).id(page.id)
        }
        .frame(maxWidth: Peek.maxWidth)
    }
}

/// Shows a memo over the middle of the window, which keeps what is below it. On a phone it takes all of it.
struct PeekDialogs: ViewModifier {
    let page: MemoPage?
    let width: ShellWidth
    @State private var id = UUID()
    @Environment(Floating.self) private var floating
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content.onChange(of: page?.id, initial: true) { _, pageId in
            guard let pageId else { return floating.hide(id) }
            floating.show(
                FloatingItem(id: id, kind: width == .phone ? .screen : .dialog, content: AnyView(PeekDialog(pageId: pageId).environment(\.shellWidth, width))) {
                    if navigator.peek?.pageId == pageId { navigator.peek = nil }
                })
        }
    }
}

private struct PeekDialog: View {
    private static let size = CGSize(width: 896, height: 960)

    let pageId: String
    @Environment(\.shellWidth) private var width

    var body: some View {
        let isPhone = width == .phone
        BodyPane(view: .all, pageId: pageId, isBeside: true)
            .id(pageId)
            .foregroundStyle(.ink)
            .frame(maxWidth: isPhone ? .infinity : Self.size.width, maxHeight: isPhone ? .infinity : Self.size.height)
            .background { Rectangle().fill(.background).ignoresSafeArea() }
            .overlay { if !isPhone { Rectangle().strokeBorder(.border).allowsHitTesting(false) } }
            .padding(.vertical, isPhone ? 0 : 16)
    }
}
