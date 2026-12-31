import MemoKit
import SwiftUI

#if os(macOS)
    typealias PlatformView = NSView
    private typealias HostController = NSHostingController<SlotRoot>
    private typealias HintController = NSHostingController<AnyView>
#else
    typealias PlatformView = UIView
    private typealias HostController = UIHostingController<SlotRoot>
    private typealias HintController = UIHostingController<AnyView>
#endif

/// What the views in a text know of the window around it.
@Observable final class TextSurroundings {
    var values = EnvironmentValues()
}

extension EnvironmentValues {
    /// How wide the place is that a block has in its text.
    @Entry var slotWidth = 600.0
    /// Whether a block is drawn for paper, where nothing can be pressed or scrolled.
    @Entry var isOnPaper = false
}

private struct SlotRoot: View {
    let slot: LineLook.Slot
    let model: BlockModel
    let surroundings: TextSurroundings
    var width: Double
    let onHeight: (Double) -> Void

    var body: some View {
        SlotView(slot: slot, model: model)
            .environment(\.slotWidth, width)
            .frame(width: width, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: Double.self) { $0.size.height } action: { onHeight($0) }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .environment(\.self, surroundings.values)
    }
}

/// Lays the views of blocks over the places that the lines of a text leave for them. Only those that can be seen are in the window.
final class BlockSlots {
    private struct Host {
        let controller: HostController
        var slot: LineLook.Slot
        var width: Double
    }

    let surroundings = TextSurroundings()
    private let editor: BodyEditor
    private var hosts: [String: Host] = [:]
    private var isPlacing = false
    private var origin = CGPoint.zero
    private var hint: (controller: HintController, shown: CalculationHint)?

    init(editor: BodyEditor) { self.editor = editor }

    /// Puts everything where its line is. `origin` is the corner of the text within `view`, and `visible` the part of the text that shows.
    func place(in view: PlatformView, _ manager: NSTextLayoutManager, origin: CGPoint, visible: CGRect) {
        guard !isPlacing, let width = manager.textContainer.map({ Double($0.size.width) }), width > 0 else { return }
        isPlacing = true
        self.origin = origin
        defer {
            placeHint(in: view, manager, origin)
            isPlacing = false
        }
        // A view that turns out higher moves those below it, so everything is looked at once more then.
        for _ in 0..<4 {
            var shown: Set<String> = []
            var heights: [String: Double] = [:]
            for (slot, frame) in findSlots(manager, visible, width) {
                guard frame.width > 0, slot.kind == .codeFoot || frame.height > 0 else { continue }
                shown.insert(slot.id)
                let (host, isNew) = host(of: slot, frame.width, in: view)
                if slot.kind == .block || slot.kind == .codeFoot, isNew {
                    let fitting = Double(host.controller.sizeThatFits(in: CGSize(width: frame.width, height: .greatestFiniteMagnitude)).height)
                    if fitting < 20_000, abs(fitting - slot.height) > 0.5 { heights[slot.id] = fitting }
                }
                let place = CGRect(x: origin.x + frame.minX, y: origin.y + frame.minY, width: frame.width, height: frame.height)
                if host.controller.view.frame != place { host.controller.view.frame = place }
            }
            hideOthers(than: shown)
            if heights.isEmpty { return }
            editor.setHeights(heights)
        }
    }

    /// Pictures of every block that is placed, with their places in the text.
    func takePictures() -> [SlotPicture] {
        hosts.values.compactMap { host in
            let view: PlatformView = host.controller.view
            guard view.superview != nil else { return nil }
            return SlotPicture(view, frame: view.frame.offsetBy(dx: -origin.x, dy: -origin.y))
        }
    }

