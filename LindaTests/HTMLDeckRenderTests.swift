#if os(macOS)
import AppKit
import WebKit
import Foundation
import Testing
@testable import Linda

/// WebKit round trips for HTML decks: a slide drawn, measured and written as a PowerPoint file whose text boxes say
/// the slide's words where the slide has them. With `TEST_RUNNER_LINDA_HTML_DECK_RENDERS=1` the example decks are
/// also drawn to PNGs and exported to PDF, PowerPoint and standalone HTML in the test host's temporary folder
/// (`html-decks`), to look at.
@MainActor struct HTMLDeckRenderTests {
    /// A photo-like stand-in for the examples' web image, so the tests don't need the network.
    static func placeholderJPEG() -> Data {
        let width = 1600, height = 1000
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let colors = [CGColor(red: 0.95, green: 0.78, blue: 0.62, alpha: 1), CGColor(red: 0.35, green: 0.55, blue: 0.7, alpha: 1),
                      CGColor(red: 0.12, green: 0.25, blue: 0.35, alpha: 1)] as CFArray
        let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: .zero, options: [])
        context.setFillColor(CGColor(red: 0.93, green: 0.86, blue: 0.72, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: 260))
        let image = context.makeImage()!
        let rep = NSBitmapImageRep(cgImage: image)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])!
    }

    static func usePlaceholderImages() {
        for (_, source) in HTMLDeckExamples.all {
            for match in source.matches(of: /src="(https:[^"]+)"/) {
                HTMLDeckImages.shared.store(placeholderJPEG(), for: HTMLEntities.decode(String(match.1)))
            }
        }
    }

    @Test func slideBecomesNativeTextBoxesAtTheirPlaces() async throws {
        let source = """
        <section class="slide pad stack">
          <h1 style="font-size: 80px;">Hello <em>there</em></h1>
          <p class="lead">A second line of text</p>
          <div class="card" style="width: 400px;">Card text</div>
        </section>
        """
        let renderer = HTMLDeckRenderer()
        let deck = HTMLDeckParser.parse(source)
        let (slides, _) = await HTMLDeckExport.measure(deck, library: ThemeLibrary(), renderer: renderer)
        let measurement = try #require(slides.first?.measurement)
        let texts = measurement.items.filter { $0.type == "text" }
        let heading = try #require(texts.first { $0.text?.paragraphs.first?.runs.map(\.text).joined() == "Hello there" })
        // The slide's padding is --pad (76px).
        #expect(abs(heading.rect.x - 76) < 1.5)
        #expect(abs(heading.rect.y - 76) < 1.5)
        #expect(heading.text?.paragraphs.first?.runs.last?.italic == true)
        #expect(measurement.items.contains { $0.type == "shape" && $0.shape?.radius ?? 0 > 10 })

        let data = HTMLDeckPPTX.write(title: "Test", slides: slides, images: [:])
        let files = HTMLDeckZip.entries(data)
        let xml = try #require(files["ppt/slides/slide1.xml"].map { String(decoding: $0, as: UTF8.self) })
        #expect(xml.contains("<a:t>Hello </a:t>"))
        #expect(xml.contains("<a:t>there</a:t>"))
        #expect(xml.contains("<a:t>Card text</a:t>"))
        // The heading's box at 76px from the left and top: 723900 EMU, within 2px.
        let offsets = xml.matches(of: /<a:off x="(\d+)" y="(\d+)"\/>/).map { (Int($0.1) ?? 0, Int($0.2) ?? 0) }
        #expect(offsets.contains { abs($0.0 - 723_900) < 2 * 9525 && abs($0.1 - 723_900) < 2 * 9525 })
        #expect(files["[Content_Types].xml"] != nil)
        #expect(files["ppt/presentation.xml"] != nil)
    }

    @Test func typingOnASlideEditsItsText() async throws {
        let source = """
        <section class="slide pad stack"><h1 style="font-size: 80px;">Hello <em>there</em></h1><p>Second &amp; last</p></section>
        """
        let session = HTMLDeckEditSession(source: source)
        let view = HTMLDeckLiveSlide(session: session, slide: 0, point: .zero, dark: false, width: 1280)
        let coordinator = view.makeCoordinator()
        let config = HTMLDeckWeb.configuration()
        config.userContentController.add(WeakMessageHandler(coordinator), contentWorld: HTMLDeckWeb.world, name: "lindaEdit")
        let web = HTMLDeckWeb.makeWebView(config)
        HTMLDeckOffscreen.host(web)
        defer { HTMLDeckOffscreen.release(web) }
        web.navigationDelegate = coordinator.navigator
        let page = HTMLDeckPage.make(session.deck, theme: HTMLDeckTheme.resolve(session.deck, dark: false, library: ThemeLibrary()),
                                     show: 0, editable: true)
        await coordinator.navigator.load(page.html, in: web)
        web.window?.makeFirstResponder(web)
        // A click on the heading's first word, then typing at its start.
        let lid = await HTMLDeckWeb.run(HTMLDeckEditScript.begin, in: web,
                                        arguments: ["x": 90, "y": 120, "tools": HTMLDeckEditScript.tools]) as? String
        #expect(lid == "s0-0")
        await HTMLDeckWeb.run("""
            const s = getSelection(); const n = document.querySelector('[data-lid="s0-0"]').firstChild;
            s.removeAllRanges(); const r = document.createRange(); r.setStart(n, 0); r.collapse(true); s.addRange(r);
            document.execCommand('insertText', false, 'Oh, ');
            return 1
            """, in: web)
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.fieldOpen)
        #expect(session.source.contains("<h1 style=\"font-size: 80px;\">Oh, Hello <em>there</em></h1>"))
        await HTMLDeckWeb.run("document.activeElement.blur(); return 1", in: web)
        try await Task.sleep(for: .milliseconds(200))
        #expect(!session.fieldOpen)
        #expect(session.source.contains("<p>Second &amp; last</p>"))
        session.undo()
        #expect(session.source == source)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_HTML_DECK_RENDERS"] != nil))
    func renderExamples() async throws {
        if ProcessInfo.processInfo.environment["LINDA_HTML_DECK_OFFLINE"] != nil { Self.usePlaceholderImages() }
        let folder = FileManager.default.temporaryDirectory.appending(path: "html-decks")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let renderer = HTMLDeckRenderer()
        func save(_ data: Data, _ file: String) throws {
            try data.write(to: folder.appending(path: file))
            Attachment.record(data, named: file)
        }
        HTMLDeckImages.shared.store(Self.placeholderJPEG(), for: "https://example.com/gradient.png")
        // The Markdown gallery converted, to compare with how the Markdown renderer draws it.
        let converted = [("converted-gallery", HTMLDeckConvert.html(fromMarkdown: SlideRenderTests.gallery, library: ThemeLibrary()))]
        for (name, source) in HTMLDeckExamples.all + converted {
            let deck = HTMLDeckParser.parse(source)
            for dark in [false] {
                let page = HTMLDeckPage.make(deck, theme: HTMLDeckTheme.resolve(deck, dark: dark, library: ThemeLibrary()), show: 0)
                for slide in deck.slides {
                    let image = try #require(await renderer.image(page, slide: slide.id, pixelWidth: 1280))
                    try save(try #require(image.pngData), "\(name)-\(slide.id + 1)-html.png")
                }
            }
            let pdf = await HTMLDeckExport.pdf(source: source, library: ThemeLibrary(), renderer: renderer)
            try save(pdf, "\(name).pdf")
            let (measured, images) = await HTMLDeckExport.measure(deck, library: ThemeLibrary(), renderer: renderer)
            try save(HTMLDeckPPTX.write(title: deck.title ?? name, slides: measured, images: images), "\(name).pptx")
            // One file per slide too, since Quick Look pictures only a file's first slide.
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try save(encoder.encode(measured.map(\.measurement)), "\(name)-measure.json")
            for (index, slide) in measured.enumerated() {
                try save(HTMLDeckPPTX.write(title: name, slides: [slide], images: images), "\(name)-\(index + 1)-slide.pptx")
            }
            let standalone = HTMLDeckStandalone.page(source: source, title: deck.title ?? name, library: ThemeLibrary())
            try save(Data(standalone.utf8), "\(name).html")
            // The standalone page as a browser shows it: a plain web view with scripts on, at a laptop's window size.
            let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1440, height: 900))
            HTMLDeckOffscreen.host(web)
            let loader = PlainLoader()
            web.navigationDelegate = loader
            await loader.load(standalone, in: web)
            try await Task.sleep(for: .milliseconds(1500))
            let shot = try await web.takeSnapshot(configuration: nil)
            if let cg = shot.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = cg.pngData {
                try save(png, "\(name)-standalone.png")
            }
            HTMLDeckOffscreen.release(web)
        }
    }
}
/// Loads a page into a plain web view and waits for it.
@MainActor final class PlainLoader: NSObject, WKNavigationDelegate {
    var continuation: CheckedContinuation<Void, Never>?

    func load(_ html: String, in web: WKWebView) async {
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            web.loadHTMLString(html, baseURL: nil)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { continuation?.resume(); continuation = nil }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { continuation?.resume(); continuation = nil }
}
#endif
