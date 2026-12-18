import Foundation

/// A small Markdown parser for exporting documents: it turns the Markdown the model writes into
/// blocks and inline spans that the HTML and Word exporters render. It covers what documents use
/// (headings, paragraphs, lists and task lists, code, quotes, rules, GFM tables, emphasis, links,
/// images) and leaves out the rarer corners of CommonMark (raw HTML, reference links, indented code).
enum DocumentMarkdown {
    enum Alignment: Equatable { case none, left, center, right }

    indirect enum Block: Equatable {
        case heading(level: Int, text: [Inline])
        case paragraph([Inline])
        case code(language: String, text: String)
        case quote([Block])
        case list(List)
        case rule
        case table(header: [[Inline]], alignments: [Alignment], rows: [[[Inline]]], caption: [Inline]?)
        /// A paragraph of only images: one figure, or several side by side, each with its caption and width.
        case figure([FigureImage])
        /// A GitHub callout, `> [!NOTE]`: its kind, its own title when one follows the marker, and its blocks.
        case callout(kind: DocCalloutKind, title: [Inline]?, blocks: [Block])
        /// `<!-- page-break -->`.
        case pageBreak
    }

    struct FigureImage: Equatable {
        var alt: String
        var url: String
        var caption: [Inline]?
        var width: DocImageWidth?
    }

    struct List: Equatable {
        var ordered: Bool
        var start: Int
        /// Whether items are separated by blank lines, so their paragraphs get spacing.
        var loose: Bool
        var items: [Item]
    }

    struct Item: Equatable {
        /// `nil` for an ordinary item; for a task item, whether it's ticked.
        var checked: Bool?
        var blocks: [Block]
    }

    indirect enum Inline: Equatable {
        case text(String)
        case strong([Inline])
        case emphasis([Inline])
        case strike([Inline])
        case code(String)
        case link(text: [Inline], url: String)
        case image(alt: String, url: String)
        case lineBreak
    }

