import Foundation
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

extension DocumentExport {
    enum PDFError: LocalizedError {
        case loadFailed(String)
        case renderFailed

        var errorDescription: String? {
            switch self {
            case .loadFailed(let reason): return "The document couldn't be laid out for PDF: \(reason)"
            case .renderFailed: return "The PDF couldn't be made."
            }
        }
    }

    /// US Letter, in points.
    static let pageSize = CGSize(width: 612, height: 792)
    /// Three quarters of an inch, in points.
    static let pageMargin: CGFloat = 54

    /// The document as a PDF on US Letter pages, laid out by WebKit from the exported web page,
    /// so it reads like the page printed.
    /// Its charts, diagrams and images are drawn and loaded first (DocumentAssets), through `api` for the server's files.
    @MainActor static func pdf(title: String, markdown: String, library: ThemeLibrary = ThemeLibrary.current, api: APIClient? = nil) async throws -> Data {
        let assets = await DocumentAssets.prepare(title: title, markdown: markdown, library: library, api: api)
        let page = html(title: title, markdown: markdown, library: library, assets: assets)
        let background = prepared(title: title, markdown: markdown, library: library).0.palette.background
        let data = try await layOut(page, title: title, background: background)
        // The page's color reaches the paper's edges, not just the text's box.
        return background.hex == "FFFFFF" ? data : paintingBackground(data, color: background)
    }

    /// Every page of a PDF drawn over a solid color.
    static func paintingBackground(_ pdf: Data, color: SlideColor) -> Data {
        guard let provider = CGDataProvider(data: pdf as CFData), let document = CGPDFDocument(provider) else { return pdf }
        let out = NSMutableData()
        guard let consumer = CGDataConsumer(data: out as CFMutableData) else { return pdf }
        var box = CGRect(origin: .zero, size: pageSize)
        guard let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return pdf }
        let fill = CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1)
        for n in 0..<document.numberOfPages {
            guard let page = document.page(at: n + 1) else { continue }
            var media = page.getBoxRect(.mediaBox)
            context.beginPage(mediaBox: &media)
            context.setFillColor(fill)
            context.fill(media)
            context.drawPDFPage(page)
            context.endPage()
        }
        context.closePDF()
        return out as Data
    }

    @MainActor private static func layOut(_ page: String, title: String, background: SlideColor) async throws -> Data {
        let printable = CGRect(origin: .zero, size: pageSize).insetBy(dx: pageMargin, dy: pageMargin)
        let webView = WKWebView(frame: CGRect(origin: .zero, size: CGSize(width: printable.width, height: printable.height)))
        // Below the page's end the web view shows this rather than white, which would show on a colored page.
        #if os(macOS)
        webView.underPageBackgroundColor = NSColor(srgbRed: background.red, green: background.green, blue: background.blue, alpha: 1)
        #else
        webView.underPageBackgroundColor = UIColor(red: background.red, green: background.green, blue: background.blue, alpha: 1)
        #endif
        let loader = PageLoader()
        webView.navigationDelegate = loader
        try await loader.load(page, in: webView)
        #if os(macOS)
        return try await printToPDF(webView, title: title)
        #else
        return renderPages(webView)
        #endif
    }

    #if os(macOS)
    /// Prints the web view to a PDF file through AppKit's print system, which paginates it,
    /// from an offscreen window since WebKit only prints from a view in one.
    @MainActor private static func printToPDF(_ webView: WKWebView, title: String) async throws -> Data {
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: webView.frame.width, height: webView.frame.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        defer {
            window.contentView = nil
            window.close()
        }

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("linda-export-\(UUID().uuidString)")
            .appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        let info = NSPrintInfo()
        info.paperSize = NSSize(width: pageSize.width, height: pageSize.height)
        info.orientation = .portrait
        info.topMargin = pageMargin
        info.bottomMargin = pageMargin
        info.leftMargin = pageMargin
        info.rightMargin = pageMargin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url

        let operation = webView.printOperation(with: info)
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        operation.jobTitle = fileName(title, ext: "")
        operation.view?.frame = webView.bounds

        let finished = PrintCompletion()
        let succeeded = await withCheckedContinuation { continuation in
            finished.continuation = continuation
            operation.runModal(for: window, delegate: finished,
                               didRun: #selector(PrintCompletion.printOperationDidRun(_:success:contextInfo:)),
                               contextInfo: nil)
        }
        guard succeeded, let data = try? Data(contentsOf: url), !data.isEmpty else { throw PDFError.renderFailed }
        return data
    }
    #else
    /// Draws the web view's print layout into PDF pages.
    @MainActor private static func renderPages(_ webView: WKWebView) -> Data {
        let paper = CGRect(origin: .zero, size: pageSize)
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(webView.viewPrintFormatter(), startingAtPageAt: 0)
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper.insetBy(dx: pageMargin, dy: pageMargin)), forKey: "printableRect")
        let pages = renderer.numberOfPages
        return UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: max(pages, 1)))
            for page in 0..<max(pages, 1) {
                context.beginPage()
                renderer.drawPage(at: page, in: context.pdfContextBounds)
            }
        }
    }
    #endif
}

/// Loads a page into a web view and waits until it, and its images, have finished loading.
@MainActor
private final class PageLoader: NSObject, WKNavigationDelegate {
    private var continuation: CheckedContinuation<Void, Error>?

    func load(_ html: String, in webView: WKWebView) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.continuation = continuation
            webView.loadHTMLString(html, baseURL: nil)
            // A page whose images never arrive still gets exported.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(20))
                self?.finish(.success(()))
            }
        }
    }

    private func finish(_ result: Result<Void, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        continuation.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(DocumentExport.PDFError.loadFailed(error.localizedDescription)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(DocumentExport.PDFError.loadFailed(error.localizedDescription)))
    }

    /// Links in the exported page don't navigate away from it.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        decisionHandler(navigationAction.navigationType == .other ? .allow : .cancel)
    }
}

#if os(macOS)
/// Receives AppKit's callback when a print operation ends.
@MainActor
private final class PrintCompletion: NSObject {
    var continuation: CheckedContinuation<Bool, Never>?

    @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        continuation?.resume(returning: success)
        continuation = nil
    }
}
#endif
