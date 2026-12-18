import Foundation

// A slide deck the model writes as Markdown: slides separated by a line of `---`, each slide's first
// `#` or `##` heading its title, an optional `<!-- layout: ... -->` hint, and speaker notes in a
// `<!-- notes: ... -->` comment or after a line starting `Notes:`. The front matter can set the deck's
// theme and a slide's comments its own look (see SlideTheme.swift), several keys to a comment separated by
// `;`, as in `<!-- layout: big-number; background: #111 -->`. The parser is forgiving, since it runs on
// every streamed chunk: an unclosed code fence, a half-written table or list still parse.

/// A parsed slide deck.
nonisolated struct SlideDeck: Equatable, Sendable {
    var slides: [Slide]
    /// The front matter's `title:`, else the first slide's title.
    var title: String?
    /// The front matter's theme; every slide carries a copy, so a slide draws on its own.
    var theme: SlideThemeSpec

    init(slides: [Slide] = [], title: String? = nil, theme: SlideThemeSpec = SlideThemeSpec()) {
        self.slides = slides
        self.title = title
        self.theme = theme
    }

    static let empty = SlideDeck()

    /// Parses a deck from Markdown. Never fails: anything it doesn't recognize is shown as text.
    static func parse(_ markdown: String) -> SlideDeck {
        SlideDeckParser.parse(markdown)
    }
}

/// One slide.
nonisolated struct Slide: Equatable, Sendable, Identifiable {
    /// The slide's position in the deck, from 0.
    var id: Int
    var title: String?
    var layout: SlideLayout
    /// The body, without the title, hints and notes.
    var blocks: [SlideBlock]
    /// Speaker notes, not shown on the slide; empty when there are none.
    var notes: String
    /// The slide's own background, accent, alignment and inversion, from its comments.
    var style = SlideStyle()
    /// The deck's theme.
    var theme = SlideThemeSpec()
    /// Where the slide's parts are in the deck's Markdown, for editing the rendered slide.
    var source = SlideSource()

    /// For a two-column slide, the left and right columns.
    var columns: (left: [SlideBlock], right: [SlideBlock]) {
        let parts = columnParts
        return (parts.left.map(\.block), parts.right.map(\.block))
    }

    /// The body blocks, each with its index.
    var parts: [SlidePart] { blocks.indices.map { SlidePart(block: blocks[$0], index: $0) } }

    /// For a two-column slide, the left and right columns, each block with where it came from.
    var columnParts: (left: [SlidePart], right: [SlidePart]) { SlideDeckParser.splitColumns(parts) }

    /// The line under a title or section slide's title.
    var subtitle: String? { subtitlePart?.text }

    /// The line under a title or section slide's title, and the block it comes from.
    var subtitlePart: (text: String, index: Int)? {
        guard layout == .title || layout == .section else { return nil }
        for (index, block) in blocks.enumerated() {
            if case .paragraph(let text) = block { return (text, index) }
            if case .heading(_, let text) = block { return (text, index) }
        }
        return nil
    }
}

/// A body block and where it came from, so a layout that regroups the blocks (into columns, cards or steps)
/// can still say which Markdown each piece is.
nonisolated struct SlidePart: Equatable, Sendable {
    var block: SlideBlock
    /// The block's index in the slide's blocks.
    var index: Int
    /// For a list made from some of a list's items: the index of its first item in the whole list.
    var firstItem = 0
    /// For a paragraph made from a list item's text after its lead (a card's text): that item's index.
    var restOfItem: Int?

    /// The element a paragraph, heading or quote of this part edits.
    var textElement: SlideElement {
        if let item = restOfItem { return .itemRest(index, item) }
        return .text(index)
    }
}

/// An editable piece of a slide, named by where it is in the parsed slide.
nonisolated enum SlideElement: Hashable, Sendable {
    case title
    /// A paragraph's, heading's or quote's text, by block index.
    case text(Int)
    /// A quote's attribution.
    case attribution(Int)
    /// A list item's whole text, by block and item index.
    case item(Int, Int)
    /// A list item's lead (`**Lead**: rest`), shown as a card's heading or a step's label.
    case itemLead(Int, Int)
    /// A list item's text after its lead; the whole text when it has none.
    case itemRest(Int, Int)
    /// A table cell; row 0 is the header.
    case cell(Int, row: Int, column: Int)
    case imageAlt(Int)
    case imageURL(Int)
    case notes

    /// Whether the text can run over several lines (Return still commits; Option-Return breaks the line).
    var multiline: Bool {
        switch self {
        case .text, .notes: true
        default: false
        }
    }

    /// The list item this element is part of, if any.
    var listItem: (block: Int, item: Int)? {
        switch self {
        case .item(let b, let i), .itemLead(let b, let i), .itemRest(let b, let i): (b, i)
        default: nil
        }
    }
}

/// Where a slide's parts are in the deck's Markdown, as UTF-8 offsets into the text with its line endings
/// made `\n`. Ranges of text are trimmed, and leave out the Markdown around the text (`#`, `- `, `|`).
nonisolated struct SlideSource: Equatable, Sendable {
    /// The slide's lines, from its first written line to the end of its last, without the `---` around it.
    var range: Range<Int> = 0..<0
    var title: Range<Int>?
    /// One for each of the slide's blocks.
    var blocks: [SlideBlockSource] = []
    /// Its speaker notes, in order.
    var notes: [SlideNotesSource] = []
    /// Its other comments (layout and look directives): the whole comment, and the text inside it.
    var comments: [SlideCommentSource] = []
}

nonisolated struct SlideCommentSource: Equatable, Sendable {
    /// From `<!--` through `-->` (or the end of the slide, while it's unclosed).
    var whole: Range<Int>
    /// The text between them.
    var content: Range<Int>
}

