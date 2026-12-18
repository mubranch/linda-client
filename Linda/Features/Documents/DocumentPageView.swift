import SwiftUI

// A document drawn as a page in its theme (DocumentTheme): its colors, fonts, measure and heading style, a cover,
// callouts and page breaks, at the person's reading size. The same view edits it: with a DocumentEditSession,
// hovering a text outlines it, clicking turns it into a field in its own font, size and color, and a "+" between
// blocks adds a paragraph, a heading or a list. Every change rewrites the Markdown (DocMarkdownEdit).

/// The look of a document's page at the reading size: fonts, sizes and colors from its resolved theme.
struct DocPageStyle {
    let theme: DocResolvedTheme
    /// The body text's size.
    let base: CGFloat

    var text: Color { theme.palette.text.color }
    var muted: Color { theme.palette.muted.color }
    var accent: Color { theme.palette.accent.color }
    var surface: Color { theme.palette.surface.color }
    var hairline: Color { theme.palette.hairline.color }
    /// Linda's own page sits on the app's canvas; a themed page has its own color.
    var background: Color { theme.followsAppearance ? Palette.canvas : theme.palette.background.color }
    var isCaps: Bool { theme.headingStyle == .caps }

    func headingSize(_ level: Int) -> CGFloat {
        let scale: [CGFloat] = isCaps ? [1.3, 1.1, 0.98, 1.0, 0.95, 0.88] : [1.95, 1.5, 1.24, 1.08, 1.0, 0.9]
        return (base * scale[min(max(level, 1), 6) - 1]).rounded()
    }

    func headingWeight(_ level: Int) -> Font.Weight { level == 1 && !isCaps ? .bold : .semibold }

    func headingLook(_ level: Int) -> DocTextLook {
        DocTextLook(face: theme.headingFont, size: headingSize(level), weight: headingWeight(level),
                    color: level == 6 ? muted : text, caps: isCaps && level <= 3)
    }

    var bodyLook: DocTextLook { DocTextLook(face: theme.bodyFont, size: base, weight: .regular, color: text) }
    var codeLook: DocTextLook { DocTextLook(face: .mono, size: (base * 0.88).rounded(), weight: .regular, color: text) }
    var lineSpacing: CGFloat { (base * 0.38).rounded() }

    /// Space before a block, as a gap; headings bring more of their own.
    func gap(before next: DocBlock?, after previous: DocBlock?) -> CGFloat {
        if case .item? = previous?.kind, case .item? = next?.kind { return (base * 0.3).rounded() }
        if previous?.level ?? 0 > 0 || next?.level ?? 0 > 0 { return (base * 0.5).rounded() }
        return (base * 0.8).rounded()
    }

    func headingTopPadding(_ level: Int) -> CGFloat { level <= 2 ? base * 0.9 : base * 0.4 }

    /// Inline Markdown as styled text: strong, emphasis, struck and code spans, and links in the accent color
    /// (which only open while reading).
    func attributed(_ markdown: String, _ look: DocTextLook, links: Bool = true) -> AttributedString {
        var out = AttributedString()
        func add(_ inlines: [DocumentMarkdown.Inline], bold: Bool, italic: Bool, strike: Bool, link: URL?) {
            for inline in inlines {
                switch inline {
                case .text(let s):
                    out += run(look.caps ? s.uppercased() : s, bold: bold, italic: italic, strike: strike, code: false, link: link)
                case .strong(let c): add(c, bold: true, italic: italic, strike: strike, link: link)
                case .emphasis(let c): add(c, bold: bold, italic: true, strike: strike, link: link)
                case .strike(let c): add(c, bold: bold, italic: italic, strike: true, link: link)
                case .code(let s): out += run(s, bold: bold, italic: false, strike: strike, code: true, link: link)
                case .link(let c, let url): add(c, bold: bold, italic: italic, strike: strike, link: URL(string: url) ?? link)
                case .image(let alt, _): out += run(alt.isEmpty ? "Image" : alt, bold: bold, italic: true, strike: strike, code: false, link: link)
                case .lineBreak: out += AttributedString("\n")
                }
            }
        }
        func run(_ s: String, bold: Bool, italic: Bool, strike: Bool, code: Bool, link: URL?) -> AttributedString {
            var piece = AttributedString(s)
            var font = code ? Font.system(size: look.size * 0.9, weight: bold ? .semibold : .regular, design: .monospaced)
                : SlideTheme.font(look.face, size: look.size, weight: bold && look.weight == .regular ? .semibold : look.weight)
            if italic { font = font.italic() }
            if look.tabular { font = font.monospacedDigit() }
            piece.font = font
            piece.foregroundColor = link != nil ? accent : look.color
            if code { piece.backgroundColor = surface }
            if strike { piece.strikethroughStyle = .single }
            if let link, links { piece.link = link }
            return piece
        }
        add(DocumentMarkdown.parseInlines(markdown), bold: false, italic: false, strike: false, link: nil)
        return out
    }
}

