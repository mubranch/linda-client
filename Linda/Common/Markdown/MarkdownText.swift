import SwiftUI

/// Renders Markdown with native views. Blocks come from `Markdown.parse` (remembered per text), inline
/// marks from `Markdown.inline`; runs of plain text blocks share one selectable text view.
struct MarkdownText: View {
    @Environment(Look.self) private var look
    @Environment(\.citationLabels) private var citationLabels
    let blocks: [Block]
    private let groups: [Group]

    typealias Block = Markdown.Block

    init(_ markdown: String) {
        blocks = Markdown.blocks(markdown)
        groups = Self.group(blocks)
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
        VStack(alignment: .leading, spacing: look.density.blockSpacing) {
            ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                switch group {
                case .text(let range):
                    SelectableText(text: attributed(range))
                case .other(let index):
                    view(for: blocks[index])
                }
            }
        }
        .textSelection(.enabled)
        .foregroundStyle(Palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(for block: Block) -> some View {
        switch block {
        case .paragraph(let text):
            Text(inline(text)).font(look.readingFont).exactLineHeight(look.lineHeight, fontSize: look.bodySize)
        case .mathText(let text):
            WebSnippetView(kind: .mathParagraph(text))
        case .table(let table):
            MarkdownTableView(table: table, inline: { inline($0) })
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
            Text(inline(text))
                .font(look.readingFont).foregroundStyle(Palette.secondaryText)
                .padding(.leading, 12)
                .overlay(alignment: .leading) { Rectangle().fill(.separator).frame(width: 3) }
        case .code(let code, let language):
            if language?.lowercased() == "mermaid" {
                WebSnippetView(kind: .mermaid(code))
            } else {
                CodeBlock(code: code, language: language)
            }
        case .rule:
            Divider()
        }
    }

    static func marker(_ ordered: String?, _ checked: Bool?) -> String {
        if let checked { return checked ? "\u{2611}" : "\u{2610}" }
        return ordered ?? "\u{2022}"
    }

    static var citationScheme: String { Markdown.citationScheme }
    static func linkCitations(_ text: String) -> String { Markdown.linkCitations(text) }
    static func parse(_ markdown: String) -> [Block] { Markdown.blocks(markdown) }

    /// Paragraphs, headings and list items as one attributed string, spaced like separate blocks.
    private func attributed(_ range: Range<Int>) -> NSAttributedString {
        let builder = RichTextBuilder(look: look, citationScheme: Self.citationScheme, citationLabels: citationLabels)
        let out = NSMutableAttributedString()
        let spacing = look.density.blockSpacing
        let bodyFont = builder.font(look.bodySize, weight: Look.textWeight, design: look.replyFont.design, family: look.family)
        for index in range {
            let first = index == range.lowerBound
            let before: CGFloat = first ? 0 : (isListContinuation(index) ? 3 : spacing)
            var piece: NSMutableAttributedString
            var style: NSParagraphStyle
            switch blocks[index] {
            case .heading(let level, let text):
                let size = look.headingSize(level)
                piece = builder.inline(text, size: size, weight: Look.headingWeight)
                style = builder.paragraphStyle(lineHeight: (size * 1.35).rounded(), spacingBefore: before)
            case .bullet(let text, let ordered, let level, let checked):
                let nest = CGFloat(level) * 22
                let indent: CGFloat = 34 + nest
                piece = NSMutableAttributedString(string: Self.marker(ordered, checked) + "\t",
                                                  attributes: [.font: bodyFont, .foregroundColor: RichTextBuilder.color("TextPrimary")])
                piece.append(builder.inline(text))
                style = builder.paragraphStyle(lineHeight: look.lineHeight, spacingBefore: before, indent: indent,
                                               firstIndent: (ordered == nil ? 12 : 6) + nest, tab: indent)
            case .paragraph(let text):
                piece = builder.inline(text)
                style = builder.paragraphStyle(lineHeight: look.lineHeight, spacingBefore: before)
            default:
                continue
            }
            if index < range.upperBound - 1 { piece.append(NSAttributedString(string: "\n", attributes: [.font: bodyFont])) }
            let whole = NSRange(location: 0, length: piece.length)
            piece.addAttribute(.paragraphStyle, value: style, range: whole)
            // Centers the glyphs in the taller line, as SwiftUI's exact line height does.
            let offset = max(0, (style.maximumLineHeight - bodyFont.ascender + bodyFont.descender) / 4)
            piece.enumerateAttribute(.baselineOffset, in: whole) { value, sub, _ in
                piece.addAttribute(.baselineOffset, value: ((value as? CGFloat) ?? 0) + offset, range: sub)
            }
            out.append(piece)
        }
        return out
    }

    private func isListContinuation(_ index: Int) -> Bool {
        guard index > 0, case .bullet = blocks[index], case .bullet = blocks[index - 1] else { return false }
        return true
    }

    /// Inline Markdown. Bold renders semibold and inline code slightly smaller, matching desktop chat typography.
    private func inline(_ text: String, size: CGFloat? = nil) -> AttributedString {
        var result = Markdown.inline(text)
        let size = size ?? look.bodySize
        // Last to first, so replacing a citation leaves the earlier runs' ranges valid.
        for run in result.runs.reversed() {
            if let cited = run.link, cited.scheme == Self.citationScheme {
                guard let link = CitationPill.resolved(cited, scheme: Self.citationScheme, labels: citationLabels) else {
                    result.removeSubrange(run.range)
                    continue
                }
                // The source's name, small and grey on a soft fill; clicking opens the source panel.
                let title = CitationPill.title(for: CitationPill.numbers(in: link, scheme: Self.citationScheme), labels: citationLabels)
                var pill = AttributedString("\u{2009}\(title)\u{2009}")
                pill.link = link
                pill.font = .system(size: (size * 0.78).rounded())
                pill.foregroundColor = Palette.secondaryText
                pill.backgroundColor = Color(.secondarySystemFill)
                result.replaceSubrange(run.range, with: AttributedString(" ") + pill)
                continue
            }
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.code) {
                result[run.range].font = .system(size: (size * 0.9).rounded(), design: .monospaced)
                result[run.range].backgroundColor = Palette.text.opacity(0.07)
            } else if intent.contains(.stronglyEmphasized) || run[Markdown.Highlight.self] == true {
                let bold = Look.font(size, weight: Look.strongWeight, design: look.replyFont.design, family: look.family)
                result[run.range].font = intent.contains(.emphasized) ? bold.italic() : bold
            }
            if run[Markdown.Highlight.self] == true { result[run.range].foregroundColor = look.accent }
        }
        return result
    }
}