    private func findSlots(_ manager: NSTextLayoutManager, _ visible: CGRect, _ width: Double) -> [(slot: LineLook.Slot, frame: CGRect)] {
        var found: [(slot: LineLook.Slot, frame: CGRect)] = []
        let area = visible.insetBy(dx: 0, dy: -400)
        let first = manager.textLayoutFragment(for: CGPoint(x: 0, y: max(0, area.minY)))?.rangeInElement.location
        manager.enumerateTextLayoutFragments(from: first ?? manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let fragment = fragment as? LineFragment else { return true }
            let frame = fragment.layoutFragmentFrame
            if frame.minY > area.maxY { return false }
            guard let look = fragment.look, !look.slots.isEmpty else { return true }
            let letters = fragment.letters
            for slot in look.slots {
                let top = frame.minY + (slot.isBelow ? letters.bottom : letters.top) + slot.top
                found.append((slot, CGRect(x: slot.left, y: top, width: slot.width ?? width - slot.left - slot.right, height: slot.height)))
            }
            return true
        }
        return found
    }

    private func host(of slot: LineLook.Slot, _ width: Double, in view: PlatformView) -> (host: Host, isNew: Bool) {
        let id = slot.id
        func makeRoot() -> SlotRoot {
            SlotRoot(slot: slot, model: editor.block(slot.key), surroundings: surroundings, width: width) { [weak self] height in
                guard slot.kind == .block || slot.kind == .codeFoot else { return }
                Task { self?.editor.setHeights([id: height]) }
            }
        }
        if var host = hosts[id] {
            let isResized = host.width != width
            if isResized || host.controller.rootView.model !== editor.block(slot.key) {
                host.controller.rootView = makeRoot()
                (host.slot, host.width) = (slot, width)
                hosts[id] = host
            }
            if host.controller.view.superview !== view { view.addSubview(host.controller.view) }
            return (host, isResized)
        }
        let controller = HostController(rootView: makeRoot())
        controller.sizingOptions = []
        #if os(iOS)
            controller.view.backgroundColor = .clear
            controller.safeAreaRegions = []
        #endif
        let host = Host(controller: controller, slot: slot, width: width)
        hosts[id] = host
        view.addSubview(controller.view)
        return (host, true)
    }

    /// Puts the answer of a sum behind the caret, or the handle behind a number.
    private func placeHint(in view: PlatformView, _ manager: NSTextLayoutManager, _ origin: CGPoint) {
        guard let next = editor.hint, let place = editor.hintPlace, let content = manager.textContentManager,
            let location = content.location(manager.documentRange.location, offsetBy: place)
        else {
            hint?.controller.view.removeFromSuperview()
            hint = nil
            return
        }
        var line: CGRect?
        manager.enumerateTextSegments(in: NSTextRange(location: location), type: .standard, options: [.rangeNotRequired, .upstreamAffinity]) { _, frame, _, _ in
            line = frame
            return false
        }
        guard let line else { return }
        let root = AnyView(HintView(hint: next, editor: editor).environment(\.self, surroundings.values))
        let controller = hint?.controller ?? HintController(rootView: root)
        if hint != nil, hint?.shown != next { controller.rootView = root }
        if hint == nil {
            controller.sizingOptions = []
            #if os(iOS)
                controller.view.backgroundColor = .clear
                controller.safeAreaRegions = []
            #endif
            view.addSubview(controller.view)
        }
        hint = (controller, next)
        let size = controller.sizeThatFits(in: CGSize(width: 400, height: 40))
        let frame = CGRect(x: origin.x + line.minX, y: origin.y + line.midY - size.height / 2, width: size.width, height: size.height)
        if controller.view.frame != frame { controller.view.frame = frame }
    }

    private func hideOthers(than shown: Set<String>) {
        for (id, host) in hosts where !shown.contains(id) {
            guard editor.hasLine(for: host.slot.key) else {
                host.controller.view.removeFromSuperview()
                hosts[id] = nil
                continue
            }
            // What is being written in keeps its place in the window, and with it the keyboard.
            if editor.block(host.slot.key).isWriting { continue }
            if host.controller.view.superview != nil { host.controller.view.removeFromSuperview() }
        }
    }
}
