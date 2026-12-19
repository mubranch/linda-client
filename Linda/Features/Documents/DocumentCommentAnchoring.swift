import Foundation

// Where comments sit on the page. The page's text is read as the page draws it (inline Markdown left out), one unit
// per text the page shows (a heading, a paragraph, an item, a quote's paragraph, a cell, a caption, a cover field;
// a chart, diagram, formula or CSV block by its source), joined with line breaks into one text. An anchor is a
// quote of that text with a little before and after it; it's found again by the quote (the occurrence whose
// surroundings match best), then ignoring case, then by its surroundings with whatever now sits between them. A
// thread whose text is gone is detached.

/// One text on the page a comment can sit on, and where it is in the page's text (counted in characters).
nonisolated struct DocCommentUnit: Equatable, Sendable {
    var element: DocElement
    /// Its block on the page; nil for the cover.
    var block: Int?
    var text: String
    var start: Int
    /// Drawn as a whole (a chart, a diagram, a formula, CSV, a figure without captions): highlighted as a block.
    var isWhole = false

    var end: Int { start + text.count }
}

/// A thread found on the page: the stretch of the page's text it covers.
nonisolated struct DocCommentPlacement: Equatable, Sendable {
    var range: Range<Int>
    /// The block it starts in (nil for the cover), where its marker goes.
    var block: Int?
}

/// A part of a text to highlight, in characters of the text as drawn.
nonisolated struct DocCommentHighlight: Equatable, Sendable {
    var range: Range<Int>
    /// The thread is open: a stronger highlight.
    var active: Bool
}

