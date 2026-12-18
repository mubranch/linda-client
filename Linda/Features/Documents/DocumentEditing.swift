import Foundation

// Edits made on the rendered document, written back into its Markdown so the model sees them as if it had
// written them: a text edit replaces only the text an element came from (the `#`, `- `, `> ` or `|` around it
// stay), a new block is written in the Markdown the model writes, and list items come and go a line at a time.
// Every function takes and returns the whole Markdown with `\n` line endings (SlideDeckParser.normalized), which
// is what DocumentPage's ranges count in, and never fails on odd input: an element that isn't there leaves the
// Markdown as it was.

/// A text on the rendered document that can be edited.
nonisolated enum DocElement: Hashable, Sendable {
    /// A heading's, paragraph's, list item's or code block's text.
    case block(Int)
    /// One paragraph of a quote or callout.
    case quote(Int, Int)
    /// A callout's own title.
    case calloutTitle(Int)
    /// A table cell; row 0 is the header.
    case cell(Int, row: Int, column: Int)
    /// A text on the cover (a front matter value, or the heading it stands for).
    case cover(DocCover.Field)
    /// A caption: a figure's image's (by its index in the figure), or a table's (index 0).
    case caption(Int, Int)

    /// The block it's in, nil for the cover.
    var block: Int? {
        switch self {
        case .block(let b), .quote(let b, _), .calloutTitle(let b), .cell(let b, _, _), .caption(let b, _): b
        case .cover: nil
        }
    }

    /// A short name, for accessibility and UI tests.
    var name: String {
        switch self {
        case .block(let b): "block\(b)"
        case .quote(let b, let p): "quote\(b).\(p)"
        case .calloutTitle(let b): "calloutTitle\(b)"
        case .cell(let b, let row, let column): "cell\(b).\(row).\(column)"
        case .cover(let field): "cover.\(field.rawValue)"
        case .caption(let b, let n): "caption\(b).\(n)"
        }
    }
}

/// A kind of block the "+" between blocks adds.
nonisolated enum DocNewBlock: String, CaseIterable, Sendable {
    case paragraph, heading, bullets, numbers

    var label: String {
        switch self {
        case .paragraph: "Text"
        case .heading: "Heading"
        case .bullets: "Bulleted list"
        case .numbers: "Numbered list"
        }
    }

    var symbol: String {
        switch self {
        case .paragraph: "text.alignleft"
        case .heading: "textformat.size"
        case .bullets: "list.bullet"
        case .numbers: "list.number"
        }
    }

    /// The Markdown that goes before its text.
    var marker: String {
        switch self {
        case .paragraph: ""
        case .heading: "## "
        case .bullets: "- "
        case .numbers: "1. "
        }
    }
}

