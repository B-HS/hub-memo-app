import MemoKit
import SwiftUI

#if os(iOS)
    import VisionKit

    /// The scanner of the system, which takes the pages by itself and finds their corners.
    struct DocumentScanner: UIViewControllerRepresentable {
        /// Gets the PDF with all pages, or nothing when the user has given up.
        let onEnd: (Data?) -> Void

        static var isThere: Bool { VNDocumentCameraViewController.isSupported }

        func makeCoordinator() -> Coordinator { Coordinator(onEnd: onEnd) }

        func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
            let scanner = VNDocumentCameraViewController()
            scanner.delegate = context.coordinator
            return scanner
        }

        func updateUIViewController(_ scanner: VNDocumentCameraViewController, context: Context) {}

        final class Coordinator: NSObject, @preconcurrency VNDocumentCameraViewControllerDelegate {
            private let onEnd: (Data?) -> Void

            init(onEnd: @escaping (Data?) -> Void) { self.onEnd = onEnd }

            func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
                onEnd(ScanPress.makePDF(of: (0..<scan.pageCount).compactMap { scan.imageOfPage(at: $0).upright }))
            }

            func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onEnd(nil) }

            func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: any Error) {
                Log.error("스캔하지 못했다", error)
                onEnd(nil)
            }
        }
    }

    extension UIImage {
        /// The picture the way it is meant to stand.
        fileprivate var upright: CGImage? {
            guard imageOrientation != .up else { return cgImage }
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(at: .zero) }.cgImage
        }
    }
#else

    /// Has an iPhone or iPad nearby scan, through the menu that the system makes for it.
    struct PhoneScanButton: View {
        var isWide = true
        let onScan: (Data) -> Void
        @State private var requests = 0
        @Environment(\.words) private var words

        var body: some View {
            Group {
                if isWide { BoxButton(words("app.scan.phone"), icon: .smartphone, look: .outline, size: .sm) { requests += 1 } } else {
                    IconButton(words("app.scan.phone"), .smartphone, look: .outline) { requests += 1 }
                }
            }
            .background { DeviceMenu(requests: requests, onScan: onScan) }
        }
    }

    private struct DeviceMenu: NSViewRepresentable {
        let requests: Int
        let onScan: (Data) -> Void

        func makeNSView(context: Context) -> Receiver { Receiver() }

        func updateNSView(_ view: Receiver, context: Context) {
            view.onScan = onScan
            guard view.requests != requests else { return }
            view.requests = requests
            Task { view.openMenu() }
        }

        final class Receiver: NSView, NSServicesMenuRequestor {
            var onScan: (Data) -> Void = { _ in }
            var requests = 0

            override var acceptsFirstResponder: Bool { true }

            /// The system fills this item with the devices nearby.
            func openMenu() {
                guard let window, let event = NSApp.currentEvent else { return }
                window.makeFirstResponder(self)
                let menu = NSMenu()
                let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                item.identifier = NSMenuItem.importFromDeviceIdentifier
                menu.addItem(item)
                NSMenu.popUpContextMenu(menu, with: event, for: self)
            }

            override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
                guard sendType == nil, let returnType, returnType == .pdf || NSImage.imageTypes.contains(returnType.rawValue) else {
                    return super.validRequestor(forSendType: sendType, returnType: returnType)
                }
                return self
            }

            func readSelection(from pasteboard: NSPasteboard) -> Bool {
                let found = pasteboard.data(forType: .pdf) ?? NSImage(pasteboard: pasteboard)?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { ScanPress.makePDF(of: [$0]) }
                guard let found else { return false }
                onScan(found)
                return true
            }

            func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
        }
    }
#endif
