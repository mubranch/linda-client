import SwiftUI
import WebKit

// Rich reply content beyond plain Markdown: tables, highlighted code, math, Mermaid diagrams and
// HTML/SVG artifacts. Tables and code render natively; math, diagrams and artifacts use WebKit,
// with KaTeX and Mermaid loaded from jsDelivr like Open WebUI's web UI bundles them.

// MARK: - Tables

struct MarkdownTable: Hashable {
    enum Align: Hashable { case leading, center, trailing }
    var header: [String]
    var alignments: [Align]
    var rows: [[String]]

    static func cells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") && !trimmed.hasSuffix("\\|") { trimmed.removeLast() }
        // Split on pipes that aren't escaped.
        var cells: [String] = [], current = "", escaped = false
        for ch in trimmed {
            if escaped { current.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; current.append(ch); continue }
            if ch == "|" { cells.append(current); current = ""; continue }
            current.append(ch)
        }
        cells.append(current)
        return cells.map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\|", with: "|") }
    }

    /// `|---|:--:|` style separator row.
    static func alignments(fromSeparator line: String) -> [Align]? {
        let parts = cells(line)
        guard !parts.isEmpty, line.contains("-") else { return nil }
        var result: [Align] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ "-:".contains($0) }), part.contains("-") else { return nil }
            result.append(part.hasPrefix(":") && part.hasSuffix(":") ? .center : part.hasSuffix(":") ? .trailing : .leading)
        }
        return result
    }
}

struct MarkdownTableView: View {
    @Environment(Look.self) private var look
    let table: MarkdownTable
    let inline: (String) -> AttributedString

    private var columns: Int { max(table.header.count, table.rows.map(\.count).max() ?? 0) }

    var body: some View {
        let columns = columns
        TableLayout(columns: columns) {
            ForEach(0..<columns, id: \.self) { cell(table.header[safe: $0] ?? "", column: $0, header: true, last: table.rows.isEmpty) }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                ForEach(0..<columns, id: \.self) { cell(row[safe: $0] ?? "", column: $0, header: false, last: index == table.rows.count - 1) }
            }
        }
        .padding(.vertical, 2)
    }

    private func cell(_ text: String, column: Int, header: Bool, last: Bool) -> some View {
        let align = table.alignments[safe: column] ?? .leading
        var content = inline(text)
        if header {
            content.font = Look.font(look.bodySize, weight: Look.strongWeight, design: look.replyFont.design, family: look.family)
        }
        let frameAlign: Alignment = align == .trailing ? .topTrailing : align == .center ? .top : .topLeading
        return Text(content)
            .font(Look.font(look.bodySize, weight: Look.textWeight, design: look.replyFont.design, family: look.family))
            .multilineTextAlignment(align == .trailing ? .trailing : align == .center ? .center : .leading)
            .padding(.vertical, 8)
            .padding(.leading, column == 0 ? 0 : 12)
            .padding(.trailing, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlign)
            .overlay(alignment: .bottom) {
                if !last {
                    Rectangle().fill(header ? Palette.secondaryText.opacity(0.35) : Palette.hairline).frame(height: 1)
                }
            }
    }
}

/// Lays out table cells in rows: columns get their natural width when the table fits, and otherwise
/// share the width by how much text they hold, so cells wrap. Each row is as tall as its tallest cell.
struct TableLayout: Layout {
    let columns: Int
    var minColumn: CGFloat = 64

    struct Cache { var widths: [CGFloat] = []; var heights: [CGFloat] = []; var width: CGFloat = -1 }
    func makeCache(subviews: Subviews) -> Cache { Cache() }

