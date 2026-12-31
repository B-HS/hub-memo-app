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

enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        #else
            UIPasteboard.general.string = text
        #endif
    }
}