nonisolated struct SlideBlockSource: Equatable, Sendable {
    /// The block's lines.
    var lines: Range<Int>
    /// A paragraph's, heading's or quote's text.
    var text: Range<Int>?
    /// A list's items.
    var items: [SlideItemSource] = []
    /// A table's cells as written, the header row first.
    var cells: [[Range<Int>]] = []
    var attribution: Range<Int>?
    var alt: Range<Int>?
    var url: Range<Int>?
}

nonisolated struct SlideItemSource: Equatable, Sendable {
    /// Where the item's first line starts, before its indent and marker.
    var lineStart: Int
    /// The item's text, through any continuation lines.
    var text: Range<Int>
}

/// Speaker notes: a `<!-- notes: -->` comment, or a `Notes:` line and the lines after it.
nonisolated struct SlideNotesSource: Equatable, Sendable {
    /// The whole comment or lines.
    var whole: Range<Int>
    var text: Range<Int>
    var isComment: Bool
}

/// How a slide is laid out. Inferred from the content unless the slide names one.
nonisolated enum SlideLayout: String, Sendable, CaseIterable {
    /// Big centered title (the deck's first slide when it has only a title and a line).
    case title
    /// A centered section heading.
    case section
    /// Title over the body.
    case content
    case twoColumn = "two-column"
    /// One big quotation.
    case quote
    /// One image filling the slide.
    case image
    /// One huge number with a label over it and a caption under it.
    case bigNumber = "big-number"
    /// An image filling the left half, the title and body on the right.
    case imageLeft = "image-left"
    /// The title and body on the left, an image filling the right half.
    case imageRight = "image-right"
    /// `###` sub-headings, or a list's items, as a grid of cards.
    case cards
    /// A list's items as steps along a line.
    case timeline
    /// Two columns (split as a two-column slide) as two cards side by side.
    case comparison

    /// Parses a layout's name, forgiving case, spaces and a few aliases.
    init?(name: String) {
        let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            .replacingOccurrences(of: "_", with: "-").replacingOccurrences(of: " ", with: "-")
        if let layout = SlideLayout(rawValue: key) {
            self = layout
            return
        }
        let aliases: [String: SlideLayout] = [
            "twocolumn": .twoColumn, "two-columns": .twoColumn, "columns": .twoColumn, "split": .twoColumn,
            "bignumber": .bigNumber, "big-stat": .bigNumber, "stat": .bigNumber, "number": .bigNumber, "metric": .bigNumber,
            "imageleft": .imageLeft, "left-image": .imageLeft, "image-right-text": .imageLeft,
            "imageright": .imageRight, "right-image": .imageRight,
            "card": .cards, "grid": .cards, "features": .cards,
            "steps": .timeline, "process": .timeline, "roadmap": .timeline,
            "compare": .comparison, "versus": .comparison, "vs": .comparison, "pros-cons": .comparison,
            "cover": .title, "lead": .title, "divider": .section, "big-image": .image,
        ]
        guard let layout = aliases[key] else { return nil }
        self = layout
    }
}

/// A block of a slide's body. Text is inline Markdown (bold, italic, code, links).
nonisolated enum SlideBlock: Equatable, Sendable {
    case paragraph(String)
    /// A heading below the title (`###`, or a second `#`/`##`).
    case heading(level: Int, String)
    case list([SlideListItem])
    case code(language: String, String)
    case table(SlideTable)
    case quote(String, attribution: String?)
    case image(alt: String, url: URL?)
    /// `|||`: where a two-column slide splits.
    case columnBreak

    var isList: Bool { if case .list = self { true } else { false } }
}

nonisolated struct SlideListItem: Equatable, Sendable {
    var text: String
    /// Nesting depth, from 0.
    var level: Int
    /// The item's number in a numbered list, nil for a bullet.
    var number: Int?
}

nonisolated struct SlideTable: Equatable, Sendable {
    enum Alignment: Sendable { case leading, center, trailing }
    var header: [String]
    var rows: [[String]]
    var alignments: [Alignment]

    var columnCount: Int { max(header.count, rows.map(\.count).max() ?? 0) }
}

// MARK: - Parser

