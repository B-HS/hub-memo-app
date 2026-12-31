import MemoKit
import SwiftUI

/// The row that the pointer takes along, and where it comes from.
@Observable final class RowDrag {
    struct Origin: Equatable {
        var rowId: String
        /// Where it is among several lists of rows, such as the column of a board.
        var place = ""
    }

    fileprivate(set) var origin: Origin?
    /// Where it would go to now.
    fileprivate(set) var target: (id: String, isAfter: Bool)?

    fileprivate func end() { (origin, target) = (nil, nil) }
}

private struct RowDropDelegate: DropDelegate {
    let id: String
    let drag: RowDrag
    let accepts: (RowDrag.Origin) -> Bool
    /// Whether the pointer is in the second half.
    let isAfter: (CGPoint) -> Bool
    let onDrop: (RowDrag.Origin) -> Void

    private var isWelcome: Bool { drag.origin.map(accepts) ?? false }

    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [DraggedPages.type]) && isWelcome }
    func dropEntered(info: DropInfo) { drag.target = (id, isAfter(info.location)) }
    func dropExited(info: DropInfo) { if drag.target?.id == id { drag.target = nil } }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        drag.target = (id, isAfter(info.location))
        return DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        guard let origin = drag.origin else { return false }
        drag.end()
        onDrop(origin)
        return true
    }
}

extension View {
    /// Lets the pointer take a row along. A finger has the menu of the row for that, because a long press opens it.
    @ViewBuilder func rowDrag(_ drag: RowDrag, _ rowId: String, place: String = "", isFixed: Bool) -> some View {
        #if os(macOS)
            if isFixed {
                self
            } else {
                onDrag {
                    drag.origin = RowDrag.Origin(rowId: rowId, place: place)
                    let provider = NSItemProvider()
                    provider.register(DraggedPages(ids: [rowId]))
                    return provider
                }
            }
        #else
            self
        #endif
    }

    /// Takes rows here. `isAfter` says whether a place in the view is in its second half.
    func rowDrop(
        _ drag: RowDrag, id: String, accepts: @escaping (RowDrag.Origin) -> Bool, isAfter: @escaping (CGPoint) -> Bool = { _ in false },
        onDrop: @escaping (RowDrag.Origin) -> Void
    ) -> some View {
        self.onDrop(of: [DraggedPages.type], delegate: RowDropDelegate(id: id, drag: drag, accepts: accepts, isAfter: isAfter, onDrop: onDrop))
    }

    /// Lets a row change its place among its neighbors. A line shows on which side it would go.
    func rowMoves(_ view: ShownView, _ drag: RowDrag, _ row: MemoPage, among rows: [MemoPage], isSideways: Bool = false, isDragged: Bool = true) -> some View {
        modifier(RowMoves(view: view, drag: drag, row: row, rows: rows, isSideways: isSideways, isDragged: isDragged))
    }
}

private struct RowMoves: ViewModifier {
    let view: ShownView
    let drag: RowDrag
    let row: MemoPage
    let rows: [MemoPage]
    let isSideways: Bool
    /// Whether the whole view can be taken along, and not only a part of it.
    let isDragged: Bool

    private var isFixed: Bool { view.isReadOnly || view.isSorted }

    /// A row goes to the place of the one that it is let go on, which moves out of the way.
    private var side: Edge? {
        guard drag.target?.id == row.id, let from = rows.firstIndex(where: { $0.id == drag.origin?.rowId }), let to = rows.firstIndex(of: row), from != to
        else { return nil }
        return from < to ? (isSideways ? .trailing : .bottom) : (isSideways ? .leading : .top)
    }

    func body(content: Content) -> some View {
        content
            .rowDrag(drag, row.id, isFixed: isFixed || !isDragged)
            .opacity(drag.target != nil && drag.origin?.rowId == row.id ? 0.4 : 1)
            .overlay {
                if let side {
                    Rectangle().fill(.ink).frame(width: isSideways ? 2 : nil, height: isSideways ? nil : 2)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side == .top ? .top : side == .bottom ? .bottom : side == .leading ? .leading : .trailing)
                        .offset(x: side == .leading ? -7 : side == .trailing ? 7 : 0)
                        .allowsHitTesting(false)
                }
            }
            .rowDrop(drag, id: row.id) { origin in
                !isFixed && view.neighbors(of: row, in: rows).contains { $0.id == origin.rowId }
            } onDrop: { origin in
                view.tools.store.change(view.source.rowSteps(view.neighbors(of: row, in: rows), origin.rowId, over: row.id))
            }
    }
}
