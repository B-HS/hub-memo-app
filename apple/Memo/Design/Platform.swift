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
        #if os(macOS)
            copy(text)
            NSPasteboard.general.setString(blocks, forType: NSPasteboard.PasteboardType(blocksType))
        #else
            UIPasteboard.general.items = [["public.utf8-plain-text": text, blocksType: Data(blocks.utf8)]]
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