nonisolated enum SlideDeckParser {
    /// Line endings made `\n`: the text every source range counts in.
    static func normalized(_ markdown: String) -> String {
        var text = markdown
        // `\r\n` is one Character, so look at the bytes.
        if text.utf8.contains(13) { text = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n") }
        text.makeContiguousUTF8()
        return text
    }

    static func parse(_ markdown: String) -> SlideDeck {
        let text = normalized(markdown)
        let offsets = SourceOffsets(text: text)
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)

        var deckTitle: String?
        var theme = SlideThemeSpec()
        if let (end, fields) = frontMatter(lines) {
            deckTitle = fields["title"].flatMap { $0.isEmpty ? nil : $0 }
            theme = SlideThemeSpec(fields: fields)
            lines.removeFirst(end)
        }

        // Split on `---` outside code fences.
        var chunks: [ArraySlice<Substring>] = []
        var start = lines.startIndex
        var fence: Substring?
        for i in lines.indices {
            let line = lines[i]
            if let open = fence {
                if isFenceClose(line, open: open) { fence = nil }
                continue
            }
            if let marker = fenceMarker(line) { fence = marker; continue }
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                chunks.append(lines[start..<i])
                start = i + 1
            }
        }
        chunks.append(lines[start..<lines.endIndex])

        var slides: [Slide] = []
        for chunk in chunks {
            guard chunk.contains(where: { !$0.allSatisfy(\.isWhitespace) }) else { continue }
            var slide = parseSlide(chunk, index: slides.count, offsets: offsets)
            // Nothing to show yet (only a hint or notes, as a new slide starts streaming).
            if slide.title == nil && slide.blocks.isEmpty { continue }
            slide.theme = theme
            slides.append(slide)
        }
        return SlideDeck(slides: slides, title: deckTitle ?? slides.first?.title, theme: theme)
    }

    /// Turns positions in the parsed text into UTF-8 offsets.
    struct SourceOffsets {
        let text: String
        func callAsFunction(_ index: String.Index) -> Int { text.utf8.distance(from: text.startIndex, to: index) }
        func callAsFunction(_ range: Range<String.Index>) -> Range<Int> { self(range.lowerBound)..<self(range.upperBound) }
        func callAsFunction(_ sub: Substring) -> Range<Int> { self(sub.startIndex..<sub.endIndex) }
    }

    /// `text` without `set` at either end, keeping its positions.
    static func trim(_ text: Substring, _ set: CharacterSet = .whitespaces) -> Substring {
        var start = text.startIndex, end = text.endIndex
        while start < end, text[start].unicodeScalars.allSatisfy(set.contains) { start = text.index(after: start) }
        while end > start, text[text.index(before: end)].unicodeScalars.allSatisfy(set.contains) { end = text.index(before: end) }
        return text[start..<end]
    }

    /// A YAML block at the very start: its length in lines (both `---` included) and its `key: value` fields,
    /// keys lowercased, values without quotes or a trailing ` # comment`. While it's still open the whole input
    /// is front matter, so nothing shows yet.
    static func frontMatter(_ lines: [Substring]) -> (Int, [String: String])? {
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---", lines.count > 1 else { return nil }
        var fields: [String: String] = [:]
        var sawKey = false
        for i in 1..<lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." { return sawKey ? (i + 1, fields) : nil }
            if trimmed.isEmpty || trimmed.hasPrefix("#") && !trimmed.hasPrefix("# ") { continue }
            if line.first == " " || line.first == "\t" || trimmed.hasPrefix("- ") { continue }
            // `key: value`, where the key is a plain word.
            guard let colon = trimmed.firstIndex(of: ":"),
                  trimmed[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }),
                  colon != trimmed.startIndex else { return nil }
            sawKey = true
            let key = trimmed[..<colon].lowercased()
            fields[key] = frontMatterValue(String(trimmed[trimmed.index(after: colon)...]))
        }
        // Unclosed: front matter still streaming in.
        return sawKey ? (lines.count, fields) : nil
    }

    /// A front matter value: quotes removed, and a ` # comment` after it (a `#` with a space after it, so
    /// `#F59E0B` stays a color).
    static func frontMatterValue(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if let quote = value.first, quote == "\"" || quote == "'" {
            let rest = value.dropFirst()
            if let close = rest.firstIndex(of: quote) { return String(rest[..<close]) }
            return String(rest)
        }
        if let comment = value.range(of: " # ") ?? value.range(of: "\t# ") { value = String(value[..<comment.lowerBound]) }
        if value.hasPrefix("# ") || value == "#" { return "" }
        return value.trimmingCharacters(in: .whitespaces)
    }

    static func fenceMarker(_ line: Substring) -> Substring? {
        let trimmed = line.drop(while: { $0 == " " })
        guard line.count - trimmed.count < 4 else { return nil }
        if trimmed.hasPrefix("```") { return trimmed.prefix(while: { $0 == "`" }) }
        if trimmed.hasPrefix("~~~") { return trimmed.prefix(while: { $0 == "~" }) }
        return nil
    }

    static func isFenceClose(_ line: Substring, open: Substring) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let ch = open.first, trimmed.count >= open.count else { return false }
        return trimmed.allSatisfy { $0 == ch }
    }

    // MARK: Slide

    private static func parseSlide(_ lines: ArraySlice<Substring>, index: Int, offsets: SourceOffsets) -> Slide {
        var title: String?
        var hint: SlideLayout?
        var style = SlideStyle()
        var notes: [String] = []
        var body: [Substring] = []
        var source = SlideSource()
        let written = lines.filter { !$0.allSatisfy(\.isWhitespace) }
        if let first = written.first, let last = written.last { source.range = offsets(first.startIndex)..<offsets(last.endIndex) }

        var i = lines.startIndex
        var fence: Substring?
        while i < lines.endIndex {
            let line = lines[i]
            if let open = fence {
                body.append(line)
                if isFenceClose(line, open: open) { fence = nil }
                i += 1
                continue
            }
            if let marker = fenceMarker(line) {
                fence = marker
                body.append(line)
                i += 1
                continue
            }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("<!--"), let open = line.range(of: "<!--") {
                // A comment, possibly over several lines.
                var j = i
                let base = offsets.text
                var close = base[open.upperBound..<line.endIndex].range(of: "-->")
                while close == nil && j + 1 < lines.endIndex {
                    j += 1
                    close = base[open.upperBound..<lines[j].endIndex].range(of: "-->")
                }
                let inside = base[open.upperBound..<(close?.lowerBound ?? lines[j].endIndex)]
                let whole = offsets(line.startIndex)..<offsets(close?.upperBound ?? lines[j].endIndex)
                let content = String(inside).trimmingCharacters(in: .whitespacesAndNewlines)
                let lower = content.lowercased()
                if lower.hasPrefix("notes:") || lower.hasPrefix("note:"), let colon = content.firstIndex(of: ":") {
                    notes.append(content[content.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines))
                    let text = trim(inside, .whitespacesAndNewlines)
                    var after = text.startIndex
                    if let colon = text.firstIndex(of: ":") { after = text.index(after: colon) }
                    source.notes.append(SlideNotesSource(whole: whole, text: offsets(trim(text[after...], .whitespacesAndNewlines)), isComment: true))
                } else {
                    applyDirectives(content, hint: &hint, style: &style)
                    source.comments.append(SlideCommentSource(whole: whole, content: offsets(inside)))
                }
                i = j + 1
                continue
            }
            if isNotesLine(trimmed) {
                // Everything from here on is notes.
                var rest = [notesLineText(trimmed)]
                var end = line.endIndex
                for later in lines[(i + 1)...] {
                    let t = later.trimmingCharacters(in: .whitespaces)
                    if t.hasPrefix("<!--") && t.hasSuffix("-->") { continue }
                    rest.append(t)
                    if !t.isEmpty { end = later.endIndex }
                }
                notes.append(rest.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines))
                var start = line.endIndex
                if let colon = line.firstIndex(of: ":") {
                    start = line[line.index(after: colon)...].firstIndex { !"*_ \t".contains($0) } ?? line.endIndex
                }
                source.notes.append(SlideNotesSource(whole: offsets(line.startIndex)..<offsets(end),
                                                     text: offsets(start)..<offsets(max(start, end)), isComment: false))
                break
            }
            if title == nil, let heading = heading(line), heading.level <= 2 {
                title = String(heading.text)
                source.title = offsets(heading.text)
                i += 1
                continue
            }
            body.append(line)
            i += 1
        }

        let (blocks, blockSources) = parseBlocks(body, offsets: offsets)
        source.blocks = blockSources
        let layout = resolveLayout(hint: hint, title: title, blocks: blocks, index: index)
        return Slide(id: index, title: title, layout: layout, blocks: blocks,
                     notes: notes.filter { !$0.isEmpty }.joined(separator: "\n\n"), style: style, source: source)
    }

    /// A comment's `key: value` directives, separated by `;` or new lines: `layout`, `background`, `class`
    /// (`invert`, `lead`), `accent`, `color` and `align`. Marp's `_` prefix is allowed; anything else is ignored.
    private static func applyDirectives(_ content: String, hint: inout SlideLayout?, style: inout SlideStyle) {
        for piece in content.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
            guard let colon = piece.firstIndex(of: ":") else {
                // A bare `invert` or `lead`, as a class.
                applyClasses(String(piece), style: &style)
                continue
            }
            var key = piece[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            while key.hasPrefix("_") { key.removeFirst() }
            let value = piece[piece.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            switch key.replacingOccurrences(of: "_", with: "-") {
            case "layout":
                hint = SlideLayout(name: value) ?? hint
            case "background", "bg", "backgroundcolor", "background-color":
                style.background = SlideBackground(value) ?? style.background
            case "backgroundimage", "background-image":
                style.background = SlideBackground("image: " + value) ?? SlideBackground(value) ?? style.background
            case "class", "classes":
                applyClasses(value, style: &style)
            case "invert", "inverted":
                style.invert = !["false", "no", "off", "0"].contains(value.lowercased())
            case "accent":
                style.accent = SlideColor(value) ?? style.accent
            case "color", "text", "text-color":
                style.text = SlideColor(value) ?? style.text
            case "align", "text-align":
                style.align = SlideAlign(value) ?? style.align
            default:
                continue
            }
        }
    }

    private static func applyClasses(_ value: String, style: inout SlideStyle) {
        for word in value.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }) {
            switch word {
            case "invert", "inverted", "inverse": style.invert = true
            case "lead", "center", "centered": style.align = .center
            default: continue
            }
        }
    }

    private static func isNotesLine(_ trimmed: String) -> Bool {
        let lower = trimmed.lowercased()
        return lower.hasPrefix("notes:") || lower.hasPrefix("**notes:**") || lower.hasPrefix("**notes**:")
            || lower.hasPrefix("speaker notes:") || lower.hasPrefix("_notes:_")
    }

    private static func notesLineText(_ trimmed: String) -> String {
        guard let colon = trimmed.firstIndex(of: ":") else { return "" }
        return trimmed[trimmed.index(after: colon)...]
            .trimmingCharacters(in: CharacterSet(charactersIn: "*_").union(.whitespaces))
    }

    private static func resolveLayout(hint: SlideLayout?, title: String?, blocks: [SlideBlock], index: Int) -> SlideLayout {
        let content = blocks.filter { $0 != .columnBreak }
        if let hint {
            switch hint {
            case .title, .section:
                // Only when the body is short enough to sit under a big title.
                if content.count <= 2 && !content.contains(where: \.isList) { return hint }
            case .quote:
                if content.contains(where: { if case .quote = $0 { true } else { false } }) { return hint }
            case .image:
                if content.contains(where: { if case .image = $0 { true } else { false } }) { return hint }
            case .twoColumn:
                if !content.isEmpty { return hint }
            case .content:
                return hint
            case .bigNumber:
                if title != nil || !content.isEmpty { return hint }
            case .imageLeft, .imageRight:
                if content.contains(where: { if case .image = $0 { true } else { false } }) { return hint }
            case .cards:
                if cards(blocks).items.count >= 2 { return hint }
            case .timeline:
                if timeline(blocks).steps.count >= 2 { return hint }
            case .comparison:
                if !content.isEmpty { return hint }
            }
        }
        if blocks.contains(.columnBreak) { return .twoColumn }
        if title != nil {
            if content.isEmpty { return index == 0 ? .title : .section }
            if content.count == 1, case .paragraph(let text) = content[0], text.count <= 140 {
                return index == 0 ? .title : .section
            }
        }
        if content.count == 1 {
            if case .quote = content[0] { return .quote }
            if case .image = content[0] { return .image }
        }
        return .content
    }

    // MARK: Blocks

    private static func parseBlocks(_ lines: [Substring], offsets: SourceOffsets) -> ([SlideBlock], [SlideBlockSource]) {
        var blocks: [SlideBlock] = []
        var sources: [SlideBlockSource] = []
        var paragraph: [Substring] = []
        var i = 0

        func span(_ from: Int, _ to: Int) -> Range<Int> {
            offsets(lines[from].startIndex)..<offsets(lines[max(from, to - 1)].endIndex)
        }

        func flushParagraph() {
            if let first = paragraph.first, let last = paragraph.last {
                blocks.append(.paragraph(paragraph.map(String.init).joined(separator: " ")))
                let range = offsets(first.startIndex)..<offsets(last.endIndex)
                sources.append(SlideBlockSource(lines: range, text: range))
                paragraph.removeAll()
            }
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = trim(line)

            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }
            if let open = fenceMarker(line) {
                flushParagraph()
                let start = i
                let language = line.drop(while: { $0 == " " }).dropFirst(open.count).trimmingCharacters(in: .whitespaces)
                var code: [Substring] = []
                i += 1
                while i < lines.count && !isFenceClose(lines[i], open: open) {
                    code.append(lines[i])
                    i += 1
                }
                i += 1   // the closing fence, if any
                blocks.append(.code(language: language, code.joined(separator: "\n")))
                sources.append(SlideBlockSource(lines: span(start, min(i, lines.count))))
                continue
            }
            if trimmed == "|||" {
                flushParagraph()
                blocks.append(.columnBreak)
                sources.append(SlideBlockSource(lines: offsets(trimmed)))
                i += 1
                continue
            }
            if let heading = heading(line) {
                flushParagraph()
                if !heading.text.isEmpty {
                    blocks.append(.heading(level: heading.level, String(heading.text)))
                    sources.append(SlideBlockSource(lines: offsets(trimmed), text: offsets(heading.text)))
                }
                i += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let start = i
                var quoted: [Substring] = []
                while i < lines.count {
                    let t = trim(lines[i])
                    guard t.hasPrefix(">") else { break }
                    quoted.append(trim(t.drop(while: { $0 == ">" })))
                    i += 1
                }
                var attribution: Substring?
                if let last = quoted.last, let dash = ["— ", "– ", "-- ", "- ", "—", "–"].first(where: { last.hasPrefix($0) }),
                   quoted.count > 1 || last.count < 60 {
                    attribution = trim(last.dropFirst(dash.count))
                    quoted.removeLast()
                }
                let text = quoted.map(String.init).split(separator: "", omittingEmptySubsequences: true)
                    .map { $0.joined(separator: " ") }.joined(separator: "\n")
                if !text.isEmpty || attribution != nil {
                    blocks.append(.quote(text, attribution: attribution.map(String.init)))
                    // The text runs from the first quoted line's text to the last one's end.
                    let written = quoted.filter { !$0.isEmpty }
                    let textRange = written.first.flatMap { first in written.last.map { offsets(first.startIndex)..<offsets($0.endIndex) } }
                    sources.append(SlideBlockSource(lines: span(start, i), text: textRange,
                                                    attribution: attribution.map { offsets($0) }))
                }
                continue
            }
            if let image = imageLine(trimmed) {
                flushParagraph()
                blocks.append(.image(alt: String(image.alt), url: URL(string: image.target)))
                sources.append(SlideBlockSource(lines: offsets(trimmed), alt: offsets(image.alt), url: offsets(image.url)))
                i += 1
                continue
            }
            if listMarker(line) != nil {
                flushParagraph()
                let start = i
                let (items, itemSources, next) = parseList(lines, from: i, offsets: offsets)
                blocks.append(.list(items))
                sources.append(SlideBlockSource(lines: span(start, next), items: itemSources))
                i = next
                continue
            }
            if isTableStart(lines, at: i) {
                flushParagraph()
                let start = i
                let (table, cells, next) = parseTable(lines, from: i, offsets: offsets)
                blocks.append(.table(table))
                sources.append(SlideBlockSource(lines: span(start, next), cells: cells))
                i = next
                continue
            }
            paragraph.append(trimmed)
            i += 1
        }
        flushParagraph()
        return (blocks, sources)
    }

    /// A heading line's level and its text (without the hashes around it).
    static func heading(_ line: Substring) -> (level: Int, text: Substring)? {
        let trimmed = trim(line)
        guard trimmed.first == "#" else { return nil }
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard hashes <= 6 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = trim(rest)
        // Closing hashes.
        while text.hasSuffix("#") { text = text.dropLast() }
        return (hashes, trim(text))
    }

    /// `![alt](url)` alone on a line (an optional title in quotes is dropped): the alt text, the URL as written
    /// and the address it parses to.
    private static func imageLine(_ trimmed: Substring) -> (alt: Substring, url: Substring, target: String)? {
        guard trimmed.hasPrefix("!["), let close = trimmed.range(of: "]("), trimmed.hasSuffix(")") else { return nil }
        let alt = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<close.lowerBound]
        var url = trim(trimmed[close.upperBound..<trimmed.index(before: trimmed.endIndex)])
        if let space = url.firstIndex(of: " ") { url = url[..<space] }
        let target = url.trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        return (alt, url, target)
    }

    /// A list item's indent (tabs count as 4), its number (nil for a bullet) and where its text starts.
    private static func listMarker(_ line: Substring) -> (indent: Int, number: Int?, text: Substring)? {
        var indent = 0
        var index = line.startIndex
        while index < line.endIndex, line[index] == " " || line[index] == "\t" {
            indent += line[index] == "\t" ? 4 : 1
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return nil }
        let ch = line[index]
        if ch == "-" || ch == "*" || ch == "+" {
            let after = line.index(after: index)
            guard after < line.endIndex, line[after] == " " else { return nil }
            let text = line[after...].drop(while: { $0 == " " })
            // `* * *` and `- - -` are rules, not items.
            if text.allSatisfy({ $0 == ch || $0 == " " }) && !text.isEmpty { return nil }
            return (indent, nil, text)
        }
        if ch.isNumber {
            let digits = line[index...].prefix(while: \.isNumber)
            guard digits.count <= 9 else { return nil }
            let after = digits.endIndex
            guard after < line.endIndex, line[after] == "." || line[after] == ")" else { return nil }
            let space = line.index(after: after)
            guard space < line.endIndex, line[space] == " " else { return nil }
            return (indent, Int(digits), line[space...].drop(while: { $0 == " " }))
        }
        return nil
    }

    private static func parseList(_ lines: [Substring], from start: Int,
                                  offsets: SourceOffsets) -> ([SlideListItem], [SlideItemSource], Int) {
        var items: [SlideListItem] = []
        var sources: [SlideItemSource] = []
        var indents: [Int] = []
        // The next number per level, so `1.` `1.` `1.` still counts up.
        var counters: [Int: Int] = [:]
        var i = start
        var blankRun = 0
        while i < lines.count {
            let line = lines[i]
            let trimmed = trim(line)
            if trimmed.isEmpty {
                blankRun += 1
                i += 1
                continue
            }
            if let marker = listMarker(line) {
                if blankRun > 1 { break }
                blankRun = 0
                while let last = indents.last, last > marker.indent { indents.removeLast() }
                if indents.last.map({ marker.indent > $0 + 1 }) ?? true { indents.append(marker.indent) }
                if indents.isEmpty { indents.append(marker.indent) }
                let level = indents.count - 1
                for key in counters.keys where key > level { counters[key] = nil }
                var number: Int?
                if let n = marker.number {
                    let next = counters[level] ?? n
                    number = next
                    counters[level] = next + 1
                } else {
                    counters[level] = nil
                }
                let text = trim(marker.text)
                items.append(SlideListItem(text: String(text), level: level, number: number))
                sources.append(SlideItemSource(lineStart: offsets(line.startIndex), text: offsets(text)))
                i += 1
                continue
            }
            // An indented line right under an item continues it.
            if blankRun == 0, let first = line.first, first == " " || first == "\t", !items.isEmpty,
               fenceMarker(line) == nil {
                items[items.count - 1].text += " " + trimmed
                sources[sources.count - 1].text = sources[sources.count - 1].text.lowerBound..<offsets(trimmed.endIndex)
                i += 1
                continue
            }
            break
        }
        // Leave trailing blank lines for the caller.
        return (items, sources, i - blankRun)
    }

    private static func isTableStart(_ lines: [Substring], at i: Int) -> Bool {
        let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return false }
        if trimmed.hasPrefix("|") { return true }
        // `a | b` followed by a separator row.
        return i + 1 < lines.count && isSeparatorRow(lines[i + 1].trimmingCharacters(in: .whitespaces))
    }

    /// A table row's cells as written, trimmed, without the pipes between them.
    private static func cellRanges(_ row: Substring) -> [Substring] {
        var text = trim(row)
        if text.hasPrefix("|") { text = text.dropFirst() }
        if text.hasSuffix("|") && !text.hasSuffix("\\|") { text = text.dropLast() }
        var cells: [Substring] = []
        var start = text.startIndex
        var escaped = false
        var inCode = false
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else {
                if ch == "`" { inCode.toggle() }
                if ch == "|" && !inCode {
                    cells.append(trim(text[start..<index]))
                    start = text.index(after: index)
                }
            }
            index = text.index(after: index)
        }
        cells.append(trim(text[start..<text.endIndex]))
        return cells
    }

    /// A cell's text as shown: backslash escapes (`\|`) undone.
    static func unescapeCell(_ cell: Substring) -> String {
        var result = ""
        var escaped = false
        for ch in cell {
            if escaped { result.append(ch); escaped = false; continue }
            if ch == "\\" { escaped = true; continue }
            result.append(ch)
        }
        return result
    }

    /// `|---|:--:|`, also half written (`|--`).
    private static func isSeparatorRow(_ trimmed: String) -> Bool {
        guard trimmed.contains("-"), trimmed.allSatisfy({ "|-: ".contains($0) }) else { return false }
        return true
    }

    private static func parseTable(_ lines: [Substring], from start: Int,
                                   offsets: SourceOffsets) -> (SlideTable, [[Range<Int>]], Int) {
        var rows: [[String]] = []
        var sources: [[Range<Int>]] = []
        var alignments: [SlideTable.Alignment] = []
        var hasSeparator = false
        var i = start
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty, trimmed.contains("|") else { break }
            if rows.count == 1 && !hasSeparator && isSeparatorRow(trimmed) {
                hasSeparator = true
                alignments = cellRanges(lines[i]).map { cell in
                    let left = cell.hasPrefix(":"), right = cell.hasSuffix(":")
                    return left && right ? .center : right ? .trailing : .leading
                }
            } else if !isSeparatorRow(trimmed) {
                let cells = cellRanges(lines[i])
                rows.append(cells.map(unescapeCell))
                sources.append(cells.map { offsets($0) })
            }
            i += 1
        }
        let header = rows.first ?? []
        var table = SlideTable(header: header, rows: Array(rows.dropFirst()), alignments: alignments)
        let count = table.columnCount
        table.header += Array(repeating: "", count: max(0, count - table.header.count))
        table.rows = table.rows.map { $0 + Array(repeating: "", count: max(0, count - $0.count)) }
        table.alignments += Array(repeating: .leading, count: max(0, count - table.alignments.count))
        return (table, sources, i)
    }

    // MARK: Columns

    /// Splits at `|||`, else before the second top-level list (with the heading over it), else in half.
    static func splitColumns(_ blocks: [SlideBlock]) -> (left: [SlideBlock], right: [SlideBlock]) {
        let parts = splitColumns(blocks.indices.map { SlidePart(block: blocks[$0], index: $0) })
        return (parts.left.map(\.block), parts.right.map(\.block))
    }

    static func splitColumns(_ blocks: [SlidePart]) -> (left: [SlidePart], right: [SlidePart]) {
        if let marker = blocks.firstIndex(where: { $0.block == .columnBreak }) {
            let right = blocks[(marker + 1)...].filter { $0.block != .columnBreak }
            return (Array(blocks[..<marker]), right)
        }
        let lists = blocks.indices.filter { blocks[$0].block.isList }
        if lists.count >= 2 {
            var split = lists[1]
            if split > lists[0] + 1, case .heading = blocks[split - 1].block { split -= 1 }
            else if split > lists[0] + 1, case .paragraph = blocks[split - 1].block { split -= 1 }
            return (Array(blocks[..<split]), Array(blocks[split...]))
        }
        if blocks.count >= 2 {
            let half = (blocks.count + 1) / 2
            return (Array(blocks[..<half]), Array(blocks[half...]))
        }
        if blocks.count == 1, case .list(let items) = blocks[0].block, items.count >= 2 {
            // One list: split its top-level items in half.
            let tops = items.indices.filter { items[$0].level == 0 }
            if tops.count >= 2 {
                let cut = tops[(tops.count + 1) / 2]
                let part = blocks[0]
                return ([SlidePart(block: .list(Array(items[..<cut])), index: part.index, firstItem: part.firstItem)],
                        [SlidePart(block: .list(Array(items[cut...])), index: part.index, firstItem: part.firstItem + cut)])
            }
        }
        return (blocks, [])
    }
}

