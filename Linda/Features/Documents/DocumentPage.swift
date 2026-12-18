import Foundation

// A document as the panel draws and edits it: its front matter (theme, cover), then its blocks, each knowing
// where its text came from in the Markdown so an edit made on the rendered page rewrites just that text and
// leaves the `#`, `- `, `>` and `|` around it. Ranges count UTF-8 bytes of the Markdown with its line endings
// made `\n` (SlideDeckParser.normalized), as the slide editor's do. Parsing never fails and runs on every
// streamed chunk: an unclosed fence, comment or front matter just runs to the end.
//
// It covers what documents use (headings, paragraphs, lists and task lists, code, quotes and GitHub callouts,
// tables, rules, images, `<!-- page-break -->`); exports read the same Markdown through DocumentMarkdown.

/// Text on the page and where it is in the Markdown.
nonisolated struct DocText: Equatable, Sendable {
    /// What a field starts with: inline Markdown kept, the lines of a paragraph joined (a hard break as `\n`).
    var text: String
    /// The bytes it came from, markers around it excluded.
    var range: Range<Int>
    /// Written before each line after the first when the text gets line breaks: `> ` in a quote, the content
    /// column's spaces in a list item, a code block's indent.
    var prefix: String = ""
    /// A front matter value: written back as YAML.
    var isValue = false
}

nonisolated struct DocListItem: Equatable, Sendable {
    var ordered: Bool
    var number: Int
    /// For a task item, whether it's ticked; nil otherwise.
    var checked: Bool?
    /// Where `[ ]` or `[x]` is, for a task item.
    var checkRange: Range<Int>?
    var text: DocText
    /// The start of the item's line (its indent and marker come before the text).
    var lineStart: Int
}

nonisolated struct DocQuote: Equatable, Sendable {
    var callout: DocCalloutKind?
    /// A callout's own title, written after its marker (`> [!TIP] Before you start`).
    var title: DocText?
    var paragraphs: [DocText]
}

nonisolated struct DocTable: Equatable, Sendable {
    var header: [DocText]
    var alignments: [DocumentMarkdown.Alignment]
    var rows: [[DocText]]
    /// A `Table: …` line after it (pandoc's caption).
    var caption: DocText?

    /// Whether each column holds numbers (every filled cell of the body reads as one), so it lines up on the right.
    var numericColumns: [Bool] {
        header.indices.map { column in
            let cells = rows.compactMap { $0[safe: column]?.text }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return !cells.isEmpty && cells.allSatisfy { DocTable.isNumeric($0) }
        }
    }

    /// The alignment a column is drawn with: its own, else on the right for numbers.
    func alignment(_ column: Int) -> DocumentMarkdown.Alignment {
        switch alignments[safe: column] {
        case .left?: return .left
        case .center?: return .center
        case .right?: return .right
        default: return numericColumns[safe: column] == true ? .right : .none
        }
    }

    /// A cell that reads as a number: "1,250", "$4.2M", "-3%", "(12)", "+0.5 pts", "—" for none.
    static func isNumeric(_ cell: String) -> Bool {
        isNumeric(plain: DocumentMarkdown.plainText(DocumentMarkdown.parseInlines(cell)))
    }

    static func isNumeric(plain text: String) -> Bool {
        let plain = text.trimmingCharacters(in: .whitespaces)
        if ["—", "–", "-", "n/a", "N/A", "—%"].contains(plain) { return true }
        return plain.range(of: #"^[+\-−±(]?\s?[$€£¥₹]?\s?\d[\d,. ]*(\.\d+)?\s?(%|[kKmMbB]n?|x|×|pts?|pp|bps)?\)?$"#, options: .regularExpression) != nil
    }

    /// The table's caption written as pandoc writes it, or nil for a line that isn't one.
    static func caption(_ line: DocLine) -> DocText? {
        let trimmed = line.text.drop { $0 == " " || $0 == "\t" }
        guard trimmed.lowercased().hasPrefix("table:") else { return nil }
        let rest = SlideDeckParser.trim(trimmed.dropFirst(6))
        guard !rest.isEmpty else { return nil }
        return DocText(text: String(rest), range: line.offset(rest.startIndex)..<line.offset(rest.endIndex))
    }
}

/// How wide an image is asked to be: `{width=50%}` or `{width=320px}` after it, or `<!-- width: 50% -->`.
nonisolated enum DocImageWidth: Equatable, Sendable {
    /// A share of the text's width, from 0 to 1.
    case fraction(Double)
    case points(Double)

    init?(_ text: String) {
        var value = text.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
        if value.hasSuffix("%"), let n = Double(value.dropLast().trimmingCharacters(in: .whitespaces)), n > 0 {
            self = .fraction(min(n / 100, 1))
            return
        }
        var factor = 1.0
        for (unit, f) in [("px", 1.0), ("pt", 1.0), ("in", 72.0), ("cm", 28.35), ("mm", 2.835)] where value.hasSuffix(unit) {
            value = String(value.dropLast(unit.count)).trimmingCharacters(in: .whitespaces)
            factor = f
        }
        guard let n = Double(value), n > 0 else { return nil }
        self = n <= 1 && factor == 1 ? .fraction(n) : .points(n * factor)
    }

    /// The width in a column `available` points wide.
    func points(in available: Double) -> Double {
        switch self {
        case .fraction(let f): available * f
        case .points(let p): min(p, available)
        }
    }
}

/// One image of a figure: where it loads from, its alt text, its caption (the Markdown title, `"…"`) and width.
nonisolated struct DocFigureImage: Equatable, Sendable {
    var alt: String
    var url: String
    var caption: DocText?
    var width: DocImageWidth?
}

/// A paragraph of only images: one figure, or two or more side by side.
nonisolated struct DocFigure: Equatable, Sendable {
    var images: [DocFigureImage]
}

nonisolated struct DocBlock: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        case heading(level: Int, text: DocText)
        case paragraph(DocText)
        case item(DocListItem)
        case quote(DocQuote)
        case code(language: String, text: DocText)
        case table(DocTable)
        /// A paragraph of only images: a figure, or several side by side.
        case figure(DocFigure)
        case rule
        case pageBreak
        /// `<!-- pending: what it will cover -->`: a section the model hasn't written yet (DocumentSections).
        case pending(String)
    }

    /// Its index in the page.
    var id: Int
    var kind: Kind
    /// From the start of its first line to the end of its last.
    var range: Range<Int>
    /// How deep in a list it sits: 0 at the top, 1 for an item's own paragraph or a nested item.
    var level: Int = 0
}

