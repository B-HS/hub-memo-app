import SwiftUI

/// What the system shows when the user shares something with the memos.
#if os(macOS)
    @objc(ShareController) final class ShareController: NSViewController {
        override func loadView() {
            _ = TextFace.areRegistered
            let form = ShareForm(items: extensionContext?.inputItems as? [NSExtensionItem] ?? []) { [weak self] in self?.close($0) }
            view = NSHostingView(rootView: form.frame(width: 420, height: 320))
        }

        private func close(_ isDone: Bool) {
            if isDone { extensionContext?.completeRequest(returningItems: nil) } else { extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }
        }
    }
#else
    @objc(ShareController) final class ShareController: UIViewController {
        override func viewDidLoad() {
            super.viewDidLoad()
            _ = TextFace.areRegistered
            let form = ShareForm(items: extensionContext?.inputItems as? [NSExtensionItem] ?? []) { [weak self] in self?.close($0) }
            let host = UIHostingController(rootView: form)
            addChild(host)
            host.view.frame = view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(host.view)
            host.didMove(toParent: self)
        }

        private func close(_ isDone: Bool) {
            if isDone { extensionContext?.completeRequest(returningItems: nil) } else { extensionContext?.cancelRequest(withError: CocoaError(.userCancelled)) }
        }
    }
#endif
