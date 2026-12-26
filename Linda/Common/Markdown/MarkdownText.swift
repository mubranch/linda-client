import SwiftUI

/// Renders Markdown with native views. Blocks come from `Markdown.parse` (remembered per text), inline
/// marks from `Markdown.inline`; runs of plain text blocks share one selectable text view.
struct MarkdownText: View {
    @Environment(Look.self) private var look
    @Environment(\.citationLabels) private var citationLabels
    /// While a reply streams its sources may not have arrived, so every citation is linked (and shows once
    /// its source does); a finished reply, or any other text, links only numbers it has sources for.
    @Environment(\.replyLive) private var replyLive
    let blocks: [Block]
    private let groups: [Group]
    /// Inside a block quote: gray text, as the quote's own paragraphs are.
    private let quoted: Bool

    typealias Block = Markdown.Block

    init(_ markdown: String, quoted: Bool = false) {
        blocks = Markdown.blocks(markdown)
        groups = Self.group(blocks)
        self.quoted = quoted
    }

    /// Runs of plain text blocks share one selectable text view, so a selection can span paragraphs;
    /// tables, code, math and docs stand on their own.
    private enum Group { case text(Range<Int>), other(Int) }

    private static func group(_ blocks: [Block]) -> [Group] {
        var out: [Group] = []
        for (index, block) in blocks.enumerated() {
            let isText: Bool
            switch block {
            case .paragraph, .heading, .bullet: isText = true
            default: isText = false
            }
            if isText, case .text(let run)? = out.last { out[out.count - 1] = .text(run.lowerBound..<(index + 1)) }
            else { out.append(isText ? .text(index..<(index + 1)) : .other(index)) }
        }
        return out
    }

