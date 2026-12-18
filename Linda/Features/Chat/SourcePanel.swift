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
        case pdf(PDFDocument, Data)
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
                    case .pdf(let document, let data):
                        PDFKitView(document: document, data: data, highlights: selection.passages.map(\.text), page: selection.page)
                    case .text(let text):
                        HighlightedTextView(text: text, highlights: selection.passages.map(\.text))
                    case .image(let data, let svg):
                        ImageFileView(data: data, isSVG: svg)
                            .fullScreenArtifact(citation.title) { ImageFileView(data: data, isSVG: svg) }
                    case .markdown(let text):
                        if showingSource {
                            HighlightedTextView(text: text, highlights: selection.passages.map(\.text))
                        } else {
                            MarkdownFileView(text: text)
                                .fullScreenArtifact(citation.title) { MarkdownFileView(text: text) }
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
                content = .pdf(document, file.data)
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
    /// Built once, off the main actor, rather than on every body evaluation.
    @State private var attributed: AttributedString?

    var body: some View {
        ScrollView {
            if let attributed {
                Text(attributed)
                    .font(.system(size: look.bodySize * 0.9, design: .monospaced))
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(32)
            }
        }
        .task(id: highlights) {
            attributed = await Self.build(text: text, highlights: highlights, color: Palette.citationHighlight)
        }
    }

    @concurrent nonisolated private static func build(text: String, highlights: [String], color: Color) async -> AttributedString {
        let needles = SourceText.needles(highlights)
        var result = AttributedString(SourceText.excerpt(text, needles: needles))
        for needle in needles {
            guard let range = result.range(of: needle) else { continue }
            result[range].backgroundColor = color
        }
        return result
    }
}

/// What a text source shows: a large file is cut to its opening plus a window around each cited passage,
/// so the panel doesn't lay out megabytes of text.
enum SourceText {
    nonisolated static let limit = 200_000
    nonisolated static let window = 5_000
    nonisolated static let gap = "\n\n[…]\n\n"

    /// The passages as searched for: trimmed, longer than three characters, at most 400 characters.
    nonisolated static func needles(_ highlights: [String]) -> [String] {
        highlights.compactMap { highlight in
            let needle = highlight.trimmingCharacters(in: .whitespacesAndNewlines)
            return needle.count > 3 ? String(needle.prefix(400)) : nil
        }
    }

    nonisolated static func excerpt(_ text: String, needles: [String], limit: Int = limit, window: Int = window) -> String {
        guard text.utf16.count > limit, text.count > limit else { return text }
        let headEnd = text.index(text.startIndex, offsetBy: limit)
        // Windows around passages that start past the opening, merged where they overlap.
        var ranges: [Range<String.Index>] = []
        for needle in needles {
            guard let found = text.range(of: needle), found.upperBound > headEnd else { continue }
            let lower = text.index(found.lowerBound, offsetBy: -window, limitedBy: headEnd) ?? headEnd
            let upper = text.index(found.upperBound, offsetBy: window, limitedBy: text.endIndex) ?? text.endIndex
            ranges.append(max(lower, headEnd)..<upper)
        }
        ranges.sort { $0.lowerBound < $1.lowerBound }
        var merged: [Range<String.Index>] = []
        for range in ranges {
            if let last = merged.last, range.lowerBound <= last.upperBound {
                merged[merged.count - 1] = last.lowerBound..<max(last.upperBound, range.upperBound)
            } else {
                merged.append(range)
            }
        }
        var result = String(text[..<headEnd])
        var end = headEnd
        for range in merged {
            result += range.lowerBound > end ? gap : ""
            result += text[range]
            end = range.upperBound
        }
        if end < text.endIndex { result += gap }
        return result
    }
}

// MARK: - PDFs

private struct PDFKitView {
    let document: PDFDocument
    /// The PDF's bytes, which the passage search opens in its own document off the main thread.
    let data: Data
    let highlights: [String]
    let page: Int?

    func configure(_ view: PDFView) {
        if view.document !== document {
            view.document = document
            view.autoScales = true
            view.displayMode = .singlePageContinuous
            view.displaysPageBreaks = true
        }
        DispatchQueue.main.async {
            if let page, let target = document.page(at: max(0, page - 1)) { view.go(to: target) }
        }
        // findString scans the whole document, so the search runs off the main thread; the highlights
        // are made on the shown document from the pages and character ranges it finds.
        let document = document, data = data, highlights = highlights
        Task {
            let spans = await Self.findPassages(data: data, highlights: highlights)
            guard view.document === document else { return }
            let found = spans.compactMap { span -> PDFSelection? in
                guard let start = document.page(at: span.startPage), let end = document.page(at: span.endPage) else { return nil }
                return document.selection(from: start, atCharacterIndex: span.startChar, to: end, atCharacterIndex: span.endChar)
            }
            guard !found.isEmpty else { return }
            found.forEach { $0.color = PlatformColor(Palette.citationHighlight) }
            view.highlightedSelections = found
            view.go(to: found[0])
        }
    }

    /// A found passage: from a character on one page to a character (inclusive) on another.
    struct Span: Sendable {
        var startPage: Int, startChar: Int, endPage: Int, endChar: Int
    }

    /// Finds each cited passage by its opening words (PDF text and extracted text differ in whitespace),
    /// extended to its closing words when those are found after it.
    @concurrent nonisolated static func findPassages(data: Data, highlights: [String]) async -> [Span] {
        guard let document = PDFDocument(data: data) else { return [] }
        func span(from match: PDFSelection, to end: PDFSelection) -> Span? {
            guard let startPage = match.pages.first, let endPage = end.pages.last else { return nil }
            let endRange = end.range(at: 0, on: endPage)
            guard endRange.location != NSNotFound, endRange.length > 0 else { return nil }
            return Span(startPage: document.index(for: startPage), startChar: match.range(at: 0, on: startPage).location,
                        endPage: document.index(for: endPage), endChar: NSMaxRange(endRange) - 1)
        }
        var found: [Span] = []
        for highlight in highlights {
            if Task.isCancelled { break }
            let words = highlight.split(whereSeparator: \.isWhitespace)
            for length in [12, 8, 5] where words.count >= min(length, 3) {
                let snippet = words.prefix(length).joined(separator: " ")
                guard let match = document.findString(snippet, withOptions: [.caseInsensitive]).first,
                      let matchPage = match.pages.first else { continue }
                if words.count > length {
                    let last = words.suffix(min(length, 8)).joined(separator: " ")
                    let startIndex = document.index(for: matchPage)
                    if let end = document.findString(last, withOptions: [.caseInsensitive])
                        .first(where: { ($0.pages.first.map { document.index(for: $0) } ?? 0) >= startIndex }),
                       let joined = span(from: match, to: end) {
                        found.append(joined)
                        break
                    }
                }
                if let single = span(from: match, to: match) { found.append(single) }
                break
            }
        }
        return found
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
