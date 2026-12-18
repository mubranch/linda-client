import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// A ```mermaid block in a document or a slide: Mermaid (from jsDelivr, as the chat loads it) lays the diagram
// out in an offscreen web view in the page's theme (its colors and fonts through Mermaid's base theme, dark or
// light by the background), and WebKit draws its SVG into a PNG at twice its size. The panel, the slide PDF
// and the HTML, Word and PowerPoint exports all show that picture, so they match, and a diagram already drawn
// is kept for the session.

/// The look a diagram is drawn in: the theme's colors and font.
nonisolated struct DiagramStyle: Hashable, Sendable {
    var background: SlideColor
    var text: SlideColor
    var muted: SlideColor
    var accent: SlideColor
    var surface: SlideColor
    var font: SlideFont
    /// The text size in points.
    var fontSize: Double = 15

    init(palette: SlidePalette, font: SlideFont, fontSize: Double = 15) {
        let background = palette.background.withAlpha(1)
        self.background = background
        text = palette.text.over(background)
        muted = palette.muted.over(background)
        accent = palette.accent.over(background)
        surface = palette.surface.over(background)
        self.font = font
        self.fontSize = fontSize
    }

    var isDark: Bool { background.luminance < 0.4 }

    /// Mermaid's configuration: its base theme with the page's colors and font, every label as SVG text (so
    /// the picture can be drawn), nothing scaled to the view.
    var configuration: String {
        func hex(_ c: SlideColor) -> String { "#" + c.hex }
        let node = accent.mixed(with: background, isDark ? 0.78 : 0.88).withAlpha(1)
        let second = SlideColor(hue: (accent.hsl.hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: max(accent.hsl.saturation, 0.3),
                                lightness: accent.hsl.lightness).mixed(with: background, isDark ? 0.78 : 0.88).withAlpha(1)
        let border = DocChartPalette.readable(accent, on: node)
        let pies = DocChartPalette.colors(count: 12, palette: SlidePalette(background: background, text: text, muted: muted, accent: accent,
                                                                             accent2: accent, surface: surface, hairline: muted))
        var variables: [String: Any] = [
            "darkMode": isDark, "background": hex(background), "fontFamily": font.cssStack, "fontSize": "\(Int(fontSize))px",
            "primaryColor": hex(node), "primaryTextColor": hex(text), "primaryBorderColor": hex(border),
            "secondaryColor": hex(second), "secondaryTextColor": hex(text), "secondaryBorderColor": hex(muted),
            "tertiaryColor": hex(surface), "tertiaryTextColor": hex(text), "tertiaryBorderColor": hex(muted),
            "lineColor": hex(muted), "textColor": hex(text), "mainBkg": hex(node), "nodeBorder": hex(border),
            "clusterBkg": hex(surface), "clusterBorder": hex(muted.mixed(with: background, 0.4)), "titleColor": hex(text),
            "edgeLabelBackground": hex(background), "nodeTextColor": hex(text),
            "actorBkg": hex(node), "actorBorder": hex(border), "actorTextColor": hex(text), "actorLineColor": hex(muted),
            "signalColor": hex(text), "signalTextColor": hex(text), "labelBoxBkgColor": hex(node), "labelBoxBorderColor": hex(border),
            "labelTextColor": hex(text), "loopTextColor": hex(text), "noteBkgColor": hex(surface), "noteTextColor": hex(text),
            "noteBorderColor": hex(muted), "activationBkgColor": hex(surface), "activationBorderColor": hex(border),
            "sequenceNumberColor": hex(background),
            "pieTitleTextColor": hex(text), "pieSectionTextColor": hex(background), "pieLegendTextColor": hex(text),
            "pieStrokeColor": hex(background), "pieOuterStrokeColor": hex(background),
            "gridColor": hex(muted.mixed(with: background, 0.6)), "doneTaskBkgColor": hex(muted), "taskBkgColor": hex(accent),
            "activeTaskBkgColor": hex(accent.mixed(with: background, 0.4)), "taskTextColor": hex(background), "taskTextOutsideColor": hex(text),
            "sectionBkgColor": hex(surface), "altSectionBkgColor": hex(background), "todayLineColor": hex(accent),
            "git0": hex(pies[0]), "git1": hex(pies[1]), "git2": hex(pies[2]), "git3": hex(pies[3]),
        ]
        for (n, color) in pies.enumerated() { variables["pie\(n + 1)"] = hex(color) }
        for n in 0..<8 { variables["cScale\(n)"] = hex(pies[n].mixed(with: background, isDark ? 0.55 : 0.7).withAlpha(1)) }
        let config: [String: Any] = [
            "startOnLoad": false, "theme": "base", "darkMode": isDark, "securityLevel": "strict", "htmlLabels": false,
            "fontFamily": font.cssStack, "themeVariables": variables,
            "flowchart": ["htmlLabels": false, "useMaxWidth": false, "curve": "basis", "padding": 12],
            "sequence": ["useMaxWidth": false], "gantt": ["useMaxWidth": false], "class": ["htmlLabels": false, "useMaxWidth": false],
            "state": ["useMaxWidth": false], "er": ["useMaxWidth": false], "pie": ["useMaxWidth": false],
            "journey": ["useMaxWidth": false], "mindmap": ["useMaxWidth": false], "timeline": ["useMaxWidth": false],
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: config, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}

/// A drawn diagram: its picture at twice its size, and its size in points.
struct DiagramImage: @unchecked Sendable {
    let image: CGImage
    let png: Data
    let size: CGSize
}

/// Draws Mermaid diagrams to pictures, one at a time in one offscreen web view, and keeps what it drew.
@MainActor
final class DiagramRenderer {
    static let shared = DiagramRenderer()

    enum Outcome {
        case drawn(DiagramImage)
        case failed(String)
    }

    private var done: [String: Outcome] = [:]
    private var running: [String: Task<Outcome, Never>] = [:]
    private var queue: Task<Void, Never>?
    private var webView: WKWebView?
    private var loader: DiagramPageLoader?
    /// Pictures are drawn at twice the diagram's size.
    private static let scale: CGFloat = 2

    static func key(_ source: String, _ style: DiagramStyle) -> String {
        "\(source.trimmingCharacters(in: .whitespacesAndNewlines))\u{1}\(style.hashValue)"
    }

    /// A diagram already drawn (or that failed), without drawing it.
    func cached(_ source: String, style: DiagramStyle) -> Outcome? { done[Self.key(source, style)] }

    /// The diagram drawn in `style`, drawing it if it hasn't been.
    func render(_ source: String, style: DiagramStyle) async -> Outcome {
        let key = Self.key(source, style)
        if let outcome = done[key] { return outcome }
        if let task = running[key] { return await task.value }
        let previous = queue
        let task = Task<Outcome, Never> { @MainActor in
            await previous?.value
            let outcome = await self.draw(source, style: style)
            return outcome
        }
        running[key] = task
        queue = Task { _ = await task.value }
        let outcome = await task.value
        running[key] = nil
        if done.count > 200 { done.removeAll() }
        // A page that couldn't load Mermaid is tried again next time.
        if case .failed(let reason) = outcome, reason == Self.unavailable { return outcome }
        done[key] = outcome
        return outcome
    }

    /// Draws every diagram an export needs before it lays its pages out.
    func prepare(_ requests: [(source: String, style: DiagramStyle)]) async {
        for request in requests { _ = await render(request.source, style: request.style) }
    }

    static let unavailable = "Couldn't load the diagram renderer."

    private func draw(_ source: String, style: DiagramStyle) async -> Outcome {
        let code = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { return .failed("The diagram is empty.") }
        guard let webView = await page() else { return .failed(Self.unavailable) }
        let result: Any?
        do {
            result = try await webView.callAsyncJavaScript(Self.script, arguments: ["code": code, "config": style.configuration,
                                                                                    "scale": Double(Self.scale)],
                                                           in: nil, contentWorld: .page)
        } catch {
            let message = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            return .failed(Self.tidy(message))
        }
        guard let object = result as? [String: Any] else { return .failed("The diagram couldn't be drawn.") }
        let width = (object["width"] as? Double) ?? 0, height = (object["height"] as? Double) ?? 0
        guard width > 0, height > 0 else { return .failed("The diagram couldn't be drawn.") }
        var png: Data?
        if let url = object["png"] as? String, let comma = url.firstIndex(of: ",") {
            png = Data(base64Encoded: String(url[url.index(after: comma)...]))
        } else if object["tainted"] as? Bool == true {
            png = await snapshot(webView, width: width, height: height)
        }
        guard let png, let image = DocImageData.cgImage(png) else { return .failed("The diagram couldn't be drawn.") }
        return .drawn(DiagramImage(image: image, png: png, size: CGSize(width: width, height: height)))
    }

    /// The SVG shown alone in the page, captured by WebKit (when a diagram's labels are HTML, which a canvas
    /// won't export).
    private func snapshot(_ webView: WKWebView, width: Double, height: Double) async -> Data? {
        webView.frame = CGRect(x: 0, y: 0, width: width, height: height)
        _ = try? await webView.evaluateJavaScript("document.body.classList.add('snap'); 0")
        let configuration = WKSnapshotConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: width, height: height)
        configuration.snapshotWidth = NSNumber(value: width * Double(Self.scale))
        defer { _ = webView.evaluateJavaScript("document.body.classList.remove('snap'); document.getElementById('out').innerHTML = ''", completionHandler: nil) }
        #if os(macOS)
        guard let image = try? await webView.takeSnapshot(configuration: configuration),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return DocImageData.png(cg)
        #else
        guard let image = try? await webView.takeSnapshot(configuration: configuration), let cg = image.cgImage else { return nil }
        return DocImageData.png(cg)
        #endif
    }

    /// The web view with Mermaid loaded, made the first time.
    private func page() async -> WKWebView? {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 1200, height: 900), configuration: configuration)
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        #endif
        let loader = DiagramPageLoader()
        view.navigationDelegate = loader
        do {
            try await loader.load(Self.html, in: view)
            let ready = try await view.callAsyncJavaScript("""
            for (let n = 0; n < 150; n++) { if (window.mermaid) return true; await new Promise(r => setTimeout(r, 100)); }
            return false;
            """, arguments: [:], in: nil, contentWorld: .page) as? Bool
            guard ready == true else { return nil }
        } catch {
            return nil
        }
        self.loader = loader
        webView = view
        return view
    }

    private static func tidy(_ message: String) -> String {
        var text = message.replacingOccurrences(of: "Error: ", with: "")
        if let range = text.range(of: "\n") { text = String(text[..<range.lowerBound]) }
        return text.count > 160 ? String(text.prefix(160)) + "…" : text
    }

    private static let html = """
    <!DOCTYPE html><html><head><meta charset="utf-8">
    <script src="https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js"></script>
    <style>html, body { margin: 0; background: transparent; } #out { position: absolute; left: 0; top: 0; }
    body:not(.snap) #out { visibility: hidden; }</style>
    </head><body><div id="out"></div></body></html>
    """

    /// Lays the diagram out with Mermaid and draws its SVG into a canvas at `scale`; reports the size, and
    /// `tainted` when the canvas can't be read (labels written as HTML).
    private static let script = """
    mermaid.initialize(JSON.parse(config));
    const id = 'd' + Math.floor(Math.random() * 1e9);
    let svg;
    try {
        ({ svg } = await mermaid.render(id, code));
    } finally {
        // What Mermaid leaves in the page after an error.
        for (const leftover of [id, 'd' + id, 'i' + id]) { const n = document.getElementById(leftover); if (n) n.remove(); }
    }
    const out = document.getElementById('out');
    out.innerHTML = svg;
    const el = out.querySelector('svg');
    let w = 0, h = 0;
    const box = el.viewBox && el.viewBox.baseVal;
    if (box && box.width > 0 && box.height > 0) { w = box.width; h = box.height; }
    else { const r = el.getBoundingClientRect(); w = r.width; h = r.height; }
    w = Math.ceil(w); h = Math.ceil(h);
    el.setAttribute('width', w); el.setAttribute('height', h);
    el.style.maxWidth = 'none';
    const text = new XMLSerializer().serializeToString(el);
    if (text.includes('<foreignObject')) { return { width: w, height: h, tainted: true }; }
    out.innerHTML = '';
    const image = new Image();
    image.width = w * scale; image.height = h * scale;
    await new Promise((resolve, reject) => {
        image.onload = resolve;
        image.onerror = () => reject(new Error('The diagram couldn\\'t be drawn.'));
        image.src = 'data:image/svg+xml;base64,' + btoa(unescape(encodeURIComponent(text)));
    });
    try { await image.decode(); } catch (e) {}
    const canvas = document.createElement('canvas');
    canvas.width = w * scale; canvas.height = h * scale;
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0, w * scale, h * scale);
    try {
        return { width: w, height: h, png: canvas.toDataURL('image/png') };
    } catch (e) {
        out.innerHTML = text;
        return { width: w, height: h, tainted: true };
    }
    """
}