/// The cover drawn above the text when the front matter says `cover: true`.
nonisolated struct DocCover: Equatable, Sendable {
    /// The front matter's `title`, else the first `# ` heading (which the cover then replaces).
    var title: DocText?
    /// The document's own title when neither is there.
    var fallbackTitle: String?
    var subtitle: DocText?
    var author: DocText?
    var date: DocText?
    /// The `# ` heading the cover stands in for, left out of the page.
    var hiddenBlock: Int?

    enum Field: String, CaseIterable, Sendable { case title, subtitle, author, date }

    func text(_ field: Field) -> DocText? {
        switch field {
        case .title: title
        case .subtitle: subtitle
        case .author: author
        case .date: date
        }
    }
}

nonisolated struct DocumentPage: Equatable, Sendable {
    var theme = DocThemeSpec()
    /// The front matter's fields, keys lowercased.
    var fields: [String: String] = [:]
    /// Where each front matter value is, by key.
    var fieldRanges: [String: Range<Int>] = [:]
    /// The front matter block, both `---` lines included.
    var frontMatter: Range<Int>?
    var cover: DocCover?
    var blocks: [DocBlock] = []

    /// The page for `markdown`; `title` is the document's own, for a cover without one.
    static func parse(_ markdown: String, title: String? = nil) -> DocumentPage {
        let text = SlideDeckParser.normalized(markdown)
        var lines: [DocLine] = []
        var offset = 0
        for sub in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lines.append(DocLine(text: sub, start: offset))
            offset += sub.utf8.count + 1
        }
        var page = DocumentPage()
        if let streaming = Self.streamingFrontMatter(lines.map(\.text)) {
            // Front matter still coming in, its last line a key half written: none of it shows yet.
            page.fields = streaming
            page.theme = DocThemeSpec(fields: streaming)
            lines = []
        } else if let (end, fields) = SlideDeckParser.frontMatter(lines.map(\.text)) {
            page.fields = fields
            page.theme = DocThemeSpec(fields: fields)
            page.frontMatter = 0..<lines[end - 1].end
            for line in lines[1..<end] {
                guard line.text.first != " ", line.text.first != "\t", let colon = line.text.firstIndex(of: ":") else { continue }
                let key = line.text[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                let raw = SlideDeckParser.trim(line.text[line.text.index(after: colon)...])
                if page.fieldRanges[key] == nil, !key.isEmpty { page.fieldRanges[key] = line.offset(raw.startIndex)..<line.offset(raw.endIndex) }
            }
            lines.removeFirst(end)
        } else if lines.count == 1, ["-", "--", "---"].contains(lines[0].text.trimmingCharacters(in: .whitespaces)) {
            // Front matter's opening line (or the start of it), streamed alone.
            lines = []
        }
        var parser = DocParser(lines: lines)
        page.blocks = parser.run()
        page.cover = page.makeCover(title: title)
        return page
    }

    /// The fields of front matter that's still streaming and whose last line is a key not yet followed by its
    /// colon (`---` then `the`), which on its own wouldn't read as front matter; nil otherwise.
    static func streamingFrontMatter(_ lines: [Substring]) -> [String: String]? {
        guard lines.count >= 2, let last = lines.last, lines[0].trimmingCharacters(in: .whitespaces) == "---",
              last.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }),
              !lines.dropFirst().contains(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else { return nil }
        let before = Array(lines.dropLast())
        if before.count == 1 { return [:] }
        guard let (end, fields) = SlideDeckParser.frontMatter(before), end == before.count else { return nil }
        return fields
    }

    /// The text with any front matter left out, as the Library's previews show it.
    static func body(of markdown: String) -> String {
        let text = SlideDeckParser.normalized(markdown)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let (end, _) = SlideDeckParser.frontMatter(lines) else { return text }
        return lines.dropFirst(end).joined(separator: "\n")
    }

    private func makeCover(title: String?) -> DocCover? {
        let flag = (fields["cover"] ?? "").lowercased()
        guard ["true", "yes", "on", "1"].contains(flag) else { return nil }
        var cover = DocCover()
        func value(_ keys: [String]) -> DocText? {
            for key in keys {
                if let text = fields[key], !text.isEmpty, let range = fieldRanges[key] { return DocText(text: text, range: range, isValue: true) }
            }
            return nil
        }
        cover.title = value(["title"])
        cover.subtitle = value(["subtitle", "tagline", "description", "summary"])
        cover.author = value(["author", "authors", "by"])
        cover.date = value(["date"])
        if case .heading(1, let heading)? = blocks.first?.kind {
            if cover.title == nil {
                cover.title = heading
                cover.hiddenBlock = 0
            } else if Self.plain(heading.text) == Self.plain(cover.title?.text ?? "") {
                cover.hiddenBlock = 0
            }
        }
        if cover.title == nil { cover.fallbackTitle = title }
        return cover
    }

    private static func plain(_ text: String) -> String {
        DocumentMarkdown.plainText(DocumentMarkdown.parseInlines(text)).trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// The blocks the page shows: all of them but the heading a cover stands in for.
    var visibleBlocks: [DocBlock] { blocks.filter { $0.id != cover?.hiddenBlock } }
}

