import MemoKit
import SwiftUI

/// What a row or a card of a list says about its page.
struct RowText {
    let title: String
    let preview: String
    let time: String
    /// Somebody else has changed it since the user last had it open.
    var hasNews = false
}

/// The marks before the name of a page.
private struct RowMarks: View {
    let page: MemoPage
    let hasNews: Bool
    @Environment(\.words) private var words

    var body: some View {
        if hasNews { Rectangle().fill(.signal).frame(width: 6, height: 6).accessibilityLabel(words("hasNews")) }
        if page.kind != .page || page.icon != nil {
            PageIconView(icon: page.icon, fallback: page.isDatabase ? .table2 : page.isSmartFolder ? .slidersHorizontal : page.isFolder ? .folder : nil)
                .foregroundStyle(.mutedInk)
        }
        if page.isLocked { Icon(.lock, size: 14).foregroundStyle(.mutedInk) }
    }
}

/// One memo of 56 points. Its actions are behind a swipe and in the menu of a right click or a long press.
struct MemoRow: View {
    let page: MemoPage
    let text: RowText
    let isSelected: Bool
    /// `nil` while nothing is chosen in the list.
    let isChosen: Bool?
    @Binding var isSwipeOpen: Bool
    /// At most three.
    let swipeActions: [MenuAction]
    let onPress: (_ isRange: Bool) -> Void
    @Environment(\.words) private var words

    var body: some View {
        VStack(spacing: 0) {
            SwipeRow(isOpen: $isSwipeOpen, actions: isChosen == nil ? swipeActions : []) {
                Button { onPress(Modifiers.hasShift) } label: {
                    Hovering { isHovered in
                        line
                            .background(isSelected || isChosen == true ? .ink.faded(0.08) : isHovered ? .muted.faded(0.6) : Tone.clear)
                            .contentShape(.rect)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected || isChosen == true ? .isSelected : [])
            }
            .frame(height: BarHeight.row - 1)
            Hairline()
        }
        .background(.card)
    }

    private var line: some View {
        HStack(spacing: 10) {
            if let isChosen {
                Checkbox(label: words("choice.row", ["name": .text(text.title)]), isOn: isChosen) { _ in onPress(false) }.allowsHitTesting(false)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    RowMarks(page: page, hasNews: text.hasNews)
                    Text(verbatim: text.title).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                    Spacer(minLength: 0)
                    MemoTime(moment: text.time)
                }
                HStack(spacing: 8) {
                    Text(verbatim: text.preview).text(.xxs).foregroundStyle(.mutedInk).lineLimit(1)
                    Spacer(minLength: 0)
                    if let digest = page.digest { DigestCounts(digest: digest) }
                }
            }
        }
        .padding(.horizontal, Hand.side)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// One memo as a card: how its text begins, over its name.
struct MemoCard: View {
    let page: MemoPage
    let text: RowText
    let isSelected: Bool
    let isChosen: Bool?
    let onPress: (_ isRange: Bool) -> Void
    @Environment(\.words) private var words

    var body: some View {
        Button { onPress(Modifiers.hasShift) } label: {
            Hovering { isHovered in
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: text.preview)
                        .text(.xxs, lineHeight: 18)
                        .foregroundStyle(.mutedInk)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .frame(maxWidth: .infinity, minHeight: 95, maxHeight: 95, alignment: .topLeading)
                        .clipped()
                        .background(.muted.faded(0.3))
                    Hairline()
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            RowMarks(page: page, hasNews: text.hasNews)
                            Text(verbatim: text.title).text(.xs, .medium).foregroundStyle(.ink).lineLimit(1)
                        }
                        HStack(spacing: 8) {
                            MemoTime(moment: text.time)
                            Spacer(minLength: 0)
                            if let digest = page.digest { DigestCounts(digest: digest, hasFiles: false) }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                }
                .background(isSelected || isChosen == true ? .ink.faded(0.08) : isHovered ? .muted.faded(0.6) : Tone.clear)
                .background(.card)
                .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            if let isChosen {
                Checkbox(label: words("choice.row", ["name": .text(text.title)]), isOn: isChosen) { _ in }.background(.card).padding(8).allowsHitTesting(false)
            }
        }
        .overlay(alignment: .trailing) { Hairline(isVertical: true) }
        .overlay(alignment: .bottom) { Hairline() }
        .accessibilityAddTraits(isSelected || isChosen == true ? .isSelected : [])
    }
}

/// The keys that are held at a press.
enum Modifiers {
    static var hasShift: Bool {
        #if os(macOS)
            NSEvent.modifierFlags.contains(.shift)
        #else
            false
        #endif
    }
}
