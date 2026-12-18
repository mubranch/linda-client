import Foundation

// A Markdown deck (SlideDeck.parse: layouts, themes, directives, charts and Mermaid blocks) as an HTML deck that
// looks the same: the same front matter (so the same theme), one <section class="slide"> per slide built from
// the utility classes and theme variables, each layout as the markup a model would write for it, slide
// directives as classes and inline variables, speaker notes in <aside class="notes">. Charts and diagrams go in
// as the pictures the PowerPoint export draws (data: PNGs), when they're given; otherwise as their source in a
// code block, so nothing is lost.

nonisolated enum HTMLDeckConvert {
    /// The HTML deck for a Markdown deck's text. `pictures` are the charts' and diagrams' PNGs by
    /// `SlideAssets.url(slide:language:code:)`, as `SlideAssets.pictures(for:)` makes them.
    static func html(fromMarkdown markdown: String, pictures: [URL: Data] = [:], library: ThemeLibrary = ThemeLibrary.current) -> String {
        let normalized = HTMLDeckParser.normalize(markdown)
        let (length, fields) = HTMLDeckParser.frontMatter(normalized)
        let deck = SlideDeck.parse(normalized)
        var frontMatter = String(decoding: Array(normalized.utf8).prefix(length), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if frontMatter.isEmpty, let title = deck.title, fields["title"] == nil {
            frontMatter = "---\ntitle: \(title.replacingOccurrences(of: "\n", with: " "))\n---"
        }
        var css: [String] = [baseCSS]
        // Quotes in a serif, as the Markdown slides set them: the heading face when it's a serif.
        let resolved = SlideResolvedTheme.resolve(deck.theme, dark: false, library: library)
        let quoteFace = resolved.headingFont.isSerif ? resolved.headingFont : SlideFont.serif
        css.append(".slide .quote { font-family: \(HTMLDeckTheme.stack(quoteFace)); font-weight: 400; font-size: var(--text-xl); }")
        var sections: [String] = []
        for slide in deck.slides {
            var writer = SlideWriter(slide: slide, pictures: pictures)
            if slide.theme != deck.theme {
                // A slide with its own theme gets that theme's variables on its section.
                let theme = SlideResolvedTheme.resolve(slide.theme, dark: false, library: library)
                let rule = HTMLDeckTheme.variables(theme).replacingOccurrences(of: ":root", with: ".slide.theme-\(slide.id + 1)")
                css.append(rule)
                writer.classes.append("theme-\(slide.id + 1)")
            }
            sections.append(writer.section())
        }
        return [frontMatter, "<style>\n" + css.joined(separator: "\n") + "\n</style>", sections.joined(separator: "\n\n")]
            .filter { !$0.isEmpty }.joined(separator: "\n") + "\n"
    }

    /// The deck CSS every converted deck carries: the Markdown layouts' few parts the utilities don't have.
    static let baseCSS = """
    .slide h2.slide-title { font-size: var(--text-xl); }
    .steps { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: var(--gap); position: relative; }
    .steps::before { content: ""; position: absolute; left: 7px; right: 7px; top: 7px; height: 2px; background: var(--hairline); }
    .step { display: flex; flex-direction: column; gap: 12px; position: relative; }
    .step .step-label { font-weight: 700; font-size: var(--text-lg); }
    .side-photo { height: 100%; overflow: hidden; }
    .side-photo img { width: 100%; height: 100%; object-fit: cover; }
    .bleed { position: absolute; inset: 0; }
    .bleed img { width: 100%; height: 100%; object-fit: cover; }
    .over { position: absolute; left: var(--pad); right: var(--pad); bottom: 64px; color: #fff; }
    .quote-mark { font-family: Georgia, serif; font-size: 96px; line-height: 0.5; height: 44px; color: var(--accent); }
    .gap { gap: 20px; }
    .feature { max-width: 100%; max-height: 100%; min-height: 0; object-fit: contain; border-radius: var(--radius); }
    .slide h3 { font-size: var(--text-lg); }
    .picture { max-width: 100%; max-height: 420px; object-fit: contain; align-self: flex-start; }
    .chart-picture { width: 100%; max-height: 460px; object-fit: contain; }
    .two > * { min-width: 0; }
    """

    /// Inline Markdown (bold, italic, code, strikethrough) as escaped HTML.
    static func inline(_ markdown: String) -> String {
        SlideInline.runs(markdown).map { run in
            var html = HTMLEntities.escapeText(run.text).replacingOccurrences(of: "\n", with: "<br>")
            if run.code { html = "<code>\(html)</code>" }
            if run.strike { html = "<s>\(html)</s>" }
            if run.italic { html = "<em>\(html)</em>" }
            if run.bold { html = "<strong>\(html)</strong>" }
            return html
        }.joined()
    }

    /// One slide's section.
    struct SlideWriter {
        let slide: Slide
        let pictures: [URL: Data]
        var classes: [String] = []

        init(slide: Slide, pictures: [URL: Data]) {
            self.slide = slide
            self.pictures = pictures
        }

        mutating func section() -> String {
            var styles: [String] = []
            let style = slide.style
            if style.invert { classes.append("invert") }
            if style.align == .center { classes.append("text-center") }
            if let accent = style.accent { styles.append("--accent: \(HTMLDeckTheme.css(accent))") }
            if let text = style.text { styles.append("--text: \(HTMLDeckTheme.css(text))") }
            switch style.background {
            case .color(let color)?: styles.append("background: \(HTMLDeckTheme.css(color))")
            case .gradient?: styles.append("background: \(HTMLDeckTheme.fill(style.background ?? .color(.init(hex: 0))))")
            case .image(let url)?:
                let scrim = HTMLDeckTheme.css(SlideResolvedTheme.scrimColor)
                styles.append("background: linear-gradient(\(scrim), \(scrim)), url(\"\(url.absoluteString)\") center / cover no-repeat")
                styles.append("--text: #ffffff; --muted: rgba(255, 255, 255, 0.78)")
                styles.append("color: #ffffff")
            case nil: break
            }
            let body = layoutBody()
            // The Markdown renderer steps a crowded slide's body down until it fits; an HTML slide can't measure
            // itself, so a crowded one starts smaller by about as much.
            if let size = fittedSize {
                let scale = Double(size) / 26
                styles.append("font-size: \(size)px; --text-sm: \(Int((20 * scale).rounded()))px; --text-xs: \(Int((16 * scale).rounded()))px")
            }
            let notes = slide.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            let aside = notes.isEmpty ? "" : "\n  <aside class=\"notes\">\(HTMLEntities.escapeText(notes))</aside>"
            // A crowded slide's blocks sit closer together too.
            let spacing = fittedSize == nil ? layoutClasses : layoutClasses.map { $0 == "gap-lg" ? "gap-sm" : $0 }
            let attributes = (["slide"] + spacing + classes).joined(separator: " ")
            let styleAttribute = styles.isEmpty ? "" : " style=\"\(HTMLEntities.escapeAttribute(styles.joined(separator: "; ")))\""
            return "<section class=\"\(attributes)\"\(styleAttribute)>\n\(body)\(aside)\n</section>"
        }

        /// A smaller body size for a slide with more text than fits at 26 px, by a rough count of its lines.
        var fittedSize: Int? {
            guard [.content, .twoColumn].contains(slide.layout) else { return nil }
            let columns = slide.layout == .twoColumn ? 2.0 : 1.0
            let perLine = 70.0 / columns
            var lines = 0.0
            for block in slide.blocks {
                switch block {
                case .paragraph(let text): lines += (Double(text.count) / perLine).rounded(.up) + 0.6
                case .heading: lines += 1.6
                case .list(let items): lines += items.reduce(0) { $0 + (Double($1.text.count) / perLine).rounded(.up) + 0.4 }
                case .code(let language, let code):
                    lines += DocRichBlock(language: language) != nil ? 9 : Double(code.split(separator: "\n").count) * 0.9 + 1
                case .table(let table): lines += Double(table.rows.count + 1) * 1.5
                case .quote(let text, _): lines += (Double(text.count) / perLine).rounded(.up) * 1.3 + 1
                case .image: lines += 8
                case .columnBreak: break
                }
            }
            lines /= columns
            let room = 15.0
            guard lines > room else { return nil }
            return max(15, Int((26 * room / lines).rounded()))
        }

        var layoutClasses: [String] {
            switch slide.layout {
            case .title: ["pad", "center", "gap-lg"]
            case .section: ["pad", "stack", "middle", "gap-lg"]
            case .quote: ["pad", "center"]
            case .bigNumber: ["pad", "stack", "middle", "gap-lg"]
            case .image: ["pad", "stack"]
            case .imageLeft, .imageRight: ["split"]
            default: ["pad", "stack", "gap-lg"]
            }
        }

        var titleHTML: String? { slide.title.map(inline) }

        func layoutBody() -> String {
            switch slide.layout {
            case .title:
                var out = ["  <div class=\"bar-accent\"></div>"]
                if let title = titleHTML { out.append("  <h1 class=\"headline w-lg\">\(title)</h1>") }
                out += rest(skipping: slide.subtitlePart?.index, subtitleClass: "lead w-md")
                return out.joined(separator: "\n")
            case .section:
                var out = ["  <div class=\"bar-accent\"></div>"]
                if let title = titleHTML { out.append("  <h1 class=\"title w-lg\">\(title)</h1>") }
                out += rest(skipping: slide.subtitlePart?.index, subtitleClass: "subtitle w-md")
                return out.joined(separator: "\n")
            case .quote:
                var out: [String] = []
                for block in slide.blocks {
                    if case .quote(let text, let attribution) = block {
                        out.append("    <p class=\"quote\">\(inline(text))</p>")
                        if let attribution { out.append("    <div class=\"cite\">\u{2014} \(inline(attribution))</div>") }
                    } else if block != .columnBreak {
                        out.append(blockHTML(block, indent: "    "))
                    }
                }
                if out.isEmpty, let title = titleHTML { out.append("    <p class=\"quote\">\(title)</p>") }
                out.insert("    <div class=\"quote-mark\">\u{201C}</div>", at: 0)
                return "  <div class=\"stack items-center gap w-lg\">\n" + out.joined(separator: "\n") + "\n  </div>"
            case .bigNumber:
                let number = slide.bigNumber
                var out: [String] = []
                if let label = number.label { out.append("  <div class=\"eyebrow\">\(inline(label))</div>") }
                out.append("  <div class=\"stat-value\" style=\"font-size: 180px;\">\(inline(number.value))</div>")
                if let caption = number.caption {
                    out += caption.split(separator: "\n").map { "  <p class=\"lead w-md\">\(inline(String($0)))</p>" }
                }
                return out.joined(separator: "\n")
            case .image:
                // The title over the picture, centered and as large as fits, and any other text as its caption.
                var out = [heading()]
                for block in slide.blocks where block != .columnBreak {
                    if case .image(let alt, let url) = block {
                        out.append("  <div class=\"grow stack items-center middle\" style=\"min-height: 0;\"><img class=\"feature\" src=\"\(HTMLEntities.escapeAttribute(url?.absoluteString ?? ""))\" alt=\"\(HTMLEntities.escapeAttribute(alt))\"></div>")
                    } else if case .paragraph(let text) = block {
                        out.append("  <p class=\"muted text-center\">\(inline(text))</p>")
                    } else {
                        out.append(blockHTML(block, indent: "  "))
                    }
                }
                return out.joined(separator: "\n")
            case .imageLeft, .imageRight:
                let side = slide.sideImage
                let photo = "  <div class=\"side-photo\"><img src=\"\(HTMLEntities.escapeAttribute(side.url?.absoluteString ?? ""))\" alt=\"\(HTMLEntities.escapeAttribute(side.alt))\"></div>"
                var text = ["  <div class=\"pad stack gap-lg middle\">"]
                if let title = titleHTML { text.append("    <h2 class=\"slide-title\">\(title)</h2>") }
                text += side.blocks.map { blockHTML($0, indent: "    ") }
                text.append("  </div>")
                let words = text.joined(separator: "\n")
                return slide.layout == .imageLeft ? photo + "\n" + words : words + "\n" + photo
            case .twoColumn:
                let columns = slide.columns
                return heading() + "  <div class=\"grid-2 gap-xl grow two\">\n"
                    + column(columns.left) + "\n" + column(columns.right) + "\n  </div>"
            case .comparison:
                let comparison = slide.comparison
                return heading() + "  <div class=\"grid-2 grow two\">\n" + card(comparison.left, accent: false) + "\n"
                    + card(comparison.right, accent: true) + "\n  </div>"
            case .cards:
                let cards = slide.cards
                let count = max(1, min(cards.items.count, 4))
                var out = heading() + cards.intro.map { blockHTML($0, indent: "  ") + "\n" }.joined()
                out += "  <div class=\"grid-\(max(2, count)) grow items-stretch\">\n"
                out += cards.items.map { card($0, accent: false) }.joined(separator: "\n")
                return out + "\n  </div>"
            case .timeline:
                let timeline = slide.timeline
                var out = heading() + timeline.intro.map { blockHTML($0, indent: "  ") + "\n" }.joined()
                out += "  <div class=\"steps\">\n"
                out += timeline.steps.map { step in
                    var parts = ["    <div class=\"step\">", "      <div class=\"dot\"></div>"]
                    if let label = step.label { parts.append("      <div class=\"step-label\">\(inline(label))</div>") }
                    parts.append("      <div class=\"muted\">\(inline(step.text))</div>")
                    parts.append("    </div>")
                    return parts.joined(separator: "\n")
                }.joined(separator: "\n")
                return out + "\n  </div>"
            case .content:
                return heading() + slide.blocks.filter { $0 != .columnBreak }.map { blockHTML($0, indent: "  ") }.joined(separator: "\n")
            }
        }

        func heading() -> String {
            titleHTML.map { "  <h2 class=\"slide-title\">\($0)</h2>\n" } ?? ""
        }

        func rest(skipping index: Int?, subtitleClass: String) -> [String] {
            slide.blocks.enumerated().compactMap { offset, block in
                if block == .columnBreak { return nil }
                if offset == index {
                    switch block {
                    case .paragraph(let text), .heading(_, let text): return "  <p class=\"\(subtitleClass)\">\(inline(text))</p>"
                    default: break
                    }
                }
                return blockHTML(block, indent: "  ")
            }
        }

        func column(_ blocks: [SlideBlock]) -> String {
            "    <div class=\"stack\">\n" + blocks.map { blockHTML($0, indent: "      ") }.joined(separator: "\n") + "\n    </div>"
        }

        func card(_ item: SlideCardItem, accent: Bool) -> String {
            var out = ["    <div class=\"card stack gap-sm\"\(accent ? " style=\"background: var(--accent-soft); border: 1.5px solid var(--accent);\"" : "")>"]
            if let title = item.title { out.append("      <h4\(accent ? " class=\"accent\"" : "")>\(inline(title))</h4>") }
            out += item.blocks.map { blockHTML($0, indent: "      ") }
            out.append("    </div>")
            return out.joined(separator: "\n")
        }

        func blockHTML(_ block: SlideBlock, indent: String) -> String {
            switch block {
            case .paragraph(let text): return "\(indent)<p>\(inline(text))</p>"
            case .heading(let level, let text):
                let tag = level <= 3 ? "h3" : "h4"
                return "\(indent)<\(tag)>\(inline(text))</\(tag)>"
            case .list(let items): return list(items, indent: indent)
            case .code(let language, let code):
                if DocRichBlock(language: language) != nil {
                    if let url = SlideAssets.url(slide: slide.id, language: language, code: code), let png = pictures[url] {
                        let what = DocRichBlock(language: language) == .chart ? "Chart" : "Diagram"
                        return "\(indent)<img class=\"chart-picture\" src=\"data:image/png;base64,\(png.base64EncodedString())\" alt=\"\(what)\">"
                    }
                }
                return "\(indent)<pre><code>\(HTMLEntities.escapeText(code))</code></pre>"
            case .table(let table): return tableHTML(table, indent: indent)
            case .quote(let text, let attribution):
                var out = "\(indent)<blockquote class=\"stack gap-sm\"><p class=\"quote\" style=\"font-size: var(--text-xl);\">\(inline(text))</p>"
                if let attribution { out += "<div class=\"cite\">\u{2014} \(inline(attribution))</div>" }
                return out + "</blockquote>"
            case .image(let alt, let url):
                return "\(indent)<img class=\"picture\" src=\"\(HTMLEntities.escapeAttribute(url?.absoluteString ?? ""))\" alt=\"\(HTMLEntities.escapeAttribute(alt))\">"
            case .columnBreak: return ""
            }
        }

        func list(_ items: [SlideListItem], indent: String) -> String {
            // Nested by level: each deeper run of items becomes a list inside the item before it.
            var out = ""
            var stack: [(tag: String, level: Int)] = []
            var open = false
            for item in items {
                let tag = item.number != nil ? "ol" : "ul"
                while let top = stack.last, top.level > item.level {
                    out += "</li></\(top.tag)>"
                    stack.removeLast()
                }
                if let top = stack.last, top.level == item.level {
                    out += "</li>"
                } else {
                    let start = item.number.map { $0 != 1 ? " start=\"\($0)\"" : "" } ?? ""
                    out += "<\(tag)\(start)>"
                    stack.append((tag, item.level))
                }
                out += "<li>" + inline(item.text)
                open = true
            }
            while let top = stack.popLast() { out += (open ? "</li>" : "") + "</\(top.tag)>" }
            return indent + out
        }

        func tableHTML(_ table: SlideTable, indent: String) -> String {
            func align(_ column: Int) -> String {
                switch table.alignments[safe: column] {
                case .center?: " style=\"text-align: center;\""
                case .trailing?: " style=\"text-align: right;\""
                default: ""
                }
            }
            var out = "\(indent)<table>"
            if !table.header.isEmpty {
                out += "<thead><tr>" + table.header.enumerated().map { "<th\(align($0))>\(inline($1))</th>" }.joined() + "</tr></thead>"
            }
            out += "<tbody>" + table.rows.map { row in
                "<tr>" + row.enumerated().map { "<td\(align($0))>\(inline($1))</td>" }.joined() + "</tr>"
            }.joined() + "</tbody></table>"
            return out
        }
    }
}

extension HTMLDeckConvert {
    /// The HTML deck for a Markdown deck, its charts and diagrams drawn as the PowerPoint export draws them.
    @MainActor
    static func convert(markdown: String, library: ThemeLibrary = ThemeLibrary.current) async -> String {
        let pictures = await SlideAssets.pictures(for: SlideDeck.parse(markdown))
        return html(fromMarkdown: markdown, pictures: pictures, library: library)
    }
}