// MARK: - Layout parts

/// A card of a cards slide: an optional heading over some blocks.
nonisolated struct SlideCardItem: Equatable, Sendable {
    var title: String?
    var blocks: [SlideBlock]
    /// What editing the heading changes.
    var titleElement: SlideElement?
    /// The blocks, each with where it came from.
    var parts: [SlidePart] = []

    init(title: String?, blocks: [SlideBlock], titleElement: SlideElement? = nil, parts: [SlidePart]? = nil) {
        self.title = title
        self.blocks = blocks
        self.titleElement = titleElement
        self.parts = parts ?? []
    }

    init(title: String?, titleElement: SlideElement?, parts: [SlidePart]) {
        self.init(title: title, blocks: parts.map(\.block), titleElement: titleElement, parts: parts)
    }
}

/// A step of a timeline slide: an optional label (a date, a phase) and its text.
nonisolated struct SlideTimelineStep: Equatable, Sendable {
    var label: String?
    var text: String
    /// What editing the label changes; nil for a label made from the item's number.
    var labelElement: SlideElement?
    var textElement: SlideElement?
}

extension Slide {
    /// For a big-number slide: the number (the first sub-heading, else a short first paragraph, else the
    /// title), the label over it (the title, when it isn't the number) and the caption (the other text).
    var bigNumber: (value: String, label: String?, caption: String?) {
        let parts = bigNumberParts
        let caption = parts.caption.isEmpty ? nil : parts.caption.map(\.text).joined(separator: "\n")
        return (parts.value, parts.label, caption)
    }