    /// Whether each of a table's columns holds numbers (every filled body cell reads as one).
    static func numericColumns(header: Int, rows: [[[Inline]]]) -> [Bool] {
        (0..<header).map { column in
            let cells = rows.compactMap { $0[safe: column] }.map { plainText($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return !cells.isEmpty && cells.allSatisfy { DocTable.isNumeric(plain: $0) }
        }
    }

    /// The document's blocks, with any YAML front matter at the start left out.
    static func parse(_ markdown: String) -> [Block] {
        var lines = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        // Indenting tabs count as spaces, except inside fenced code, which keeps them.
        var openFence: Fence?
        for n in lines.indices {
            let expanded = expandLeadingTabs(lines[n])
            let marker = fence(String(expanded.drop { $0 == " " }))
            if let open = openFence {
                if let marker, marker.marker == open.marker, marker.length >= open.length, marker.language.isEmpty {
                    openFence = nil
                    lines[n] = expanded
                }
            } else {
                openFence = marker
                lines[n] = expanded
            }
        }
        if let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---",
           let end = lines.dropFirst().firstIndex(where: {
               let t = $0.trimmingCharacters(in: .whitespaces)
               return t == "---" || t == "..."
           }) {
            lines.removeSubrange(0...end)
        }
        return parseBlocks(lines)
    }

    /// The plain text of inline spans, as for an image's alt text.
    static func plainText(_ inlines: [Inline]) -> String {
        inlines.map { inline -> String in
            switch inline {
            case .text(let s), .code(let s): return s
            case .strong(let c), .emphasis(let c), .strike(let c): return plainText(c)
            case .link(let c, _): return plainText(c)
            case .image(let alt, _): return alt
            case .lineBreak: return "\n"
            }
        }.joined()
    }

    // MARK: - Blocks

    private static func expandLeadingTabs(_ line: String) -> String {
        guard line.hasPrefix("\t") || line.hasPrefix(" ") else { return line }
        var out = ""
        var column = 0
        var rest = Substring(line)
        while let ch = rest.first, ch == " " || ch == "\t" {
            if ch == "\t" {
                let width = 4 - column % 4
                out += String(repeating: " ", count: width)
                column += width
            } else {
                out += " "
                column += 1
            }
            rest = rest.dropFirst()
        }
        return out + rest
    }

    private static func indent(_ line: String) -> Int { line.prefix { $0 == " " }.count }
    private static func isBlank(_ line: String) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }

    private static func dropIndent(_ line: String, _ n: Int) -> String {
        String(line.dropFirst(min(n, indent(line))))
    }

    private struct Fence {
        let marker: Character
        let length: Int
        let indent: Int
        let language: String
    }

    private static func fence(_ line: String) -> Fence? {
        let ind = indent(line)
        guard ind < 4 else { return nil }
        let rest = line.dropFirst(ind)
        guard let ch = rest.first, ch == "`" || ch == "~" else { return nil }
        let length = rest.prefix { $0 == ch }.count
        guard length >= 3 else { return nil }
        let info = rest.dropFirst(length).trimmingCharacters(in: .whitespaces)
        if ch == "`" && info.contains("`") { return nil }
        let language = info.split(separator: " ").first.map(String.init) ?? ""
        return Fence(marker: ch, length: length, indent: ind, language: language)
    }

    private static func heading(_ line: String) -> (Int, String)? {
        guard indent(line) < 4 else { return nil }
        let rest = line.drop { $0 == " " }
        let level = rest.prefix { $0 == "#" }.count
        guard (1...6).contains(level) else { return nil }
        let after = rest.dropFirst(level)
        guard after.isEmpty || after.first == " " || after.first == "\t" else { return nil }
        var text = after.trimmingCharacters(in: .whitespaces)
        // A closing run of #s preceded by a space is dropped.
        if let range = text.range(of: #"(^|\s)#+$"#, options: .regularExpression) {
            text = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return (level, text)
    }

    private static func isRule(_ line: String) -> Bool {
        guard indent(line) < 4 else { return false }
        let chars = line.filter { $0 != " " && $0 != "\t" }
        guard chars.count >= 3, let first = chars.first, "-*_".contains(first) else { return false }
        return chars.allSatisfy { $0 == first }
    }

    private struct Marker {
        let ordered: Bool
        let bullet: Character
        let number: Int
        let indent: Int
        /// The column where the item's content starts.
        let contentColumn: Int
        let content: String
    }

    private static func listMarker(_ line: String) -> Marker? {
        let ind = indent(line)
        let rest = line.dropFirst(ind)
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
            return Marker(ordered: ordered, bullet: first, number: number, indent: ind,
                          contentColumn: ind + markerLength + 1, content: "")
        }
        guard afterMarker.first == " " else { return nil }
        let spaces = afterMarker.prefix { $0 == " " }.count
        let padding = spaces > 4 ? 1 : spaces
        let content = String(afterMarker.dropFirst(padding))
        return Marker(ordered: ordered, bullet: first, number: number, indent: ind,
                      contentColumn: ind + markerLength + padding, content: content)
    }

    private static let alignmentRow = try! NSRegularExpression(
        pattern: #"^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$"#)

    private static func isAlignmentRow(_ line: String) -> Bool {
        guard line.contains("-") else { return false }
        let range = NSRange(line.startIndex..., in: line)
        return alignmentRow.firstMatch(in: line, range: range) != nil
    }

    private static func startsTable(_ lines: [String], _ i: Int) -> Bool {
        guard i + 1 < lines.count, lines[i].contains("|"), indent(lines[i]) < 4,
              isAlignmentRow(lines[i + 1]) else { return false }
        return tableCells(lines[i]).count == tableCells(lines[i + 1]).count
    }

    /// The cells of a table row, split on pipes that aren't escaped or inside code.
    static func tableCells(_ line: String) -> [String] {
        var text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("|") { text.removeFirst() }
        if text.hasSuffix("|") && !text.hasSuffix("\\|") { text.removeLast() }
        var cells: [String] = []
        var current = ""
        var inCode = false
        var escaped = false
        for ch in text {
            if escaped {
                // `\|` becomes a literal pipe; other escapes are left for the inline parser.
                if ch != "|" { current.append("\\") }
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "`" {
                inCode.toggle()
                current.append(ch)
            } else if ch == "|" && !inCode {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        if escaped { current.append("\\") }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    /// Whether a line starts a block that ends a paragraph without a blank line.
    private static func interruptsParagraph(_ lines: [String], _ i: Int) -> Bool {
        let line = lines[i]
        if heading(line) != nil || fence(line) != nil || isRule(line) { return true }
        if indent(line) < 4 && line.drop(while: { $0 == " " }).hasPrefix(">") { return true }
        if indent(line) < 4 && line.drop(while: { $0 == " " }).hasPrefix("<!--") { return true }
        if let m = listMarker(line), m.indent < 4, !m.content.isEmpty, !m.ordered || m.number == 1 { return true }
        return startsTable(lines, i)
    }

    private static func parseBlocks(_ lines: [String]) -> [Block] {
        var blocks: [Block] = []
        var i = 0
        while i < lines.count {
            let line = lines[i]
            if isBlank(line) { i += 1; continue }

            if let f = fence(line) {
                var body: [String] = []
                i += 1
                while i < lines.count {
                    let l = lines[i]
                    if let close = fence(l), close.marker == f.marker, close.length >= f.length, close.language.isEmpty,
                       l.trimmingCharacters(in: .whitespaces).allSatisfy({ $0 == f.marker }) {
                        i += 1
                        break
                    }
                    body.append(dropIndent(l, f.indent))
                    i += 1
                }
                blocks.append(.code(language: f.language, text: body.joined(separator: "\n")))
                continue
            }

            if indent(line) < 4, line.drop(while: { $0 == " " }).hasPrefix("<!--") {
                // A comment is hidden; `<!-- page-break -->` breaks the page.
                var content = ""
                while i < lines.count {
                    content += lines[i] + "\n"
                    i += 1
                    if content.contains("-->") { break }
                }
                let inside = content.components(separatedBy: "<!--").dropFirst().first?.components(separatedBy: "-->").first ?? ""
                let key = inside.lowercased().filter { $0.isLetter }
                if ["pagebreak", "newpage", "pagebreakafter", "pagebreakbefore", "break"].contains(key) {
                    blocks.append(.pageBreak)
                } else if let width = DocFigureParser.widthComment(inside), case .figure(var images)? = blocks.last {
                    // `<!-- width: 50% -->` under a figure sizes its images.
                    for n in images.indices where images[n].width == nil { images[n].width = width }
                    blocks[blocks.count - 1] = .figure(images)
                }
                continue
            }

            if let (level, text) = heading(line) {
                blocks.append(.heading(level: level, text: parseInlines(text)))
                i += 1
                continue
            }

            if isRule(line) {
                blocks.append(.rule)
                i += 1
                continue
            }

            if indent(line) < 4, line.drop(while: { $0 == " " }).hasPrefix(">") {
                var inner: [String] = []
                while i < lines.count {
                    let l = lines[i]
                    let stripped = l.drop { $0 == " " }
                    if indent(l) < 4, stripped.hasPrefix(">") {
                        var rest = stripped.dropFirst()
                        if rest.first == " " { rest = rest.dropFirst() }
                        inner.append(String(rest))
                        i += 1
                    } else if !isBlank(l), let last = inner.last, !isBlank(last), !interruptsParagraph(lines, i) {
                        // A lazy continuation of the quote's paragraph.
                        inner.append(l)
                        i += 1
                    } else {
                        break
                    }
                }
                if let first = inner.first, let marker = DocCalloutKind.marker(Substring(first)) {
                    let title = marker.rest.trimmingCharacters(in: .whitespaces)
                    blocks.append(.callout(kind: marker.kind, title: title.isEmpty ? nil : parseInlines(title),
                                           blocks: parseBlocks(Array(inner.dropFirst()))))
                } else {
                    blocks.append(.quote(parseBlocks(inner)))
                }
                continue
            }

            if startsTable(lines, i) {
                let header = tableCells(line)
                let alignments = tableCells(lines[i + 1]).map { cell -> Alignment in
                    let left = cell.hasPrefix(":"), right = cell.hasSuffix(":")
                    return left && right ? .center : right ? .right : left ? .left : .none
                }
                i += 2
                var rows: [[[Inline]]] = []
                func caption(_ line: String) -> [Inline]? {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    guard trimmed.lowercased().hasPrefix("table:") else { return nil }
                    let text = trimmed.dropFirst(6).trimmingCharacters(in: .whitespaces)
                    return text.isEmpty ? nil : parseInlines(text)
                }
                while i < lines.count, !isBlank(lines[i]), lines[i].contains("|") || !interruptsParagraph(lines, i), caption(lines[i]) == nil {
                    if interruptsParagraph(lines, i) && !lines[i].contains("|") { break }
                    var cells = tableCells(lines[i])
                    if cells.count < header.count { cells += Array(repeating: "", count: header.count - cells.count) }
                    rows.append(cells.prefix(header.count).map(parseInlines))
                    i += 1
                }
                // Pandoc's caption, on the next line or after one blank line.
                var tableCaption: [Inline]?
                if i < lines.count, let text = caption(lines[i]) {
                    tableCaption = text
                    i += 1
                } else if i + 1 < lines.count, isBlank(lines[i]), let text = caption(lines[i + 1]) {
                    tableCaption = text
                    i += 2
                }
                blocks.append(.table(header: header.map(parseInlines), alignments: alignments, rows: rows, caption: tableCaption))
                continue
            }

            if let first = listMarker(line), first.indent < 4 {
                let (list, next) = parseList(lines, i, first)
                blocks.append(.list(list))
                i = next
                continue
            }

            // A paragraph, possibly a setext heading.
            var text: [String] = [line]
            i += 1
            var setext = 0
            while i < lines.count {
                let l = lines[i]
                if isBlank(l) { break }
                let trimmed = l.trimmingCharacters(in: .whitespaces)
                if indent(l) < 4, !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "=" }) { setext = 1; i += 1; break }
                if indent(l) < 4, !trimmed.isEmpty, trimmed.allSatisfy({ $0 == "-" }) { setext = 2; i += 1; break }
                if interruptsParagraph(lines, i) { break }
                text.append(l)
                i += 1
            }
            let joined = joinParagraph(text)
            if setext > 0 {
                blocks.append(.heading(level: setext, text: parseInlines(joined)))
            } else if let images = DocFigureParser.parse(text.joined(separator: "\n")) {
                blocks.append(.figure(images.map { FigureImage(alt: $0.alt, url: $0.url, caption: $0.caption.map { parseInlines($0.text) }, width: $0.width) }))
            } else {
                blocks.append(.paragraph(parseInlines(joined)))
            }
        }
        return blocks
    }

    /// Joins a paragraph's lines, keeping every line break as `\n` (as Open WebUI's chat and the panel show
    /// them), a trailing backslash or two spaces dropped.
    private static func joinParagraph(_ lines: [String]) -> String {
        var out = ""
        for (n, raw) in lines.enumerated() {
            let line = raw.drop { $0 == " " }
            let isLast = n == lines.count - 1
            if isLast {
                out += line.trimmingCharacters(in: .whitespaces)
            } else if line.hasSuffix("  ") {
                out += line.trimmingCharacters(in: .whitespaces) + "\n"
            } else if line.hasSuffix("\\") && !line.hasSuffix("\\\\") {
                out += line.dropLast() + "\n"
            } else {
                out += line.trimmingCharacters(in: .whitespaces) + "\n"
            }
        }
        return out
    }

    private static func parseList(_ lines: [String], _ start: Int, _ first: Marker) -> (List, Int) {
        var list = List(ordered: first.ordered, start: first.number, loose: false, items: [])
        var i = start
        var sawBlankBetweenItems = false
        while i < lines.count, let marker = listMarker(lines[i]),
              marker.ordered == first.ordered, marker.ordered || marker.bullet == first.bullet,
              marker.indent < first.contentColumn, marker.indent < 4 + first.indent {
            var body: [String] = [marker.content]
            i += 1
            var endedWithBlank = false
            while i < lines.count {
                let l = lines[i]
                if isBlank(l) {
                    body.append("")
                    i += 1
                    continue
                }
                let ind = indent(l)
                let previousBlank = body.last.map(isBlank) ?? false
                if ind >= marker.contentColumn {
                    body.append(dropIndent(l, marker.contentColumn))
                } else if ind > marker.indent, listMarker(l) != nil {
                    // A nested list indented less than the content column.
                    body.append(dropIndent(l, ind))
                } else if !previousBlank, listMarker(l) == nil, !interruptsParagraph(lines, i) {
                    // A lazy continuation line of the item's paragraph.
                    body.append(String(l.drop { $0 == " " }))
                } else {
                    break
                }
                i += 1
            }
            while let last = body.last, isBlank(last) {
                body.removeLast()
                endedWithBlank = true
            }
            if body.dropFirst().contains(where: isBlank) { list.loose = list.loose || hasBlankBetweenBlocks(body) }

            var checked: Bool?
            if let firstLine = body.first {
                let lower = firstLine.prefix(3).lowercased()
                if lower == "[ ]" || lower == "[x]", firstLine.count == 3 || firstLine.dropFirst(3).first == " " {
                    checked = lower == "[x]"
                    body[0] = String(firstLine.dropFirst(3).drop { $0 == " " })
                }
            }
            list.items.append(Item(checked: checked, blocks: parseBlocks(body)))

            // Blank lines before a following sibling make the list loose.
            if endedWithBlank {
                if i < lines.count, let next = listMarker(lines[i]), next.ordered == first.ordered,
                   next.indent < first.contentColumn {
                    sawBlankBetweenItems = true
                } else {
                    break
                }
            }
        }
        list.loose = list.loose || sawBlankBetweenItems
        return (list, i)
    }

    /// Whether a list item's lines hold two blocks separated by a blank line at its own level.
    private static func hasBlankBetweenBlocks(_ body: [String]) -> Bool {
        for (n, line) in body.enumerated() where isBlank(line) && n > 0 && n + 1 < body.count {
            if indent(body[n + 1]) == 0 && listMarker(body[n + 1]) == nil { return true }
        }
        return false
    }

    // MARK: - Inlines

    private static let punctuation = Set("!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~")

    static func parseInlines(_ text: String) -> [Inline] {
        var parser = InlineParser(chars: Array(text))
        return parser.parse(until: nil)
    }

    private struct InlineParser {
        let chars: [Character]
        var pos = 0
        var buffer = ""
        var out: [Inline] = []

        init(chars: [Character]) { self.chars = chars }

        mutating func flush() {
            if !buffer.isEmpty { out.append(.text(buffer)); buffer = "" }
        }

        func at(_ i: Int) -> Character? { i >= 0 && i < chars.count ? chars[i] : nil }

        func matches(_ s: String, at i: Int) -> Bool {
            let s = Array(s)
            guard i + s.count <= chars.count else { return false }
            return Array(chars[i..<(i + s.count)]) == s
        }

        /// Parses up to the end of the text, returning its spans.
        mutating func parse(until end: Int?) -> [Inline] {
            let limit = end ?? chars.count
            while pos < limit {
                let ch = chars[pos]
                switch ch {
                case "\\":
                    if let next = at(pos + 1), pos + 1 < limit, DocumentMarkdown.punctuation.contains(next) {
                        buffer.append(next)
                        pos += 2
                    } else {
                        buffer.append(ch)
                        pos += 1
                    }
                case "\n":
                    flush()
                    out.append(.lineBreak)
                    pos += 1
                case "`":
                    let run = runLength(of: "`", at: pos)
                    if let close = findCodeClose(run: run, from: pos + run, limit: limit) {
                        var code = String(chars[(pos + run)..<close]).replacingOccurrences(of: "\n", with: " ")
                        if code.count >= 2, code.hasPrefix(" "), code.hasSuffix(" "), code.contains(where: { $0 != " " }) {
                            code = String(code.dropFirst().dropLast())
                        }
                        flush()
                        out.append(.code(code))
                        pos = close + run
                    } else {
                        buffer += String(repeating: "`", count: run)
                        pos += run
                    }
                case "!" where at(pos + 1) == "[":
                    if let (textEnd, url, next) = linkParts(openBracket: pos + 1, limit: limit) {
                        let alt = DocumentMarkdown.plainText(DocumentMarkdown.parseInlines(String(chars[(pos + 2)..<textEnd])))
                        flush()
                        out.append(.image(alt: alt, url: url))
                        pos = next
                    } else {
                        buffer.append(ch)
                        pos += 1
                    }
                case "[":
                    if let (textEnd, url, next) = linkParts(openBracket: pos, limit: limit) {
                        var inner = InlineParser(chars: chars)
                        inner.pos = pos + 1
                        let text = inner.parse(until: textEnd)
                        flush()
                        out.append(.link(text: text, url: url))
                        pos = next
                    } else {
                        buffer.append(ch)
                        pos += 1
                    }
                case "<":
                    if let close = chars[pos..<limit].firstIndex(of: ">"),
                       case let inside = String(chars[(pos + 1)..<close]),
                       !inside.contains(" "), inside.range(of: #"^([a-zA-Z][a-zA-Z0-9+.-]{1,31}:[^<>]+|[^@\s<>]+@[^@\s<>]+\.[^@\s<>]+)$"#, options: .regularExpression) != nil {
                        let url = inside.contains(":") ? inside : "mailto:" + inside
                        flush()
                        out.append(.link(text: [.text(inside)], url: url))
                        pos = close + 1
                    } else {
                        buffer.append(ch)
                        pos += 1
                    }
                case "h", "w":
                    if let (url, next) = bareURL(limit: limit) {
                        flush()
                        let href = url.hasPrefix("www.") ? "https://" + url : url
                        out.append(.link(text: [.text(url)], url: href))
                        pos = next
                    } else {
                        buffer.append(ch)
                        pos += 1
                    }
                case "*", "_", "~":
                    if !emphasis(ch, limit: limit) {
                        let run = runLength(of: ch, at: pos)
                        buffer += String(repeating: ch, count: run)
                        pos += run
                    }
                default:
                    buffer.append(ch)
                    pos += 1
                }
            }
            flush()
            return out
        }

        func runLength(of ch: Character, at i: Int) -> Int {
            var n = 0
            while at(i + n) == ch { n += 1 }
            return n
        }

        func findCodeClose(run: Int, from start: Int, limit: Int) -> Int? {
            var i = start
            while i < limit {
                if chars[i] == "`" {
                    let n = runLength(of: "`", at: i)
                    if n == run { return i }
                    i += n
                } else {
                    i += 1
                }
            }
            return nil
        }

        /// For `[text](url "title")` starting at an open bracket: the index of the closing bracket,
        /// the URL, and the index after the closing parenthesis.
        func linkParts(openBracket: Int, limit: Int) -> (Int, String, Int)? {
            var depth = 0
            var i = openBracket
            var close: Int?
            while i < limit {
                let c = chars[i]
                if c == "\\" { i += 2; continue }
                if c == "`" {
                    let n = runLength(of: "`", at: i)
                    if let end = findCodeClose(run: n, from: i + n, limit: limit) { i = end + n; continue }
                    i += n
                    continue
                }
                if c == "[" { depth += 1 }
                if c == "]" {
                    depth -= 1
                    if depth == 0 { close = i; break }
                }
                i += 1
            }
            guard let close, at(close + 1) == "(" else { return nil }
            var j = close + 2
            var parens = 0
            var dest = ""
            while j < limit, chars[j] == " " { j += 1 }
            if at(j) == "<" {
                j += 1
                while j < limit, chars[j] != ">" { dest.append(chars[j]); j += 1 }
                guard j < limit else { return nil }
                j += 1
            } else {
                while j < limit {
                    let c = chars[j]
                    if c == "\\", let n = at(j + 1), DocumentMarkdown.punctuation.contains(n) { dest.append(n); j += 2; continue }
                    if c == " " || c == "\n" { break }
                    if c == "(" { parens += 1 }
                    if c == ")" {
                        if parens == 0 { break }
                        parens -= 1
                    }
                    dest.append(c)
                    j += 1
                }
            }
            // An optional title, which isn't kept.
            while j < limit, chars[j] == " " || chars[j] == "\n" { j += 1 }
            if let q = at(j), q == "\"" || q == "'" || q == "(" {
                let closing: Character = q == "(" ? ")" : q
                j += 1
                while j < limit, chars[j] != closing { j += chars[j] == "\\" ? 2 : 1 }
                j += 1
                while j < limit, chars[j] == " " { j += 1 }
            }
            guard j < limit, chars[j] == ")" else { return nil }
            return (close, dest, j + 1)
        }

        func bareURL(limit: Int) -> (String, Int)? {
            if let prev = at(pos - 1), prev.isLetter || prev.isNumber || prev == "/" { return nil }
            guard matches("https://", at: pos) || matches("http://", at: pos) || matches("www.", at: pos) else { return nil }
            var j = pos
            while j < limit, !chars[j].isWhitespace, chars[j] != "<" { j += 1 }
            // Trailing punctuation belongs to the sentence, as does an unmatched closing parenthesis.
            while j > pos, let last = at(j - 1), "?!.,:*_~'\";".contains(last) { j -= 1 }
            if at(j - 1) == ")" {
                let s = chars[pos..<j]
                if s.filter({ $0 == ")" }).count > s.filter({ $0 == "(" }).count { j -= 1 }
            }
            let url = String(chars[pos..<j])
            let minimum = url.hasPrefix("www.") ? 5 : url.hasPrefix("https://") ? 9 : 8
            guard url.count >= minimum else { return nil }
            return (url, j)
        }

        /// Parses `*em*`, `**strong**`, `***both***`, `_em_`, `__strong__` and `~~strike~~`
        /// at the current position, returning false when the delimiters don't pair up.
        mutating func emphasis(_ ch: Character, limit: Int) -> Bool {
            let run = runLength(of: ch, at: pos)
            if ch == "~" && run != 2 { return false }
            let after = at(pos + run)
            let before = at(pos - 1)
            guard let after, !after.isWhitespace else { return false }
            if ch == "_", let before, before.isLetter || before.isNumber { return false }
            let width = ch == "~" ? 2 : min(run, 3)
            // Try the full run first, then shorter ones, so `**a**` isn't read as `*` + `*a*` + `*`.
            for size in stride(from: width, through: 1, by: -1) {
                if ch == "~" && size != 2 { continue }
                guard let close = findClose(ch, size: size, from: pos + size, limit: limit) else { continue }
                if size < run && size < 3 {
                    // Leave extra opening delimiters as text, as in `***a*`.
                    buffer += String(repeating: ch, count: run - size)
                    pos += run - size
                }
                flush()
                var inner = InlineParser(chars: chars)
                inner.pos = pos + size
                let content = inner.parse(until: close)
                switch (ch, size) {
                case ("~", _): out.append(.strike(content))
                case (_, 3): out.append(.strong([.emphasis(content)]))
                case (_, 2): out.append(.strong(content))
                default: out.append(.emphasis(content))
                }
                pos = close + size
                return true
            }
            return false
        }

        /// The index of a closing delimiter run of exactly `size`, skipping code spans and escapes.
        func findClose(_ ch: Character, size: Int, from start: Int, limit: Int) -> Int? {
            var i = start
            while i < limit {
                let c = chars[i]
                if c == "\\" { i += 2; continue }
                if c == "`" {
                    let n = runLength(of: "`", at: i)
                    if let end = findCodeClose(run: n, from: i + n, limit: limit) { i = end + n; continue }
                    i += n
                    continue
                }
                if c == "[", let (_, _, next) = linkParts(openBracket: i, limit: limit) {
                    // A whole link sits inside the span; its delimiters are its own.
                    i = next
                    continue
                }
                if c == ch {
                    let n = runLength(of: ch, at: i)
                    let prev = at(i - 1)
                    let next = at(i + n)
                    let validClose = i > start && prev.map { !$0.isWhitespace } == true
                        && (ch != "_" || next.map { !($0.isLetter || $0.isNumber) } ?? true)
                    if validClose && (n == size || (size == 3 && n > 3)) { return i }
                    if validClose && size == 1 && n == 3 { return nil }
                    i += n
                    continue
                }
                i += 1
            }
            return nil
        }
    }
}
