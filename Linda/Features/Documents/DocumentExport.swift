import Foundation

/// Turns a Markdown document into files the person can keep or share: a web page, a Word
/// document or a PDF, and names the file after the document.
enum DocumentExport {
    /// The document as a standalone web page, styled for reading and printing in its theme (light, since a
    /// page is read on paper; a theme with its own background keeps it).
    /// `assets` are the pictures of its charts, diagrams and images (DocumentAssets); a chart without one is
    /// written as a table of its data, a diagram as its source, an image as a link to it.
    static func html(title: String, markdown: String, library: ThemeLibrary = ThemeLibrary.current, assets: [String: DocAsset] = [:]) -> String {
        let (theme, cover, blocks) = prepared(title: title, markdown: markdown, library: library)
        let body = HTMLRenderer(assets: assets).render(blocks)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\((name.isEmpty ? "Untitled" : name).htmlEscaped)</title>
        <style>
        \(stylesheet(theme))
        </style>
        </head>
        <body>
        <article>
        \(cover.map { HTMLRenderer(assets: assets).cover($0) } ?? "")\(body)
        </article>
        </body>
        </html>

        """
    }

    /// What an export draws: the document's theme for paper, its cover's texts, and its blocks without the
    /// heading the cover stands in for.
    static func prepared(title: String, markdown: String, library: ThemeLibrary)
        -> (DocResolvedTheme, ExportCover?, [DocumentMarkdown.Block]) {
        let page = DocumentPage.parse(markdown, title: title)
        let theme = DocResolvedTheme.resolve(page.theme, dark: false, library: library)
        var blocks = DocumentMarkdown.parse(markdown)
        var cover: ExportCover?
        if let pageCover = page.cover {
            func inlines(_ text: DocText?) -> [DocumentMarkdown.Inline]? { text.map { DocumentMarkdown.parseInlines($0.text) } }
            cover = ExportCover(title: inlines(pageCover.title) ?? [.text(pageCover.fallbackTitle ?? title)],
                                subtitle: inlines(pageCover.subtitle), author: pageCover.author?.text, date: pageCover.date?.text)
            if pageCover.hiddenBlock == 0, case .heading(1, _)? = blocks.first { blocks.removeFirst() }
        }
        return (theme, cover, blocks)
    }

    /// A cover's texts for an export.
    struct ExportCover {
        var title: [DocumentMarkdown.Inline]
        var subtitle: [DocumentMarkdown.Inline]?
        var author: String?
        var date: String?

        /// The author and date on one line.
        var meta: String? {
            let parts = [author, date].compactMap { $0 }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
    }

    /// A file name for an export: the title without characters file systems reject, at most
    /// 80 characters, "Untitled" when there's nothing left, then the extension.
    static func fileName(_ title: String, ext: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters).union(.newlines)
        var name = String(String.UnicodeScalarView(title.unicodeScalars.map { forbidden.contains($0) ? " " : $0 }))
        name = name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        // Leading dots would hide the file; trailing dots and spaces trouble Windows.
        name = String(name.drop { $0 == "." || $0 == " " })
        if name.count > 80 { name = String(name.prefix(80)) }
        while let last = name.last, last == "." || last == " " { name.removeLast() }
        if name.isEmpty { name = "Untitled" }
        let ext = ext.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return ext.isEmpty ? name : "\(name).\(ext)"
    }

    /// The page's CSS in a theme: its colors, fonts, measure and heading style.
    static func stylesheet(_ theme: DocResolvedTheme) -> String {
        let p = theme.palette
        func css(_ color: SlideColor) -> String { "#" + color.hex }
        let bg = css(p.background), text = css(p.text), muted = css(p.muted), accent = css(p.accent)
        let surface = css(theme.opaqueSurface), hairline = css(theme.opaqueHairline)
        let measure = theme.measure.pageInches
        var headings = ""
        switch theme.headingStyle {
        case .plain: break
        case .rule: headings = "h1, h2 { border-bottom: 1px solid \(hairline); padding-bottom: 0.25em; }"
        case .accentBar: headings = "h1, h2 { border-left: 4px solid \(accent); padding-left: 0.5em; }"
        case .caps: headings = "h1, h2, h3 { text-transform: uppercase; letter-spacing: 0.08em; } h1 { font-size: 17pt; } h2 { font-size: 13pt; } h3 { font-size: 11pt; }"
        }
        let callouts = DocCalloutKind.allCases.map { kind in
            ".callout-\(kind.rawValue) { border-left-color: \(css(theme.calloutColor(kind))); background: \(css(theme.calloutFill(kind))); } "
                + ".callout-\(kind.rawValue) > .callout-title { color: \(css(theme.calloutColor(kind))); }"
        }.joined(separator: "\n")
        return """
        @page { size: letter; margin: 0.75in; }
        :root { color-scheme: \(p.background.isDark ? "dark" : "light"); }
        html { -webkit-text-size-adjust: 100%; background: \(bg); }
        body {
            margin: 0; padding: 0.6in 0.75in;
            font-family: \(theme.bodyFont.cssStack);
            font-size: 11pt; line-height: 1.5; color: \(text); background: \(bg);
            -webkit-print-color-adjust: exact; print-color-adjust: exact;
        }
        article { max-width: \(measure)in; margin: 0 auto; }
        @media print { body { padding: 0; display: flow-root; } article { max-width: \(min(measure, 7))in; } }
        h1, h2, h3, h4, h5, h6 { font-family: \(theme.headingFont.cssStack); line-height: 1.25; margin: 1.4em 0 0.5em; font-weight: 600; break-after: avoid; page-break-after: avoid; }
        h1 { font-size: 22pt; font-weight: 700; margin-top: 0.6em; }
        h2 { font-size: 17pt; }
        h3 { font-size: 14pt; }
        h4 { font-size: 12pt; }
        h5 { font-size: 11pt; }
        h6 { font-size: 10pt; color: \(muted); text-transform: uppercase; letter-spacing: 0.04em; }
        \(headings)
        article > :first-child { margin-top: 0; }
        p { margin: 0 0 0.8em; orphans: 3; widows: 3; }
        a { color: \(accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        strong { font-weight: 600; }
        code, pre { font-family: ui-monospace, "SF Mono", Menlo, Consolas, "Liberation Mono", monospace; font-size: 9.5pt; }
        code { background: \(surface); border-radius: 4px; padding: 0.1em 0.3em; }
        pre { background: \(surface); border-radius: 6px; padding: 10px 12px; margin: 0 0 1em; line-height: 1.45;
              white-space: pre-wrap; word-wrap: break-word; break-inside: avoid; page-break-inside: avoid; }
        pre code { background: none; padding: 0; border-radius: 0; font-size: inherit; }
        blockquote { margin: 0 0 1em; padding: 0.1em 0 0.1em 1em; border-left: 3px solid \(hairline); color: \(muted); }
        blockquote > :last-child { margin-bottom: 0; }
        .callout { margin: 0 0 1em; padding: 0.6em 0.9em; border-left: 4px solid; border-radius: 4px; break-inside: avoid; page-break-inside: avoid; }
        .callout > :last-child { margin-bottom: 0; }
        .callout-title { font-weight: 600; margin: 0 0 0.3em; }
        \(callouts)
        .page-break { break-after: page; page-break-after: always; height: 0; }
        .cover { min-height: 8.4in; display: flex; flex-direction: column; justify-content: center; break-after: page; page-break-after: always; }
        .cover-title { font-size: 34pt; line-height: 1.1; margin: 0 0 0.3em; border: none; padding: 0; }
        .cover-subtitle { font-family: \(theme.headingFont.cssStack); font-size: 15pt; color: \(muted); margin: 0 0 1.6em; }
        .cover-rule { width: 3em; height: 4px; background: \(accent); margin: 0 0 1.2em; }
        .cover-meta { font-size: 10.5pt; color: \(muted); letter-spacing: 0.02em; }
        @media screen { .cover { min-height: 60vh; } }
        ul, ol { margin: 0 0 0.8em; padding-left: 1.6em; }
        li > ul, li > ol { margin-bottom: 0; }
        li > p { margin-bottom: 0.4em; }
        li + li { margin-top: 0.15em; }
        li.task { list-style: none; position: relative; }
        li.task > input[type=checkbox] { position: absolute; left: -1.5em; top: 0.3em; margin: 0; }
        li.task.done > .task-text { color: \(muted); }
        hr { border: none; border-top: 1px solid \(hairline); margin: 1.5em 0; }
        img { max-width: 100%; height: auto; }
        table { border-collapse: collapse; margin: 0 0 1em; width: auto; max-width: 100%; font-size: 10pt; }
        th, td { border: 0.5pt solid \(hairline); padding: 4px 8px; vertical-align: top; }
        th { background: \(surface); font-weight: 600; text-align: left; }
        thead { display: table-header-group; }
        tr { break-inside: avoid; page-break-inside: avoid; }
        tbody tr:nth-child(even) td { background: \(css(theme.palette.surface.withAlpha(theme.palette.surface.alpha * 0.45).over(p.background))); }
        th { border-bottom: 1pt solid \(css(p.text.withAlpha(0.3).over(p.background))); }
        td.num, th.num { font-variant-numeric: tabular-nums; }
        caption, .table-caption { caption-side: top; text-align: left; font-size: 9.5pt; font-weight: 600; color: \(muted); padding: 0 0 0.4em; }
        figure { margin: 1.2em 0 1.2em; break-inside: avoid; page-break-inside: avoid; text-align: center; }
        figure img { display: block; margin: 0 auto; border-radius: 4px; }
        figure.chart img, figure.diagram img, figure.formula img { border-radius: 0; }
        figure .row { display: flex; gap: 0.25in; justify-content: center; align-items: flex-start; }
        figure .row > div { flex: 1 1 0; min-width: 0; }
        figure .row img { width: 100%; }
        figcaption { font-size: 9.5pt; color: \(muted); margin-top: 0.5em; line-height: 1.4; }
        pre.diagram-source { text-align: left; }
        del { color: \(muted); }
        """
    }
}

extension SlideFont {
    /// A CSS font stack for the face, falling back to a system design close to it.
    nonisolated var cssStack: String {
        switch self {
        case .sans: return "-apple-system, BlinkMacSystemFont, \"Helvetica Neue\", \"Segoe UI\", Roboto, Arial, sans-serif"
        case .serif: return "\"New York\", ui-serif, Georgia, \"Times New Roman\", serif"
        case .rounded: return "ui-rounded, \"SF Pro Rounded\", -apple-system, \"Helvetica Neue\", sans-serif"
        case .mono: return "ui-monospace, \"SF Mono\", Menlo, Consolas, monospace"
        default:
            let family = familyName ?? "Helvetica Neue"
            return "\"\(family)\", " + (isSerif ? "Georgia, serif" : "\"Helvetica Neue\", Arial, sans-serif")
        }
    }
}

/// Renders parsed Markdown blocks as HTML, with the pictures drawn for its charts, diagrams and images.
private struct HTMLRenderer {
    let assets: [String: DocAsset]

    func render(_ blocks: [DocumentMarkdown.Block], tight: Bool = false) -> String {
        blocks.map { render($0, tight: tight) }.joined(separator: "\n")
    }

    func cover(_ cover: DocumentExport.ExportCover) -> String {
        var html = "<header class=\"cover\">\n<h1 class=\"cover-title\">\(inlines(cover.title))</h1>\n"
        if let subtitle = cover.subtitle { html += "<p class=\"cover-subtitle\">\(inlines(subtitle))</p>\n" }
        html += "<div class=\"cover-rule\"></div>\n"
        if let meta = cover.meta { html += "<p class=\"cover-meta\">\(meta.htmlEscaped)</p>\n" }
        return html + "</header>\n"
    }

    func render(_ block: DocumentMarkdown.Block, tight: Bool) -> String {
        switch block {
        case .heading(let level, let text):
            return "<h\(level)>\(inlines(text))</h\(level)>"
        case .paragraph(let text):
            return tight ? inlines(text) : "<p>\(inlines(text))</p>"
        case .code(let language, let text) where DocRichBlock(language: language) != nil:
            return drawn(language, text)
        case .code(let language, let text) where DocExtraBlock(language: language) != nil:
            return extra(language, text)
        case .figure(let images):
            return figure(images)
        case .code(let language, let text):
            let lang = language.isEmpty ? "" : " class=\"language-\(language.htmlEscaped)\""
            return "<pre><code\(lang)>\(text.htmlEscaped)\n</code></pre>"
        case .quote(let blocks):
            return "<blockquote>\n\(render(blocks))\n</blockquote>"
        case .rule:
            return "<hr>"
        case .pageBreak:
            return "<div class=\"page-break\"></div>"
        case .callout(let kind, let title, let blocks):
            let heading = title.map { inlines($0) } ?? kind.label
            return "<div class=\"callout callout-\(kind.rawValue)\">\n<p class=\"callout-title\">\(heading)</p>\n\(render(blocks))\n</div>"
        case .list(let list):
            let tag = list.ordered ? "ol" : "ul"
            let start = list.ordered && list.start != 1 ? " start=\"\(list.start)\"" : ""
            let items = list.items.map { item -> String in
                let content = render(item.blocks, tight: !list.loose)
                guard let checked = item.checked else { return "<li>\(content)</li>" }
                let box = "<input type=\"checkbox\" disabled\(checked ? " checked" : "")>"
                return "<li class=\"task\(checked ? " done" : "")\">\(box) <span class=\"task-text\">\(content)</span></li>"
            }
            return "<\(tag)\(start)>\n\(items.joined(separator: "\n"))\n</\(tag)>"
        case .table(let header, let alignments, let rows, let caption):
            let numeric = DocumentMarkdown.numericColumns(header: header.count, rows: rows)
            func cell(_ tag: String, _ content: [DocumentMarkdown.Inline], _ column: Int) -> String {
                var alignment = column < alignments.count ? alignments[column] : .none
                if alignment == .none, numeric[safe: column] == true { alignment = .right }
                let style: String
                switch alignment {
                case .none: style = ""
                case .left: style = " style=\"text-align: left\""
                case .center: style = " style=\"text-align: center\""
                case .right: style = " style=\"text-align: right\""
                }
                let number = numeric[safe: column] == true ? " class=\"num\"" : ""
                return "<\(tag)\(number)\(style)>\(inlines(content))</\(tag)>"
            }
            let head = header.enumerated().map { cell("th", $1, $0) }.joined()
            let body = rows.map { row in "<tr>" + row.enumerated().map { cell("td", $1, $0) }.joined() + "</tr>" }
            let captionHTML = caption.map { "<caption>\(inlines($0))</caption>\n" } ?? ""
            return "<table>\n\(captionHTML)<thead><tr>\(head)</tr></thead>\n<tbody>\n\(body.joined(separator: "\n"))\n</tbody>\n</table>"
        }
    }

    /// A chart or a diagram: its picture, else a chart's data as a table and a diagram's source.
    private func drawn(_ language: String, _ source: String) -> String {
        let kind = DocRichBlock(language: language)
        let chart = kind == .chart ? DocChart.parse(source) : nil
        let label = chart?.title ?? (kind == .chart ? "Chart" : "Diagram")
        if let asset = assets[DocAssetKey.block(language, source)] {
            let img = "<img src=\"data:image/png;base64,\(asset.png.base64EncodedString())\" alt=\"\(label.htmlEscaped)\" "
                + "style=\"width: \(Self.points(asset.size.width))pt; max-width: 100%;\">"
            return "<figure class=\"\(kind == .chart ? "chart" : "diagram")\">\(img)</figure>"
        }
        if let chart {
            // The chart's numbers, so nothing is lost.
            var rows: [[[DocumentMarkdown.Inline]]] = []
            let header: [[DocumentMarkdown.Inline]] = [[.text("")]] + chart.series.map { [.text($0.name)] }
            for (n, label) in chart.labels.enumerated() {
                rows.append([[.text(label)]] + chart.series.map { s in [.text((s.values[safe: n] ?? nil).map { chart.format.string($0) } ?? "")] })
            }
            return render(.table(header: header, alignments: [.left] + chart.series.map { _ in .right }, rows: rows,
                                 caption: chart.title.map { [.text($0)] }), tight: false)
        }
        return "<pre class=\"diagram-source\"><code>\(source.htmlEscaped)\n</code></pre>"
    }

    /// A formula as its picture (its source when it couldn't be drawn), or CSV data as a table.
    private func extra(_ language: String, _ source: String) -> String {
        if DocExtraBlock(language: language) == .csv {
            guard let csv = DocCSV.parse(source) else { return "" }
            return render(csv.exportBlock, tight: false)
        }
        if let asset = assets[DocAssetKey.block(language, source)] {
            let alt = DocLatex.formulas(source).joined(separator: "\n")
            return "<figure class=\"formula\"><img src=\"data:image/png;base64,\(asset.png.base64EncodedString())\" alt=\"\(alt.htmlEscaped)\" "
                + "style=\"width: \(Self.points(asset.size.width))pt; max-width: 100%;\"></figure>"
        }
        return "<pre class=\"formula-source\"><code>\(source.htmlEscaped)\n</code></pre>"
    }

    /// A figure: its images (side by side when there are several) with their captions.
    private func figure(_ images: [DocumentMarkdown.FigureImage]) -> String {
        func img(_ image: DocumentMarkdown.FigureImage, row: Bool) -> String {
            let asset = assets[image.url]
            let src = asset.map { "data:image/png;base64," + $0.png.base64EncodedString() } ?? safeURL(image.url)
            var style = ""
            switch image.width {
            case .fraction(let f)?: style = row ? "width: \(Int((f * 100).rounded()))%;" : "width: \(Int((f * 100).rounded()))%;"
            case .points(let p)?: style = "width: \(Self.points(CGFloat(p)))pt; max-width: 100%;"
            case nil: if let asset, !row { style = "width: \(Self.points(asset.size.width))pt; max-width: 100%;" }
            }
            let caption = image.caption.map { "<figcaption>\(inlines($0))</figcaption>" } ?? ""
            return "<img src=\"\(src.htmlEscaped)\" alt=\"\(image.alt.htmlEscaped)\"\(style.isEmpty ? "" : " style=\"\(style)\"")>\(caption)"
        }
        if images.count == 1, let image = images.first { return "<figure>\(img(image, row: false))</figure>" }
        return "<figure><div class=\"row\">" + images.map { "<div>\(img($0, row: true))</div>" }.joined() + "</div></figure>"
    }

    private static func points(_ value: CGFloat) -> String { String(Int(value.rounded())) }

    func inlines(_ spans: [DocumentMarkdown.Inline]) -> String {
        spans.map { span -> String in
            switch span {
            case .text(let s): return s.htmlEscaped
            case .strong(let c): return "<strong>\(inlines(c))</strong>"
            case .emphasis(let c): return "<em>\(inlines(c))</em>"
            case .strike(let c): return "<del>\(inlines(c))</del>"
            case .code(let s): return "<code>\(s.htmlEscaped)</code>"
            case .link(let text, let url): return "<a href=\"\(safeURL(url).htmlEscaped)\">\(inlines(text))</a>"
            case .image(let alt, let url): return "<img src=\"\(safeURL(url).htmlEscaped)\" alt=\"\(alt.htmlEscaped)\">"
            case .lineBreak: return "<br>\n"
            }
        }.joined()
    }

    /// The URL, or nothing for a `javascript:` URL, which an exported page shouldn't run. Read as a browser
    /// reads it: leading and trailing control characters and spaces are ignored, and so are tabs and line
    /// breaks anywhere in it.
    func safeURL(_ url: String) -> String { Self.safeURL(url) }

    static func safeURL(_ url: String) -> String {
        let scheme = String(String.UnicodeScalarView(url.unicodeScalars.filter { !["\t", "\n", "\r"].contains($0) }))
            .trimmingCharacters(in: CharacterSet(charactersIn: Unicode.Scalar(0)...Unicode.Scalar(0x20)))
            .lowercased()
        return scheme.hasPrefix("javascript:") || scheme.hasPrefix("vbscript:") ? "" : url
    }
}

extension String {
    /// Escapes text for HTML content and attribute values.
    var htmlEscaped: String {
        var out = ""
        out.reserveCapacity(count)
        for ch in self {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(ch)
            }
        }
        return out
    }
}
