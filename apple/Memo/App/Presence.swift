import SwiftUI

extension View {
    /// Does something when the user is back from another app, where a permission may have changed or something may have been shared.
    func onReturn(_ act: @escaping () -> Void) -> some View { modifier(PresenceWatch(onReturn: act, onLeave: {})) }

    /// Does something when the user goes to another app.
    func onLeave(_ act: @escaping () -> Void) -> some View { modifier(PresenceWatch(onReturn: {}, onLeave: act)) }
}

/// On a Mac the phase of a scene only follows its window, which stays active while another app is in front. There the app itself tells more.
private struct PresenceWatch: ViewModifier {
    let onReturn: () -> Void
    let onLeave: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { if scenePhase == .active { onReturn() } else { onLeave() } }
            #if os(macOS)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in onReturn() }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in onLeave() }
            #endif
    }
}
