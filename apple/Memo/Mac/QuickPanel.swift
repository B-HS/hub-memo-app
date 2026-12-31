#if os(macOS)
    import MemoKit
    import SwiftUI

    /// Writes a quick note or finds a memo over whatever app is in front, and lets the user go on there.
    final class QuickPanel: NSPanel {
        private static var shown: QuickPanel?

        private let act: HotKeyAct

        /// The same keys once more close it.
        static func toggle(_ act: HotKeyAct, _ model: AppModel) {
            let last = shown
            last?.close()
            guard last?.act != act else { return }
            guard case .signedIn = model.phase else { return Self.openApp() }
            let panel = QuickPanel(act, model)
            shown = panel
            panel.center()
            panel.makeKeyAndOrderFront(nil)
        }

        static func openApp() {
            NSApp.activate()
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { AppLink.open(.home) }
        }

        private init(_ act: HotKeyAct, _ model: AppModel) {
            self.act = act
            super.init(
                contentRect: CGRect(x: 0, y: 0, width: 640, height: 520), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            (isOpaque, backgroundColor, hasShadow) = (false, .clear, false)
            (level, collectionBehavior) = (.floating, [.canJoinAllSpaces, .fullScreenAuxiliary])
            (isReleasedWhenClosed, hidesOnDeactivate, isMovableByWindowBackground) = (false, false, true)
            contentView = NSHostingView(rootView: PanelContent(act: act) { [weak self] in self?.close() }.environment(model))
        }

        override var canBecomeKey: Bool { true }

        override func close() {
            super.close()
            if Self.shown === self { Self.shown = nil }
        }

        /// A search ends when the user looks at something else. A note that was begun stays.
        override func resignKey() {
            super.resignKey()
            if act == .search { close() }
        }

        override func cancelOperation(_ sender: Any?) { close() }
    }

    private struct PanelContent: View {
        let act: HotKeyAct
        let onClose: () -> Void
        @State private var navigator = Navigator(route: .home)
        @Environment(AppModel.self) private var model

        var body: some View {
            Group {
                if case .signedIn(let session) = model.phase {
                    FloatingHost {
                        Group { if act == .search { SearchDialog() } else { QuickNoteDialog(note: QuickNote()) } }
                            .environment(\.dismissFloating, onClose)
                            .padding(24)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: act == .search ? .top : .center)
                    }
                    .environment(session)
                    .environment(session.store)
                    .environment(navigator)
                }
            }
            .environment(\.words, Words(model.language))
            .environment(\.locale, model.language.locale)
            .preferredColorScheme(model.theme.scheme)
            .onChange(of: navigator.route) { _, route in
                AppLink.open(route)
                onClose()
            }
            .onChange(of: navigator.dialog != nil) {
                guard let dialog = navigator.dialog else { return }
                model.askedDialog = dialog
                QuickPanel.openApp()
                onClose()
            }
        }
    }
#endif