nonisolated struct DocCommentText: Sendable {
    let units: [DocCommentUnit]
    /// The page's text: every unit's, a line break between them.
    let text: [Character]

    init(page: DocumentPage) {
        var units: [DocCommentUnit] = []
        var offset = 0
        func add(_ element: DocElement, _ block: Int?, _ text: String, whole: Bool = false) {
            units.append(DocCommentUnit(element: element, block: block, text: text, start: offset, isWhole: whole))
            offset += text.count + 1
        }
        if let cover = page.cover {
            for field in DocCover.Field.allCases {
                if let text = cover.text(field) { add(.cover(field), nil, Self.plain(text.text)) }
            }
        }
        for block in page.visibleBlocks {
            let b = block.id
            switch block.kind {
            case .heading(_, let text), .paragraph(let text): add(.block(b), b, Self.plain(text.text))
            case .item(let item): add(.block(b), b, Self.plain(item.text.text))
            case .code(let language, let text):
                let drawn = DocRichBlock(language: language) != nil || DocExtraBlock(language: language) != nil
                add(.block(b), b, text.text, whole: drawn)
            case .quote(let quote):
                if let title = quote.title { add(.calloutTitle(b), b, Self.plain(title.text)) }
                for (n, paragraph) in quote.paragraphs.enumerated() { add(.quote(b, n), b, Self.plain(paragraph.text)) }
            case .table(let table):
                if let caption = table.caption { add(.caption(b, 0), b, Self.plain(caption.text)) }
                for (column, cell) in table.header.enumerated() { add(.cell(b, row: 0, column: column), b, Self.plain(cell.text)) }
                for (r, row) in table.rows.enumerated() {
                    for (column, cell) in row.enumerated() { add(.cell(b, row: r + 1, column: column), b, Self.plain(cell.text)) }
                }
            case .figure(let figure):
                let captions = figure.images.enumerated().filter { $0.element.caption != nil }
                if captions.isEmpty {
                    add(.block(b), b, figure.images.map { $0.alt.isEmpty ? "Image" : $0.alt }.joined(separator: " "), whole: true)
                } else {
                    for (n, image) in captions { add(.caption(b, n), b, Self.plain(image.caption?.text ?? "")) }
                }
            case .rule, .pageBreak, .pending:
                break
            }
        }
        self.units = units
        text = Array(units.map(\.text).joined(separator: "\n"))
    }

    /// Inline Markdown as the page draws it: emphasis and links as their text, an image as its alt text.
    static func plain(_ markdown: String) -> String { plain(DocumentMarkdown.parseInlines(markdown)) }

    static func plain(_ inlines: [DocumentMarkdown.Inline]) -> String {
        inlines.map { inline -> String in
            switch inline {
            case .text(let s), .code(let s): s
            case .strong(let c), .emphasis(let c), .strike(let c), .link(let c, _): plain(c)
            case .image(let alt, _): alt.isEmpty ? "Image" : alt
            case .lineBreak: "\n"
            }
        }.joined()
    }

    // MARK: Making anchors

    /// An anchor on part of a text: `range` counts characters of the unit's text as drawn.
    func anchor(_ element: DocElement, range: Range<Int>) -> DocCommentAnchor? {
        guard let unit = units.first(where: { $0.element == element }) else { return nil }
        let lower = min(max(range.lowerBound, 0), unit.text.count), upper = min(max(range.upperBound, lower), unit.text.count)
        guard upper > lower else { return nil }
        return anchor(unit.start + lower..<unit.start + upper, isBlock: false)
    }

    /// An anchor on a whole block (the first 400 characters of its text, which find it again).
    func anchor(block: Int?) -> DocCommentAnchor? {
        let inBlock = units.filter { $0.block == block }
        guard let first = inBlock.first, let last = inBlock.last else { return nil }
        var range = first.start..<last.end
        if range.isEmpty { return nil }
        if range.count > 400 { range = range.lowerBound..<range.lowerBound + 400 }
        return anchor(range, isBlock: true)
    }

    private func anchor(_ range: Range<Int>, isBlock: Bool) -> DocCommentAnchor {
        let n = DocumentCommentStore.contextLength
        return DocCommentAnchor(quote: String(text[range]),
                                prefix: String(text[max(0, range.lowerBound - n)..<range.lowerBound]),
                                suffix: String(text[range.upperBound..<min(text.count, range.upperBound + n)]),
                                isBlock: isBlock)
    }

    /// A selection made in a text's field, whose text is the Markdown source: where the selected text is in the
    /// text as drawn. `before` is the source before the selection, `selected` the selected source.
    func range(in element: DocElement, before: String, selected: String, isCode: Bool) -> Range<Int>? {
        guard let unit = units.first(where: { $0.element == element }) else { return nil }
        let quote = Array((isCode ? selected : Self.plain(selected)).trimmingCharacters(in: .whitespacesAndNewlines))
        guard !quote.isEmpty else { return nil }
        let guess = (isCode ? before : Self.plain(before)).count
        let unitText = Array(unit.text)
        let found = Self.occurrences(of: quote, in: unitText, equal: ==)
        if let best = found.min(by: { abs($0 - guess) < abs($1 - guess) }) { return best..<best + quote.count }
        // Markers cut in half by the selection: the closest stretch of the same length.
        let lower = min(max(guess, 0), unitText.count)
        let upper = min(lower + quote.count, unitText.count)
        return upper > lower ? lower..<upper : nil
    }

    // MARK: Finding anchors

    /// Where an anchor is now; nil when its text is gone.
    func place(_ anchor: DocCommentAnchor) -> DocCommentPlacement? {
        guard let range = resolve(anchor) else { return nil }
        return DocCommentPlacement(range: range, block: unit(at: range.lowerBound)?.block)
    }

    func resolve(_ anchor: DocCommentAnchor) -> Range<Int>? {
        let quote = Array(anchor.quote)
        guard !quote.isEmpty else { return nil }
        let prefix = Array(anchor.prefix), suffix = Array(anchor.suffix)
        // The quote as it was, or written differently in case.
        for equal in [{ (a: Character, b: Character) in a == b }, { (a: Character, b: Character) in a.lowercased() == b.lowercased() }] {
            let found = Self.occurrences(of: quote, in: text, equal: equal)
            let scored = found.map { (at: $0, score: score($0, quote.count, prefix, suffix)) }.sorted { $0.score > $1.score }
            if let best = scored.first {
                // Two occurrences matching the text around the comment equally well: which one was meant can't be
                // told, so it detaches rather than moving to a passage nobody commented on.
                if scored.count > 1, !(prefix.isEmpty && suffix.isEmpty), scored[1].score == best.score { break }
                return best.at..<best.at + quote.count
            }
        }
        // The quote was edited: what now sits between what came before it and what came after.
        let minContext = 6
        guard prefix.count >= minContext, suffix.count >= minContext else { return nil }
        let reach = max(quote.count * 3, quote.count + 200)
        for start in Self.occurrences(of: prefix, in: text, equal: ==) {
            let from = start + prefix.count
            let window = Array(text[from..<min(text.count, from + reach + suffix.count)])
            if let end = Self.occurrences(of: suffix, in: window, equal: ==).first, end > 0 {
                return from..<from + end
            }
        }
        return nil
    }

    /// How well the text around an occurrence matches the anchor's: characters matching before and after it.
    private func score(_ at: Int, _ length: Int, _ prefix: [Character], _ suffix: [Character]) -> Int {
        var n = 0
        while n < prefix.count, at - 1 - n >= 0, text[at - 1 - n] == prefix[prefix.count - 1 - n] { n += 1 }
        var m = 0
        while m < suffix.count, at + length + m < text.count, text[at + length + m] == suffix[m] { m += 1 }
        return n + m
    }

    static func occurrences(of needle: [Character], in haystack: [Character], equal: (Character, Character) -> Bool) -> [Int] {
        guard !needle.isEmpty, needle.count <= haystack.count else { return [] }
        var out: [Int] = []
        var i = 0
        while i <= haystack.count - needle.count {
            var j = 0
            while j < needle.count, equal(haystack[i + j], needle[j]) { j += 1 }
            if j == needle.count { out.append(i) }
            i += 1
        }
        return out
    }

    func unit(at offset: Int) -> DocCommentUnit? {
        units.first { offset >= $0.start && offset < $0.end + 1 }
    }

    /// The parts of each text a stretch of the page's text covers, in characters of that text.
    func pieces(of range: Range<Int>) -> [(unit: DocCommentUnit, range: Range<Int>)] {
        units.compactMap { unit in
            let lower = max(range.lowerBound, unit.start), upper = min(range.upperBound, unit.end)
            guard upper > lower || (unit.text.isEmpty && range.contains(unit.start)) else { return nil }
            return (unit, lower - unit.start..<upper - unit.start)
        }
    }
}

