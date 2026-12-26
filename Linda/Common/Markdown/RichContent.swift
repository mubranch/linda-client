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

    /// How a column is drawn. Right alignment is for figures: a column asked to be right-aligned whose cells
    /// hold phrases (more than two words, or no digit) is drawn left-aligned, since wrapped phrases with a
    /// ragged left edge are hard to read.
    func alignment(of column: Int) -> Align {
        let asked = alignments[safe: column] ?? .leading
        guard asked == .trailing else { return asked }
        let cells = rows.compactMap { $0[safe: column] }.filter { !$0.isEmpty && !["-", "–", "—"].contains($0) }
        let figures = cells.allSatisfy { cell in
            cell.split(whereSeparator: \.isWhitespace).count <= 2 && cell.contains(where: \.isNumber)
        }
        return figures ? .trailing : .leading
    }
}

struct MarkdownTableView: View {
    /// The room over and under a cell's text.
    static let cellInset: CGFloat = 8
    @Environment(Look.self) private var look
    let table: MarkdownTable
    let inline: (String) -> AttributedString

    private var columns: Int { max(table.header.count, table.rows.map(\.count).max() ?? 0) }
    /// The width available to the table, measured; 0 until known.
    @State private var available: CGFloat = 0

    var body: some View {
        // Columns never go below their minimum, so a table with more of them than fit scrolls sideways.
        let minimum = CGFloat(columns) * TableLayout.minimumColumn
        Group {
            if available > 0, minimum > available {
                ScrollView(.horizontal) { grid.frame(width: minimum) }
            } else {
                grid
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
    }

    private var grid: some View {
        let columns = columns
        return TableLayout(columns: columns, wordWidths: wordWidths) {
            ForEach(0..<columns, id: \.self) { cell(table.header[safe: $0] ?? "", column: $0, header: true, last: table.rows.isEmpty) }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { index, row in
                ForEach(0..<columns, id: \.self) { cell(row[safe: $0] ?? "", column: $0, header: false, last: index == table.rows.count - 1) }
            }
        }
        .padding(.vertical, 2)
    }

    /// Roughly how wide each column's longest word is with the cell's padding, so a column is never squeezed
    /// until a word breaks in the middle ("furnac" / "e").
    private var wordWidths: [CGFloat] {
        (0..<columns).map { column in
            let cells = [table.header[safe: column] ?? ""] + table.rows.map { $0[safe: column] ?? "" }
            let longest = cells.flatMap { String(inline($0).characters).split { $0.isWhitespace || $0 == "-" || $0 == "/" } }
                .map(\.count).max() ?? 0
            return ceil(CGFloat(longest + 1) * look.bodySize * 0.6) + 24
        }
    }

    private func cell(_ text: String, column: Int, header: Bool, last: Bool) -> some View {
        let align = table.alignment(of: column)
        var content = inline(Markdown.keepingRangesTogether(text))
        if header {
            content.font = Look.font(look.bodySize, weight: look.replyStrongWeight, design: look.replyFont.design, family: look.replyFamily)
        }
        let frameAlign: Alignment = align == .trailing ? .topTrailing : align == .center ? .top : .topLeading
        return Text(content)
            .font(Look.font(look.bodySize, weight: look.replyWeight, design: look.replyFont.design, family: look.replyFamily))
            .multilineTextAlignment(align == .trailing ? .trailing : align == .center ? .center : .leading)
            // A cell's lines are as far apart as a paragraph's.
            .exactLineHeight(look.lineHeight, fontSize: look.bodySize)
            .padding(.vertical, MarkdownTableView.cellInset)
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
    static let minimumColumn: CGFloat = 64
    var minColumn: CGFloat = TableLayout.minimumColumn
    /// The narrowest each column may get before a word of it would break (empty: `minColumn` for all).
    var wordWidths: [CGFloat] = []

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
        let widths = Self.widths(ideal: ideal, available: available, minColumn: minColumn, wordWidths: wordWidths)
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

    /// Column widths for a table whose columns want `ideal`: all of them when they fit; otherwise columns
    /// narrower than a fair share keep their width and the rest split what's left by size, none below
    /// `minColumn`. Together they never come to more than `available` while every column fits at
    /// `minColumn` (a table that doesn't scrolls sideways instead); a column held at the minimum leaves
    /// the others less, so a narrow column (a side panel) doesn't push the table past its edge.
    /// A column with a long word is held at that word's width (`wordWidths`), up to a fair share.
    static func widths(ideal: [CGFloat], available: CGFloat, minColumn: CGFloat, wordWidths: [CGFloat] = []) -> [CGFloat] {
        guard ideal.reduce(0, +) > available, !ideal.isEmpty else { return ideal }
        let fair = available / CGFloat(ideal.count)
        let floors = ideal.indices.map { max(minColumn, min(wordWidths[safe: $0] ?? 0, fair, ideal[$0])) }
        var widths: [CGFloat?] = ideal.map { $0 <= fair ? $0 : nil }
        while true {
            let left = max(0, available - widths.compactMap { $0 }.reduce(0, +))
            let open = ideal.indices.filter { widths[$0] == nil }
            let total = open.map { ideal[$0] }.reduce(0, +)
            let short = open.filter { left * ideal[$0] / max(total, 1) < floors[$0] }
            if short.isEmpty {
                for i in open { widths[i] = floor(left * ideal[i] / max(total, 1)) }
                return widths.enumerated().map { $1 ?? floors[$0] }
            }
            for i in short { widths[i] = floors[i] }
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
        "init", "deinit", "some", "any", "inout", "actor", "nonisolated", "mutating", "lazy", "weak", "unowned", "then", "fi", "esac", "done", "echo", "local", "end", "begin",
        "SELECT", "FROM", "WHERE", "INSERT", "INTO", "VALUES", "UPDATE", "SET", "DELETE", "CREATE", "TABLE",
        "JOIN", "LEFT", "RIGHT", "INNER", "ON", "GROUP", "BY", "ORDER", "LIMIT", "AND", "OR", "NOT", "AS",
    ]

    private static let hashComments: Set<String> = ["python", "py", "sh", "bash", "zsh", "shell", "ruby", "rb",
                                                    "yaml", "yml", "toml", "r", "perl", "dockerfile", "makefile", "ini"]
    private static let markup: Set<String> = ["html", "xml", "svg", "vue", "xhtml"]

    /// Code with its keywords, strings, comments and numbers coloured. Remembered per code and
    /// language, so a code block in a streaming reply isn't coloured again on every frame.
    /// `live` (the reply is still streaming): only the complete lines are coloured and the line being
    /// written stays plain, so the block is painted again once per line instead of on every frame.
    static func highlight(_ code: String, language: String?, live: Bool = false) -> AttributedString {
        let lang = (language ?? "").lowercased()
        // Read here, while the code block draws, so a change of theme colors the code again.
        let theme = ThemeStore.shared.theme
        func plain(_ text: String) -> AttributedString {
            var out = AttributedString(text)
            if let theme { out.foregroundColor = theme.syntax.plain }
            return out
        }
        guard code.utf16.count < 60_000, !["text", "txt", "plain", "plaintext"].contains(lang) else { return plain(code) }
        let key = (theme?.id ?? "") + "\u{0}" + lang + "\u{0}"
        if live, let newline = code.lastIndex(of: "\n") {
            let cut = code.index(after: newline)
            if cut < code.endIndex {
                let head = String(code[..<cut])
                var result = memo.value(key + head) { paint(head, lang, theme) }
                result.append(plain(String(code[cut...])))
                return result
            }
        }
        return memo.value(key + code) { paint(code, lang, theme) }
    }

    /// What each kind of code is colored. The system look has no color for calls and properties.
    struct Colors {
        var plain: Color?
        var comment = Color.secondary
        var string = Color.green
        var number = Color.orange
        var keyword = Color.purple
        var type = Color.teal
        var tag = Color.blue
        var decorator = Color.teal
        var call: Color?
        var property: Color?

        init() {}
        init(_ syntax: AppTheme.Syntax) {
            plain = syntax.plain
            comment = syntax.comment
            string = syntax.string
            number = syntax.number
            keyword = syntax.keyword
            type = syntax.type
            tag = syntax.tag
            decorator = syntax.preprocessing
            call = syntax.call
            property = syntax.property
        }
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
        static let cssSelector = regex(#"[.#]?[\w-]+(?=[^{};\n]{0,200}\{)"#)
        static let hashComment = regex(#"#[^\n]*"#)
        static let lineComment = regex(#"//[^\n]*"#)
        static let sqlComment = regex(#"--[^\n]*"#)
        static let docString = regex(#"(?:\"\"\"[\s\S]*?\"\"\"|'''[\s\S]*?''')"#)
        static let string = regex(#""(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`"#)
        static let decorator = regex(#"@\w+"#)
        static let number = regex(#"\b0x[0-9a-fA-F]+\b|\b\d+(?:\.\d+)?\b"#)
        static let word = regex(#"(?<![\w.])[A-Za-z_]\w*(?!\w)"#)
        static let typeName = regex(#"\b[A-Z][a-z]\w*\b"#)
        static let call = regex(#"(?<![\w.])[A-Za-z_]\w*(?=\()"#)
        static let member = regex(#"(?<=[\w)\]?!]\.)[A-Za-z_]\w*"#)
        static let preprocessor = regex(#"(?m)^[ \t]*#[ \t]*(?:include|import|define|undef|ifdef|ifndef|if|elif|else|endif|pragma|error|warning|available)\b"#)
    }

    private static func paint(_ code: String, _ lang: String, _ theme: AppTheme?) -> AttributedString {
        let colors = theme.map { Colors($0.syntax) } ?? Colors()
        var result = AttributedString(code)
        if let plain = colors.plain { result.foregroundColor = plain }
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

        let comment = colors.comment
        let string = colors.string
        let number = colors.number
        let keyword = colors.keyword
        let type = colors.type
        let tag = colors.tag

        if markup.contains(lang) {
            paint(Patterns.markupComment, comment)
            paint(Patterns.quoted, string)
            paint(Patterns.tag, tag)
            paint(Patterns.attribute, colors.property ?? keyword, group: 1)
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
            paint(Patterns.cssProperty, colors.property ?? keyword)
            paint(Patterns.cssNumber, number)
            paint(Patterns.cssSelector, tag)
            return result
        }
        let python = lang == "python" || lang == "py"
        // Comments first so keywords inside them stay gray.
        if hashComments.contains(lang) { paint(Patterns.hashComment, comment) }
        else {
            paint(Patterns.lineComment, comment); paint(Patterns.blockComment, comment)
            // A theme colors C-style directives (#include, #if); the system look leaves them plain.
            if theme != nil { paint(Patterns.preprocessor, colors.decorator) }
        }
        if lang == "sql" { paint(Patterns.sqlComment, comment) }
        if python { paint(Patterns.docString, string) }
        paint(Patterns.string, string)
        paint(Patterns.decorator, colors.decorator)
        paint(Patterns.number, number)
        paint(Patterns.word, keyword, only: keywords)
        paint(Patterns.typeName, type)
        if let call = colors.call { paint(Patterns.call, call) }
        if let property = colors.property { paint(Patterns.member, property) }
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

    /// CSS for a snippet shown full screen (`fit`): the page fills the view and scrolls, the content is
    /// centred, and a diagram's SVG is scaled to fit the page whatever size Mermaid gave it.
    static let fitStyle = """
    <style>
    html, body { height: 100%; overflow: auto; }
    #root { min-height: 100%; box-sizing: border-box; padding: 24px; display: flex; flex-direction: column; justify-content: center; }
    pre.mermaid { height: calc(100vh - 48px); }
    pre.mermaid svg { width: 100% !important; max-width: 100% !important; height: 100% !important; max-height: 100% !important; }
    </style>
    """

    static func page(body: String, head: String = "", fontSize: CGFloat, fit: Bool = false, script: String) -> String {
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
        .unavailable { font-size: 0.8em; opacity: 0.6; }
        </style>\(fit ? fitStyle : "")</head>
        <body><div id="root">\(body)</div>
        <script>
        function report() {
          const h = Math.ceil(document.getElementById('root').getBoundingClientRect().height);
          window.webkit.messageHandlers.size.postMessage(h);
        }
        new ResizeObserver(report).observe(document.getElementById('root'));
        // The renderer comes from the network; after about 5 s without it, say so and stop waiting.
        let attempts = 0;
        function waiting() {
          if (++attempts <= 100) return true;
          const note = document.createElement('div');
          note.className = 'unavailable';
          note.textContent = "Couldn't load the renderer.";
          document.getElementById('root').prepend(note);
          report();
          return false;
        }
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
    static func math(_ body: String, fontSize: CGFloat, fit: Bool = false) -> String {
        page(body: body, head: katex, fontSize: fontSize, fit: fit, script: """
        function render() {
          if (!window.katex) { if (waiting()) setTimeout(render, 50); return; }
          document.querySelectorAll('.tex, .tex-block').forEach(el => {
            katex.render(el.textContent, el, { displayMode: el.classList.contains('tex-block'), throwOnError: false });
          });
          report();
        }
        render();
        """)
    }

    static func mermaid(_ code: String, fontSize: CGFloat, fit: Bool = false) -> String {
        page(body: "<pre class=\"mermaid\">\(escape(code))</pre>",
             head: "<script src=\"https://cdn.jsdelivr.net/npm/mermaid@11/dist/mermaid.min.js\"></script>"
                + "<style>pre.mermaid{margin:0;display:flex;justify-content:center;background:transparent}</style>",
             fontSize: fontSize, fit: fit, script: """
        function render() {
          if (!window.mermaid) { if (waiting()) setTimeout(render, 50); return; }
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
    /// Mostly sideways scrolls stay here, so a wide equation can be scrolled; the rest go to the chat.
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
    }
    #endif
}

/// Renders a self-sizing HTML snippet inline in a message.
struct HTMLSnippet: PlatformViewRepresentable {
    let html: String
    @Binding var height: CGFloat
    /// Full screen: the page fills the view, scrolls and zooms (pinch, or ⌘-scroll on the Mac)
    /// instead of passing scrolls to the chat.
    var fill = false

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var parent: HTMLSnippet
        var loaded: String?
        init(_ parent: HTMLSnippet) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let value = message.body as? Double ?? (message.body as? Int).map(Double.init), value > 0 else { return }
            let height = CGFloat(value)
            Task { @MainActor in if abs(self.parent.height - height) > 0.5 { self.parent.height = height } }
        }

        /// Links open in the browser, not inside the snippet; only web and mail links open at all.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            guard HTMLSnippet.opensExternally(url) else { return .cancel }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            await UIApplication.shared.open(url)
            #endif
            return .cancel
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    /// Link targets come from model output: only http, https and mailto are handed to the system.
    static func opensExternally(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto"].contains(scheme)
    }

    private func make(_ context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.userContentController.add(context.coordinator, name: "size")
        let view = fill ? WKWebView(frame: .zero, configuration: config) : SnippetWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        #if os(macOS)
        view.setValue(false, forKey: "drawsBackground")
        view.allowsMagnification = fill
        #else
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = fill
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
/// While the reply streams, a snippet still being written shows as plain text, and the web view
/// is made (or reloaded) only once its content has stopped changing for a moment.
struct WebSnippetView: View {
    @Environment(Look.self) private var look
    @Environment(\.replyLive) private var live
    enum Kind: Hashable { case mathBlock(String), mathParagraph(String), mermaid(String) }
    let kind: Kind
    @State private var height: CGFloat
    @State private var width: CGFloat = 0
    /// While the reply is live, the page last settled on; nil until the content stops changing.
    @State private var settled: String?

    /// How long the content must stay the same, while the reply streams, before it's rendered.
    static let settleDelay: Duration = .milliseconds(700)

    init(kind: Kind) {
        self.kind = kind
        // A row built again (scrolling back) starts at the height this snippet had last time.
        _height = State(initialValue: SnippetHeights.value(for: kind, width: nil) ?? 24)
    }

    var body: some View {
        let html = html
        let page = live ? settled : html
        Group {
            if let page {
                HTMLSnippet(html: page, height: $height)
                    .frame(height: height)
                    // Shown once the snippet renders (not while it streams as text); the sheet loads its own page.
                    .fullScreenArtifact(kind.fullScreenTitle, isAvailable: kind.opensFullScreen) {
                        FullScreenSnippet(kind: kind)
                    }
            } else {
                Text(source)
                    .font(kind.isParagraph ? look.readingFont : look.codeFont)
                    .foregroundStyle(Palette.secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { new in
            width = new
            if let cached = SnippetHeights.value(for: kind, width: new) { height = cached }
        }
        .onChange(of: height) { _, new in
            // Only a height measured for this content counts (not a page left from an earlier tick).
            if page == html { SnippetHeights.store(new, for: kind, width: width) }
        }
        .task(id: live ? html : "") {
            guard live, settled != html else { return }
            try? await Task.sleep(for: Self.settleDelay)
            if !Task.isCancelled { settled = html }
        }
    }

    private var source: String {
        switch kind {
        case .mathBlock(let tex): tex
        case .mathParagraph(let text): text
        case .mermaid(let code): code
        }
    }

    private var html: String { Self.html(kind, bodySize: look.bodySize) }

    /// The snippet's page; `fit` for the full-screen sheet (larger math, a diagram scaled to the page).
    static func html(_ kind: Kind, bodySize: CGFloat, fit: Bool = false) -> String {
        switch kind {
        case .mathBlock(let tex):
            SnippetHTML.math("<div class=\"tex-block\">\(SnippetHTML.escape(tex))</div>", fontSize: fit ? bodySize * 1.6 : bodySize, fit: fit)
        case .mathParagraph(let text): SnippetHTML.math(SnippetHTML.paragraph(text), fontSize: fit ? bodySize * 1.4 : bodySize, fit: fit)
        case .mermaid(let code): SnippetHTML.mermaid(code, fontSize: bodySize * 0.9, fit: fit)
        }
    }
}

extension WebSnippetView.Kind {
    var isParagraph: Bool { if case .mathParagraph = self { true } else { false } }
    /// Diagrams and display math open full screen; a paragraph with inline math reads as text.
    var opensFullScreen: Bool { !isParagraph }
    var fullScreenTitle: String { if case .mermaid = self { "Diagram" } else { "Math" } }
}

/// A snippet in the full-screen sheet: its own web view, filling the sheet, zoomable.
struct FullScreenSnippet: View {
    @Environment(Look.self) private var look
    let kind: WebSnippetView.Kind
    @State private var height: CGFloat = 0

    var body: some View {
        HTMLSnippet(html: WebSnippetView.html(kind, bodySize: look.bodySize, fit: true), height: $height, fill: true)
    }
}

/// Measured snippet heights, by content and width (in 40 pt steps), so a rebuilt row doesn't start
/// at 24 pt and grow under the reader. Without a width, the last height measured for the content.
enum SnippetHeights {
    private struct Key: Hashable { let kind: WebSnippetView.Kind; let bucket: Int? }
    private static var values: [Key: CGFloat] = [:]
    private static let limit = 500

    private static func bucket(_ width: CGFloat) -> Int { Int((width / 40).rounded()) }

    static func value(for kind: WebSnippetView.Kind, width: CGFloat?) -> CGFloat? {
        values[Key(kind: kind, bucket: width.map(bucket))]
    }

    static func store(_ height: CGFloat, for kind: WebSnippetView.Kind, width: CGFloat) {
        guard height > 0, width > 0 else { return }
        if values.count >= limit { values.removeAll() }
        values[Key(kind: kind, bucket: bucket(width))] = height
        values[Key(kind: kind, bucket: nil)] = height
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

    /// Links leave the artifact for the browser, as in HTMLSnippet, rather than replacing the preview with a site
    /// it has no way back from; target=_blank links, which WebKit drops without a UI delegate, open there too.
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var loaded: String?

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            // A link within the page (#section) stays in it.
            if url.host == ArtifactWebView.base.host { return .allow }
            await Self.open(url)
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            // Only a link the person clicked: a script's window.open (on load, on a timer) opens nothing.
            if action.navigationType == .linkActivated, let url = action.request.url { Task { await Self.open(url) } }
            return nil
        }

        @MainActor private static func open(_ url: URL) async {
            guard HTMLSnippet.opensExternally(url) else { return }
            #if os(macOS)
            NSWorkspace.shared.open(url)
            #else
            await UIApplication.shared.open(url)
            #endif
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    static let base = URL(string: "https://linda.invalid/")!

    /// Drawn on the page's own white canvas, as a browser shows a page: one that sets no colours has black
    /// text, which over the dark panel couldn't be read (as on iOS, where the web view is opaque already).
    private func make(_ context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }

    private func update(_ view: WKWebView, _ context: Context) {
        guard context.coordinator.loaded != html else { return }
        context.coordinator.loaded = html
        view.loadHTMLString(html, baseURL: Self.base)
    }

    #if os(macOS)
    func makeNSView(context: Context) -> WKWebView { make(context) }
    func updateNSView(_ view: WKWebView, context: Context) { update(view, context) }
    #else
    func makeUIView(context: Context) -> WKWebView { make(context) }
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
                    .fullScreenArtifact(artifact.title) { ArtifactWebView(html: artifact.html) }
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