/// Loads the diagram page and waits for it.
@MainActor
private final class DiagramPageLoader: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(_ html: String, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: URL(string: "https://linda.invalid/"))
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15))
                self?.finish(.failure(URLError(.timedOut)))
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}

/// PNG and CGImage conversions for drawn blocks and loaded images.
nonisolated enum DocImageData {
    static func png(_ image: CGImage) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    static func cgImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// An image file as a PNG no larger than `maxPixels` on its longer side (Word and PowerPoint can't read
    /// WebP or HEIC), and its size in pixels.
    static func normalized(_ data: Data, maxPixels: Int = 2400) -> (png: Data, size: CGSize)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) ?? CGImageSourceCreateImageAtIndex(source, 0, nil),
              let png = png(image) else { return nil }
        return (png, CGSize(width: image.width, height: image.height))
    }
}

// MARK: - View

/// A ```mermaid block on a page or a slide: the drawn diagram fitted to the width (never larger than drawn), a
/// quiet card while it's drawn, and a short note when Mermaid can't read it. A diagram being edited keeps its
/// last picture until the new one is ready.
struct DocDiagramView: View {
    let source: String
    let style: DiagramStyle
    /// The tallest it may be; nil for no limit.
    var maxHeight: CGFloat?
    /// The size of the note's text.
    var textSize: CGFloat = 13
    var placeholderHeight: CGFloat = 140
    /// How much larger than drawn it may be shown (a slide's diagram fills more of the slide).
    var upscale: CGFloat = 1
    @State private var shown: DiagramImage?
    @State private var failure: String?

