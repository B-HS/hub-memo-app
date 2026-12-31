import SwiftUI

/// Lines of the same height that change places by their handles.
struct SortableRows<Item: Identifiable, Content: View>: View where Item.ID == String {
    let items: [Item]
    /// Such as "Move the name".
    let handleLabel: (Item) -> String
    let onMove: (Int, Int) -> Void
    @ViewBuilder let content: (Item) -> Content
    @State private var draggedId: String?
    @State private var shift = 0.0
    @State private var height = 36.0

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let isDragged = item.id == draggedId
                HStack(spacing: 0) {
                    Icon(.gripVertical, size: 14).foregroundStyle(.mutedInk).frame(width: 28).frame(maxHeight: .infinity).contentShape(.rect)
                        .gesture(drag(item, from: index))
                        .accessibilityLabel(handleLabel(item))
                        .accessibilityAdjustableAction { direction in
                            let to = direction == .increment ? index + 1 : index - 1
                            if items.indices.contains(to) { onMove(index, to) }
                        }
                    content(item)
                }
                .fixedSize(horizontal: false, vertical: true)
                .overlay(alignment: .bottom) { Hairline() }
                .background(.popover)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { if index == 0 { height = $0 } }
                .offset(y: isDragged ? shift : room(at: index))
                .opacity(isDragged ? 0.8 : 1)
                .zIndex(isDragged ? 1 : 0)
                .animation(isDragged ? nil : .easeOut(duration: 0.12), value: target)
            }
        }
    }

    private var from: Int? { items.firstIndex { $0.id == draggedId } }

    private var target: Int? { from.map { min(max($0 + Int((shift / max(height, 1)).rounded()), 0), items.count - 1) } }

    /// The others make room for the one that is on its way.
    private func room(at index: Int) -> Double {
        guard let from, let target else { return 0 }
        if from < index, index <= target { return -height }
        if target <= index, index < from { return height }
        return 0
    }

    private func drag(_ item: Item, from index: Int) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { (draggedId, shift) = (item.id, $0.translation.height) }
            .onEnded { _ in
                let to = target
                (draggedId, shift) = (nil, 0)
                if let to, to != index { onMove(index, to) }
            }
    }
}

extension Array {
    /// The same with one of them at another place.
    func moving(_ from: Int, _ to: Int) -> [Element] {
        var next = self
        next.insert(next.remove(at: from), at: to)
        return next
    }

    func replacing(_ index: Int, _ element: Element) -> [Element] {
        var next = self
        next[index] = element
        return next
    }

    func removing(_ index: Int) -> [Element] {
        var next = self
        next.remove(at: index)
        return next
    }
}