/// The threads of a document as its page shows them: where each one is, which are detached, and the highlights.
nonisolated struct DocCommentLayout: Sendable {
    var placed: [(thread: DocCommentThread, placement: DocCommentPlacement)] = []
    var detached: [DocCommentThread] = []
    /// Each text's highlights.
    var highlights: [DocElement: [DocCommentHighlight]] = [:]
    /// Blocks highlighted whole (drawn blocks), and whether the open thread is one of them.
    var wholeBlocks: [Int: Bool] = [:]

    init() {}

    /// `draft` is the passage of a comment being written: highlighted as open, with no marker. Resolved threads
    /// keep their marker but lose their highlight.
    init(threads: [DocCommentThread], page: DocumentPage, active: String?, draft: DocCommentAnchor? = nil) {
        let text = DocCommentText(page: page)
        for thread in threads {
            guard let placement = text.place(thread.anchor) else {
                if !thread.resolved { detached.append(thread) }
                continue
            }
            placed.append((thread, placement))
            if !thread.resolved { mark(placement, isBlock: thread.anchor.isBlock, active: thread.id == active, in: text) }
        }
        if let draft, let placement = text.place(draft) { mark(placement, isBlock: draft.isBlock, active: true, in: text) }
    }

    private mutating func mark(_ placement: DocCommentPlacement, isBlock: Bool, active: Bool, in text: DocCommentText) {
        var range = placement.range
        if isBlock {
            // A whole block: every text of the block it starts in.
            let inBlock = text.units.filter { $0.block == placement.block }
            if let first = inBlock.first, let last = inBlock.last { range = first.start..<max(last.end, range.upperBound) }
        }
        for (unit, local) in text.pieces(of: range) {
            if unit.isWhole, let block = unit.block {
                wholeBlocks[block] = (wholeBlocks[block] ?? false) || active
            } else if !local.isEmpty {
                highlights[unit.element, default: []].append(DocCommentHighlight(range: local, active: active))
            }
        }
    }
}