    var body: some View {
        let block = look.density.blockSpacing
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.offset) { at, group in
                switch group {
                case .text(let range):
                    SelectableText(text: attributed(range)).padding(.top, at == 0 ? 0 : block)
                case .other(let index):
                    view(for: blocks[index]).padding(.top, at == 0 ? 0 : Self.spacing(beforeView: index, in: blocks, block: block))
                }
            }
        }
        .textSelection(.enabled)
        .foregroundStyle(quoted ? Palette.secondaryText : Palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(inline(text)).font(look.readingFont).exactLineHeight(look.lineHeight, fontSize: look.bodySize)
        case .mathText(let text):
            WebSnippetView(kind: .mathParagraph(text))
        case .table(let table):
            // The room in its first and last rows is not added to the space around it: a table is as far from
            // the text over and under it as paragraphs are from each other.
            MarkdownTableView(table: table, inline: { inline($0) }).padding(.vertical, -MarkdownTableView.cellInset)
        case .math(let tex):
            WebSnippetView(kind: .mathBlock(tex))
        case .heading(let level, let text):
            Text(inline(text, size: look.headingSize(level)))
                .font(look.heading(level))
        case .bullet(let text, let ordered, let level, let checked):
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(Self.marker(ordered, checked)).font(look.readingFont).foregroundStyle(Palette.text)
                    .frame(width: ordered == nil ? 14 : 22, alignment: ordered == nil ? .center : .trailing)
                    .padding(.trailing, ordered == nil ? 12 : 6)
                Text(inline(text)).font(look.readingFont).exactLineHeight(look.lineHeight, fontSize: look.bodySize)
            }
            .padding(.leading, (ordered == nil ? 8 : 6) + CGFloat(level) * 22)
        case .quote(let text):
            // The quote's own Markdown, so a quote inside it (>>), a list or code shows as such, as in the web app.
            MarkdownText(text, quoted: true)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(Palette.separator).frame(width: 3) }
        case .code(let code, let language):
            if language?.lowercased() == "mermaid" {
                WebSnippetView(kind: .mermaid(code))
            } else {
                CodeBlock(code: code, language: language)
            }
        case .rule:
            Divider()
        case .image(let url, let alt):
            MarkdownImage(url: url, alt: alt)
        }
    }

    static func marker(_ ordered: String?, _ checked: Bool?) -> String {
        if let checked { return checked ? "\u{2611}" : "\u{2610}" }
        return ordered ?? "\u{2022}"
    }

    static var citationScheme: String { Markdown.citationScheme }
    static func linkCitations(_ text: String, known: Set<Int>? = nil) -> String { Markdown.linkCitations(text, known: known) }
    static func parse(_ markdown: String) -> [Block] { Markdown.blocks(markdown) }

    /// Paragraphs, headings and list items as one attributed string, spaced like separate blocks.
    private func attributed(_ range: Range<Int>) -> NSAttributedString {
        let builder = RichTextBuilder(look: look, citationScheme: Self.citationScheme, citationLabels: citationLabels,
                                      citationsPending: replyLive)
        let out = NSMutableAttributedString()
        let bodyFont = builder.font(look.bodySize, weight: look.replyWeight, design: look.replyFont.design, family: look.replyFamily)
        let textColor = quoted ? RichTextBuilder.secondaryTextColor : RichTextBuilder.textColor
        let color = quoted ? textColor : nil
        /// One paragraph of the text view, on the lines its style gives it.
        func add(_ piece: NSMutableAttributedString, _ style: NSParagraphStyle, last: Bool) {
            // A line break inside a block stays in its paragraph, so the lines keep its indent and add no space.
            piece.mutableString.replaceOccurrences(of: "\n", with: "\u{2028}", options: [], range: NSRange(location: 0, length: piece.length))
            if !last { piece.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont])) }
            let whole = NSRange(location: 0, length: piece.length)
            piece.addAttribute(.paragraphStyle, value: style, range: whole)
            // Centers the glyphs in the taller line, as SwiftUI's exact line height does.
            let offset = max(0, (style.maximumLineHeight - bodyFont.ascender + bodyFont.descender) / 4)
            piece.enumerateAttribute(.baselineOffset, in: whole) { value, sub, _ in
                piece.addAttribute(.baselineOffset, value: ((value as? CGFloat) ?? 0) + offset, range: sub)
            }
            out.append(piece)
        }
        for index in range {
            let before = Self.spacing(before: index, in: blocks, firstOfGroup: index == range.lowerBound,
                                      block: look.density.blockSpacing)
            let last = index == range.upperBound - 1
            // The block a streaming reply is still writing shows its open marks as closed.
            func text(_ text: String) -> String {
                replyLive && index == blocks.count - 1 ? Markdown.closingOpenMarks(text) : text
            }
            switch blocks[index] {
            case .heading(let level, let source):
                let size = look.headingSize(level)
                add(builder.inline(text(source), size: size, weight: look.replyHeadingWeight, color: color),
                    builder.paragraphStyle(lineHeight: (size * 1.3).rounded(), spacingBefore: before), last: last)
            case .bullet(let source, let ordered, let level, let checked):
                let nest = CGFloat(level) * Self.listNest
                let indent = Self.listIndent + nest
                // An item's own paragraphs (after a blank line under it) sit at its text's indent.
                let parts = text(source).components(separatedBy: "\n\n")
                for (at, part) in parts.enumerated() {
                    let piece = NSMutableAttributedString()
                    if at == 0 {
                        piece.append(NSAttributedString(string: Self.marker(ordered, checked) + "\t",
                                                        attributes: [.font: bodyFont, .foregroundColor: textColor]))
                    }
                    piece.append(builder.inline(part, color: color))
                    let style = builder.paragraphStyle(lineHeight: look.lineHeight, spacingBefore: at == 0 ? before : Self.itemParagraphGap,
                                                       indent: indent, firstIndent: at == 0 ? (ordered == nil ? 8 : 4) + nest : indent,
                                                       tab: indent)
                    add(piece, style, last: last && at == parts.count - 1)
                }
            case .paragraph(let source):
                add(builder.inline(text(source), color: color),
                    builder.paragraphStyle(lineHeight: look.lineHeight, spacingBefore: before), last: last)
            default:
                continue
            }
        }
        return out
    }

    /// The space over a block drawn as its own view (a table, code, math, a picture): the space between
    /// paragraphs, or less under a heading, which belongs to what follows it.
    static func spacing(beforeView index: Int, in blocks: [Block], block: CGFloat) -> CGFloat {
        guard index > 0, case .heading = blocks[index - 1] else { return block }
        return (block * 0.67).rounded()
    }

    /// Where a list item's text starts, and how much further each level of nesting is.
    static let listIndent: CGFloat = 28
    static let listNest: CGFloat = 24
    /// Between an item's first line and a paragraph of its own under it.
    static let itemParagraphGap: CGFloat = 4

    /// The space over the text block at `index`, given the space between paragraphs (`block`). Blocks that belong
    /// together sit closer than that and a heading stands further from what came before it:
    /// - items of one list are 3 pt apart, or 8 pt when either runs over several lines or paragraphs;
    /// - a list that follows a line ending in a colon, and whatever follows a heading, is half the space away;
    /// - a heading has up to twice the space over it;
    /// - a change of list kind at the same level (numbers, bullets, tasks) starts a new list, a full space away.
    /// The first block of a text view has only what a heading needs beyond the space already left between views.
    static func spacing(before index: Int, in blocks: [Block], firstOfGroup: Bool, block: CGFloat) -> CGFloat {
        guard index > 0 else { return 0 }
        var gap = block
        switch (blocks[index - 1], blocks[index]) {
        case (.heading, .heading):
            gap = (block * 0.67).rounded()
        case (_, .heading(let level, _)):
            gap = (block * Look.headingLead(level)).rounded()
        case (.heading, _):
            gap = (block * 0.5).rounded()
        case (.bullet(let above, let aboveOrdered, let aboveLevel, let aboveChecked), .bullet(let text, let ordered, let level, let checked)):
            let sameKind = (aboveOrdered == nil) == (ordered == nil) && (aboveChecked == nil) == (checked == nil)
            if level == aboveLevel, !sameKind { break }
            gap = level == aboveLevel && (above.contains("\n") || text.contains("\n")) ? 8 : 3
        case (.paragraph(let lead), .bullet):
            if lead.trimmingCharacters(in: CharacterSet(charactersIn: "*_ \n")).hasSuffix(":") { gap = (block * 0.5).rounded() }
        default:
            break
        }
        // The views of a reply are already `block` apart.
        return firstOfGroup ? max(0, gap - block) : gap
    }

    /// Inline Markdown. Bold renders semibold and inline code slightly smaller, matching desktop chat typography.
    private func inline(_ text: String, size: CGFloat? = nil) -> AttributedString {
        var result = Markdown.inline(text, known: replyLive ? nil : Set(citationLabels.keys))
        let size = size ?? look.bodySize
        // Last to first, so replacing a citation leaves the earlier runs' ranges valid.
        for run in result.runs.reversed() {
            if let cited = run.link, cited.scheme == Self.citationScheme || cited.scheme == Markdown.sourceLinkScheme {
                let link: URL
                let parts: (name: String, more: Int)
                if let page = CitationPill.page(cited) {
                    (link, parts) = (page.url, (page.name, 0))
                } else if let resolved = CitationPill.resolved(cited, scheme: Self.citationScheme, labels: citationLabels) {
                    link = resolved
                    // The source's name, small and grey on a soft fill; clicking opens the source panel.
                    parts = CitationPill.parts(for: CitationPill.numbers(in: resolved, scheme: Self.citationScheme), labels: citationLabels)
                } else {
                    result.removeSubrange(run.range)
                    continue
                }
                let chip = { (text: String) -> AttributedString in
                    var chip = AttributedString("\u{2009}\(text)\u{2009}")
                    chip.link = link
                    chip.font = Look.font(CitationPill.labelSize(in: size), weight: look.replyWeight, design: look.replyFont.design, family: look.replyFamily)
                    chip.foregroundColor = Palette.text
                    chip.backgroundColor = CitationPill.fill
                    return chip
                }
                // The name and, beside it, how many more sources: two chips, as the drawn pills.
                var pill = chip(parts.name)
                if parts.more > 0 { pill += AttributedString("\u{200A}") + chip("+\(parts.more)") }
                result.replaceSubrange(run.range, with: AttributedString(" ") + pill)
                continue
            }
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                result[run.range].font = Font(look.platformCodeFont(size))
                result[run.range].backgroundColor = Palette.text.opacity(0.07)
            } else if intent.contains(.stronglyEmphasized) || run[Markdown.Highlight.self] == true {
                let bold = Look.font(size, weight: look.replyStrongWeight, design: look.replyFont.design, family: look.replyFamily)
                result[run.range].font = intent.contains(.emphasized) ? bold.italic() : bold
            }
            if run[Markdown.Highlight.self] == true { result[run.range].foregroundColor = Palette.text }
            if run[Markdown.Footnote.self] == true {
                result[run.range].font = Look.font((size * 0.72).rounded(), weight: look.replyWeight, design: look.replyFont.design, family: look.replyFamily)
                result[run.range].baselineOffset = (size * 0.38).rounded()
            }
        }
        return result
    }
}