struct CodeBlock: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let code: String
    let language: String?
    @State private var copied = false

    private var hasLanguage: Bool { !(language ?? "").isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasLanguage {
                HStack(spacing: 6) {
                    Text((language ?? "").lowercased())
                    Spacer(minLength: 8)
                    buttons
                }
                .font(look.captionFont)
                .foregroundStyle(Palette.secondaryText)
                .padding(.leading, 14).padding(.trailing, 10)
                .frame(height: 34)
            }
            ScrollView(.horizontal) {
                Text(highlighted)
                    .font(look.codeFont)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.top, hasLanguage ? 2 : 14).padding(.bottom, 14)
                    .padding(.trailing, hasLanguage ? 0 : 40)
            }
            .scrollIndicators(.never)
        }
        // Without a language there's no header: the buttons sit in the corner, beside the first line.
        .overlay(alignment: .topTrailing) {
            if !hasLanguage {
                HStack(spacing: 6) { buttons }
                    .font(look.captionFont)
                    .foregroundStyle(Palette.secondaryText)
                    .padding(.trailing, 10).padding(.top, 9)
            }
        }
        .background(Palette.text.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.text.opacity(0.08)))
    }

    @ViewBuilder private var buttons: some View {
        if Artifact.isPreviewable(language, code: code) {
            Button {
                app.openArtifact = Artifact(title: Self.title(of: code, language: language), language: language ?? "html", code: code)
            } label: {
                Image(systemName: "play")
            }
            .buttonStyle(HoverButtonStyle())
            .tip("Preview")
            .accessibilityLabel("Preview")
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
            Image(systemName: copied ? "checkmark" : "square.on.square")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(HoverButtonStyle())
        .tip(copied ? "Copied" : "Copy")
        .accessibilityLabel("Copy")
    }

    private var highlighted: AttributedString { SyntaxHighlighter.highlight(code, language: language) }

    /// The page's <title>, or a name from the language.
    static func title(of code: String, language: String?) -> String {
        if let range = code.range(of: #"(?<=<title>)[^<]+"#, options: [.regularExpression, .caseInsensitive]) {
            return String(code[range]).trimmingCharacters(in: .whitespaces)
        }
        return (language ?? "").lowercased().contains("svg") || code.contains("<svg") ? "SVG preview" : "HTML preview"
    }
}
