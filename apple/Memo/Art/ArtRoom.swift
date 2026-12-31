import MemoKit
import SwiftUI
import WebKit

/// A picture of a formula or a diagram.
nonisolated struct Art: @unchecked Sendable {
    let image: PlatformImage
    let size: CGSize
    /// How far it reaches below the line that letters stand on.
    let depth: Double

    func draw(in rect: CGRect) {
        #if os(macOS)
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        #else
            image.draw(in: rect)
        #endif
    }
}

/// What a picture is made of.
nonisolated enum ArtRequest: Hashable, Sendable {
    /// LaTeX between letters of a size.
    case formula(String, isBlock: Bool, size: Double, isDark: Bool)
    /// Mermaid
    case diagram(String, isDark: Bool)
}

/// Draws formulas and diagrams on a page that nobody sees, one after the other, and keeps the pictures.
///
/// The system can neither set LaTeX nor lay out Mermaid, so this uses the same two libraries as the web app.
@Observable final class ArtRoom: NSObject {
    private struct Broken: Error {}

    static let shared = ArtRoom()
    private static let limit = 500
    /// Dots for each point. Pictures between letters are drawn by the text system, which leaves a page of a PDF out.
    private static let scale = 3.0
    private static let firstSize = CGSize(width: 1600, height: 1200)

    /// Counts the times that everything asked for between the letters was drawn.
    private(set) var arrivals = 0
    private var kept: [ArtRequest: Art] = [:]
    @ObservationIgnored private var refused: Set<ArtRequest> = []
    /// What stands between letters and is on its way.
    @ObservationIgnored private var asked: Set<ArtRequest> = []
    @ObservationIgnored private var waiting: [ArtRequest: Task<Art, any Error>] = [:]
    @ObservationIgnored private var last: Task<Art, any Error>?
    @ObservationIgnored private var page: WKWebView?
    @ObservationIgnored private var loading: CheckedContinuation<Void, any Error>?

    var isBusy: Bool { !asked.isEmpty || !waiting.isEmpty }

    func find(_ request: ArtRequest) -> Art? { kept[request] }

    /// Gives a picture if it is there, and otherwise begins to draw it.
    func ask(_ request: ArtRequest) -> Art? {
        if let art = kept[request] { return art }
        guard !refused.contains(request), asked.insert(request).inserted else { return nil }
        Task {
            _ = try? await draw(request)
            asked.remove(request)
            if asked.isEmpty { arrivals += 1 }
        }
        return nil
    }

    @discardableResult
    func draw(_ request: ArtRequest) async throws -> Art {
        if let art = kept[request] { return art }
        if let task = waiting[request] { return try await task.value }
        let task = Task { [last] in
            _ = await last?.result
            return try await make(request)
        }
        waiting[request] = task
        last = task
        defer { waiting[request] = nil }
        do {
            let art = try await task.value
            if kept.count >= Self.limit { kept = [:] }
            kept[request] = art
            return art
        } catch {
            refused.insert(request)
            throw error
        }
    }

    // MARK: - The page

    private func make(_ request: ArtRequest) async throws -> Art {
        let page = try await openPage()
        let (script, input) = Self.script(request)
        guard let found = try await page.callAsyncJavaScript(script, arguments: ["input": input], contentWorld: .page) as? [String: Double],
            let width = found["width"], let height = found["height"], width > 0, height > 0
        else { throw Broken() }
        if page.frame.width < width || page.frame.height < height {
            page.frame.size = CGSize(width: max(page.frame.width, width), height: max(page.frame.height, height))
        }
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        configuration.allowTransparentBackground = true
        let data = try await page.pdf(configuration: configuration)
        let size = CGSize(width: width, height: height)
        guard let image = Self.image(of: data, size) else { throw Broken() }
        return Art(image: image, size: size, depth: found["depth"] ?? 0)
    }

