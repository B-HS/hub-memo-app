import MemoCore
import MemoKit
import SwiftUI

/// Blocks beside each other. On a phone they stand below each other.
struct ColumnsBlock: View {
    let model: BlockModel
    @Environment(\.shellWidth) private var width

    var body: some View {
        if width == .phone {
            VStack(alignment: .leading, spacing: 6) { columns }
        } else {
            SharedWidths(spacing: 24) { columns }
        }
    }

    private var columns: some View {
        ForEach(model.parts, id: \.id) { part in
            if let editor = model.editor(of: part) {
                PartText(editor: editor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .layoutValue(key: SharedWidths.Share.self, value: JSON(stored: part.attributes)["width"].number ?? 1)
            }
        }
    }
}

/// Divides the width by shares.
private struct SharedWidths: Layout {
    struct Share: LayoutValueKey { static let defaultValue = 1.0 }

    let spacing: Double

    private func widths(_ width: Double, _ subviews: Subviews) -> [Double] {
        let shares = subviews.map { max(0.1, $0[Share.self]) }
        let room = max(0, width - spacing * Double(max(0, subviews.count - 1)))
        return shares.map { room * $0 / shares.reduce(0, +) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        let heights = zip(subviews, widths(width, subviews)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var left = bounds.minX
        for (subview, width) in zip(subviews, widths(bounds.width, subviews)) {
            subview.place(at: CGPoint(x: left, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            left += width + spacing
        }
    }
}

/// Blocks that take turns in one place. The names above them say which one shows.
struct TabsBlock: View {
    let model: BlockModel
    @State private var isRenaming = false
    @Environment(\.words) private var words

    private func name(_ part: BodyPart) -> String {
        let title = JSON(stored: part.attributes)["title"].string?.trimmingCharacters(in: .whitespaces) ?? ""
        let index = model.parts.firstIndex { $0.id == part.id } ?? 0
        return title.isEmpty ? words("layout.tabNumber", ["number": .count(index + 1)]) : title
    }

    var body: some View {
        if let opened = model.openPart {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ThinScroll(.horizontal) {
                        HStack(spacing: 0) { ForEach(model.parts, id: \.id) { part in tab(part, isOpen: part.id == opened.id) } }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .box(isPresented: $isRenaming) {
                        FieldBox(
                            words("layout.tabName"), value: JSON(stored: opened.attributes)["title"].string ?? "", applyLabel: words("layout.tabRename"),
                            maxLength: 100
                        ) {
                            isRenaming = false
                        } onApply: { title in
                            isRenaming = false
                            change { $0[index(of: opened)]["attrs"] = $0[index(of: opened)]["attrs"].merging(["title": title.isEmpty ? .null : .string(title)]) }
                        }
                        .frame(width: 288)
                    }
                    if model.isEditable { menu(opened) }
                }
                .frame(height: 32)
                .overlay(alignment: .bottom) { Hairline() }
                if let editor = model.editor(of: opened) { PartText(editor: editor).padding(.vertical, 6).id(opened.id) }
            }
        }
    }

    private func index(of part: BodyPart) -> Int { model.parts.firstIndex { $0.id == part.id } ?? 0 }

    /// Changes the list of the tabs, each with everything that is in it.
    private func change(_ work: (inout [JSON]) -> Void) {
        var block = model.content
        var tabs = block["content"].array ?? []
        work(&tabs)
        block["content"] = .array(tabs)
        model.exchange(block)
    }

    private func tab(_ part: BodyPart, isOpen: Bool) -> some View {
        Button {
            model.show(part)
            if model.isEditable { model.focus(part) }
        } label: {
            Hovering { isHovered in
                Text(verbatim: name(part)).text(.xs, isOpen ? .medium : .regular).lineLimit(1).truncationMode(.tail)
                    .foregroundStyle(isOpen || isHovered ? Tone.ink : .mutedInk)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: 192)
                    .fixedSize()
                    .frame(height: 32)
                    .overlay(alignment: .bottom) { if isOpen { Rectangle().fill(.ink).frame(height: 2) } }
                    .contentShape(.rect)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private func menu(_ opened: BodyPart) -> some View {
        let index = index(of: opened)
        return HStack(spacing: 0) {
            IconButton(words("layout.tabAdd"), .plus, size: .xs) {
                change { $0.append(["type": "tab", "attrs": ["id": .string(UUID().uuidString.lowercased())], "content": [["type": "paragraph"]]]) }
                if let last = model.parts.last { model.focus(last) }
            }
            BoxMenu {
                MenuRows(actions: [
                    MenuAction("rename", words("layout.tabRename"), .pencilLine) { isRenaming = true },
                    MenuAction("left", words("layout.tabLeft"), .arrowLeft, isDisabled: index == 0) { change { $0.swapAt(index, index - 1) } },
                    MenuAction("right", words("layout.tabRight"), .arrowRight, isDisabled: index == model.parts.count - 1) {
                        change { $0.swapAt(index, index + 1) }
                    },
                    MenuAction("unwrap", words("layout.tabsUnwrap"), .ungroup) {
                        model.exchange((model.content["content"].array ?? []).flatMap { $0["content"].array ?? [] })
                    },
                    MenuAction("remove", words("layout.tabRemove"), .trash2, isDestructive: true, isDisabled: model.parts.count == 1) {
                        change { $0.remove(at: index) }
                    },
                ])
            } label: { _ in
                Icon(.chevronDown, size: 12).foregroundStyle(.mutedInk).frame(width: 24, height: 24).contentShape(.rect)
            }
            .accessibilityLabel(words("layout.tabMenu", ["name": .text(name(opened))]))
        }
    }
}

/// The picture at the start of a callout. A press lets the user choose another one, and the color of the box.
struct CalloutIcon: View {
    let model: BlockModel
    @State private var isOpen = false
    @Environment(\.words) private var words

    var body: some View {
        let icon = model.attributes["icon"].string ?? ""
        let label = Group {
            if icon.isEmpty { Icon(.lightbulb, size: 16).foregroundStyle(.mutedInk) } else { Text(verbatim: icon).font(.system(size: 14)) }
        }
        .frame(width: 24, height: 24)
        if model.isEditable {
            Button { isOpen.toggle() } label: {
                Hovering { isHovered in label.background(isHovered || isOpen ? Tone.ink.faded(0.08) : .clear).contentShape(.rect) }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(words("layout.calloutIcon"))
            .box(isPresented: $isOpen) {
                VStack(alignment: .leading, spacing: 0) {
                    ColorRow(label: words("style.paint"), noneLabel: words("style.none"), value: OptionColor(model.attributes["background"])) {
                        model.set(["background": .optional($0?.rawValue)])
                    }
                    .padding(12)
                    Hairline()
                    FieldBox(
                        words("layout.calloutLetter"), value: icon, hint: words("layout.calloutHint"), applyLabel: words("linkApply"), maxLength: 16
                    ) {
                        isOpen = false
                    } onApply: { text in
                        model.set(["icon": text.first.map { .string(String($0)) } ?? .null])
                        isOpen = false
                    }
                    Hairline()
                    BoxButton(words("layout.calloutUnwrap"), look: .ghost, size: .sm) {
                        isOpen = false
                        model.unwrap()
                    }
                    .padding(8)
                }
                .frame(width: 320)
            }
        } else {
            label
        }
    }
}

/// The headings of the memo as they are now. A press leads to one.
struct ContentsBlock: View {
    private static let levels = 1...3

    let editor: BodyEditor?
    @Environment(\.words) private var words

    var body: some View {
        let root = editor?.root
        let headings = root.map(Self.headings) ?? []
        if headings.isEmpty {
            Text(verbatim: words("layout.contentsEmpty")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).padding(.vertical, 2)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(headings, id: \.key) { heading in
                    Button { root?.reveal(heading.key) } label: {
                        Hovering { isHovered in
                            Text(verbatim: heading.shown.replacingOccurrences(of: BodyRun.object, with: "")).text(.xs, lineHeight: 20).underline(isHovered)
                                .foregroundStyle(isHovered ? Tone.ink : .mutedInk).multilineTextAlignment(.leading)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, Double(heading.level - 1) * 12)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("blockName.tableOfContents"))
        }
    }
}

extension ContentsBlock {
    static func headings(of editor: BodyEditor) -> [BodyLine] {
        _ = editor.changeCount
        return editor.text.lines.filter { $0.isHeading && levels.contains($0.level) && !$0.shown.trimmingCharacters(in: .whitespaces).isEmpty }
    }
}

/// The headings of a memo beside its text, which stay on the screen. Where there is no room for them they are behind a button.
struct PageContents: View {
    private static let minHeadings = 2
    private static let wideWidth = 1056.0

    let editor: BodyEditor
    @State private var width = 0.0
    @State private var isOpen = false
    @Environment(\.shellWidth) private var shellWidth
    @Environment(\.words) private var words

    var body: some View {
        if ContentsBlock.headings(of: editor).count >= Self.minHeadings {
            ZStack(alignment: .topTrailing) {
                Color.clear.allowsHitTesting(false).onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                if width >= Self.wideWidth { list } else if width > 0 { button }
            }
        }
    }

    private var list: some View {
        HStack(spacing: 0) {
            Hairline(isVertical: true)
            ScrollView { ContentsBlock(editor: editor).padding(.leading, 12) }.scrollIndicators(.hidden)
        }
        .frame(width: 192)
        .frame(maxHeight: 480)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.top, 32)
        .padding(.trailing, 24)
    }

    private var button: some View {
        IconButton(words("look.contents"), .tableOfContents, size: .sm, look: .outline) { isOpen.toggle() }
            .background(.card, in: .rect(cornerRadius: 2))
            .box(isPresented: $isOpen, alignsEnd: true) {
                ThinScroll { ContentsBlock(editor: editor).padding(12).frame(maxWidth: .infinity, alignment: .leading) }.frame(width: 256)
                    .frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 12)
            .padding(.trailing, 12)
    }
}

/// Where the memo is, from the outermost folder to the memo itself.
struct BreadcrumbBlock: View {
    let model: BlockModel
    @Environment(MemoStore.self) private var store
    @Environment(Navigator.self) private var navigator
    @Environment(\.words) private var words

    var body: some View {
        let way = Array(store.pages.wayUp(from: model.editor?.body.pageId).reversed())
        if way.isEmpty {
            Text(verbatim: words("blockName.breadcrumb")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).padding(.vertical, 2)
        } else {
            FlowLayout(spacing: 4) {
                ForEach(way) { page in
                    HStack(spacing: 4) {
                        if page.id != way.first?.id { Icon(.chevronRight, size: 12).foregroundStyle(.mutedInk) }
                        if page.id == way.last?.id {
                            Text(verbatim: words.name(of: page)).text(.xs, lineHeight: 20).foregroundStyle(.ink)
                        } else {
                            Button { navigator.open(page.route()) } label: {
                                Hovering { Text(verbatim: words.name(of: page)).text(.xs, lineHeight: 20).foregroundStyle($0 ? Tone.ink : .mutedInk) }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(words("blockName.breadcrumb"))
        }
    }
}

/// Lays views beside each other and goes on in the next line where there is no room.
struct FlowLayout: Layout {
    var spacing = 4.0
    var lineSpacing: Double?

    private func arrange(_ width: Double, _ subviews: Subviews) -> (places: [CGPoint], size: CGSize) {
        var (x, y, line, widest) = (0.0, 0.0, 0.0, 0.0)
        var places: [CGPoint] = []
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + (lineSpacing ?? spacing), 0) }
            places.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            (line, widest) = (max(line, size.height), max(widest, x - spacing))
        }
        return (places, CGSize(width: widest, height: y + line))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, arrange(bounds.width, subviews).places) {
            subview.place(at: CGPoint(x: bounds.minX + place.x, y: bounds.minY + place.y), proposal: ProposedViewSize(width: bounds.width, height: nil))
        }
    }
}