struct CodeBlock: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.replyLive) private var replyLive
    let code: String
    let language: String?
    /// A plain word for the header in place of the language's name, for a list that isn't code ("Secrets").
    var title: String? = nil
    @State private var copied = false

    private var hasLanguage: Bool { !(language ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasLanguage {
                HStack(spacing: 6) {
                    Text(title ?? Self.displayName(language ?? ""))
                    Spacer(minLength: 8)
                    buttons
                }
                .textRole(.smallCode)
                .foregroundStyle(Palette.secondaryText)
                .padding(.leading, 16).padding(.trailing, 12)
                .frame(height: 36)
            }
            ScrollView(.horizontal) {
                Text(highlighted)
                    .font(look.codeFont)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 16)
                    .padding(.top, hasLanguage ? 0 : 14).padding(.bottom, 16)
                    .padding(.trailing, hasLanguage ? 0 : 40)
            }
            .scrollIndicators(.never)
        }
        // Without a language there's no header: the buttons sit in the corner, beside the first line.
        .overlay(alignment: .topTrailing) {
            if !hasLanguage {
                HStack(spacing: 6) { buttons }
                    .textRole(.smallCode)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.trailing, 12).padding(.top, 9)
            }
        }
        // A soft, borderless card with wide corners, as the system's own assistant draws code.
        .background(Palette.codeBackground, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    @ViewBuilder private var buttons: some View {
        if Artifact.isPreviewable(language, code: code) {
            Button {
                app.openArtifact = Artifact(title: Self.title(of: code, language: language), language: language ?? "html", code: code)
            } label: {
                Image(systemName: "play")
            }
            .buttonStyle(HoverButtonStyle())
            .tip("Open preview")
            .accessibilityLabel("Preview")
            .uiTestID("code.preview")
        }
        Button {
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(code, forType: .string)
            #else
            UIPasteboard.general.string = code
            #endif
            copied = true
            Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
        } label: {
            // The word beside the symbol, as a small labelled button.
            HStack(spacing: 6) {
                Text(copied ? "Copied" : "Copy")
                Image(systemName: copied ? "checkmark" : "square.on.square")
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .buttonStyle(HoverButtonStyle())
        .tip("Copy code")
        .accessibilityLabel("Copy")
        .uiTestID("code.copy")
    }

    /// The language as a name: Python, JavaScript, JSON. Unknown ones are capitalized as written.
    static func displayName(_ language: String) -> String {
        let key = language.lowercased()
        let names = ["js": "JavaScript", "javascript": "JavaScript", "ts": "TypeScript", "typescript": "TypeScript",
                     "py": "Python", "sh": "Shell", "bash": "Bash", "zsh": "Zsh", "html": "HTML", "css": "CSS",
                     "json": "JSON", "yaml": "YAML", "yml": "YAML", "xml": "XML", "sql": "SQL", "php": "PHP",
                     "cpp": "C++", "c++": "C++", "csharp": "C#", "cs": "C#", "objc": "Objective-C", "md": "Markdown",
                     "jsx": "JSX", "tsx": "TSX", "svg": "SVG", "toml": "TOML", "ini": "INI", "csv": "CSV"]
        return names[key] ?? key.prefix(1).uppercased() + key.dropFirst()
    }

    private var highlighted: AttributedString { SyntaxHighlighter.highlight(code, language: language, live: replyLive) }

    /// The page's <title>, or a name from the language.
    static func title(of code: String, language: String?) -> String {
        if let range = code.range(of: #"(?<=<title>)[^<]+"#, options: [.regularExpression, .caseInsensitive]) {
            return String(code[range]).trimmingCharacters(in: .whitespaces)
        }
        return (language ?? "").lowercased().contains("svg") || code.contains("<svg") ? "SVG preview" : "HTML preview"
    }
}

/// A Markdown image: loaded from the server with the session (a relative or same-server link, as generated
/// images are) or from the web without it, fitted to the column, opening full screen; its alt text when it can't load.
struct MarkdownImage: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let url: String
    let alt: String
    @State private var data: Data?
    @State private var failed = false

    private static let cache: NSCache<NSString, NSData> = {
        let cache = NSCache<NSString, NSData>()
        cache.totalCostLimit = 64 << 20
        return cache
    }()

    var body: some View {
        Group {
            if let data, let image = ImageFileView.still(data) {
                let size = image.size
                Self.picture(image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: min(size.width, look.columnWidth), maxHeight: min(size.height, 520), alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                    .fullScreenArtifact(alt.isEmpty ? "Image" : alt) { ImageFileView(data: data, isSVG: false) }
                    .accessibilityLabel(alt.isEmpty ? "Image" : alt)
            } else if failed {
                Label(alt.isEmpty ? url : alt, systemImage: "photo")
                    .font(look.readingFont).foregroundStyle(Palette.secondaryText)
            } else {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .fill(Palette.text.opacity(0.06))
                    .frame(width: 240, height: 160)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .uiTestID("markdown.image")
        .task(id: url) { await load() }
    }

    private static func picture(_ image: PlatformImage) -> Image {
        #if os(macOS)
        Image(nsImage: image)
        #else
        Image(uiImage: image)
        #endif
    }

    private func load() async {
        if let hit = Self.cache.object(forKey: url as NSString) { data = hit as Data; return }
        do {
            guard let api = app.api else { failed = true; return }
            let loaded = try await api.markdownImage(url)
            Self.cache.setObject(loaded as NSData, forKey: url as NSString, cost: loaded.count)
            data = loaded
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}