/// How a text is set, so the field that edits it can match.
struct DocTextLook: Equatable {
    var face: SlideFont
    var size: CGFloat
    var weight: Font.Weight
    var color: Color
    var caps = false
    /// Figures of equal width, for numbers in tables.
    var tabular = false
    var alignment: TextAlignment = .leading

    var font: Font {
        let font = SlideTheme.font(face, size: size, weight: weight)
        return tabular ? font.monospacedDigit() : font
    }

    var frameAlignment: Alignment {
        switch alignment {
        case .center: .center
        case .trailing: .trailing
        default: .leading
        }
    }
}

// MARK: - Page

/// A document as a page in its theme; while the model writes it, the page follows the end so the newest text
/// stays in view. With a session, its texts can be edited in place.
struct DocumentPageView: View {
    @Environment(Look.self) private var look
    @Environment(\.colorScheme) private var scheme
    let markdown: String
    var title: String?
    var streaming = false
    var session: DocumentEditSession?
    /// The person's reading size, or a fixed one (a Library thumbnail).
    var bodySize: CGFloat?
    /// The document's comments, drawn floating beside the text (the latest version in the panel).
    var comments: DocCommentsContext?
    @State private var commentsUI = DocCommentsUI()

    var body: some View {
        let page = session?.page ?? DocumentPage.parse(markdown, title: title)
        let theme = DocResolvedTheme.resolve(page.theme, dark: scheme == .dark, library: SlideThemeStore.shared.library)
        let style = DocPageStyle(theme: theme, base: bodySize ?? max(look.bodySize, 14))
        let layout = comments.map {
            DocCommentLayout(threads: $0.store.threads(for: $0.documentId), page: page, active: commentsUI.openThread,
                             draft: commentsUI.composer?.anchor)
        }
        let darkPage = theme.followsAppearance ? scheme == .dark : theme.palette.background.isDark
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    DocPageContent(page: page, style: style, session: session)
                        .frame(maxWidth: CGFloat(theme.measure.points), alignment: .leading)
                        .transformAnchorPreference(key: DocBlockBoundsKey.self, value: .bounds) { $0[DocBlockBoundsKey.column] = $1 }
                        .environment(\.docCommentHighlights, layout?.highlights ?? [:])
                        .environment(\.docCommentsUI, comments == nil ? nil : commentsUI)
                        .environment(\.docCommentDarkPage, darkPage)
                        .padding(.horizontal, 40)
                        .padding(.top, 32)
                        .padding(.bottom, 48)
                        .frame(maxWidth: .infinity)
                    Color.clear.frame(height: 1).id("end")
                }
                .background {
                    // A click on the page between texts closes the open field (and a comment's card).
                    if let session {
                        Color.clear.contentShape(Rectangle()).onTapGesture {
                            session.commit()
                            session.choosing = nil
                            commentsUI.dismiss()
                        }
                    }
                }
                .overlayPreferenceValue(DocBlockBoundsKey.self) { bounds in
                    if let comments, let layout {
                        DocCommentLayer(context: comments, ui: commentsUI, layout: layout, page: page, session: session, bounds: bounds,
                                        onDarkPage: darkPage)
                    }
                }
                .onContinuousHover { phase in
                    guard comments != nil else { return }
                    switch phase {
                    case .active(let point): commentsUI.pointer = point
                    case .ended: commentsUI.pointer = nil
                    }
                }
            }
            #if os(iOS)
            .onScrollGeometryChange(for: CGRect.self) { $0.visibleRect } action: { _, now in
                if comments != nil { commentsUI.visible = now }
            }
            #endif
            .overlay(alignment: .topTrailing) {
                if let comments, let layout { DocDetachedComments(context: comments, ui: commentsUI, threads: layout.detached) }
            }
            .onChange(of: markdown) { _, _ in
                if streaming { proxy.scrollTo("end", anchor: .bottom) }
            }
        }
        .background(style.background)
        .modifier(PageAppearance(theme: theme))
        .uiTestID("document.page")
    }
}

