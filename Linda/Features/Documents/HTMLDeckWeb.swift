import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// WebKit for HTML decks. Every web view that shows a deck is sandboxed: the page's own JavaScript is off
// (`allowsContentJavaScript`), a content security policy allows no network, scripts, frames or forms, nothing
// navigates, and images come only through the `linda-image:` scheme, which Linda answers itself (from the web,
// or from the Open WebUI server with the session). Linda's own scripts (editing, measuring for PowerPoint) run in
// a separate content world the page can't reach.

// MARK: - Images

/// The deck images Linda has fetched, by the address the model wrote.
@MainActor final class HTMLDeckImages {
    static let shared = HTMLDeckImages()
    /// The signed-in server, for images on it (fetched with the session) and paths relative to it.
    var api: APIClient?
    private var cache: [String: Data] = [:]
    private var loading: [String: Task<Data?, Never>] = [:]

    func cached(_ source: String) -> Data? { cache[source] }

    /// The image's bytes, fetched once; nil when it can't be loaded or isn't an image.
    func data(for source: String) async -> Data? {
        if let data = cache[source] { return data }
        if let task = loading[source] { return await task.value }
        let api = self.api
        let task = Task<Data?, Never> {
            let data: Data?
            if let api {
                data = try? await api.markdownImage(source)
            } else if let url = URL(string: source), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                var request = URLRequest(url: url)
                request.timeoutInterval = 15
                data = try? await URLSession.shared.data(for: request).0
            } else {
                data = nil
            }
            guard let data, let image = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(image) > 0 else { return nil }
            return data
        }
        loading[source] = task
        let data = await task.value
        loading[source] = nil
        if let data { cache[source] = data }
        return data
    }

    /// Puts an image in the cache (tests, and images Linda already has).
    func store(_ data: Data, for source: String) { cache[source] = data }

    static func mimeType(_ data: Data) -> String {
        let bytes = [UInt8](data.prefix(12))
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if bytes.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if bytes.starts(with: Array("GIF8".utf8)) { return "image/gif" }
        if bytes.count >= 12, bytes[8...11].elementsEqual(Array("WEBP".utf8)) { return "image/webp" }
        if bytes.count >= 12, bytes[4...7].elementsEqual(Array("ftyp".utf8)) { return "image/heic" }
        return "application/octet-stream"
    }
}

/// Answers `linda-image:` requests from the images Linda fetches; counts what each web view is still waiting for.
@MainActor final class HTMLDeckImageScheme: NSObject, WKURLSchemeHandler {
    static let shared = HTMLDeckImageScheme()
    private var tasks: [ObjectIdentifier: (view: ObjectIdentifier, task: Task<Void, Never>)] = [:]

    /// How many images a web view is still loading.
    func pending(in webView: WKWebView) -> Int {
        let id = ObjectIdentifier(webView)
        return tasks.values.filter { $0.view == id }.count
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: any WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url, let source = HTMLDeckImageURL.original(url) else {
            urlSchemeTask.didFailWithError(URLError(.badURL))
            return
        }
        let key = ObjectIdentifier(urlSchemeTask)
        let task = Task { @MainActor [weak self] in
            let data = await HTMLDeckImages.shared.data(for: source)
            // Stopped meanwhile: the task mustn't be answered.
            guard let self, self.tasks.removeValue(forKey: key) != nil else { return }
            if let data {
                urlSchemeTask.didReceive(URLResponse(url: url, mimeType: HTMLDeckImages.mimeType(data),
                                                     expectedContentLength: data.count, textEncodingName: nil))
                urlSchemeTask.didReceive(data)
                urlSchemeTask.didFinish()
            } else {
                urlSchemeTask.didFailWithError(URLError(.resourceUnavailable))
            }
        }
        tasks[key] = (ObjectIdentifier(webView), task)
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: any WKURLSchemeTask) {
        tasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask))?.task.cancel()
    }
}

// MARK: - Web views

@MainActor enum HTMLDeckWeb {
    /// Linda's own scripts' world, apart from the page's.
    static let world = WKContentWorld.world(name: "linda-deck")

    /// A sandboxed configuration: no page JavaScript, no storage that outlives it, images through Linda.
    static func configuration() -> WKWebViewConfiguration {
        let config = WKWebViewConfiguration()
        config.setURLSchemeHandler(HTMLDeckImageScheme.shared, forURLScheme: HTMLDeckImageURL.scheme)
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        config.websiteDataStore = .nonPersistent()
        config.suppressesIncrementalRendering = false
        #if os(iOS)
        config.dataDetectorTypes = []
        config.allowsInlineMediaPlayback = false
        #endif
        return config
    }