    private func compute(_ width: CGFloat?, _ subviews: Subviews, _ cache: inout Cache) {
        let available = width ?? .infinity
        guard columns > 0, cache.width != available else { return }
        cache.width = available
        var ideal = Array(repeating: minColumn, count: columns)
        for (i, view) in subviews.enumerated() {
            ideal[i % columns] = max(ideal[i % columns], ceil(view.sizeThatFits(.unspecified).width))
        }
        var widths = ideal
        let total = ideal.reduce(0, +)
        if total > available {
            // Columns narrower than a fair share keep their width; the rest split what's left by size.
            let fair = available / CGFloat(columns)
            let small = ideal.filter { $0 <= fair }
            let left = max(0, available - small.reduce(0, +))
            let bigTotal = ideal.filter { $0 > fair }.reduce(0, +)
            widths = ideal.map { $0 <= fair ? $0 : max(minColumn, floor(left * $0 / max(bigTotal, 1))) }
        }
        cache.widths = widths
        let rows = (subviews.count + columns - 1) / columns
        cache.heights = (0..<rows).map { row in
            (0..<columns).compactMap { col -> CGFloat? in
                let i = row * columns + col
                guard i < subviews.count else { return nil }
                return ceil(subviews[i].sizeThatFits(ProposedViewSize(width: widths[col], height: nil)).height)
            }.max() ?? 0
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        compute(proposal.width, subviews, &cache)
        return CGSize(width: cache.widths.reduce(0, +), height: cache.heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        compute(proposal.width ?? bounds.width, subviews, &cache)
        var y = bounds.minY
        for (row, height) in cache.heights.enumerated() {
            var x = bounds.minX
            for col in 0..<columns {
                let i = row * columns + col
                guard i < subviews.count else { break }
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: cache.widths[col], height: height))
                x += cache.widths[col]
            }
            y += height
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// MARK: - Syntax highlighting

enum SyntaxHighlighter {
    private static let keywords: Set<String> = [
        // Shared across C-like languages, Python, Swift, Go, Rust, JS/TS, Ruby, shell and SQL.
        "if", "else", "elif", "for", "while", "do", "return", "break", "continue", "switch", "case", "default",
        "func", "function", "def", "fn", "class", "struct", "enum", "interface", "protocol", "extension", "impl",
        "trait", "type", "typealias", "let", "var", "const", "static", "final", "public", "private", "protected",
        "internal", "fileprivate", "import", "from", "export", "package", "module", "use", "using", "namespace",
        "new", "delete", "try", "catch", "throw", "throws", "finally", "except", "raise", "async", "await",
        "yield", "lambda", "in", "is", "as", "not", "and", "or", "with", "pass", "guard", "where", "self", "Self",
        "this", "super", "true", "false", "True", "False", "nil", "null", "None", "undefined", "void", "mut",
        "pub", "match", "loop", "go", "defer", "chan", "select", "map", "of", "extends", "implements", "override",
        "init", "deinit", "some", "any", "inout", "then", "fi", "esac", "done", "echo", "local", "end", "begin",
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE",
        "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "BY", "ORDER", "LIMIT", "AND", "OR", "NOT", "AS",
    ]

    private static let hashComments: Set<String> = ["python", "py", "sh", "bash", "zsh", "shell", "ruby", "rb",
                                                    "yaml", "yml", "toml", "r", "perl", "dockerfile", "makefile", "ini"]
    private static let markup: Set<String> = ["html", "xml", "svg", "vue", "xhtml"]

    /// Code with its keywords, strings, comments and numbers coloured. Remembered per code and
    /// language, so a code block in a streaming reply isn't coloured again on every frame.
    static func highlight(_ code: String, language: String?) -> AttributedString {
        let lang = (language ?? "").lowercased()
        guard code.utf16.count < 60_000, !["text", "txt", "plain", "plaintext"].contains(lang) else { return AttributedString(code) }
        return memo.value(lang + "\u{0}" + code) { paint(code, lang) }
    }

    private static let memo = StringMemo<AttributedString>(limit: 4 << 20)

    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    private enum Patterns {
        static let markupComment = regex(#"<!--[\s\S]*?-->"#)
        static let quoted = regex(#""[^"]*"|'[^']*'"#)
        static let tag = regex(#"</?[A-Za-z][\w:-]*"#)
        static let attribute = regex(#"\s([A-Za-z_:][\w:.-]*)(?==)"#)
        static let jsonKey = regex(#""(?:[^"\\]|\\.)*"(?=\s*:)"#)
        static let jsonString = regex(#""(?:[^"\\]|\\.)*""#)
        static let jsonNumber = regex(#"\b-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?\b"#)
        static let jsonLiteral = regex(#"\b(?:true|false|null)\b"#)
        static let blockComment = regex(#"/\*[\s\S]*?\*/"#)
        static let cssProperty = regex(#"[\w-]+(?=\s*:)"#)
        static let cssNumber = regex(#"#[0-9a-fA-F]{3,8}\b|\b\d+(?:\.\d+)?(?:px|em|rem|%|vh|vw|s|ms)?\b"#)
        static let cssSelector = regex(#"[.#]?[\w-]+(?=[^{}]*\{)"#)
        static let hashComment = regex(#"#[^\n]*"#)
        static let lineComment = regex(#"//[^\n]*"#)
        static let sqlComment = regex(#"--[^\n]*"#)
        static let docString = regex(#"(?:\"\"\"[\s\S]*?\"\"\"|'''[\s\S]*?''')"#)
        static let string = regex(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`"#)
        static let decorator = regex(#"@\w+"#)
        static let number = regex(#"\b0x[0-9a-fA-F]+\b|\b\d+(?:\.\d+)?\b"#)
        static let word = regex(#"(?<![\w.])[A-Za-z_]\w*(?!\w)"#)
        static let typeName = regex(#"\b[A-Z][a-z]\w*\b"#)
    }

    private static func paint(_ code: String, _ lang: String) -> AttributedString {
        var result = AttributedString(code)
        let ns = code as NSString
        let whole = NSRange(location: 0, length: ns.length)
        var painted = IndexSet()

        // Earlier paint wins: a keyword inside a comment or string keeps the comment's colour.
        func paint(_ regex: NSRegularExpression, _ color: Color, group: Int = 0, only words: Set<String>? = nil) {
            for match in regex.matches(in: code, range: whole) {
                let range = match.range(at: group)
                guard range.location != NSNotFound, range.length > 0,
                      !painted.intersects(integersIn: range.location..<(range.location + range.length)) else { continue }
                if let words, !words.contains(ns.substring(with: range)) { continue }
                guard let swiftRange = Range(range, in: code),
                      let lower = AttributedString.Index(swiftRange.lowerBound, within: result),
                      let upper = AttributedString.Index(swiftRange.upperBound, within: result) else { continue }
                result[lower..<upper].foregroundColor = color
                painted.insert(integersIn: range.location..<(range.location + range.length))
            }
        }

        let comment = Color.secondary
        let string = Color.green
        let number = Color.orange
        let keyword = Color.purple
        let type = Color.teal
        let tag = Color.blue

        if markup.contains(lang) {
            paint(Patterns.markupComment, comment)
            paint(Patterns.quoted, string)
            paint(Patterns.tag, tag)
            paint(Patterns.attribute, keyword, group: 1)
            return result
        }
        if lang == "json" {
            paint(Patterns.jsonKey, tag)
            paint(Patterns.jsonString, string)
            paint(Patterns.jsonNumber, number)
            paint(Patterns.jsonLiteral, keyword)
            return result
        }
        if lang == "css" || lang == "scss" {
            paint(Patterns.blockComment, comment)
            paint(Patterns.quoted, string)
            paint(Patterns.cssProperty, keyword)
            paint(Patterns.cssNumber, number)
            paint(Patterns.cssSelector, tag)
            return result
        }
        let python = lang == "python" || lang == "py"
        // Comments first so keywords inside them stay gray.
        if hashComments.contains(lang) { paint(Patterns.hashComment, comment) }
        else { paint(Patterns.lineComment, comment); paint(Patterns.blockComment, comment) }
        if lang == "sql" { paint(Patterns.sqlComment, comment) }
        if python { paint(Patterns.docString, string) }
        paint(Patterns.string, string)
        paint(Patterns.decorator, type)
        paint(Patterns.number, number)
        paint(Patterns.word, keyword, only: keywords)
        paint(Patterns.typeName, type)
        return result
    }
}

// MARK: - Inline math detection

enum MathSyntax {
    /// `$x$` (no space inside the dollars, not followed by a digit, so "$5 and $6" stays text) or `\( x \)`.
    static let inlinePattern = try! NSRegularExpression(
        pattern: #"(?<![\\$\w])\$(?=[^\s$])[^$\n]*?[^\s$\\]\$(?![\w$])|\\\(.+?\\\)"#)

    static func containsInlineMath(_ text: String) -> Bool {
        inlinePattern.firstMatch(in: text, range: NSRange(location: 0, length: (text as NSString).length)) != nil
    }
}

// MARK: - Web snippets (math, Mermaid)

/// HTML for inline web snippets: transparent, sized to content, colors following light and dark mode.
enum SnippetHTML {
    static let katex = """
    <link rel="stylesheet" href="https://cdn.jsdelivr.net/npm/katex@0.16.22/dist/katex.min.css">
    <script src="https://cdn.jsdelivr.net/npm/katex@0.16.22/dist/katex.min.js"></script>
    """

    static func page(body: String, head: String = "", fontSize: CGFloat, script: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        \(head)
        <style>
        :root { color-scheme: light dark; }
        html, body { margin: 0; padding: 0; background: transparent; overflow: hidden; }
        body { font: \(Int(fontSize))px -apple-system, system-ui, sans-serif; line-height: 1.6; color: #1f1e1d; }
        @media (prefers-color-scheme: dark) { body { color: #ececec; } }
        code { font: 0.9em ui-monospace, Menlo, monospace; }
        .katex-display { margin: 0.4em 0; overflow-x: auto; overflow-y: hidden; }
        #root { padding: 1px 0; }
        </style></head>
        <body><div id="root">\(body)</div>
        <script>
        function report() {
          const h = Math.ceil(document.getElementById('root').getBoundingClientRect().height);
          window.webkit.messageHandlers.size.postMessage(h);
        }
        new ResizeObserver(report).observe(document.getElementById('root'));
        \(script)
        </script></body></html>
        """
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// A paragraph with inline math: light Markdown (bold, italics, code) as HTML, and each math
    /// span marked for KaTeX. Only spans matching `MathSyntax` count, so prices like "$5 and $6" stay text.
    static func paragraph(_ text: String) -> String {
        let ns = text as NSString
        var out = "", last = 0
        for match in MathSyntax.inlinePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += markdown(ns.substring(with: NSRange(location: last, length: match.range.location - last)))
            var tex = ns.substring(with: match.range)
            tex = tex.hasPrefix("$") ? String(tex.dropFirst().dropLast()) : String(tex.dropFirst(2).dropLast(2))
            out += "<span class=\"tex\">\(escape(tex))</span>"
            last = match.range.location + match.range.length
        }
        out += markdown(ns.substring(from: last))
        return out.replacingOccurrences(of: "\n", with: "<br>")
    }

    private static func markdown(_ text: String) -> String {
        var html = escape(text)
        html = html.replacingOccurrences(of: #"\*\*(.+?)\*\*"#, with: "<b>$1</b>", options: .regularExpression)
        html = html.replacingOccurrences(of: #"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])"#, with: "<i>$1</i>", options: .regularExpression)
        return html.replacingOccurrences(of: #"`([^`]+)`"#, with: "<code>$1</code>", options: .regularExpression)
    }

    /// Renders every `.tex` span (inline) and `.tex-block` (display) with KaTeX.
    static func math(_ body: String, fontSize: CGFloat) -> String {
        page(body: body, head: katex, fontSize: fontSize, script: """
        function render() {
          if (!window.katex) { setTimeout(render, 50); return; }
          document.querySelectorAll('.tex, .tex-block').forEach(el => {
            katex.render(el.textContent, el, { displayMode: el.classList.contains('tex-block'), throwOnError: false });
          });
          report();
        }
        render();
        """)
    }

    static func mermaid(_ code: String, fontSize: CGFloat) -> String {
        page(body: "<pre class=\"mermaid\">\(escape(code))</pre>",
             head: "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"
                + "<style>pre.mermaid{margin:0;display:flex;justify-content:center;background:transparent}</style>",
             fontSize: fontSize, script: """
        function render() {
          if (!window.mermaid) { setTimeout(render, 50); return; }
          const dark = matchMedia('(prefers-color-scheme: dark)').matches;
          mermaid.initialize({ startOnLoad: false, theme: dark ? 'dark' : 'neutral', fontFamily: '-apple-system, system-ui' });
          mermaid.run().then(report).catch(e => { document.getElementById('root').innerText = 'Diagram error: ' + e.message; report(); });
        }
        render();
        """)
    }
}

#if os(macOS)
typealias PlatformViewRepresentable = NSViewRepresentable
#else
typealias PlatformViewRepresentable = UIViewRepresentable
#endif

/// A WKWebView that passes scrolling to the chat, so snippets read as part of the message.
final class SnippetWebView: WKWebView {
    #if os(macOS)
    override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    #endif
}

/// Renders a self-sizing HTML snippet inline in a message.
struct HTMLSnippet: PlatformViewRepresentable {
    let html: String
    @Binding var height: CGFloat

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: HTMLSnippet
        var loaded: String?
        init(_ parent: HTMLSnippet) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? Double ?? (message.body as? Int).map(Double.init), value > 0 else { return }
            let height = CGFloat(value)
            Task { @MainActor in if abs(self.parent.height - height) > 0.5 { self.parent.height = height } }
        }

        /// Links open in the browser, not inside the snippet.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            await UIApplication.shared.open(url)
            #endif
            return .cancel
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    private func make(_ context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "size")
        let view = SnippetWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.scrollView.backgroundColor = .clear
        #endif
        return view
    }

    private func update(_ view: WKWebView, _ context: Context) {
        context.coordinator.parent = self
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: URL(string: "https://linda.invalid/"))
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { make(context) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
    #else
    func makeUIView(context: Context) -> WKWebView { make(context) }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context) }
    #endif
}

/// Math (a `$$` block or a paragraph with inline math) or a Mermaid diagram, rendered by WebKit.
struct WebSnippetView: View {
    @Environment(Look.self) private var look
    enum Kind: Hashable { case mathBlock(String), mathParagraph(String), mermaid(String) }
    let kind: Kind
    @State private var height: CGFloat = 24

    var body: some View {
        HTMLSnippet(html: html, height: $height)
            .frame(height: height)
            .frame(maxWidth: .infinity)
    }

    private var html: String {
        switch kind {
        case .mathBlock(let tex): SnippetHTML.math("<div class=\"tex-block\">\(SnippetHTML.escape(tex))</div>", fontSize: look.bodySize)
        case .mathParagraph(let text): SnippetHTML.math(SnippetHTML.paragraph(text), fontSize: look.bodySize)
        case .mermaid(let code): SnippetHTML.mermaid(code, fontSize: look.bodySize * 0.9)
        }
    }
}

// MARK: - Artifacts

/// HTML or SVG from a reply, previewed in the right-hand panel (Open WebUI's artifacts).
struct Artifact: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let language: String
    let code: String

    static func isPreviewable(_ language: String?, code: String) -> Bool {
        switch (language ?? "").lowercased() {
        case "html", "htm", "svg": true
        case "xml": code.contains("<svg")
        default: false
        }
    }

    var html: String {
        if language.lowercased() == "svg" || (language.lowercased() == "xml" && code.contains("<svg")) {
            return """
            <!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
            <style>html,body{margin:0;height:100%;background:#fff}body{display:flex;align-items:center;justify-content:center}
            svg{max-width:100%;max-height:100%;height:auto}</style></head><body>\(code)</body></html>
            """
        }
        if code.range(of: "<html", options: .caseInsensitive) != nil { return code }
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"></head><body>\(code)</body></html>"
    }
}

/// A full, interactive web view for an artifact.
struct ArtifactWebView: PlatformViewRepresentable {
    let html: String

    final class Coordinator { var loaded: String? }
    func makeCoordinator() -> Coordinator { Coordinator() }

    private func make() -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        #endif
        return view
    }

    private func update(_ view: WKWebView, _ context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: URL(string: "https://linda.invalid/"))
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { make() }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
    #else
    func makeUIView(context: Context) -> WKWebView { make() }
    func updateUIView(_ view: WKWebView, context: Context) { update(view, context) }
    #endif
}

struct ArtifactPanel: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let artifact: Artifact
    @State private var showingCode = false
    @State private var copied = false

    @Environment(\.inTitleBar) private var inTitleBar

    var body: some View {
        VStack(spacing: 0) {
            if !inTitleBar {
            HStack(spacing: 8) {
                Image(systemName: "macwindow").foregroundStyle(Palette.secondaryText)
                Text(artifact.title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                Spacer(minLength: 8)
                Picker("View", selection: $showingCode) {
                    Text("Preview").tag(false)
                    Text("Code").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Button { copy() } label: { Image(systemName: copied ? "checkmark" : "square.on.square") }
                    .buttonStyle(IconButtonStyle()).tip("Copy code").accessibilityLabel("Copy code")
Button { app.openArtifact = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).tip("Close").accessibilityLabel("Close")
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            Divider()
            }
            if showingCode {
                ScrollView([.vertical, .horizontal]) {
                    Text(SyntaxHighlighter.highlight(artifact.code, language: artifact.language))
                        .font(look.codeFont).textSelection(.enabled)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ArtifactWebView(html: artifact.html)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .modifier(PanelToolbar(icon: "macwindow", title: artifact.title, close: { app.openArtifact = nil }) {
            ToolbarItem {
                Picker("View", selection: $showingCode) {
                    Label("Preview", systemImage: "eye").tag(false)
                    Label("Code", systemImage: "chevron.left.forwardslash.chevron.right").tag(true)
                }
                .pickerStyle(.segmented)
                .help(showingCode ? "Show preview" : "Show code")
            }
            ToolbarItem {
                Button { copy() } label: { Label("Copy Code", systemImage: copied ? "checkmark" : "doc.on.doc") }
                    .help("Copy code")
            }
        })
    }

    private func copy() {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(artifact.code, forType: .string)
        #else
        UIPasteboard.general.string = artifact.code
        #endif
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }
}