/// A page with colors of its own draws the system's controls (the text cursor, scroll bars) to suit it.
private struct PageAppearance: ViewModifier {
    let theme: DocResolvedTheme
    func body(content: Content) -> some View {
        if theme.followsAppearance { content } else { content.environment(\.colorScheme, theme.palette.background.isDark ? .dark : .light) }
    }
}

/// The page's cover and blocks, with the gaps between them (where "+" adds a block while editing).
struct DocPageContent: View {
    let page: DocumentPage
    let style: DocPageStyle
    let session: DocumentEditSession?

    var body: some View {
        let blocks = page.visibleBlocks
        VStack(alignment: .leading, spacing: 0) {
            if let cover = page.cover {
                DocCoverView(cover: cover, style: style, session: session)
                    .anchorPreference(key: DocBlockBoundsKey.self, value: .bounds) { [DocBlockBoundsKey.cover: $0] }
                    .modifier(DocCommentMenu(block: nil, page: page, session: session))
            }
            if session != nil {
                // Above the first block it takes no room, so the page reads as it does without editing.
                DocInsertGap(after: -1, height: blocks.isEmpty ? style.base * 2 : 0, style: style, session: session)
            }
            ForEach(Array(blocks.enumerated()), id: \.element.id) { n, block in
                DocBlockView(block: block, style: style, session: session)
                    .anchorPreference(key: DocBlockBoundsKey.self, value: .bounds) { [block.id: $0] }
                    .modifier(DocCommentMenu(block: block.id, page: page, session: session))
                let next = blocks[safe: n + 1]
                if next != nil || session != nil {
                    DocInsertGap(after: block.id, height: style.gap(before: next, after: block), style: style, session: session,
                                 allowsAdding: !(isItem(block) && next.map(isItem) == true))
                }
            }
        }
    }

    private func isItem(_ block: DocBlock) -> Bool {
        if case .item = block.kind { return true }
        return false
    }
}

// MARK: - Cover

private struct DocCoverView: View {
    let cover: DocCover
    let style: DocPageStyle
    let session: DocumentEditSession?

    var body: some View {
        let titleLook = DocTextLook(face: style.theme.headingFont, size: (style.base * 2.6).rounded(), weight: .bold, color: style.text)
        let subtitleLook = DocTextLook(face: style.theme.headingFont, size: (style.base * 1.3).rounded(), weight: .regular, color: style.muted)
        let metaLook = DocTextLook(face: style.theme.bodyFont, size: (style.base * 0.92).rounded(), weight: .regular, color: style.muted)
        VStack(alignment: .leading, spacing: 0) {
            if let title = cover.title {
                DocEditableText(element: .cover(.title), text: title.text, look: titleLook, style: style, session: session)
            } else if let fallback = cover.fallbackTitle {
                Text(fallback).font(titleLook.font).foregroundStyle(style.text)
            }
            if let subtitle = cover.subtitle {
                DocEditableText(element: .cover(.subtitle), text: subtitle.text, look: subtitleLook, style: style, session: session)
                    .padding(.top, style.base * 0.6)
            }
            Capsule().fill(style.accent).frame(width: 44, height: 4).padding(.vertical, style.base * 1.4)
            HStack(spacing: 8) {
                if let author = cover.author {
                    DocEditableText(element: .cover(.author), text: author.text, look: metaLook, style: style, session: session)
                        .fixedSize(horizontal: session?.editing != .cover(.author), vertical: false)
                }
                if cover.author != nil, cover.date != nil { Text("·").font(metaLook.font).foregroundStyle(style.muted) }
                if let date = cover.date {
                    DocEditableText(element: .cover(.date), text: date.text, look: metaLook, style: style, session: session)
                        .fixedSize(horizontal: session?.editing != .cover(.date), vertical: false)
                }
            }
        }
        .padding(.top, style.base * 3)
        .padding(.bottom, style.base * 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(style.hairline).frame(height: 1) }
        .padding(.bottom, style.base * 1.2)
        .uiTestID("document.cover")
    }
}

// MARK: - Blocks

private struct DocBlockView: View {
    let block: DocBlock
    let style: DocPageStyle
    let session: DocumentEditSession?

