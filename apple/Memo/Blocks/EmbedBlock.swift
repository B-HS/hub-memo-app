import MemoKit
import SwiftUI
import WebKit

/// A film, a map or a page of another site that runs inside the memo.
struct EmbedBlock: View {
    let model: BlockModel
    @State private var dragged: Double?
    @State private var height = 0.0
    @Environment(MemoSession.self) private var session
    @Environment(\.openURL) private var openURL
    @Environment(\.shellWidth) private var shellWidth
    @Environment(\.slotWidth) private var room
    @Environment(\.words) private var words

    var body: some View {
        if let address = model.attributes["url"].string {
            if let source = EmbedSource.read(address) { frame(address, source) }
        } else if model.isEditable {
            EmbedForm(model: model)
        }
    }

    private static func limit(_ height: Double) -> Double { min(max(height, EmbedSource.heights.lowerBound), EmbedSource.heights.upperBound).rounded() }

    private func frame(_ address: String, _ source: EmbedSource) -> some View {
        let own = model.attributes["height"].number
        let shown = (dragged ?? own ?? source.height).map(Self.limit) ?? ((room - 2) * 9 / 16)
        return Hovering { isHovered in
            VStack(spacing: 0) {
                WebFrame(source: source, title: "\(source.service), \(BodyLink.host(of: address))").id(source).frame(height: shown).allowsHitTesting(dragged == nil)
                Hairline()
                HStack(spacing: 0) {
                    Button { if let url = URL(string: address) { openURL(url) } } label: {
                        HStack(spacing: 6) {
                            Text(verbatim: source.service).text(.xxs).lineLimit(1)
                            Icon(.externalLink, size: 12)
                        }
                        .foregroundStyle(.mutedInk)
                        .padding(.horizontal, 12)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                    if model.isEditable { FileMenu(words("embed.menu", ["name": .text(source.service)]), actions: menu(address, own)) }
                }
                .frame(height: 27)
                .overlay(alignment: .top) { if model.isEditable, shellWidth != .phone { edge(shown, isHovered) } }
            }
        }
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border).allowsHitTesting(false) }
        .padding(.vertical, 2)
    }

    private func edge(_ shown: Double, _ isHovered: Bool) -> some View {
        Rectangle().fill(.signal).frame(height: 2).opacity(isHovered || dragged != nil ? 1 : 0)
            .frame(height: 12).frame(maxWidth: .infinity).contentShape(.rect)
            .resizePointer(.vertical)
            .offset(y: -6)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        if dragged == nil { height = shown }
                        dragged = Self.limit(height + drag.translation.height)
                    }
                    .onEnded { drag in
                        model.set(["height": .number(Self.limit(height + drag.translation.height))])
                        dragged = nil
                    }
            )
            .accessibilityElement()
            .accessibilityLabel(words("embed.resize"))
            .accessibilityValue(String(Int(shown)))
            .accessibilityAdjustableAction { model.set(["height": .number(Self.limit(shown + ($0 == .increment ? 24 : -24)))]) }
    }

    private func menu(_ address: String, _ height: Double?) -> [MenuAction] {
        var actions: [MenuAction] = []
        if height != nil { actions.append(MenuAction("size", words("embed.originalSize"), .rotateCcw) { model.set(["height": .null]) }) }
        return actions + [
            MenuAction("bookmark", words("embed.toBookmark"), .bookmark) {
                Task { model.exchange(["type": "bookmark", "attrs": await session.hub.readBookmark(address)]) }
            },
            MenuAction("remove", words("embed.remove"), .trash2, isDestructive: true) { model.remove() },
        ]
    }
}

/// Asks for the address of a page that can stand in a memo.
private struct EmbedForm: View {
    let model: BlockModel
    @State private var address = ""
    @State private var isRefused = false
    @FocusState private var isFocused: Bool
    @Environment(\.words) private var words

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextBox(label: words("embed.address"), text: $address, placeholder: "https://", hasError: isRefused, onSubmit: submit).focused($isFocused)
                BoxButton(words("embed.insert"), action: submit).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                IconButton(words("embed.remove"), .trash2) { model.remove() }
            }
            Text(verbatim: isRefused ? words("embed.refused") : words("embed.hint", ["services": .text(EmbedSource.services.joined(separator: ", "))]))
                .text(.xxs, lineHeight: 16).foregroundStyle(.mutedInk)
        }
        .padding(12)
        .background(.card)
        .overlay { Rectangle().strokeBorder(.border) }
        .frame(maxWidth: 576, alignment: .leading)
        .padding(.vertical, 2)
        .onChange(of: address) { isRefused = false }
        .onChange(of: model.isNew, initial: true) { if model.takeNew() { isFocused = true } }
        .onKeyPress(.escape) {
            model.remove()
            return .handled
        }
    }

    private func submit() {
        guard let href = BodyLink.read(address), EmbedSource.read(href) != nil else { return isRefused = true }
        model.set(["url": .string(href)])
        model.leave()
    }
}

extension BodyLink {
    /// The site of an address as people know it.
    static func host(of address: String) -> String { (URL(string: address)?.host() ?? address).replacing(/^www\./, with: "") }
}

/// A page of another site. It stands in a frame of a page of the memo app, as in a browser, so that films know who shows them.
private struct WebFrame {
    /// What the page may do. It can neither move the memo elsewhere nor ask for the camera.
    private static let sandbox = "allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-forms allow-presentation"
    private static let home = URL(string: "https://memo.gumyo.net")

    let source: EmbedSource
    let title: String
    @Environment(\.openURL) private var openURL

    func makeCoordinator() -> WebGuard { WebGuard { openURL($0) } }

    private func makeView(_ context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        #if os(iOS)
            configuration.allowsInlineMediaPlayback = true
        #endif
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        #if os(iOS)
            view.isOpaque = false
            view.backgroundColor = .clear
            view.scrollView.isScrollEnabled = false
        #else
            view.underPageBackgroundColor = .clear
        #endif
        func safe(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let page = """
            <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>html, body { margin: 0; height: 100%; overflow: hidden; background: transparent } iframe { display: block; width: 100%; height: 100%; border: 0 }</style>
            <iframe src="\(safe(source.address))" title="\(safe(title))" sandbox="\(Self.sandbox)" allow="fullscreen; picture-in-picture; encrypted-media" allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe>
            """
        view.loadHTMLString(page, baseURL: Self.home)
        return view
    }
}

#if os(macOS)
    extension WebFrame: NSViewRepresentable {
        func makeNSView(context: Context) -> WKWebView { makeView(context) }
        func updateNSView(_ view: WKWebView, context: Context) {}
    }
#else
    extension WebFrame: UIViewRepresentable {
        func makeUIView(context: Context) -> WKWebView { makeView(context) }
        func updateUIView(_ view: WKWebView, context: Context) {}
    }
#endif

/// Opens what the page of another site wants to open in the browser of the user, and keeps the frame where it is.
private final class WebGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let onOpen: (URL) -> Void
    private var hasLoaded = false

    init(onOpen: @escaping (URL) -> Void) { self.onOpen = onOpen }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard action.targetFrame?.isMainFrame != false else { return .allow }
        guard !hasLoaded else {
            if action.navigationType == .linkActivated { open(action.request.url) }
            return .cancel
        }
        hasLoaded = true
        return .allow
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        open(action.request.url)
        return nil
    }

    private func open(_ url: URL?) { if let url, ["http", "https"].contains(url.scheme?.lowercased()) { onOpen(url) } }
}