nonisolated enum DocMarkdownEdit {
    // MARK: Text

    /// Where an element's text is, and what it shows.
    static func source(of element: DocElement, in page: DocumentPage) -> DocText? {
        switch element {
        case .cover(let field):
            return page.cover?.text(field)
        case .block(let b):
            switch page.blocks[safe: b]?.kind {
            case .heading(_, let text)?, .paragraph(let text)?, .code(_, let text)?: return text
            case .item(let item)?: return item.text
            default: return nil
            }
        case .quote(let b, let p):
            if case .quote(let quote)? = page.blocks[safe: b]?.kind { return quote.paragraphs[safe: p] }
            return nil
        case .calloutTitle(let b):
            if case .quote(let quote)? = page.blocks[safe: b]?.kind { return quote.title }
            return nil
        case .cell(let b, let row, let column):
            guard case .table(let table)? = page.blocks[safe: b]?.kind else { return nil }
            return row == 0 ? table.header[safe: column] : table.rows[safe: row - 1]?[safe: column]
        case .caption(let b, let n):
            switch page.blocks[safe: b]?.kind {
            case .table(let table)?: return n == 0 ? table.caption : nil
            case .figure(let figure)?: return figure.images[safe: n]?.caption
            default: return nil
            }
        }
    }

    /// The text a field starts with.
    static func text(of element: DocElement, in page: DocumentPage) -> String? { source(of: element, in: page)?.text }

    /// Whether an element's text is multi-line code (Return types a line break).
    static func isCode(_ element: DocElement, in page: DocumentPage) -> Bool {
        if case .block(let b) = element, case .code? = page.blocks[safe: b]?.kind { return true }
        return false
    }

    /// The Markdown with an element's text replaced by `newText`, written so it parses back to that text: a
    /// line break in a paragraph becomes a hard break that keeps the quote's `> ` or the item's indent, a cell's
    /// `|` is escaped, a heading stays on one line, a front matter value is quoted when it needs to be. An empty
    /// heading or paragraph takes its block with it. Nil when the element isn't there; the same Markdown when
    /// the text didn't change.
    static func replacing(_ element: DocElement, in page: DocumentPage, of markdown: String, with newText: String) -> String? {
        guard let source = source(of: element, in: page) else { return nil }
        if source.text == newText { return markdown }
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let b = element.block, case .block = element, trimmed.isEmpty, let block = page.blocks[safe: b] {
            switch block.kind {
            case .heading, .paragraph: return removingBlock(b, in: page, of: markdown)
            default: break
            }
        }
        let written: String
        let oneLine = newText.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        if source.isValue {
            written = SlideMarkdownEdit.yaml(oneLine)
        } else if isCode(element, in: page) {
            var lines = newText.components(separatedBy: "\n")
            while lines.last?.isEmpty == true, lines.count > 1 { lines.removeLast() }
            written = lines.enumerated().map { n, line in n == 0 || line.isEmpty ? line : source.prefix + line }.joined(separator: "\n")
            if source.range.isEmpty, !written.isEmpty {
                // An empty block: the code goes on lines of its own before the closing fence.
                return SlideMarkdownEdit.splice(markdown, source.range, source.prefix + written + "\n")
            }
        } else {
            switch element {
            case .cell: written = oneLine.replacingOccurrences(of: "|", with: "\\|")
            case .calloutTitle, .cover: written = oneLine
            case .caption(let b, _):
                // A figure's caption sits in the image's quoted title.
                if case .figure? = page.blocks[safe: b]?.kind {
                    let bytes = Array(markdown.utf8)
                    let before = source.range.lowerBound > 0 && source.range.lowerBound <= bytes.count ? bytes[source.range.lowerBound - 1] : 34
                    let quote = before == UInt8(ascii: "'") ? "'" : "\""
                    written = oneLine.replacingOccurrences(of: quote, with: "\\" + quote)
                } else {
                    written = oneLine
                }
            case .block(let b):
                if case .heading? = page.blocks[safe: b]?.kind { written = oneLine } else { written = paragraph(trimmed, prefix: source.prefix) }
            default: written = paragraph(trimmed, prefix: source.prefix)
            }
        }
        return SlideMarkdownEdit.splice(markdown, source.range, written)
    }

    /// A paragraph's text with its line breaks as hard breaks (a backslash), each new line after `prefix`;
    /// a blank line starts a new paragraph in the same container.
    static func paragraph(_ text: String, prefix: String) -> String {
        let lines = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        var out = ""
        for (n, line) in lines.enumerated() {
            if n > 0 {
                let previousBlank = lines[n - 1].isEmpty
                if line.isEmpty {
                    out += "\n" + prefix.trimmingCharacters(in: .whitespaces)
                    continue
                }
                out += (previousBlank ? "\n" : "\\\n") + prefix
            }
            out += line
        }
        return out
    }

    // MARK: List items

    /// A new, empty item after a list item, with its indent and marker (the next number in a numbered list, an
    /// open box in a task list). Returns the Markdown and where the new item's text goes.
    static func insertingItem(after b: Int, in page: DocumentPage, of markdown: String) -> (String, Int)? {
        guard case .item(let item)? = page.blocks[safe: b]?.kind,
              var prefix = SlideMarkdownEdit.text(markdown, item.lineStart..<item.text.range.lowerBound) else { return nil }
        let indent = prefix.prefix(while: { $0 == " " || $0 == "\t" })
        let marker = prefix.dropFirst(indent.count)
        let digits = marker.prefix(while: \.isNumber)
        if !digits.isEmpty, let number = Int(digits) {
            prefix = String(indent) + "\(number + 1)" + marker.dropFirst(digits.count)
        }
        if item.checked != nil { prefix = prefix.replacingOccurrences(of: "[x]", with: "[ ]").replacingOccurrences(of: "[X]", with: "[ ]") }
        if !prefix.hasSuffix(" ") { prefix += " " }
        let at = item.text.range.upperBound
        let edited = SlideMarkdownEdit.splice(markdown, at..<at, "\n" + prefix)
        return (edited, at + 1 + prefix.utf8.count)
    }

    /// The Markdown without a list item's lines.
    static func removingItem(_ b: Int, in page: DocumentPage, of markdown: String) -> String? {
        guard case .item(let item)? = page.blocks[safe: b]?.kind else { return nil }
        return SlideMarkdownEdit.removingLines(markdown, item.lineStart..<item.text.range.upperBound)
    }

    /// A task item ticked or unticked.
    static func togglingTask(_ b: Int, in page: DocumentPage, of markdown: String) -> String? {
        guard case .item(let item)? = page.blocks[safe: b]?.kind, let range = item.checkRange, let checked = item.checked else { return nil }
        return SlideMarkdownEdit.splice(markdown, range, checked ? "[ ]" : "[x]")
    }

    // MARK: Blocks

    /// A new block with `text` after block `b` (before the first block when `b` is -1), set apart by blank
    /// lines. Returns the Markdown and where the new block's text starts. Nil when there's nothing to write.
    static func insertingBlock(_ kind: DocNewBlock, text: String, after b: Int, in page: DocumentPage, of markdown: String) -> (String, Int)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || kind == .bullets || kind == .numbers else { return nil }
        let body = kind == .heading
            ? trimmed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ")
            : paragraph(trimmed, prefix: kind == .paragraph ? "" : String(repeating: " ", count: kind.marker.count))
        let block = kind.marker + body
        let length = markdown.utf8.count
        if b < 0 {
            // At the top, after any front matter.
            let at = page.blocks.first?.range.lowerBound ?? page.frontMatter.map { min($0.upperBound + 1, length) } ?? 0
            var insert = block + "\n\n"
            if page.blocks.isEmpty, at > 0 { insert = "\n" + block + "\n" }
            let edited = SlideMarkdownEdit.splice(markdown, at..<at, insert)
            return (edited, at + (insert.hasPrefix("\n") ? 1 : 0) + kind.marker.utf8.count)
        }
        guard let after = page.blocks[safe: b] else { return nil }
        let at = after.range.upperBound
        var insert = "\n\n" + block
        // A line right after would run on into the new block: keep a blank line after it too.
        let next = SlideMarkdownEdit.text(markdown, at..<min(at + 2, length)) ?? ""
        if next.hasPrefix("\n"), next.count == 2, next != "\n\n" { insert += "\n" }
        let edited = SlideMarkdownEdit.splice(markdown, at..<at, insert)
        return (edited, at + 2 + kind.marker.utf8.count)
    }

    /// The Markdown without block `b` and the blank lines after it.
    static func removingBlock(_ b: Int, in page: DocumentPage, of markdown: String) -> String {
        guard let block = page.blocks[safe: b] else { return markdown }
        let bytes = Array(markdown.utf8)
        var start = block.range.lowerBound, end = block.range.upperBound
        while end < bytes.count, bytes[end] == 10 { end += 1 }
        // The last block: take the blank lines before it instead.
        if end >= bytes.count { while start > 0, bytes[start - 1] == 10 { start -= 1 } }
        return SlideMarkdownEdit.splice(markdown, start..<end, end >= bytes.count && start > 0 ? "\n" : "")
    }

    /// The block whose text starts at, or holds, a byte offset.
    static func block(at offset: Int, in page: DocumentPage) -> Int? {
        page.blocks.first { $0.range.contains(offset) || $0.range.upperBound == offset || $0.range.lowerBound == offset }?.id
    }
}
