import Foundation

public enum ExportFormat: String, CaseIterable, Sendable {
    case markdown, html

    var ending: String { self == .markdown ? ".md" : ".html" }
}

/// `missingFile` is for a file whose content nobody has.
public enum ExportReason: String, Sendable {
    case locked, gone, refused
    case missingFile = "missing-file"
}

public struct ExportLeft: Hashable, Sendable {
    public var name: String
    public var reason: ExportReason
}

/// Gives every memo a place in the archive like the one that it has in the app. What is in the trash stays out, and so do templates.
public struct ExportPlan: Sendable {
    /// Neither path has an ending.
    struct Item: Sendable {
        var id: String
        var path: String
        var title: String
        var updatedAt: String
    }

    struct Table: Sendable {
        var sourceId: String
        var path: String
    }

    private(set) var items: [Item] = []
    private(set) var tables: [Table] = []
    public private(set) var lockedIds: [String] = []

    public var count: Int { items.count + tables.count }

    /// `root` is the folder or database whose content it is about, or `nil` for everything.
    public init(_ pages: PageMap, _ sources: [MemoSource], root: MemoPage?, name: (MemoPage) -> String) {
        let kept = pages.values.filter { $0.trashedAt == nil && !$0.isTemplate && $0.kind != .smartFolder && $0.isOwn }
        let ids = Set(kept.map(\.id))
        let children = Dictionary(grouping: kept.sorted { ($0.position, $0.id) < ($1.position, $1.id) }) { page in
            page.parentId.flatMap { ids.contains($0) ? $0 : nil }
        }
        var paths = PathGiver()

        func visitAll(_ parentId: String?, _ folder: String) { for page in children[parentId] ?? [] { visit(page, folder) } }
        func visit(_ page: MemoPage, _ folder: String) {
            let path = paths.give(in: folder, name(page))
            if page.kind == .database {
                for (index, source) in sources.filter({ $0.databaseId == page.id && $0.trashedAt == nil }).enumerated() {
                    tables.append(Table(sourceId: source.id, path: index == 0 ? path : paths.give(in: folder, source.title.isEmpty ? name(page) : source.title)))
                }
            }
            let isEmptyRow = page.sourceId != nil && page.documentRevision == nil
            if page.kind == .page, !isEmptyRow {
                items.append(Item(id: page.id, path: path, title: name(page), updatedAt: page.updatedAt))
                if page.isLocked { lockedIds.append(page.id) }
            }
            visitAll(page.id, path)
        }

        if let root, root.kind != .folder { visit(root, "") } else { visitAll(root?.id, "") }
    }
}
