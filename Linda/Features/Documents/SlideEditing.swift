import Foundation

// Edits made on the rendered slides, written back into the deck's Markdown so the model sees them as if it
// had written them. Text edits replace only the text an element came from (the `#`, `- ` or `|` around it
// stay); look changes add, change or remove a front matter key or a key in a slide's `<!-- ... -->` comment;
// slide changes move whole slides. Every function takes and returns the whole Markdown, with its line endings
// made `\n` (SlideDeckParser.normalized), which is what the parsed ranges count in. They never fail on odd
// input: an element that isn't there leaves the Markdown as it was.

nonisolated enum SlideMarkdownEdit {
    // MARK: Text

    /// The text an element shows, as the field starts with: inline Markdown kept, Markdown markers left out.
    static func text(of element: SlideElement, in slide: Slide, markdown: String) -> String? {
        switch element {
        case .title:
            return slide.title
        case .text(let b):
            switch slide.blocks[safe: b] {
            case .paragraph(let text)?, .heading(_, let text)?, .quote(let text, _)?: return text
            default: return nil
            }
        case .attribution(let b):
            if case .quote(_, let attribution)? = slide.blocks[safe: b] { return attribution ?? "" }
            return nil
        case .item(let b, let i):
            return item(b, i, in: slide)?.text
        case .itemLead(let b, let i):
            return item(b, i, in: slide).flatMap { SlideDeckParser.splitLead($0.text).lead }
        case .itemRest(let b, let i):
            return item(b, i, in: slide).map { SlideDeckParser.splitLead($0.text).rest }
        case .cell(let b, let row, let column):
            guard case .table(let table)? = slide.blocks[safe: b] else { return nil }
            return row == 0 ? table.header[safe: column] : table.rows[safe: row - 1]?[safe: column]
        case .imageAlt(let b):
            if case .image(let alt, _)? = slide.blocks[safe: b] { return alt }
            return nil
        case .imageURL(let b):
            return slide.source.blocks[safe: b]?.url.map { substring(markdown, $0) }
        case .notes:
            return slide.notes
        }
    }

    private static func item(_ b: Int, _ i: Int, in slide: Slide) -> SlideListItem? {
        if case .list(let items)? = slide.blocks[safe: b] { return items[safe: i] }
        return nil
    }

    /// Where an element's text is in the Markdown.
    static func range(of element: SlideElement, in slide: Slide, markdown: String) -> Range<Int>? {
        let source = slide.source
        switch element {
        case .title: return source.title
        case .text(let b): return source.blocks[safe: b]?.text
        case .attribution(let b): return source.blocks[safe: b]?.attribution
        case .item(let b, let i): return source.blocks[safe: b]?.items[safe: i]?.text
        case .itemLead(let b, let i), .itemRest(let b, let i):
            guard let whole = source.blocks[safe: b]?.items[safe: i]?.text, let raw = text(markdown, whole) else { return nil }
            let sub = Substring(raw)
            let ranges = SlideDeckParser.splitLeadRanges(sub)
            func offsets(_ r: Range<String.Index>) -> Range<Int> {
                let start = raw.utf8.distance(from: raw.startIndex, to: r.lowerBound)
                let end = raw.utf8.distance(from: raw.startIndex, to: r.upperBound)
                return whole.lowerBound + start..<whole.lowerBound + end
            }
            if case .itemLead = element { return ranges.lead.map(offsets) }
            return offsets(ranges.rest)
        case .cell(let b, let row, let column): return source.blocks[safe: b]?.cells[safe: row]?[safe: column]
        case .imageAlt(let b): return source.blocks[safe: b]?.alt
        case .imageURL(let b): return source.blocks[safe: b]?.url
        case .notes: return source.notes.first?.text
        }
    }

    /// The Markdown with an element's text replaced by `newText`, written so it parses back to that text: line
    /// breaks become spaces where the element is one line, a quote's lines keep their `> `, a cell's `|` is
    /// escaped. Nil when the element isn't in the slide; the same Markdown when the text didn't change.
    static func replacing(_ element: SlideElement, in slide: Slide, of markdown: String, with newText: String) -> String? {
        if element == .notes { return settingNotes(newText, in: slide, of: markdown) }
        guard let range = range(of: element, in: slide, markdown: markdown) else { return nil }
        if text(of: element, in: slide, markdown: markdown) == newText { return markdown }
        var written = formatted(newText, for: element, in: slide)
        // A card's text after a lead that had none: keep a space between them.
        if case .itemRest = element, range.isEmpty, !written.isEmpty, range.lowerBound > 0,
           byte(markdown, range.lowerBound - 1).map({ $0 != " " }) ?? false {
            written = " " + written
        }
        return splice(markdown, range, written)
    }

    static func formatted(_ text: String, for element: SlideElement, in slide: Slide) -> String {
        let oneLine = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        switch element {
        case .text(let b):
            switch slide.blocks[safe: b] {
            case .heading?: return oneLine
            case .quote?:
                let paragraphs = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                return paragraphs.joined(separator: "\n>\n> ")
            default: return text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        case .cell: return oneLine.replacingOccurrences(of: "|", with: "\\|")
        case .imageURL: return oneLine.replacingOccurrences(of: " ", with: "%20")
        case .imageAlt: return oneLine.replacingOccurrences(of: "]", with: ")")
        case .notes: return text.trimmingCharacters(in: .whitespacesAndNewlines)
        default: return oneLine
        }
    }

    /// The slide's speaker notes set to `notes`: the first notes comment or line rewritten (others removed), a
    /// new `<!-- notes: -->` comment at the end of the slide, or the notes removed when `notes` is empty.
    static func settingNotes(_ notes: String, in slide: Slide, of markdown: String) -> String {
        let text = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let sources = slide.source.notes
        guard let first = sources.first else {
            guard !text.isEmpty else { return markdown }
            return splice(markdown, slide.source.range.upperBound..<slide.source.range.upperBound,
                          "\n\n<!-- notes: \(text.replacingOccurrences(of: "-->", with: "->")) -->")
        }
        if text == slide.notes { return markdown }
        var result = markdown
        // From the end, so earlier ranges stay put.
        for source in sources.dropFirst().reversed() { result = removingLines(result, source.whole) }
        if text.isEmpty { return removingLines(result, first.whole) }
        return splice(result, first.text, first.isComment ? text.replacingOccurrences(of: "-->", with: "->") : text)
    }

    // MARK: List items

    /// A new, empty item after a list item, with the same indent and marker (the next number in a numbered
    /// list). Returns the Markdown and the new item's index.
    static func insertingItem(after item: (block: Int, item: Int), in slide: Slide, of markdown: String) -> (String, Int)? {
        guard let source = slide.source.blocks[safe: item.block]?.items[safe: item.item],
              var prefix = self.text(markdown, source.lineStart..<source.text.lowerBound) else { return nil }
        // `3. ` becomes `4. `.
        let indent = prefix.prefix(while: { $0 == " " || $0 == "\t" })
        let marker = prefix.dropFirst(indent.count)
        let digits = marker.prefix(while: \.isNumber)
        if !digits.isEmpty, let number = Int(digits) {
            prefix = String(indent) + "\(number + 1)" + marker.dropFirst(digits.count)
        }
        if !prefix.hasSuffix(" ") { prefix += " " }
        return (splice(markdown, source.text.upperBound..<source.text.upperBound, "\n" + prefix), item.item + 1)
    }

    /// The Markdown without a list item's lines.
    static func removingItem(_ item: (block: Int, item: Int), in slide: Slide, of markdown: String) -> String? {
        guard let source = slide.source.blocks[safe: item.block]?.items[safe: item.item] else { return nil }
        return removingLines(markdown, source.lineStart..<source.text.upperBound)
    }

    // MARK: Slides

    /// A new slide after slide `index` (at the end when it's past the last), with a title to type over.
    static func insertingSlide(after index: Int, in deck: SlideDeck, of markdown: String, title: String = "New slide") -> String {
        let end = deck.slides[safe: index]?.source.range.upperBound ?? deck.slides.last?.source.range.upperBound ?? markdown.utf8.count
        return splice(markdown, end..<end, "\n\n---\n\n## \(title)")
    }

    /// A copy of slide `index` right after it.
    static func duplicatingSlide(_ index: Int, in deck: SlideDeck, of markdown: String) -> String {
        guard let range = deck.slides[safe: index]?.source.range, let text = text(markdown, range) else { return markdown }
        return splice(markdown, range.upperBound..<range.upperBound, "\n\n---\n\n" + text)
    }

    /// The deck without slide `index` and the `---` that set it apart. The last slide left can't be removed.
    static func removingSlide(_ index: Int, in deck: SlideDeck, of markdown: String) -> String {
        guard deck.slides.count > 1, let slide = deck.slides[safe: index] else { return markdown }
        if index > 0 {
            return splice(markdown, deck.slides[index - 1].source.range.upperBound..<slide.source.range.upperBound, "")
        }
        return splice(markdown, slide.source.range.lowerBound..<deck.slides[1].source.range.lowerBound, "")
    }

    /// Slide `index` swapped with the one before (`offset` -1) or after (+1).
    static func movingSlide(_ index: Int, by offset: Int, in deck: SlideDeck, of markdown: String) -> String {
        let other = index + offset
        guard offset != 0, deck.slides.indices.contains(index), deck.slides.indices.contains(other) else { return markdown }
        let a = deck.slides[min(index, other)].source.range, b = deck.slides[max(index, other)].source.range
        guard let first = text(markdown, a), let second = text(markdown, b), let between = text(markdown, a.upperBound..<b.lowerBound) else {
            return markdown
        }
        return splice(markdown, a.lowerBound..<b.upperBound, second + between + first)
    }

    // MARK: Slide directives

    /// A key of a slide's `<!-- ... -->` comment.
    enum Directive: String, CaseIterable, Sendable {
        case layout, background, invert, accent, align

        /// The names the parser reads for it.
        var aliases: Set<String> {
            switch self {
            case .layout: ["layout"]
            case .background: ["background", "bg", "backgroundcolor", "background-color", "backgroundimage", "background-image"]
            case .invert: ["invert", "inverted"]
            case .accent: ["accent"]
            case .align: ["align", "text-align"]
            }
        }

        /// `class` words that set the same thing.
        var classWords: Set<String> {
            switch self {
            case .invert: ["invert", "inverted", "inverse"]
            case .align: ["lead", "center", "centered"]
            default: []
            }
        }
    }

    /// The slide's comment with `directive` set to `value` (the key written as `class: invert` for an inverted
    /// slide), or removed when `value` is nil. Other keys stay; a comment left empty is removed; a slide with no
    /// comment gets one on its first line.
    static func settingDirective(_ directive: Directive, to value: String?, in slide: Slide, of markdown: String) -> String {
        var result = markdown
        var written = value == nil
        let line = directive == .invert ? "class: invert" : value.map { "\(directive.rawValue): \($0)" }
        // From the last comment back, so earlier ranges stay put; the new value goes in the first comment.
        for comment in slide.source.comments.reversed() {
            guard let content = text(markdown, comment.content) else { continue }
            var pieces = content.split(whereSeparator: { $0 == ";" || $0 == "\n" })
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let before = pieces
            pieces = pieces.compactMap { removing(directive, from: $0) }
            if comment == slide.source.comments.first, !written, let line {
                pieces.append(line)
                written = true
            }
            guard pieces != before else { continue }
            if pieces.isEmpty {
                result = removingLines(result, comment.whole)
            } else {
                result = splice(result, comment.whole, "<!-- " + pieces.joined(separator: "; ") + " -->")
            }
        }
        if !written, let line {
            let start = slide.source.range.lowerBound
            result = splice(result, start..<start, "<!-- \(line) -->\n")
        }
        return result
    }

    /// The value a slide's comments give `directive` (the last one written wins), nil when none does.
    static func directiveValue(_ directive: Directive, in slide: Slide, markdown: String) -> String? {
        var value: String?
        for comment in slide.source.comments {
            guard let content = text(markdown, comment.content) else { continue }
            for piece in content.split(whereSeparator: { $0 == ";" || $0 == "\n" }) {
                guard let colon = piece.firstIndex(of: ":") else { continue }
                var key = piece[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                while key.hasPrefix("_") { key.removeFirst() }
                if directive.aliases.contains(key.replacingOccurrences(of: "_", with: "-")) {
                    value = piece[piece.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return value
    }

    /// One `key: value` piece of a comment without `directive`: nil to drop it, a shorter `class:` when only
    /// some of its words set it.
    private static func removing(_ directive: Directive, from piece: String) -> String? {
        guard let colon = piece.firstIndex(of: ":") else {
            let words = piece.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            return words.contains(where: directive.classWords.contains) && words.allSatisfy(directive.classWords.contains) ? nil : piece
        }
        var key = piece[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
        while key.hasPrefix("_") { key.removeFirst() }
        key = key.replacingOccurrences(of: "_", with: "-")
        if directive.aliases.contains(key) { return nil }
        if key == "class" || key == "classes", !directive.classWords.isEmpty {
            let words = piece[piece.index(after: colon)...].split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            let kept = words.filter { !directive.classWords.contains($0.lowercased()) }
            if kept.count == words.count { return piece }
            return kept.isEmpty ? nil : "class: " + kept.joined(separator: " ")
        }
        return piece
    }

    // MARK: Front matter

    /// A key of the deck's front matter.
    enum ThemeKey: String, CaseIterable, Sendable {
        case theme, background, text, accent, font, bodyFont = "body-font", corners, density, titleAlign = "title-align"

        var aliases: Set<String> {
            switch self {
            case .theme: ["theme", "preset", "style"]
            case .background: ["background", "bg", "background-color", "backgroundcolor", "background-image", "backgroundimage"]
            case .text: ["text", "color", "foreground", "text-color"]
            case .accent: ["accent", "primary", "accent-color"]
            case .font: ["font", "heading-font", "headingfont", "title-font", "fonts"]
            case .bodyFont: ["body-font", "bodyfont", "text-font"]
            case .corners: ["corners", "corner", "radius", "shape"]
            case .density: ["density", "spacing"]
            case .titleAlign: ["title-align", "titlealign", "align", "title-alignment"]
            }
        }
    }

    /// The deck's front matter with `key` set to `value`, or removed when it's nil. Other keys stay; front matter
    /// is added at the top when there's none, and removed when the last key goes.
    static func settingFrontMatter(_ key: ThemeKey, to value: String?, of markdown: String) -> String {
        var lines = markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let line = value.map { "\(key.rawValue): \(yaml($0))" }
        guard let (end, _) = SlideDeckParser.frontMatter(lines.map { Substring($0) }),
              let close = lines[safe: end - 1].map({ $0.trimmingCharacters(in: .whitespaces) }), close == "---" || close == "...",
              end >= 2 else {
            guard let line else { return markdown }
            return "---\n\(line)\n---\n\n" + markdown
        }
        var keys = Array(lines[1..<(end - 1)])
        var firstMatch: Int?
        for i in keys.indices.reversed() {
            let raw = keys[i]
            guard raw.first != " ", raw.first != "\t", let colon = raw.firstIndex(of: ":") else { continue }
            let name = raw[..<colon].trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "_", with: "-")
            if key.aliases.contains(name) {
                keys.remove(at: i)
                firstMatch = i
            }
        }
        if let line {
            // Where the key was, else after the last key.
            let last = keys.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }).map { $0 + 1 } ?? keys.count
            keys.insert(line, at: firstMatch ?? last)
        }
        let rest = lines[(end - 1)...]
        if keys.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            // No keys left: drop the block and the blank lines after it.
            var after = rest.dropFirst()
            while let first = after.first, first.trimmingCharacters(in: .whitespaces).isEmpty { after = after.dropFirst() }
            return after.joined(separator: "\n")
        }
        return ([lines[0]] + keys + rest).joined(separator: "\n")
    }

    /// A value as YAML: quoted when it has a `#`, `:` or quote in it.
    static func yaml(_ value: String) -> String {
        guard value.contains(where: { "#:\"'{}[],&*!|>%@`".contains($0) }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "'") + "\""
    }

    // MARK: Values

    /// `#RRGGBB`.
    static func hex(_ color: SlideColor) -> String { "#" + color.hex }

    /// A background as a directive or front matter value.
    static func value(of background: SlideBackground) -> String {
        switch background {
        case .color(let color): hex(color)
        case .gradient(let colors, let angle):
            "linear-gradient(" + colors.map(hex).joined(separator: ", ") + ", \(Int(angle.rounded()))deg)"
        case .image(let url): "image: " + url.absoluteString
        }
    }

    // MARK: Bytes

    /// The text at a UTF-8 range, nil when it's out of bounds.
    static func text(_ markdown: String, _ range: Range<Int>) -> String? {
        let utf8 = markdown.utf8
        guard range.lowerBound >= 0, range.upperBound <= utf8.count else { return nil }
        let start = utf8.index(utf8.startIndex, offsetBy: range.lowerBound)
        let end = utf8.index(start, offsetBy: range.count)
        return String(utf8[start..<end])
    }

    private static func substring(_ markdown: String, _ range: Range<Int>) -> String { text(markdown, range) ?? "" }

    private static func byte(_ markdown: String, _ offset: Int) -> Character? {
        text(markdown, offset..<offset + 1)?.first
    }

    /// `markdown` with the UTF-8 range replaced (clamped to the text).
    static func splice(_ markdown: String, _ range: Range<Int>, _ replacement: String) -> String {
        var bytes = Array(markdown.utf8)
        let lower = min(max(range.lowerBound, 0), bytes.count), upper = min(max(range.upperBound, lower), bytes.count)
        bytes.replaceSubrange(lower..<upper, with: Array(replacement.utf8))
        return String(decoding: bytes, as: UTF8.self)
    }

    /// `markdown` without the range and the line break before it (or after it, at the very start), so no
    /// empty line is left where it was.
    static func removingLines(_ markdown: String, _ range: Range<Int>) -> String {
        var range = range
        if range.lowerBound > 0, byte(markdown, range.lowerBound - 1) == "\n" {
            range = range.lowerBound - 1..<range.upperBound
        } else if byte(markdown, range.upperBound) == "\n" {
            range = range.lowerBound..<range.upperBound + 1
        }
        return splice(markdown, range, "")
    }
}