    /// The big number's parts, each with the element that edits it.
    var bigNumberParts: (value: String, valueElement: SlideElement, label: String?,
                         caption: [(text: String, element: SlideElement)]) {
        var value: (String, SlideElement)?
        var rest: [(text: String, element: SlideElement)] = []
        for (index, block) in blocks.enumerated() {
            switch block {
            case .heading(_, let text) where value == nil: value = (text, .text(index))
            case .paragraph(let text):
                if value == nil, text.count <= 24 { value = (text, .text(index)) } else { rest.append((text, .text(index))) }
            case .list(let items):
                rest += items.indices.filter { items[$0].level == 0 }.map { (items[$0].text, .item(index, $0)) }
            case .quote(let text, _): rest.append((text, .text(index)))
            default: continue
            }
        }
        if let value { return (value.0, value.1, title, rest) }
        return (title ?? "", .title, nil, rest)
    }

    /// For a cards slide: what comes before the cards, and the cards.
    var cards: (intro: [SlideBlock], items: [SlideCardItem]) {
        let cards = cardParts
        return (cards.intro.map(\.block), cards.items)
    }

    var cardParts: (intro: [SlidePart], items: [SlideCardItem]) { SlideDeckParser.cards(parts) }

    /// For a timeline slide: what comes before the steps, and the steps.
    var timeline: (intro: [SlideBlock], steps: [SlideTimelineStep]) {
        let timeline = timelineParts
        return (timeline.intro.map(\.block), timeline.steps)
    }