    var body: some View {
        let cached = DiagramRenderer.shared.cached(source, style: style)
        Group {
            if case .drawn(let image)? = cached {
                picture(image)
            } else if case .failed(let reason)? = cached, shown == nil || failure != nil {
                note(reason)
            } else if let shown {
                picture(shown)
            } else if let failure {
                note(failure)
            } else {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(style.surface.color.opacity(0.6))
                    .frame(height: placeholderHeight)
                    .overlay {
                        Label("Diagram", systemImage: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: textSize)).foregroundStyle(style.muted.color)
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: DiagramRenderer.key(source, style)) {
            if case .drawn(let image)? = DiagramRenderer.shared.cached(source, style: style) {
                shown = image
                failure = nil
                return
            }
            // While it's typed or streamed, wait for the text to settle.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            switch await DiagramRenderer.shared.render(source, style: style) {
            case .drawn(let image):
                shown = image
                failure = nil
            case .failed(let reason):
                failure = reason
            }
        }
    }

    private func picture(_ image: DiagramImage) -> some View {
        Image(decorative: image.image, scale: 2)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: image.size.width * upscale, maxHeight: min(maxHeight ?? .infinity, image.size.height * upscale))
            .accessibilityLabel("Diagram")
    }

    private func note(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("This diagram couldn't be drawn", systemImage: "exclamationmark.triangle")
                .font(.system(size: textSize, weight: .medium))
            Text(reason).font(.system(size: textSize * 0.88)).lineLimit(3)
        }
        .foregroundStyle(style.muted.color)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.surface.color.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
