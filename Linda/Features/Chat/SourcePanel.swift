import SwiftUI
import PDFKit
import WebKit

/// The right-hand source viewer (a sheet on iPhone): cited PDFs open at the cited passage,
/// text files show the passage highlighted, web pages load inline, anything else shows the retrieved text.
struct SourcePanel: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.openURL) private var openURL
    let selection: SourceSelection

    enum Content {
        case loading
        case pdf(PDFDocument)
        case text(String)
        case image(Data, svg: Bool)
        case markdown(String)
        case passagesOnly
        case failed(String)
    }

    @State private var content: Content = .loading
    @State private var localFile: URL?
    /// For Markdown: the file as written rather than drawn.
    @State private var showingSource = false

    private var citation: Citation { selection.citation }

    @Environment(\.inTitleBar) private var inTitleBar

    var body: some View {
        VStack(spacing: 0) {
            if !inTitleBar {
                header
                Divider()
            }
            Group {
                if let url = citation.url {
                    URLWebView(url: url)
                } else {
                    switch content {
                    case .loading:
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .pdf(let document):
                        PDFKitView(document: document, highlights: selection.passages.map(\.text), page: selection.page)
                    case .text(let text):
                        HighlightedTextView(text: text, highlights: selection.passages.map(\.text))
                    case .image(let data, let svg):
                        ImageFileView(data: data, isSVG: svg)
                    case .markdown(let text):
                        if showingSource {
                            HighlightedTextView(text: text, highlights: selection.passages.map(\.text))
                        } else {
                            MarkdownFileView(text: text)
                        }
                    case .passagesOnly:
                        PassageList(passages: selection.passages)
                    case .failed(let message):
                        VStack(spacing: 0) {
                            Label(message, systemImage: "exclamationmark.triangle")
                                .font(look.labelFont).foregroundStyle(Palette.secondaryText)
                                .padding()
                            PassageList(passages: selection.passages)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.canvas)
        .task { await load() }
        .modifier(PanelToolbar(icon: icon, title: citation.title,
                               subtitle: selection.page.map { "Page \($0)" }, close: { app.openSource = nil }) {
            ToolbarItem {
                if isMarkdown {
                    Picker("View", selection: $showingSource) {
                        Label("Preview", systemImage: "eye").tag(false)
                        Label("Source", systemImage: "chevron.left.forwardslash.chevron.right").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .help(showingSource ? "Show preview" : "Show Markdown source")
                }
            }
            ToolbarItem {
                #if os(macOS)
                if let url = citation.url {
                    Button { openURL(url) } label: { Label("Open in Browser", systemImage: "safari") }
                        .help("Open in browser")
                } else if let localFile {
                    Button { NSWorkspace.shared.open(localFile) } label: { Label("Open in Default App", systemImage: "arrow.up.forward.app") }
                        .help("Open in default app")
                }
                #endif
            }
        })
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .foregroundStyle(Palette.secondaryText)
            VStack(alignment: .leading, spacing: 1) {
                Text(citation.title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                if let page = selection.page {
                    Text("Page \(page)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
            }
            Spacer(minLength: 8)
            if isMarkdown {
                Button { showingSource.toggle() } label: {
                    Image(systemName: showingSource ? "eye" : "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(IconButtonStyle())
                .tip(showingSource ? "Show preview" : "Show Markdown source")
                .accessibilityLabel(showingSource ? "Show preview" : "Show Markdown source")
            }
            if let url = citation.url {
                Button { openURL(url) } label: { Image(systemName: "safari") }
                    .buttonStyle(IconButtonStyle()).tip("Open in browser").accessibilityLabel("Open in browser")
            } else if let localFile {
                #if os(macOS)
                Button { NSWorkspace.shared.open(localFile) } label: { Image(systemName: "arrow.up.forward.app") }
                    .buttonStyle(IconButtonStyle()).tip("Open in default app").accessibilityLabel("Open in default app")
                #else
                ShareLink(item: localFile) { Image(systemName: "square.and.arrow.up") }
                    .buttonStyle(IconButtonStyle()).accessibilityLabel("Share")
                #endif
            }
Button { app.openSource = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle()).tip("Close").accessibilityLabel("Close")
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var isMarkdown: Bool {
        if case .markdown = content { return true }
        return false
    }

    private var icon: String {
        if citation.url != nil { return "globe" }
        if case .image = content { return "photo" }
        return "doc.text"
    }

    private func load() async {
        guard citation.url == nil else { return }
        guard citation.previewsFile, let fileId = citation.fileId, let api = app.api else {
            content = .passagesOnly
            return
        }
        do {
            let file = try await api.fileContent(fileId)
            let name = file.name ?? citation.title
            let url = FileManager.default.temporaryDirectory
                .appending(path: "Linda Sources", directoryHint: .isDirectory)
                .appending(path: fileId, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            let fileURL = url.appending(path: (name as NSString).lastPathComponent)
            try file.data.write(to: fileURL)
            localFile = fileURL

            if file.data.starts(with: Data("%PDF".utf8)), let document = PDFDocument(data: file.data) {
                content = .pdf(document)
            } else if FileKind.isMarkdown(name: name, mime: file.mimeType), let text = String(data: file.data, encoding: .utf8) {
                content = .markdown(text)
            } else if FileKind.isImage(name: name, mime: file.mimeType, data: file.data) {
                content = .image(file.data, svg: FileKind.isSVG(name: name, mime: file.mimeType))
            } else if Self.isText(name: name, mime: file.mimeType), let text = String(data: file.data, encoding: .utf8) {
                content = .text(text)
            } else {
                content = .passagesOnly
            }
        } catch {
            content = .failed(error.localizedDescription)
        }
    }

    private static func isText(name: String, mime: String?) -> Bool {
        if let mime, mime.hasPrefix("text/") || mime.contains("json") || mime.contains("xml") { return true }
        let ext = (name as NSString).pathExtension.lowercased()
        return ["txt", "md", "markdown", "csv", "tsv", "json", "xml", "html", "htm", "yaml", "yml", "log", "py", "swift", "js", "ts"].contains(ext)
    }
}

// MARK: - Retrieved passages

private struct PassageList: View {
    @Environment(Look.self) private var look
    let passages: [Citation.Passage]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(passages.enumerated()), id: \.offset) { _, passage in
                    VStack(alignment: .leading, spacing: 6) {
                        if let page = passage.page {
                            Text("Page \(page)").font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        }
                        Text(passage.text.trimmingCharacters(in: .whitespacesAndNewlines))
                            .font(look.readingFont)
                            .foregroundStyle(Palette.text)
                            .exactLineHeight(look.lineHeight, fontSize: look.bodySize)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.citationHighlight.opacity(0.5), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Text files

private struct HighlightedTextView: View {
    @Environment(Look.self) private var look
    let text: String
    let highlights: [String]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(attributed)
                    .font(.system(size: look.bodySize * 0.9, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private var attributed: AttributedString {
        var result = AttributedString(text)
        for highlight in highlights {
            let needle = highlight.trimmingCharacters(in: .whitespacesAndNewlines)
            guard needle.count > 3, let range = result.range(of: String(needle.prefix(400))) else { continue }
            result[range].backgroundColor = Palette.citationHighlight
        }
        return result
    }
}

// MARK: - PDFs

private struct PDFKitView {
    let document: PDFDocument
    let highlights: [String]
    let page: Int?

    func configure(_ view: PDFView) {
        if view.document !== document {
            view.document = document
            view.autoScales = true
            view.displayMode = .singlePageContinuous
            view.displaysPageBreaks = true
        }
        // Find each cited passage by its opening words (PDF text and extracted text differ in whitespace).
        var found: [PDFSelection] = []
        for highlight in highlights {
            let words = highlight.split(whereSeparator: \.isWhitespace)
            for length in [12, 8, 5] where words.count >= min(length, 3) {
                let snippet = words.prefix(length).joined(separator: " ")
                if let match = document.findString(snippet, withOptions: [.caseInsensitive]).first {
                    if let last = words.count > length ? words.suffix(min(length, 8)).joined(separator: " ") : nil,
                       let end = document.findString(last, withOptions: [.caseInsensitive]).first(where: { $0.pages.first.map { document.index(for: $0) } ?? 0 >= document.index(for: match.pages.first!) }) {
                        match.add(end)
                        if let start = match.pages.first, let endPage = end.pages.last,
                           let joined = document.selection(from: start, atCharacterIndex: match.range(at: 0, on: start).location,
                                                           to: endPage, atCharacterIndex: NSMaxRange(end.range(at: 0, on: endPage)) - 1) {
                            found.append(joined)
                            break
                        }
                    }
                    found.append(match)
                    break
                }
            }
        }
        found.forEach { $0.color = PlatformColor(Palette.citationHighlight) }
        view.highlightedSelections = found
        DispatchQueue.main.async {
            if let first = found.first {
                view.go(to: first)
            } else if let page, let target = document.page(at: max(0, page - 1)) {
                view.go(to: target)
            }
        }
    }
}

#if os(macOS)
extension PDFKitView: NSViewRepresentable {
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = .clear
        configure(view)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#else
extension PDFKitView: UIViewRepresentable {
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.backgroundColor = .clear
        configure(view)
        return view
    }
    func updateUIView(_ view: PDFView, context: Context) {}
}
#endif
