import SwiftUI
import UniformTypeIdentifiers

/// The slide deck in the panel, read-only (an older version, or one still being written): an older Markdown deck
/// as the HTML deck it becomes.
struct DocumentSlides: View {
    let markdown: String
    let streaming: Bool

    var body: some View {
        if HTMLDeckParser.isHTMLDeck(markdown) || streaming {
            HTMLDeckReader(source: HTMLDeckParser.isHTMLDeck(markdown) ? markdown : MarkdownDeckConversion.shared.quick(markdown),
                           streaming: streaming)
        } else if let html = MarkdownDeckConversion.shared.html(for: markdown) {
            HTMLDeckReader(source: html, streaming: false)
        } else {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Presents a deck full screen, from its first slide or another.
struct SlidesPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let markdown: String
    var start = 0

    func body(content: Content) -> some View {
        let source = HTMLDeckParser.isHTMLDeck(markdown) ? markdown : MarkdownDeckConversion.shared.quick(markdown)
        content.htmlDeckPresentation(isPresented: $isPresented, source: source, start: start)
    }
}

/// What Export offers for each kind.
enum DocumentExportFormat: Hashable {
    case markdown, pdf, word, powerPoint, webPage

    static func formats(for kind: DocumentKind) -> [DocumentExportFormat] {
        kind == .slides ? [.pdf, .powerPoint, .webPage, .markdown] : [.pdf, .word, .markdown]
    }

    var menuTitle: String {
        switch self {
        case .markdown: "Markdown (.md)"
        case .pdf: "PDF"
        case .word: "Word (.docx)"
        case .powerPoint: "PowerPoint (.pptx)"
        case .webPage: "Web Page (.html)"
        }
    }

    /// `api` loads images on the server (generated images, uploads) with the signed-in session.
    @MainActor func export(title: String, kind: DocumentKind, markdown: String, api: APIClient? = nil) async throws -> ExportedFile {
        // An older Markdown deck exports as the HTML deck it becomes (its Markdown still exports as Markdown).
        if kind == .slides, !HTMLDeckParser.isHTMLDeck(markdown), self != .markdown {
            let html = await MarkdownDeckConversion.shared.convert(markdown)
            return try await export(title: title, kind: kind, markdown: html, api: api)
        }
        let html = kind == .slides && HTMLDeckParser.isHTMLDeck(markdown)
        switch self {
        case .markdown where html:
            return ExportedFile(data: Data(markdown.utf8), type: .html, name: DocumentExport.fileName(title, ext: "html"))
        case .pdf where html:
            return ExportedFile(data: await HTMLDeckExport.pdf(source: markdown), type: .pdf, name: DocumentExport.fileName(title, ext: "pdf"))
        case .powerPoint:
            return ExportedFile(data: await HTMLDeckExport.pptx(source: markdown, title: title),
                                type: UTType(filenameExtension: "pptx") ?? .data, name: DocumentExport.fileName(title, ext: "pptx"))
        case .webPage:
            // One page that opens in any browser.
            return ExportedFile(data: Data(HTMLDeckStandalone.page(source: markdown, title: title).utf8), type: .html,
                                name: DocumentExport.fileName(title, ext: "html"))
        case .markdown:
            return ExportedFile(data: Data(markdown.utf8), type: UTType(filenameExtension: "md") ?? .plainText,
                                name: DocumentExport.fileName(title, ext: "md"))
        case .word:
            let assets = await DocumentAssets.prepare(title: title, markdown: markdown, api: api)
            return ExportedFile(data: DocumentExport.docx(title: title, markdown: markdown, assets: assets),
                                type: UTType(filenameExtension: "docx") ?? .data, name: DocumentExport.fileName(title, ext: "docx"))
        case .pdf:
            let data = try await DocumentExport.pdf(title: title, markdown: markdown, api: api)
            return ExportedFile(data: data, type: .pdf, name: DocumentExport.fileName(title, ext: "pdf"))
        }
    }
}
