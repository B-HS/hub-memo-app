import MemoKit
import SwiftUI

/// The view that stands in a place of a line.
struct SlotView: View {
    let slot: LineLook.Slot
    let model: BlockModel

    var body: some View {
        switch slot.kind {
        case .block: BlockView(model: model)
        case .codeHead: CodeHead(model: model)
        case .codeFoot: CodeFoot(model: model)
        case .calloutIcon: CalloutIcon(model: model)
        }
    }
}

/// A block that is no text of its own.
struct BlockView: View {
    let model: BlockModel

    var body: some View {
        content.overlay { if model.isChosen { Rectangle().strokeBorder(.ring).padding(-1).allowsHitTesting(false) } }
    }

    @ViewBuilder private var content: some View {
        switch model.kind {
        case "table": TableBlock(model: model)
        case "columnList": ColumnsBlock(model: model)
        case "tabList": TabsBlock(model: model)
        case "tableOfContents": ContentsBlock(editor: model.editor)
        case "breadcrumb": BreadcrumbBlock(model: model)
        case "childPage", "pageLink": PageBlock(model: model)
        case "bookmark": BookmarkBlock(model: model)
        case "image": PictureBlock(model: model, kind: .image)
        case "video": PictureBlock(model: model, kind: .video)
        case "drawing": DrawingBlock(model: model)
        case "audio": AudioBlock(model: model)
        case "file": FileBlock(model: model)
        case "syncedBlock": SyncedBlock(model: model)
        case "blockMath": MathBlock(model: model)
        case "embed": EmbedBlock(model: model)
        case "map": MapBlock(model: model)
        case "unsupported" where AIBlock(model.attributes) != nil: AIBlockView(model: model)
        default: PlainCard(model: model)
        }
    }
}

/// A block that is shown by its name only.
struct PlainCard: View {
    let model: BlockModel
    @Environment(\.words) private var words

    var body: some View {
        let values = ["title", "name", "caption", "latex", "url"].lazy.compactMap { model.attributes[$0].string }
        HStack(spacing: 8) {
            Icon(.circleHelp, size: 14)
            Text(verbatim: values.first { !$0.isEmpty } ?? words("blockCard.unsupported")).text(.xs, lineHeight: 20)
        }
        .foregroundStyle(.mutedInk)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
        .padding(.vertical, 2)
    }
}

/// The text of a part of a block.
struct PartText: View {
    let editor: BodyEditor

    var body: some View {
        PartView(editor: editor, isEditable: editor.isEditable).frame(height: editor.height)
    }
}