    var body: some View {
        content
            .padding(.leading, CGFloat(block.level) * style.base * 1.5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .uiTestID("document.block.\(block.id)")
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .heading(let level, let text):
            heading(level, text)
        case .paragraph(let text):
            DocEditableText(element: .block(block.id), text: text.text, look: style.bodyLook, style: style, session: session)
        case .item(let item):
            listItem(item)
        case .quote(let quote):
            if let kind = quote.callout { callout(kind, quote) } else { plainQuote(quote) }
        case .code(let language, let text) where DocExtraBlock(language: language) != nil:
            let extra = DocExtraBlock(language: language)
            DocSourceBlock(element: .block(block.id), kind: extra == .latex ? .latex : .csv, source: text.text, style: style,
                           session: session) { source in
                if extra == .latex { DocLatexView(source: source, style: style) } else { DocCSVView(source: source, style: style) }
            }
        case .code(let language, let text):
            switch DocRichBlock(language: language) {
            case .chart?:
                DocSourceBlock(element: .block(block.id), kind: .chart, source: text.text, style: style, session: session) { source in
                    DocPageChart(source: source, style: style)
                }
            case .mermaid?:
                DocSourceBlock(element: .block(block.id), kind: .mermaid, source: text.text, style: style, session: session) { source in
                    DocDiagramView(source: source, style: style.diagramStyle, textSize: (style.base * 0.85).rounded(),
                                   placeholderHeight: style.base * 9)
                }
            case nil:
                code(language, text)
            }
        case .table(let table):
            DocTableView(block: block.id, table: table, style: style, session: session)
        case .figure(let figure):
            DocFigureView(block: block.id, figure: figure, style: style, session: session,
                          column: CGFloat(style.theme.measure.points) - CGFloat(block.level) * style.base * 1.5)
        case .rule:
            Rectangle().fill(style.hairline).frame(height: 1).padding(.vertical, style.base * 0.6)
        case .pageBreak:
            HStack(spacing: 8) {
                line
                Text("Page break").font(.system(size: 10, weight: .medium)).foregroundStyle(style.muted).fixedSize()
                line
            }
            .padding(.vertical, style.base * 0.5)
            .accessibilityLabel("Page break")
        case .pending(let intent):
            DocPendingBlock(intent: intent, style: style)
        }
    }

    private var line: some View {
        Rectangle().fill(style.hairline).frame(height: 1)
            .mask(HStack(spacing: 3) { ForEach(0..<80, id: \.self) { _ in Rectangle().frame(width: 4) } })
    }

