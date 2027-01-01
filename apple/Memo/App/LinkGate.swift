import MemoKit
import SwiftUI

extension OpenURLAction.Result {
    /// Leaves an address to the system when a text may point to it. Whoever follows links in an own way ends with this as well.
    static func leaving(to url: URL) -> Self { BodyLink.isOpened(url) ? .systemAction : .discarded }
}

extension View {
    /// Opens only the addresses that a text may point to, wherever inside of the view they come from.
    func opensOnlySafeLinks() -> some View { environment(\.openURL, OpenURLAction { .leaving(to: $0) }) }
}
