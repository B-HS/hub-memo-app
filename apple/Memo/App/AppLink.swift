import MemoKit
import SwiftUI

/// Opens a screen from outside of any window. The system finds a window for the address, or makes one.
enum AppLink {
    static func open(_ route: MemoRoute) { open(AppGroup.url(route.address)) }

    static func open(_ url: URL) {
        #if os(macOS)
            NSWorkspace.shared.open(url)
        #else
            UIApplication.shared.open(url)
        #endif
    }
}