    private static func image(of data: Data, _ size: CGSize) -> PlatformImage? {
        guard let provider = CGDataProvider(data: data as CFData), let page = CGPDFDocument(provider)?.page(at: 1) else { return nil }
        #if os(macOS)
            guard let dots = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(ceil(size.width * scale)), pixelsHigh: Int(ceil(size.height * scale)), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
                let context = NSGraphicsContext(bitmapImageRep: dots)?.cgContext
            else { return nil }
            context.scaleBy(x: scale, y: scale)
            context.drawPDFPage(page)
            dots.size = size
            let image = NSImage(size: size)
            image.addRepresentation(dots)
            return image
        #else
            let format = UIGraphicsImageRendererFormat()
            format.scale = scale
            return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
                renderer.cgContext.translateBy(x: 0, y: size.height)
                renderer.cgContext.scaleBy(x: 1, y: -1)
                renderer.cgContext.drawPDFPage(page)
            }
        #endif
    }

    private static func css(_ tone: Tone, _ isDark: Bool) -> String {
        let paint = isDark ? tone.dark : tone.light
        func byte(_ part: Double) -> Int { Int((part * 255).rounded()) }
        return "rgba(\(byte(paint.red)), \(byte(paint.green)), \(byte(paint.blue)), \(paint.alpha))"
    }

    private static func script(_ request: ArtRequest) -> (text: String, input: [String: Any]) {
        switch request {
        case .formula(let code, let isBlock, let size, let isDark):
            let input: [String: Any] = [
                "code": code, "isBlock": isBlock, "size": size, "ink": css(.ink, isDark), "mistake": css(.destructive, isDark),
            ]
            return ("return await drawFormula(input)", input)
        case .diagram(let code, let isDark):
            var colors = tones.mapValues { css($0, isDark) }
            for (index, tone) in Tone.chart.enumerated() { colors["pie\(index + 1)"] = css(tone, isDark) }
            colors["fontSize"] = "13px"
            return ("return await drawDiagram(input)", ["code": code, "isDark": isDark, "colors": colors])
        }
    }

    /// The colors of a diagram by the names that Mermaid has for them.
    private static let tones: [String: Tone] = [
        "background": .background, "mainBkg": .card, "nodeBorder": .ink, "nodeTextColor": .ink, "primaryTextColor": .ink, "primaryBorderColor": .ink,
        "textColor": .ink, "titleColor": .ink, "lineColor": .mutedInk, "clusterBkg": .clear, "clusterBorder": .border, "edgeLabelBackground": .background,
        "flowchartEdgeLabelColor": .ink, "erEdgeLabelColor": .ink, "erMarkerFill": .background, "actorBorder": .ink, "actorTextColor": .ink,
        "signalColor": .ink, "signalTextColor": .ink, "noteBkgColor": .muted, "noteBorderColor": .border, "noteTextColor": .ink, "gridColor": .border,
        "pieStrokeColor": .background, "pieOuterStrokeColor": .border, "pieTitleTextColor": .ink, "pieLegendTextColor": .ink,
    ]

    private func openPage() async throws -> WKWebView {
        if let page { return page }
        guard let folder = Bundle.main.resourceURL else { throw Broken() }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let next = WKWebView(frame: CGRect(origin: .zero, size: Self.firstSize), configuration: configuration)
        next.navigationDelegate = self
        try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            next.loadFileURL(folder.appending(path: "Art/art.html"), allowingReadAccessTo: folder)
        }
        _ = try await next.callAsyncJavaScript("await loadFonts()", arguments: [:], contentWorld: .page)
        page = next
        return next
    }

    private func finishLoading(_ result: Result<Void, any Error>) {
        loading?.resume(with: result)
        loading = nil
    }
}

extension ArtRoom: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finishLoading(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finishLoading(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { finishLoading(.failure(error)) }

    /// The page only draws, so it goes nowhere.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.isFileURL == true ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        page = nil
        finishLoading(.failure(Broken()))
    }
}

/// A formula, with the letters that describe it for those who do not see it.
struct FormulaView: View {
    let latex: String
    var isBlock = false
    var size = 14.0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let request = ArtRequest.formula(latex, isBlock: isBlock, size: size, isDark: scheme == .dark)
        Group {
            if let art = ArtRoom.shared.find(request) {
                Image(platform: art.image).resizable().frame(width: art.size.width, height: art.size.height)
            } else {
                Text(verbatim: latex).text(.xs, .regular, .mono).foregroundStyle(.mutedInk).lineLimit(isBlock ? nil : 1).frame(minHeight: 24)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(latex)
        .task(id: request) { _ = try? await ArtRoom.shared.draw(request) }
    }
}

/// The picture that a Mermaid code describes. The last good one stays while the code has a mistake.
struct DiagramView: View {
    private static let delay = Duration.milliseconds(400)

    let code: String
    @State private var art: Art?
    @State private var isFailed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.slotWidth) private var room
    @Environment(\.isOnPaper) private var isOnPaper
    @Environment(\.words) private var words

    var body: some View {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        if !code.isEmpty {
            let request = ArtRequest.diagram(code, isDark: scheme == .dark)
            VStack(spacing: 8) {
                if let shown = ArtRoom.shared.find(request) ?? art {
                    let share = isOnPaper ? min(1, (room - 26) / max(shown.size.width, 1)) : 1
                    WideContent(room: room - 26) {
                        Image(platform: shown.image).resizable().frame(width: shown.size.width * share, height: shown.size.height * share)
                            .accessibilityElement().accessibilityLabel(words("code.diagram"))
                    }
                } else if !isFailed {
                    Spinner(size: 16).foregroundStyle(.mutedInk)
                }
                if isFailed {
                    Text(verbatim: words("code.diagramFailed")).text(.xs, lineHeight: 20).foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(12)
            .task(id: request) { await draw(request) }
        }
    }

    private func draw(_ request: ArtRequest) async {
        if ArtRoom.shared.find(request) == nil, art != nil || isFailed { try? await Task.sleep(for: Self.delay) }
        guard !Task.isCancelled else { return }
        do {
            let next = try await ArtRoom.shared.draw(request)
            guard !Task.isCancelled else { return }
            (art, isFailed) = (next, false)
        } catch {
            if !Task.isCancelled { isFailed = true }
        }
    }
}

/// Something that stands in the middle, and scrolls sideways once it is wider than its place.
struct WideContent<Content: View>: View {
    let room: Double
    @ViewBuilder let content: () -> Content

    var body: some View { ThinScroll(.horizontal) { content().frame(minWidth: max(room, 0)) } }
}
