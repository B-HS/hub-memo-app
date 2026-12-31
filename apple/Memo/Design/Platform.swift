import MemoCore
import SwiftUI

#if os(macOS)
    import AppKit

    typealias PlatformColor = NSColor
    typealias PlatformFont = NSFont
    typealias PlatformImage = NSImage
#else
    import UIKit

    typealias PlatformColor = UIColor
    typealias PlatformFont = UIFont
    typealias PlatformImage = UIImage
#endif

extension Image {
    init(platform image: PlatformImage) {
        #if os(macOS)
            self.init(nsImage: image)
        #else
            self.init(uiImage: image)
        #endif
    }
}

enum Platform {
    /// Whether a finger is the usual way to press. The keys of a menu are of no use there.
    #if os(macOS)
        static let isTouched = false
    #else
        static let isTouched = true
    #endif
}

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #else
            UIPasteboard.general.string = text
        #endif
    }

    static var text: String? {
        #if os(macOS)
            NSPasteboard.general.string(forType: .string)
        #else
            UIPasteboard.general.string
        #endif
    }

    /// What this app copies out of a text, with everything that plain letters lack.
    private static let blocksType = "net.gumyo.memo.blocks"

    static func copy(_ text: String, blocks: String) {
        let html = writeHtml(blocks: blocks)
        #if os(macOS)
            copy(text)
            NSPasteboard.general.setString(blocks, forType: NSPasteboard.PasteboardType(blocksType))
            NSPasteboard.general.setString(html, forType: .html)
        #else
            UIPasteboard.general.items = [["public.utf8-plain-text": text, "public.html": Data(html.utf8), blocksType: Data(blocks.utf8)]]
        #endif
    }

    /// Files or a picture. Letters that were copied from a table or a document also come as a picture of them, and count then.
    static var files: PastedFiles? {
        #if os(macOS)
            PastedFiles(NSPasteboard.general)
        #else
            let board = UIPasteboard.general
            guard !board.hasStrings, !board.hasURLs || board.hasImages, !board.itemProviders.isEmpty else { return nil }
            return PastedFiles(board.itemProviders)
        #endif
    }

    /// What another program has copied, with its lists, tables and marks.
    static var html: String? {
        #if os(macOS)
            NSPasteboard.general.string(forType: .html)
        #else
            UIPasteboard.general.data(forPasteboardType: "public.html").map { String(decoding: $0, as: UTF8.self) }
        #endif
    }

    static var blocks: String? {
        #if os(macOS)
            NSPasteboard.general.string(forType: NSPasteboard.PasteboardType(blocksType))
        #else
            UIPasteboard.general.data(forPasteboardType: blocksType).map { String(decoding: $0, as: UTF8.self) }
        #endif
    }
}

extension View {
    /// The pointer over an edge that can be dragged to the sides.
    @ViewBuilder func resizePointer(_ axis: Axis = .horizontal) -> some View {
        #if os(macOS)
            pointerStyle(axis == .horizontal ? .columnResize : .rowResize)
        #else
            self
        #endif
    }
}