    @ViewBuilder private func heading(_ level: Int, _ text: DocText) -> some View {
        let look = style.headingLook(level)
        let field = DocEditableText(element: .block(block.id), text: text.text, look: look, style: style, session: session)
        Group {
            switch style.theme.headingStyle {
            case .rule where level <= 2:
                VStack(alignment: .leading, spacing: style.base * 0.35) {
                    field
                    Rectangle().fill(style.hairline).frame(height: 1)
                }
            case .accentBar where level <= 2:
                HStack(alignment: .top, spacing: style.base * 0.6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(style.accent).frame(width: 4)
                    field
                }
                .fixedSize(horizontal: false, vertical: true)
            default:
                field
            }
        }
        .padding(.top, style.headingTopPadding(level))
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func listItem(_ item: DocListItem) -> some View {
        let look = style.bodyLook
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Group {
                if let checked = item.checked {
                    Button { session?.toggleTask(block.id) } label: {
                        Image(systemName: checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: look.size * 0.9))
                            .foregroundStyle(checked ? style.accent : style.muted)
                    }
                    .buttonStyle(.plain)
                    .focusable(false)
                    .uiTestID("document.task.\(block.id)")
                } else if item.ordered {
                    Text("\(item.number).").font(look.font.monospacedDigit()).foregroundStyle(style.muted)
                } else {
                    Text(["\u{2022}", "\u{25E6}", "\u{25AA}"][block.level % 3]).font(look.font).foregroundStyle(style.muted)
                }
            }
            .frame(width: item.ordered ? look.size * 1.6 : look.size * 1.1, alignment: item.ordered ? .trailing : .center)
            .padding(.trailing, look.size * 0.5)
            DocEditableText(element: .block(block.id), text: item.text.text, look: look, style: style, session: session,
                            dimmed: item.checked == true)
        }
    }

    private func callout(_ kind: DocCalloutKind, _ quote: DocQuote) -> some View {
        let color = style.theme.calloutColor(kind).color
        let titleLook = DocTextLook(face: style.theme.bodyFont, size: style.base * 0.95, weight: .semibold, color: color)
        return VStack(alignment: .leading, spacing: style.base * 0.45) {
            HStack(spacing: 6) {
                Image(systemName: kind.symbol).font(.system(size: style.base * 0.9, weight: .semibold)).foregroundStyle(color)
                if let title = quote.title {
                    DocEditableText(element: .calloutTitle(block.id), text: title.text, look: titleLook, style: style, session: session)
                } else {
                    Text(kind.label).font(titleLook.font).foregroundStyle(color)
                }
            }
            ForEach(Array(quote.paragraphs.enumerated()), id: \.offset) { n, paragraph in
                DocEditableText(element: .quote(block.id, n), text: paragraph.text, look: style.bodyLook, style: style, session: session)
            }
        }
        .padding(.vertical, style.base * 0.7)
        .padding(.horizontal, style.base * 0.9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.theme.calloutFill(kind).color, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 6, style: .continuous).fill(color).frame(width: 4)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(kind.label)
    }

    private func plainQuote(_ quote: DocQuote) -> some View {
        var look = style.bodyLook
        look.color = style.muted
        return VStack(alignment: .leading, spacing: style.base * 0.5) {
            ForEach(Array(quote.paragraphs.enumerated()), id: \.offset) { n, paragraph in
                DocEditableText(element: .quote(block.id, n), text: paragraph.text, look: look, style: style, session: session)
            }
        }
        .padding(.leading, style.base * 0.9)
        .overlay(alignment: .leading) { Rectangle().fill(style.hairline).frame(width: 3) }
    }

    private func code(_ language: String, _ text: DocText) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !language.isEmpty {
                Text(language.lowercased()).font(.system(size: 11, weight: .medium)).foregroundStyle(style.muted)
            }
            DocEditableText(element: .block(block.id), text: text.text, look: style.codeLook, style: style, session: session,
                            code: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(style.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// A table in the theme: a tinted header, faint stripes, hairlines between rows; each column aligned as the
/// Markdown says (numbers on the right, in figures of equal width, when it doesn't); a `Table:` caption above;
/// a table too wide for the page scrolls sideways instead of squeezing its columns.
private struct DocTableView: View {
    let block: Int
    let table: DocTable
    let style: DocPageStyle
    let session: DocumentEditSession?
    @State private var available: CGFloat?

    var body: some View {
        let size = (style.base * 0.9).rounded()
        let widths = naturalWidths(size: size)
        let room = available ?? CGFloat(style.theme.measure.points)
        let wide = widths.reduce(0, +) > room + 1
        VStack(alignment: .leading, spacing: style.base * 0.5) {
            if let caption = table.caption {
                let look = DocTextLook(face: style.theme.bodyFont, size: (style.base * 0.86).rounded(), weight: .semibold, color: style.muted)
                DocEditableText(element: .caption(block, 0), text: caption.text, look: look, style: style, session: session)
            }
            Group {
                if wide {
                    ScrollView(.horizontal) {
                        grid(size: size, widths: widths).fixedSize(horizontal: true, vertical: false)
                    }
                    .scrollIndicators(.automatic)
                } else {
                    grid(size: size, widths: nil)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
        }
    }

    private func grid(size: CGFloat, widths: [CGFloat]?) -> some View {
        let numeric = table.numericColumns
        return Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(table.header.enumerated()), id: \.offset) { column, cell in
                    self.cell(cell, row: 0, column: column, width: widths?[safe: column],
                              look: look(size: size, weight: .semibold, column: column, numeric: false))
                        .background(style.surface)
                        .overlay(alignment: .bottom) { Rectangle().fill(style.text.opacity(0.28)).frame(height: 1) }
                }
            }
            ForEach(Array(table.rows.enumerated()), id: \.offset) { r, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { column, cell in
                        self.cell(cell, row: r + 1, column: column, width: widths?[safe: column],
                                  look: look(size: size, weight: .regular, column: column, numeric: numeric[safe: column] == true))
                            .background(r % 2 == 1 ? style.surface.opacity(0.45) : Color.clear)
                            .overlay(alignment: .bottom) {
                                if r < table.rows.count - 1 { Rectangle().fill(style.hairline).frame(height: 0.5) }
                            }
                    }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(style.hairline, lineWidth: 1))
        .fixedSize(horizontal: false, vertical: true)
    }

    private func look(size: CGFloat, weight: Font.Weight, column: Int, numeric: Bool) -> DocTextLook {
        var look = DocTextLook(face: style.theme.bodyFont, size: size, weight: weight, color: style.text)
        look.tabular = numeric || table.numericColumns[safe: column] == true
        switch table.alignment(column) {
        case .right: look.alignment = .trailing
        case .center: look.alignment = .center
        default: break
        }
        return look
    }

    private func cell(_ cell: DocText, row: Int, column: Int, width: CGFloat?, look: DocTextLook) -> some View {
        DocEditableText(element: .cell(block, row: row, column: column), text: cell.text, look: look, style: style, session: session)
            .padding(.horizontal, style.base * 0.7)
            .padding(.vertical, style.base * 0.42)
            .frame(width: width)
            .frame(maxWidth: width == nil ? .infinity : nil, maxHeight: .infinity, alignment: Alignment(horizontal: look.frameAlignment.horizontal, vertical: .top))
    }

    /// Each column's width when nothing wraps, within reason, to tell whether the table fits the page.
    private func naturalWidths(size: CGFloat) -> [CGFloat] {
        let rows = [table.header] + table.rows
        return table.header.indices.map { column in
            let longest = rows.compactMap { $0[safe: column] }.map { DocumentMarkdown.plainText(DocumentMarkdown.parseInlines($0.text)).count }.max() ?? 0
            return min(max(CGFloat(longest) * size * 0.56 + style.base * 1.4, 56), 320)
        }
    }
}

/// The kind of drawn block a fenced block's language asks for.
enum DocSourceKind {
    case chart, mermaid, latex, csv

    var label: String {
        switch self {
        case .chart: "Chart data"
        case .mermaid: "Diagram (Mermaid)"
        case .latex: "Formula (LaTeX)"
        case .csv: "Table data (CSV)"
        }
    }

    var help: String {
        switch self {
        case .chart: "Edit the chart's data"
        case .mermaid: "Edit the diagram"
        case .latex: "Edit the formula"
        case .csv: "Edit the table's data"
        }
    }
}

/// A block drawn from its source, a chart or a diagram: clicking it opens the source in a code field, with the
/// drawing under it following the draft, and closing the field draws the new source.
private struct DocSourceBlock<Content: View>: View {
    let element: DocElement
    let kind: DocSourceKind
    /// The block's source as the page has it.
    let source: String
    let style: DocPageStyle
    let session: DocumentEditSession?
    @ViewBuilder let content: (String) -> Content

    var body: some View {
        if let session, session.editing == element {
            VStack(alignment: .leading, spacing: style.base * 0.7) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(kind.label).font(.system(size: 11, weight: .medium)).foregroundStyle(style.muted)
                    DocField(session: session, look: style.codeLook, code: true, style: style)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(style.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                content(session.draft)
                    .allowsHitTesting(false)
            }
        } else if let session {
            let hovered = session.hovered == element
            Button { session.begin(element) } label: {
                content(source)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusable(false)
            .overlay {
                if hovered {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                        .padding(-6)
                        .allowsHitTesting(false)
                }
            }
            .onHover { inside in
                if inside { session.hovered = element } else if session.hovered == element { session.hovered = nil }
            }
            .help(kind.help)
            .uiTestID("document.text.\(element.name)")
        } else {
            content(source)
        }
    }
}

/// A chart on the page, or a quiet card while its spec can't be read.
private struct DocPageChart: View {
    let source: String
    let style: DocPageStyle

    var body: some View {
        if let chart = DocChart.parse(source) {
            DocChartView(chart: chart, look: style.chartLook)
        } else {
            DocChartPlaceholder(look: style.chartLook)
        }
    }
}

extension DocPageStyle {
    /// Charts in the page's theme, their text a little smaller than the body's.
    var chartLook: DocChartLook {
        DocChartLook(palette: theme.palette, headingFont: theme.headingFont, bodyFont: theme.bodyFont, size: (base * 0.95).rounded())
    }

    /// Diagrams in the page's theme, at a fixed size so a diagram looks the same in every export.
    var diagramStyle: DiagramStyle { DiagramStyle(palette: theme.palette, font: theme.bodyFont, fontSize: 15) }
}

// MARK: - Editable text

/// A text on the page: plain styled text while reading; while editing, outlined under the pointer, and a
/// field in the same font, size and color once clicked.
struct DocEditableText: View {
    let element: DocElement
    let text: String
    let look: DocTextLook
    let style: DocPageStyle
    let session: DocumentEditSession?
    var dimmed = false
    var code = false
    @Environment(\.docCommentHighlights) private var commentHighlights
    @Environment(\.docCommentDarkPage) private var darkPage

    var body: some View {
        if let session, session.editing == element {
            DocField(session: session, look: look, code: code, style: style)
        } else {
            let attributed = code ? AttributedString(text) : style.attributed(text, look, links: session == nil)
            let shown = Text(attributed.highlighting(commentHighlights[element], onDarkPage: darkPage))
                .font(look.font)
                .foregroundStyle(look.color.opacity(dimmed ? 0.55 : 1))
                .lineSpacing(code ? 3 : style.lineSpacing)
                .tracking(look.caps ? look.size * 0.08 : 0)
                .multilineTextAlignment(look.alignment)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: code ? nil : .infinity, alignment: look.frameAlignment)
            if let session {
                let hovered = session.hovered == element
                // A plain button rather than a tap gesture: it also takes the automation hook's synthetic clicks.
                Button { session.begin(element) } label: {
                    shown
                        .frame(minWidth: 24, minHeight: look.size, alignment: look.frameAlignment)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .overlay {
                    if hovered {
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                            .padding(-4)
                            .allowsHitTesting(false)
                    }
                }
                .onHover { inside in
                    if inside { session.hovered = element } else if session.hovered == element { session.hovered = nil }
                }
                .accessibilityLabel(text.isEmpty ? "Empty text" : text)
                .uiTestID("document.text.\(element.name)")
            } else if code {
                ScrollView(.horizontal) { shown.textSelection(.enabled) }.scrollIndicators(.never)
            } else {
                shown.textSelection(.enabled)
            }
        }
    }
}

/// The field over a text while it's edited, or for a block being added: the text's own font, size and color.
private struct DocField: View {
    let session: DocumentEditSession
    let look: DocTextLook
    let code: Bool
    let style: DocPageStyle
    @FocusState private var focused: Bool
    @Environment(\.docCommentsUI) private var commentsUI
    @State private var selection: SwiftUI.TextSelection?

    private var draft: Binding<String> {
        Binding(get: { session.draft }, set: { value in
            // A Return typed on a touch keyboard: a list item adds the next one, anything else closes.
            if !code, value.hasSuffix("\n"), !session.draft.hasSuffix("\n") {
                session.draft = String(value.dropLast())
                session.submit()
            } else {
                session.draft = value
            }
        })
    }

    var body: some View {
        Group {
            if code {
                TextEditor(text: draft, selection: $selection)
                    .font(look.font)
                    .foregroundStyle(look.color)
                    .scrollContentBackground(.hidden)
                    .scrollDisabled(true)
                    .frame(minHeight: CGFloat(max(session.draft.components(separatedBy: "\n").count, 1)) * (look.size * 1.32) + 8)
            } else {
                TextField("", text: draft, selection: $selection, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(look.font)
                    .foregroundStyle(look.color)
                    .multilineTextAlignment(look.alignment)
                    .lineSpacing(style.lineSpacing)
                    .lineLimit(1...)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .background {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(style.background.opacity(0.0001))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2))
                .padding(-2)
        }
        .padding(.horizontal, -4)
        .focused($focused)
        .onKeyPress(keys: [.return], phases: .down) { press in
            if press.modifiers.contains(.command) { session.commit(); return .handled }
            // Return types a line in code, and Option-Return breaks the line in other texts.
            if code || press.modifiers.contains(.option) { return .ignored }
            session.submit()
            return .handled
        }
        .onKeyPress(.escape) { session.cancel(); return .handled }
        .onChange(of: selection) { _, now in reportSelection(now) }
        .onKeyPress(keys: [.tab], phases: .down) { press in
            if code { return .ignored }
            session.move(press.modifiers.contains(.shift) ? -1 : 1)
            return .handled
        }
        .onKeyPress(keys: [.delete], phases: .down) { _ in session.deleteEmptyItem() ? .handled : .ignored }
        .task {
            // Focus once the field is in the window.
            try? await Task.sleep(for: .milliseconds(30))
            focused = true
        }
        .onChange(of: focused) { _, now in
            // Clicking elsewhere keeps what was typed.
            if !now, session.editing != nil || session.inserting != nil { session.commit() }
        }
        #if os(iOS)
        .background {
            if let ui = commentsUI {
                DocCommentEditMenuHook(token: selection.hashValue) {
                    ui.startComment(block: nil, page: session.page, session: session, useSelection: true)
                }
            }
        }
        #endif
        .uiTestID("document.field")
    }

    /// Tells the page's comments what's selected, so a comment can be anchored to it.
    private func reportSelection(_ selection: SwiftUI.TextSelection?) {
        guard let ui = commentsUI, let element = session.editing else { return }
        let text = session.draft
        guard let selection, case .selection(let range) = selection.indices, !range.isEmpty,
              range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex,
              !text[range].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if ui.selection?.element == element { ui.selection = nil }
            return
        }
        ui.selection = DocCommentSelection(element: element, before: String(text[..<range.lowerBound]), selected: String(text[range]),
                                           isCode: code)
    }
}

// MARK: - Adding blocks

/// The space between two blocks. While editing, the pointer over it shows a "+" that offers a paragraph, a
/// heading or a list to add there; the new block's field opens in its place. It's as tall as the gap is when
/// reading (the "+" and the area it answers to sit over it), so the page doesn't move. On iPhone the "+" shows
/// only under the text being edited.
private struct DocInsertGap: View {
    let after: Int
    let height: CGFloat
    let style: DocPageStyle
    let session: DocumentEditSession?
    var allowsAdding = true
    @State private var hovering = false

    var body: some View {
        if let session, session.inserting?.after == after, let kind = session.inserting?.kind {
            newBlock(kind, session: session)
                .padding(.vertical, height / 2 + 2)
        } else if let session, allowsAdding {
            let shows = hovering || session.choosing == after || touchShowsPlus(session)
            Color.clear
                .frame(height: height)
                .overlay(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Color.clear
                            .frame(height: max(height, 12))
                            .contentShape(Rectangle())
                            .onHover { hovering = $0 }
                        if shows {
                            Rectangle().fill(Color.accentColor.opacity(session.choosing == after ? 0.5 : 0.25)).frame(height: 1)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                            Button {
                                session.commit()
                                session.choosing = session.choosing == after ? nil : after
                            } label: {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Color.white)
                                    .frame(width: 18, height: 18)
                                    .background(Color.accentColor, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: -26)
                            .help("Add a block here")
                            .accessibilityLabel("Add a block")
                            .uiTestID("document.add.\(after)")
                        }
                    }
                }
                .overlay(alignment: .topLeading) {
                    if session.choosing == after { chooser(session).offset(y: max(height, 12) / 2 + 6) }
                }
                .zIndex(session.choosing == after ? 1 : 0)
        } else {
            Color.clear.frame(height: height)
        }
    }

    /// On iPhone (no pointer to hover with), the gap under the text being edited shows its "+".
    private func touchShowsPlus(_ session: DocumentEditSession) -> Bool {
        #if os(iOS)
        if case .block(let b)? = session.editing { return b == after }
        return false
        #else
        false
        #endif
    }

    /// The kinds of block to add, in a small card like the Search palette's.
    private func chooser(_ session: DocumentEditSession) -> some View {
        HStack(spacing: 2) {
            ForEach(DocNewBlock.allCases, id: \.self) { kind in
                Button { session.beginInsert(kind, after: after) } label: {
                    Label(kind.label, systemImage: kind.symbol)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle())
                .uiTestID("document.add.\(kind.rawValue)")
            }
        }
        .padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .background(Palette.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
        .fixedSize()
    }

    @ViewBuilder private func newBlock(_ kind: DocNewBlock, session: DocumentEditSession) -> some View {
        switch kind {
        case .heading:
            DocField(session: session, look: style.headingLook(2), code: false, style: style)
                .padding(.top, style.headingTopPadding(2))
        case .paragraph:
            DocField(session: session, look: style.bodyLook, code: false, style: style)
        case .bullets, .numbers:
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                Text(kind == .numbers ? "1." : "\u{2022}").font(style.bodyLook.font).foregroundStyle(style.muted)
                    .frame(width: kind == .numbers ? style.base * 1.6 : style.base * 1.1, alignment: kind == .numbers ? .trailing : .center)
                    .padding(.trailing, style.base * 0.5)
                DocField(session: session, look: style.bodyLook, code: false, style: style)
            }
        }
    }
}

/// A section the model is still to write: a quiet "Writing…" line with what it will cover, until its text arrives.
private struct DocPendingBlock: View {
    let intent: String
    let style: DocPageStyle

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08)) { context in
            let phase = (sin(context.date.timeIntervalSinceReferenceDate * 2.4) + 1) / 2
            HStack(spacing: 10) {
                Circle().fill(style.accent).frame(width: 7, height: 7).opacity(0.35 + 0.5 * phase)
                Text(intent.isEmpty ? "Writing…" : "Writing · \(intent)")
                    .font(.system(size: style.base * 0.85)).italic()
                    .foregroundStyle(style.muted)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, style.base * 0.7)
            .padding(.horizontal, style.base * 0.9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(style.hairline, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
        .accessibilityLabel(intent.isEmpty ? "Writing" : "Writing: \(intent)")
        .uiTestID("document.pending")
    }
}