    var timelineParts: (intro: [SlidePart], steps: [SlideTimelineStep]) { SlideDeckParser.timeline(parts) }

    /// For an image-left or image-right slide: the image, and the other blocks.
    var sideImage: (alt: String, url: URL?, blocks: [SlideBlock]) {
        let side = sideImageParts
        return (side.alt, side.url, side.parts.map(\.block))
    }

    /// The side image (with its block's index) and the other blocks with where they came from.
    var sideImageParts: (alt: String, url: URL?, index: Int?, parts: [SlidePart]) {
        var image: (String, URL?, Int)?
        var rest: [SlidePart] = []
        for part in parts {
            if case .image(let alt, let url) = part.block, image == nil { image = (alt, url, part.index) } else if part.block != .columnBreak { rest.append(part) }
        }
        return (image?.0 ?? "", image?.1, image?.2, rest)
    }

    /// For a comparison slide: each column's heading (its first block, when that's a heading) and the rest.
    var comparison: (left: SlideCardItem, right: SlideCardItem) {
        func card(_ blocks: [SlidePart]) -> SlideCardItem {
            if let first = blocks.first, case .heading(_, let text) = first.block {
                return SlideCardItem(title: text, titleElement: .text(first.index), parts: Array(blocks.dropFirst()))
            }
            return SlideCardItem(title: nil, titleElement: nil, parts: blocks)
        }
        let columns = columnParts
        return (card(columns.left), card(columns.right))
    }
}