// MARK: - Parsing

/// A line, or what's left of one inside a quote, and where it starts in the Markdown.
nonisolated struct DocLine: Sendable {
    let text: Substring
    let start: Int

    /// The byte offset of an index in the line.
    func offset(_ index: Substring.Index) -> Int { start + text.utf8.distance(from: text.startIndex, to: index) }
    var end: Int { start + text.utf8.count }
}

private nonisolated struct DocParser {
    let lines: [DocLine]
    var i = 0
    var blocks: [DocBlock] = []

    init(lines: [DocLine]) { self.lines = lines }

    mutating func run() -> [DocBlock] {
        while i < lines.count {
            let line = lines[i]
            if Self.isBlank(line.text) { i += 1; continue }
            if Self.isCommentStart(line.text) { comment(); continue }
            if Self.fence(line.text) != nil { code(level: 0); continue }
            if heading() { continue }
            if Self.isRule(line.text) {
                add(.rule, i..<(i + 1))
                i += 1
                continue
            }
            if Self.indent(line.text) < 4, line.text.drop(while: { $0 == " " }).hasPrefix(">") { quote(); continue }
            if startsTable(i) { table(); continue }
            if let marker = Self.listMarker(line.text), marker.indent < 4 { list(); continue }
            paragraph(level: 0)
        }
        return blocks
    }

    private mutating func add(_ kind: DocBlock.Kind, _ lineRange: Range<Int>, level: Int = 0) {
        let range = lines[lineRange.lowerBound].start..<lines[lineRange.upperBound - 1].end
        blocks.append(DocBlock(id: blocks.count, kind: kind, range: range, level: level))
    }

    // MARK: Line kinds

    static func isBlank(_ line: Substring) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }

    static func indent(_ line: Substring) -> Int {
        var n = 0
        for ch in line {
            if ch == " " { n += 1 } else if ch == "\t" { n += 4 - n % 4 } else { break }
        }
        return n
    }

    static func isRule(_ line: Substring) -> Bool {
        guard indent(line) < 4 else { return false }
        let chars = line.filter { $0 != " " && $0 != "\t" }
        guard chars.count >= 3, let first = chars.first, "-*_".contains(first) else { return false }
        return chars.allSatisfy { $0 == first }
    }

    static func isCommentStart(_ line: Substring) -> Bool {
        indent(line) < 4 && line.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix("<!--")
    }

    struct Fence {
        let marker: Character
        let length: Int
        let indent: Int
        let language: String
    }

    static func fence(_ line: Substring, maxIndent: Int = 3) -> Fence? {
        let ind = indent(line)
        guard ind <= maxIndent else { return nil }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        guard let ch = rest.first, ch == "`" || ch == "~" else { return nil }
        let length = rest.prefix { $0 == ch }.count
        guard length >= 3 else { return nil }
        let info = rest.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if ch == "`" && info.contains("`") { return nil }
        return Fence(marker: ch, length: length, indent: ind, language: info.split(separator: " ").first.map(String.init) ?? "")
    }

    struct Marker {
        let ordered: Bool
        let number: Int
        let indent: Int
        /// The column where the item's text starts.
        let contentColumn: Int
        /// The text after the marker.
        let content: Substring
    }

    static func listMarker(_ line: Substring) -> Marker? {
        let ind = indent(line)
        let rest = line.drop { $0 == " " || $0 == "\t" }
        guard let first = rest.first else { return nil }
        var markerLength = 0
        var ordered = false
        var number = 1
        if "-*+".contains(first) {
            markerLength = 1
        } else if first.isASCII, first.isNumber {
            let digits = rest.prefix { $0.isASCII && $0.isNumber }
            guard digits.count <= 9 else { return nil }
            let after = rest.dropFirst(digits.count)
            guard let delimiter = after.first, delimiter == "." || delimiter == ")" else { return nil }
            ordered = true
            number = Int(digits) ?? 1
            markerLength = digits.count + 1
        } else {
            return nil
        }
        let afterMarker = rest.dropFirst(markerLength)
        if afterMarker.isEmpty {
            return Marker(ordered: ordered, number: number, indent: ind, contentColumn: ind + markerLength + 1, content: afterMarker)
        }
        guard afterMarker.first == " " || afterMarker.first == "\t" else { return nil }
        let spaces = afterMarker.prefix { $0 == " " }.count
        let padding = spaces > 4 || spaces == 0 ? 1 : spaces
        return Marker(ordered: ordered, number: number, indent: ind, contentColumn: ind + markerLength + padding,
                      content: afterMarker.dropFirst(min(padding, afterMarker.count)))
    }

    private func startsTable(_ n: Int) -> Bool {
        guard n + 1 < lines.count, lines[n].text.contains("|"), Self.indent(lines[n].text) < 4,
              Self.isAlignmentRow(lines[n + 1].text) else { return false }
        return Self.cells(lines[n]).count == Self.cells(lines[n + 1]).count
    }

    static func isAlignmentRow(_ line: Substring) -> Bool {
        guard line.contains("-") else { return false }
        return line.range(of: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#, options: .regularExpression) != nil
    }

    /// Whether line `n` starts a block that ends a paragraph without a blank line.
    private func interrupts(_ n: Int) -> Bool {
        let line = lines[n].text
        if Self.headingParts(line) != nil || Self.fence(line) != nil || Self.isRule(line) || Self.isCommentStart(line) { return true }
        if Self.indent(line) < 4 && line.drop(while: { $0 == " " }).hasPrefix(">") { return true }
        if let m = Self.listMarker(line), m.indent < 4, !m.content.isEmpty, !m.ordered || m.number == 1 { return true }
        return startsTable(n)
    }

    // MARK: Blocks

    /// `<!-- page-break -->` is a page break; any other comment is hidden.
    private mutating func comment() {
        let start = i
        var content = ""
        while i < lines.count {
            content += lines[i].text + "\n"
            i += 1
            if content.contains("-->") { break }
        }
        guard let open = content.range(of: "<!--") else { return }
        let inside = content[open.upperBound...].components(separatedBy: "-->").first ?? ""
        let key = inside.lowercased().filter { $0.isLetter }
        if ["pagebreak", "newpage", "pagebreakafter", "pagebreakbefore", "break"].contains(key) {
            add(.pageBreak, start..<i)
        } else if let intent = DocumentSections.pendingIntent(inside) {
            add(.pending(intent), start..<i)
        } else if let width = DocFigureParser.widthComment(inside), let last = blocks.indices.last,
                  case .figure(var figure) = blocks[last].kind {
            // `<!-- width: 50% -->` under a figure sizes its images.
            for n in figure.images.indices where figure.images[n].width == nil { figure.images[n].width = width }
            blocks[last].kind = .figure(figure)
        }
    }

    private mutating func code(level: Int) {
        let start = i
        guard let open = Self.fence(lines[i].text, maxIndent: 99) else { i += 1; return }
        i += 1
        var content: [DocLine] = []
        var close: Int?
        while i < lines.count {
            let line = lines[i]
            if let end = Self.fence(line.text, maxIndent: 99), end.marker == open.marker, end.length >= open.length, end.language.isEmpty,
               line.text.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == open.marker }) {
                close = i
                i += 1
                break
            }
            content.append(line)
            i += 1
        }
        func dropIndent(_ line: DocLine) -> Substring {
            var dropped = 0
            return line.text.drop { ch in
                guard ch == " ", dropped < open.indent else { return false }
                dropped += 1
                return true
            }
        }
        let prefix = String(repeating: " ", count: open.indent)
        let text: DocText
        if let first = content.first, let last = content.last {
            let firstText = dropIndent(first)
            text = DocText(text: content.map { String(dropIndent($0)) }.joined(separator: "\n"),
                           range: first.offset(firstText.startIndex)..<last.end, prefix: prefix)
        } else {
            let at = close.map { lines[$0].start } ?? lines[start].end
            text = DocText(text: "", range: at..<at, prefix: prefix)
        }
        add(.code(language: open.language, text: text), start..<i, level: level)
    }

    /// An ATX heading's level and the range of its text in the line.
    static func headingParts(_ line: Substring) -> (Int, Range<Substring.Index>)? {
        guard indent(line) < 4 else { return nil }
        let rest = line.drop { $0 == " " }
        let level = rest.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let after = rest.dropFirst(level)
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        var content = SlideDeckParser.trim(after)
        // A closing run of #s preceded by a space is dropped.
        if content.hasSuffix("#") {
            let hashes = content.reversed().prefix { $0 == "#" }.count
            let before = content.dropLast(hashes)
            if before.isEmpty || before.last == " " || before.last == "\t" { content = SlideDeckParser.trim(before) }
        }
        return (level, content.startIndex..<content.endIndex)
    }

    private mutating func heading() -> Bool {
        let line = lines[i]
        guard let (level, range) = Self.headingParts(line.text) else { return false }
        let text = DocText(text: String(line.text[range]), range: line.offset(range.lowerBound)..<line.offset(range.upperBound))
        add(.heading(level: level, text: text), i..<(i + 1))
        i += 1
        return true
    }

    /// A paragraph's lines as one text, each line break kept as `\n` (as Open WebUI's chat shows them, so a
    /// memo's To:, From: and Date: lines stay on their own lines), a trailing backslash or two spaces dropped;
    /// the range runs from its first character to its last.
    static func paragraphText(_ lines: [DocLine], prefix: String) -> DocText {
        guard let first = lines.first, let last = lines.last else { return DocText(text: "", range: 0..<0) }
        var text = ""
        for (n, line) in lines.enumerated() {
            let content = line.text.drop { $0 == " " || $0 == "\t" }
            if n == lines.count - 1 {
                text += content.trimmingCharacters(in: .whitespaces)
            } else if content.hasSuffix("  ") {
                text += content.trimmingCharacters(in: .whitespaces) + "\n"
            } else if content.hasSuffix("\\") && !content.hasSuffix("\\\\") {
                text += content.dropLast().trimmingCharacters(in: .whitespaces) + "\n"
            } else {
                text += content.trimmingCharacters(in: .whitespaces) + "\n"
            }
        }
        let firstContent = first.text.drop { $0 == " " || $0 == "\t" }
        let lastTrimmed = SlideDeckParser.trim(last.text)
        let start = first.offset(firstContent.startIndex)
        let end = max(start, last.offset(lastTrimmed.endIndex))
        return DocText(text: text, range: start..<end, prefix: prefix)
    }

    private mutating func paragraph(level: Int, prefix: String = "") {
        let start = i
        var body: [DocLine] = [lines[i]]
        i += 1
        var setext = 0
        while i < lines.count {
            let line = lines[i].text
            if Self.isBlank(line) { break }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if Self.indent(line) < 4, !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "=" }) { setext = 1; i += 1; break }
            if Self.indent(line) < 4, trimmed.count >= 2, trimmed.allSatisfy({ $0 == "-" }), level == 0 { setext = 2; i += 1; break }
            if interrupts(i) { break }
            if level > 0, Self.listMarker(line) != nil { break }
            body.append(lines[i])
            i += 1
        }
        let text = Self.paragraphText(body, prefix: prefix)
        if setext > 0 {
            add(.heading(level: setext, text: text), start..<i, level: level)
            return
        }
        if let first = body.first, let images = DocFigureParser.parse(body.map { String($0.text) }.joined(separator: "\n"), base: first.start) {
            add(.figure(DocFigure(images: images)), start..<i, level: level)
        } else {
            add(.paragraph(text), start..<i, level: level)
        }
    }

    private mutating func quote() {
        let start = i
        var inner: [DocLine] = []
        while i < lines.count {
            let line = lines[i]
            let stripped = line.text.drop { $0 == " " }
            if Self.indent(line.text) < 4, stripped.hasPrefix(">") {
                var rest = stripped.dropFirst()
                if rest.first == " " { rest = rest.dropFirst() }
                inner.append(DocLine(text: rest, start: line.offset(rest.startIndex)))
                i += 1
            } else if !Self.isBlank(line.text), let last = inner.last, !Self.isBlank(last.text), !interrupts(i) {
                // A lazy continuation of the quote's paragraph.
                inner.append(line)
                i += 1
            } else {
                break
            }
        }
        var quote = DocQuote(callout: nil, title: nil, paragraphs: [])
        var body = inner[...]
        if let first = inner.first, let parsed = DocCalloutKind.marker(first.text) {
            quote.callout = parsed.kind
            let title = SlideDeckParser.trim(parsed.rest)
            if !title.isEmpty { quote.title = DocText(text: String(title), range: first.offset(title.startIndex)..<first.offset(title.endIndex)) }
            body = body.dropFirst()
        }
        var paragraph: [DocLine] = []
        for line in body {
            if Self.isBlank(line.text) {
                if !paragraph.isEmpty { quote.paragraphs.append(Self.paragraphText(paragraph, prefix: "> ")) }
                paragraph = []
            } else {
                paragraph.append(line)
            }
        }
        if !paragraph.isEmpty { quote.paragraphs.append(Self.paragraphText(paragraph, prefix: "> ")) }
        add(.quote(quote), start..<i)
    }

    /// A table row's cells: each one's text (`\|` read as `|`) and where it is, its spaces left out.
    static func cells(_ line: DocLine) -> [DocText] {
        let text = line.text
        var bounds: [Substring.Index] = []
        var inCode = false
        var escaped = false
        var index = text.startIndex
        while index < text.endIndex {
            let ch = text[index]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "`" {
                inCode.toggle()
            } else if ch == "|" && !inCode {
                bounds.append(index)
            }
            index = text.index(after: index)
        }
        var pieces: [Substring] = []
        var start = text.startIndex
        for bound in bounds {
            pieces.append(text[start..<bound])
            start = text.index(after: bound)
        }
        pieces.append(text[start...])
        // A leading and a trailing pipe make empty cells at the ends.
        if let first = pieces.first, isBlank(first), bounds.first.map({ text[text.startIndex..<$0].allSatisfy { $0 == " " || $0 == "\t" } }) ?? false {
            pieces.removeFirst()
        }
        if pieces.count > 1, let last = pieces.last, isBlank(last) { pieces.removeLast() }
        return pieces.map { piece in
            let trimmed = SlideDeckParser.trim(piece)
            // An empty cell's text goes just after its pipe and a space.
            let at = trimmed.isEmpty ? (piece.isEmpty ? piece.startIndex : text.index(after: piece.startIndex)) : trimmed.startIndex
            let range = trimmed.isEmpty ? line.offset(at)..<line.offset(at) : line.offset(trimmed.startIndex)..<line.offset(trimmed.endIndex)
            return DocText(text: String(trimmed).replacingOccurrences(of: "\\|", with: "|"), range: range)
        }
    }

    private mutating func table() {
        let start = i
        let header = Self.cells(lines[i])
        let alignments = Self.cells(lines[i + 1]).map { cell -> DocumentMarkdown.Alignment in
            let left = cell.text.hasPrefix(":"), right = cell.text.hasSuffix(":")
            return left && right ? .center : right ? .right : left ? .left : .none
        }
        i += 2
        var rows: [[DocText]] = []
        while i < lines.count, !Self.isBlank(lines[i].text), lines[i].text.contains("|"), DocTable.caption(lines[i]) == nil {
            var cells = Self.cells(lines[i])
            if cells.count < header.count {
                let at = lines[i].end
                cells += Array(repeating: DocText(text: "", range: at..<at), count: header.count - cells.count)
            }
            rows.append(Array(cells.prefix(header.count)))
            i += 1
        }
        var caption: DocText?
        if i < lines.count, let text = DocTable.caption(lines[i]) {
            caption = text
            i += 1
        } else if i + 1 < lines.count, Self.isBlank(lines[i].text), let text = DocTable.caption(lines[i + 1]) {
            caption = text
            i += 2
        }
        add(.table(DocTable(header: header, alignments: alignments, rows: rows, caption: caption)), start..<i)
    }

    /// A list: each item is a block at its nesting level, and a paragraph or code an item holds after a blank
    /// line is a block one level in.
    private mutating func list() {
        // (marker indent, content column) of the items the current one is nested in, and its own.
        var stack: [(indent: Int, content: Int)] = []
        while i < lines.count {
            let line = lines[i]
            if Self.isBlank(line.text) {
                var j = i
                while j < lines.count, Self.isBlank(lines[j].text) { j += 1 }
                guard j < lines.count else { i = j; return }
                let next = lines[j].text
                let ind = Self.indent(next)
                if let m = Self.listMarker(next), !Self.isRule(next), m.indent < 4 + (stack.first?.indent ?? 0) {
                    i = j
                    continue
                }
                // Content inside an item: indented to some item's text.
                guard let depth = stack.lastIndex(where: { ind >= $0.content }) else { i = j; return }
                i = j
                if Self.fence(next, maxIndent: 99) != nil {
                    code(level: depth + 1)
                } else {
                    paragraph(level: depth + 1, prefix: String(repeating: " ", count: stack[depth].content))
                }
                continue
            }
            guard let m = Self.listMarker(line.text), !Self.isRule(line.text), m.indent < 4 + (stack.first?.indent ?? m.indent) else { return }
            if let top = stack.last, m.indent >= top.content {
                stack.append((m.indent, m.contentColumn))
            } else {
                while let top = stack.last, m.indent < top.indent { stack.removeLast() }
                if stack.isEmpty { stack.append((m.indent, m.contentColumn)) } else { stack[stack.count - 1] = (m.indent, m.contentColumn) }
            }
            let start = i
            var content = m.content
            var checked: Bool?
            var checkRange: Range<Int>?
            let lower = content.prefix(3).lowercased()
            if lower == "[ ]" || lower == "[x]", content.count == 3 || content.dropFirst(3).first == " " {
                checked = lower == "[x]"
                checkRange = line.offset(content.startIndex)..<line.offset(content.index(content.startIndex, offsetBy: 3))
                content = content.dropFirst(3).drop { $0 == " " }
            }
            var body = [DocLine(text: content, start: line.offset(content.startIndex))]
            i += 1
            while i < lines.count {
                let next = lines[i].text
                if Self.isBlank(next) || Self.listMarker(next) != nil || interrupts(i) { break }
                body.append(lines[i])
                i += 1
            }
            var text = Self.paragraphText(body, prefix: String(repeating: " ", count: m.contentColumn))
            if body.count == 1, content.isEmpty {
                let at = line.offset(content.startIndex)
                text = DocText(text: "", range: at..<at, prefix: text.prefix)
            }
            let item = DocListItem(ordered: m.ordered, number: m.number, checked: checked, checkRange: checkRange, text: text,
                                   lineStart: line.start)
            add(.item(item), start..<i, level: stack.count - 1)
        }
    }
}