    static func makeWebView(_ config: WKWebViewConfiguration? = nil, size: CGSize = CGSize(width: HTMLDeck.width, height: HTMLDeck.height)) -> WKWebView {
        let config = config ?? configuration()
        let view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: config)
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = false
        view.allowsBackForwardNavigationGestures = false
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.scrollView.bounces = false
        #endif
        view.allowsLinkPreview = false
        return view
    }

    /// Runs `script` in Linda's world (it may `await` and `return`), whatever the page allows.
    @discardableResult
    static func run(_ script: String, in webView: WKWebView, arguments: [String: Any] = [:]) async -> Any? {
        try? await webView.callAsyncJavaScript(script, arguments: arguments, contentWorld: world)
    }

    /// Shows only slide `index` (nil shows them all).
    static func show(_ index: Int?, in webView: WKWebView) async {
        let css = index.map { ".slide:not([data-slide=\"\($0)\"]) { display: none !important; }" } ?? ""
        await run("document.getElementById('linda-show').textContent = css; return 1", in: webView, arguments: ["css": css])
    }

    /// Waits for the page's images (through Linda's scheme and on the page) and fonts, at most `timeout`.
    static func settle(_ webView: WKWebView, timeout: Duration = .seconds(6)) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            let pending = HTMLDeckImageScheme.shared.pending(in: webView)
            let ready = await run("""
                const images = Array.from(document.images).filter(i => i.offsetParent !== null || i.closest('.slide'));
                return document.fonts.status === 'loaded' && images.every(i => i.complete) ? 1 : 0
                """, in: webView) as? Int ?? 1
            if pending == 0 && ready == 1 { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}

/// Lets a deck's page load once and nothing else: no links, no other navigation; reports when it's loaded.
@MainActor final class HTMLDeckNavigator: NSObject, WKNavigationDelegate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// Called after each load finishes.
    var onLoad: (() -> Void)?

    func load(_ html: String, in webView: WKWebView) async {
        await withCheckedContinuation { continuation in
            waiting.append(continuation)
            webView.loadHTMLString(html, baseURL: URL(string: "about:blank"))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.navigationType == .other, let url = navigationAction.request.url,
              url.absoluteString == "about:blank" || url.scheme == "about" else { return .cancel }
        return navigationAction.targetFrame?.isMainFrame == true ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish() }

    private func finish() {
        let resumed = waiting
        waiting = []
        resumed.forEach { $0.resume() }
        onLoad?()
    }
}

// MARK: - Offscreen

/// Keeps a web view in a window nobody sees, since WebKit draws (and snapshots and prints) only views in one.
@MainActor enum HTMLDeckOffscreen {
    #if os(macOS)
    private static var windows: [ObjectIdentifier: NSWindow] = [:]