extension SlideDeckParser {
    /// Cards from `###` sub-headings (each with the blocks under it), else from the first list's top-level
    /// items (a bold or `Label:` lead as the card's heading, nested items as its list).
    static func cards(_ blocks: [SlideBlock]) -> (intro: [SlideBlock], items: [SlideCardItem]) {
        let cards = cards(blocks.indices.map { SlidePart(block: blocks[$0], index: $0) })
        return (cards.intro.map(\.block), cards.items)
    }

    static func cards(_ blocks: [SlidePart]) -> (intro: [SlidePart], items: [SlideCardItem]) {
        let content = blocks.filter { $0.block != .columnBreak }
        if content.contains(where: { if case .heading = $0.block { true } else { false } }) {
            var intro: [SlidePart] = []
            var items: [(title: String, element: SlideElement, parts: [SlidePart])] = []
            for part in content {
                if case .heading(_, let text) = part.block {
                    items.append((text, .text(part.index), []))
                } else if items.isEmpty {
                    intro.append(part)
                } else {
                    items[items.count - 1].parts.append(part)
                }
            }
            return (intro, items.map { SlideCardItem(title: $0.title, titleElement: $0.element, parts: $0.parts) })
        }
        guard let listIndex = content.firstIndex(where: \.block.isList), case .list(let listItems) = content[listIndex].block else {
            return (content, [])
        }
        let list = content[listIndex]
        var items: [(title: String?, element: SlideElement?, parts: [SlidePart])] = []
        for (offset, item) in listItems.enumerated() {
            let itemIndex = list.firstItem + offset
            if item.level == 0 || items.isEmpty {
                let (lead, rest) = splitLead(item.text)
                let text = rest.isEmpty ? [] : [SlidePart(block: .paragraph(rest), index: list.index, restOfItem: itemIndex)]
                items.append((lead, lead == nil ? nil : .itemLead(list.index, itemIndex), text))
            } else {
                let nested = SlideListItem(text: item.text, level: item.level - 1, number: item.number)
                let last = items.count - 1
                if let tail = items[last].parts.last, case .list(var existing) = tail.block, tail.restOfItem == nil {
                    existing.append(nested)
                    items[last].parts[items[last].parts.count - 1].block = .list(existing)
                } else {
                    items[last].parts.append(SlidePart(block: .list([nested]), index: list.index, firstItem: itemIndex))
                }
            }
        }
        return (Array(content[..<listIndex]), items.map { SlideCardItem(title: $0.title, titleElement: $0.element, parts: $0.parts) })
    }

