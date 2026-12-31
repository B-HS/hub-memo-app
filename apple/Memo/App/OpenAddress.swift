import MemoKit
import SwiftUI

extension View {
    /// Opens the addresses of memos in this window, and any other one where the system does.
    func opensMemos() -> some View { modifier(MemoOpening()) }
}

private struct MemoOpening: ViewModifier {
    @Environment(Navigator.self) private var navigator

    func body(content: Content) -> some View {
        content.environment(
            \.openURL,
            OpenURLAction { url in
                guard let route = MemoRoute(address: url.absoluteString) else { return url.scheme == nil ? .handled : .systemAction }
                navigator.open(route)
                return .handled
            })
    }
}