    static func host(_ view: WKWebView) {
        let window = NSWindow(contentRect: NSRect(x: -30_000, y: -30_000, width: view.frame.width, height: view.frame.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        window.alphaValue = 0
        windows[ObjectIdentifier(view)] = window
    }

    static func release(_ view: WKWebView) {
        guard let window = windows.removeValue(forKey: ObjectIdentifier(view)) else { return }
        window.contentView = nil
        window.close()
    }
    #else
    static func host(_ view: WKWebView) {
        // Behind everything in the app's window, so it's drawn but never seen.
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first
        view.isUserInteractionEnabled = false
        view.frame.origin = CGPoint(x: 0, y: 0)
        view.layer.zPosition = -1000
        window?.insertSubview(view, at: 0)
    }

    static func release(_ view: WKWebView) { view.removeFromSuperview() }
    #endif
}

// MARK: - Renderer

/// Draws an HTML deck's slides offscreen: pictures of slides for the panel's cards, the presentation's thumbnails
/// and the Library, a PDF page per slide, and the PowerPoint export's measurements. One web view, one job at a time;
/// pictures are cached by what they show.
@MainActor final class HTMLDeckRenderer {
    static let shared = HTMLDeckRenderer()

    let webView: WKWebView
    private let navigator = HTMLDeckNavigator()
    private var loaded: String?
    private var last: Task<Void, Never>?
    private let cache = NSCache<NSString, CGImageBox>()

    final class CGImageBox {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    init() {
        webView = HTMLDeckWeb.makeWebView()
        webView.navigationDelegate = navigator
        HTMLDeckOffscreen.host(webView)
        cache.countLimit = 300
    }

    /// Runs `work` after every job before it.
    func serially<T>(_ work: @escaping @MainActor () async -> T) async -> T {
        let previous = last
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        last = Task { _ = await task.value }
        return await task.value
    }

    /// Loads the page unless it's the one loaded, and waits for its images.
    func load(_ html: String) async {
        guard loaded != html else { return }
        loaded = html
        await navigator.load(html, in: webView)
        await HTMLDeckWeb.settle(webView)
    }

    func cachedImage(key: String, pixelWidth: Int) -> CGImage? {
        cache.object(forKey: "\(key)@\(pixelWidth)" as NSString)?.image
    }

    /// A picture of one slide, `pixelWidth` pixels wide; nil when it couldn't be drawn (or the caller gave up).
    func image(_ page: HTMLDeckPage, slide: Int, pixelWidth: Int) async -> CGImage? {
        guard let key = page.slideKeys[safe: slide] else { return nil }
        if let image = cachedImage(key: key, pixelWidth: pixelWidth) { return image }
        return await serially { [self] in
            if let image = cachedImage(key: key, pixelWidth: pixelWidth) { return image }
            guard !Task.isCancelled else { return nil }
            await load(page.html)
            await HTMLDeckWeb.show(slide, in: webView)
            await HTMLDeckWeb.settle(webView, timeout: .seconds(3))
            guard let image = await snapshot(CGRect(x: 0, y: 0, width: HTMLDeck.width, height: HTMLDeck.height), pixelWidth: pixelWidth)
            else { return nil }
            cache.setObject(CGImageBox(image), forKey: "\(key)@\(pixelWidth)" as NSString)
            return image
        }
    }

    /// A picture of `rect` (in the page's CSS pixels), `pixelWidth` pixels wide.
    func snapshot(_ rect: CGRect, pixelWidth: Int) async -> CGImage? {
        let config = WKSnapshotConfiguration()
        config.rect = rect
        config.afterScreenUpdates = true
        #if os(macOS)
        let scale = webView.window?.backingScaleFactor ?? 2
        config.snapshotWidth = NSNumber(value: Double(pixelWidth) / scale)
        guard let image = try? await webView.takeSnapshot(configuration: config) else { return nil }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
        let scale = webView.window?.screen.scale ?? 2
        config.snapshotWidth = NSNumber(value: Double(pixelWidth) / scale)
        guard let image = try? await webView.takeSnapshot(configuration: config) else { return nil }
        return image.cgImage
        #endif
    }

    /// The deck as a PDF, one 1280×720 page per slide, its text and shapes kept as vectors.
    func pdf(_ page: HTMLDeckPage) async -> Data {
        await serially { [self] in
            await load(page.html)
            let out = NSMutableData()
            var box = CGRect(x: 0, y: 0, width: HTMLDeck.width, height: HTMLDeck.height)
            guard let consumer = CGDataConsumer(data: out as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return Data() }
            for index in 0..<page.slideCount {
                await HTMLDeckWeb.show(index, in: webView)
                await HTMLDeckWeb.settle(webView, timeout: .seconds(3))
                let config = WKPDFConfiguration()
                config.rect = box
                context.beginPDFPage(nil)
                if let data = try? await webView.pdf(configuration: config),
                   let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
                   let pdfPage = document.page(at: 1) {
                    // Fitted to the page in case WebKit's page isn't exactly the slide's size.
                    let media = pdfPage.getBoxRect(.mediaBox)
                    context.saveGState()
                    if media.width > 0, media.height > 0 {
                        context.scaleBy(x: box.width / media.width, y: box.height / media.height)
                        context.translateBy(x: -media.minX, y: -media.minY)
                    }
                    context.drawPDFPage(pdfPage)
                    context.restoreGState()
                }
                context.endPDFPage()
            }
            context.closePDF()
            await HTMLDeckWeb.show(nil, in: webView)
            loaded = nil
            return out as Data
        }
    }
}

extension CGImage {
    /// The picture in sRGB, as the slides' CSS colors are (a snapshot comes in the display's color space).
    var sRGB: CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        if colorSpace?.name == space.name { return self }
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// PNG bytes.
    var pngData: Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, sRGB ?? self, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