    /// Steps from the first list's top-level items, a bold or `Label:` lead as each step's label.
    static func timeline(_ blocks: [SlideBlock]) -> (intro: [SlideBlock], steps: [SlideTimelineStep]) {
        let timeline = timeline(blocks.indices.map { SlidePart(block: blocks[$0], index: $0) })
        return (timeline.intro.map(\.block), timeline.steps)
    }

    static func timeline(_ blocks: [SlidePart]) -> (intro: [SlidePart], steps: [SlideTimelineStep]) {
        let content = blocks.filter { $0.block != .columnBreak }
        guard let listIndex = content.firstIndex(where: \.block.isList), case .list(let items) = content[listIndex].block else {
            return (content, [])
        }
        let list = content[listIndex]
        let steps = items.indices.filter { items[$0].level == 0 }.map { offset in
            let item = items[offset]
            let itemIndex = list.firstItem + offset
            let (lead, rest) = splitLead(item.text)
            return SlideTimelineStep(label: lead ?? item.number.map { "\($0)" }, text: rest,
                                     labelElement: lead == nil ? nil : .itemLead(list.index, itemIndex),
                                     textElement: .itemRest(list.index, itemIndex))
        }
        return (Array(content[..<listIndex]), steps)
    }

    /// Splits `**Lead** rest`, `**Lead:** rest`, `Lead: rest` or `Lead — rest` into the lead and the rest;
    /// (nil, text) when there's no lead.
    static func splitLead(_ text: String) -> (lead: String?, rest: String) {
        let whole = Substring(text)
        let ranges = splitLeadRanges(whole)
        return (ranges.lead.map { String(whole[$0]) }, String(whole[ranges.rest]))
    }

    /// Where `splitLead`'s lead and rest are in `text`.
    static func splitLeadRanges(_ text: Substring) -> (lead: Range<String.Index>?, rest: Range<String.Index>) {
        let trimmed = trim(text, .whitespacesAndNewlines)
        let separators = CharacterSet(charactersIn: ":—–-").union(.whitespacesAndNewlines)
        func bounds(_ sub: Substring) -> Range<String.Index> { sub.startIndex..<sub.endIndex }
        for marker in ["**", "__"] where trimmed.hasPrefix(marker) {
            let after = trimmed.dropFirst(2)
            guard let close = after.range(of: marker) else { break }
            var lead = trim(after[..<close.lowerBound])
            if lead.hasSuffix(":") { lead = lead.dropLast() }
            let rest = trim(after[close.upperBound...], separators)
            guard !lead.isEmpty else { break }
            return (bounds(lead), bounds(rest))
        }
        for dash in [" — ", " – ", " - "] {
            if let range = trimmed.range(of: dash), trimmed.distance(from: trimmed.startIndex, to: range.lowerBound) <= 32 {
                return (trimmed.startIndex..<range.lowerBound, bounds(trim(trimmed[range.upperBound...], .whitespacesAndNewlines)))
            }
        }
        if let colon = trimmed.firstIndex(of: ":"), trimmed.distance(from: trimmed.startIndex, to: colon) <= 32,
           !trimmed[colon...].hasPrefix("://"), trimmed.index(after: colon) < trimmed.endIndex,
           trimmed[trimmed.index(after: colon)] == " " {
            return (trimmed.startIndex..<colon, bounds(trim(trimmed[trimmed.index(after: colon)...], .whitespacesAndNewlines)))
        }
        return (nil, bounds(trimmed))
    }
}

// MARK: - Inline Markdown

nonisolated enum SlideInline {
    /// Inline Markdown as an attributed string; the source text when it doesn't parse.
    static func attributed(_ markdown: String) -> AttributedString {
        if !markdown.contains(where: { "*_`[\\~<&".contains($0) }) { return AttributedString(markdown) }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(markdown)
    }

    /// A run of styled text, for exports.
    struct Run: Equatable {
        var text: String
        var bold = false
        var italic = false
        var code = false
        var strike = false
    }

    static func runs(_ markdown: String) -> [Run] {
        let string = attributed(markdown)
        var runs: [Run] = []
        for run in string.runs {
            let intent = run.inlinePresentationIntent ?? []
            let text = String(string[run.range].characters)
            runs.append(Run(text: text, bold: intent.contains(.stronglyEmphasized), italic: intent.contains(.emphasized),
                            code: intent.contains(.code), strike: intent.contains(.strikethrough)))
        }
        return runs
    }

    /// Plain text with the Markdown removed.
    static func plain(_ markdown: String) -> String {
        String(attributed(markdown).characters)
    }
}
