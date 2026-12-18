import Foundation

/// Linda's Markdown: one dialect for chat replies, docs and slides, read by one parser.
/// Chat, the doc reader, the doc editor and slides all classify lines with `Markdown.line(_:)` and
/// read inline marks with `Markdown.inline(_:)`, so whatever a model writes looks the same everywhere.
///
/// Blocks
///     # Heading … ###### Heading
///     - item, * item, + item          bullets; indent two spaces (or a tab) per level
///     - [ ] task, - [x] done          tasks
///     1. item, 1) item                numbered items
///     > quote                         consecutive lines are one quote
///     ```lang … ```  or ~~~           code, closed by the same mark at least as long; ```mermaid draws a diagram
///     $$ … $$  or \[ … \]             display math
///     | a | b |  then |---|:--:|      a table (alignment from the colons)
///     ---  ***  ___                   a rule (in a deck, a line of --- starts the next slide)
///     a blank line                    ends a paragraph
///
/// Inline: **bold**, *italic*, ~~strike~~, `code`, [link](url), ==highlight==, $math$ or \( math \),
/// and citations [1], [1,2], [1#3].
enum Markdown {
    enum Block: Hashable {
        case paragraph(String)
        /// A paragraph with inline math, drawn by KaTeX.
        case mathText(String)
        case heading(Int, String)
        /// A list item. `ordered` is its number ("3.") or nil for a bullet; `checked` is set for tasks.
        case bullet(String, ordered: String?, level: Int = 0, checked: Bool? = nil)
        case quote(String)
        case code(String, language: String?)
        case rule
        case table(MarkdownTable)
        case math(String)
        /// An image on a line of its own, ![alt](url), as the web app shows it (a generated image's link, a chart).
        case image(url: String, alt: String)
    }

    /// ![alt](url) or ![alt](url "title"), alone on its line.
    private static let imageLine = try! NSRegularExpression(pattern: #"^\s*!\[([^\]]*)\]\(\s*<?([^)\s>]+)>?(?:\s+"[^"]*")?\s*\)\s*$"#)

    /// The image a line holds when the line is nothing but one image.
    static func image(inLine line: String) -> (url: String, alt: String)? {
        let ns = line as NSString
        guard let match = imageLine.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (ns.substring(with: match.range(at: 2)), ns.substring(with: match.range(at: 1)))
    }

    /// A block and the lines of the source it came from, so an edit can replace exactly those lines.
    struct Node: Hashable {
        var block: Block
        var lines: Range<Int>
    }

    // MARK: Lines

    struct Item: Equatable {
        /// Indent in columns (a tab counts four).
        var indent: Int
        /// "-", "*", "+", or the number with its "." or ")".
        var marker: String
        var ordered: Bool
        var checked: Bool?
        /// Characters before the item's text: indent, marker, space and any checkbox.
        var prefixLength: Int
        var text: String
        /// Nesting from the indent alone, for code that sees one line at a time.
        var level: Int { min(4, indent / 2) }
    }

    struct Fence: Equatable {
        var mark: Character
        var count: Int
        var info: String
        /// Whether `other` closes a block this fence opened.
        func closes(with other: Fence) -> Bool { other.mark == mark && other.count >= count && other.info.isEmpty }
    }

    enum Line: Equatable {
        case blank
        /// `markerLength` covers the hashes and the space after them.
        case heading(level: Int, text: String, markerLength: Int)
        case item(Item)
        case quote(String)
        case rule
        case fence(Fence)
        case text
    }

    /// What one line is, on its own.
    static func line(_ raw: some StringProtocol) -> Line {
        let indentChars = raw.prefix { $0 == " " || $0 == "\t" }
        let body = raw.dropFirst(indentChars.count)
        guard let first = body.first else { return .blank }
        let indent = indentChars.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let trimmed = body.trimmingCharacters(in: .whitespaces)

        switch first {
        case "#":
            let hashes = body.prefix { $0 == "#" }.count
            let rest = body.dropFirst(hashes)
            if hashes <= 6, rest.isEmpty || rest.first == " " {
                return .heading(level: hashes, text: rest.trimmingCharacters(in: .whitespaces), markerLength: indentChars.count + hashes + (rest.isEmpty ? 0 : 1))
            }
        case "`", "~":
            let count = body.prefix { $0 == first }.count
            let info = body.dropFirst(count).trimmingCharacters(in: .whitespaces)
            if count >= 3, !(first == "`" && info.contains("`")) { return .fence(Fence(mark: first, count: count, info: info)) }
        case ">":
            // One level of quoting off (the > and one space); a quote inside keeps its own >.
            var inner = body.dropFirst()
            if inner.first == " " { inner = inner.dropFirst() }
            return .quote(String(inner))
        case "-", "*", "_", "+":
            if first != "+", trimmed.count >= 3, trimmed.allSatisfy({ $0 == first || $0 == " " }),
               trimmed.filter({ $0 == first }).count >= 3 { return .rule }
            if first != "_", body.dropFirst().first == " " || body.count == 1 {
                var text = String(body.dropFirst(min(2, body.count)))
                var prefix = indentChars.count + min(2, body.count)
                var checked: Bool?
                if text.hasPrefix("[ ] ") || text == "[ ]" { checked = false }
                else if text.hasPrefix("[x] ") || text.hasPrefix("[X] ") || text == "[x]" || text == "[X]" { checked = true }
                if checked != nil { let n = min(4, text.count); text.removeFirst(n); prefix += n }
                return .item(Item(indent: indent, marker: String(first), ordered: false, checked: checked, prefixLength: prefix, text: text))
            }
        case "0"..."9":
            let digits = body.prefix(while: \.isNumber)
            let after = body.dropFirst(digits.count)
            if digits.count <= 9, let mark = after.first, mark == "." || mark == ")",
               after.dropFirst().first == " " || after.count == 1 {
                let marker = String(digits) + String(mark)
                let prefix = indentChars.count + marker.count + min(1, after.count - 1)
                return .item(Item(indent: indent, marker: marker, ordered: true, checked: nil, prefixLength: prefix,
                                  text: String(after.dropFirst(2))))
            }
        default:
            break
        }
        return .text
    }

    // MARK: Blocks

    /// The blocks of a Markdown document. Results are remembered, so asking again for the same text is free.
    static func parse(_ source: String) -> [Node] {
        if let hit = parsed.object(forKey: source as NSString) { return hit.value }
        var parser = Parser(source)
        let nodes = parser.run()
        parsed.setObject(CacheBox(nodes), forKey: source as NSString, cost: source.utf16.count)
        return nodes
    }

    static func blocks(_ source: String) -> [Block] { parse(source).map(\.block) }

    private static let parsed: NSCache<NSString, CacheBox<[Node]>> = {
        let cache = NSCache<NSString, CacheBox<[Node]>>()
        cache.totalCostLimit = 8 << 20
        return cache
    }()

    private struct Parser {
        let lines: [String]
        /// What each line is, worked out once.
        let kinds: [Line]
        var nodes: [Node] = []
        var index = 0
        /// Indents of the open list levels, outermost first.
        var listIndents: [Int] = []

        init(_ source: String) {
            // "\r\n" is one Character, so it doesn't split on "\n": made "\n" first.
            lines = source.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map {
                $0.hasSuffix("\r") ? String($0.dropLast()) : String($0)
            }
            kinds = lines.map(Markdown.line)
        }

        mutating func add(_ block: Block, from start: Int) { nodes.append(Node(block: block, lines: start..<index)) }

        mutating func run() -> [Node] {
            while index < lines.count {
                let start = index
                let kind = kinds[index]
                if case .item = kind {} else if kind != .blank { listIndents = [] }
                switch kind {
                case .blank:
                    index += 1
                case .fence(let fence):
                    // A fence indented under a list item: its lines lose that indent too, as CommonMark has it.
                    let fenceIndent = lines[index].prefix { $0 == " " }.count
                    index += 1
                    var body: [String] = []
                    while index < lines.count {
                        if case .fence(let close) = kinds[index], fence.closes(with: close) { break }
                        let line = lines[index]
                        let lead = min(fenceIndent, line.prefix { $0 == " " }.count)
                        body.append(String(line.dropFirst(lead)))
                        index += 1
                    }
                    index = min(index + 1, lines.count)
                    add(.code(body.joined(separator: "\n"), language: fence.info.isEmpty ? nil : fence.info), from: start)
                case .heading(let level, let text, _):
                    index += 1
                    add(.heading(level, text), from: start)
                case .rule:
                    index += 1
                    add(.rule, from: start)
                case .quote:
                    var parts: [String] = []
                    while index < lines.count, case .quote(let text) = kinds[index] {
                        parts.append(text)
                        index += 1
                    }
                    add(.quote(parts.joined(separator: "\n").trimmingCharacters(in: .newlines)), from: start)
                case .item(let item):
                    index += 1
                    var text = item.text
                    // Indented lines right under an item continue it.
                    while index < lines.count, kinds[index] == .text,
                          lines[index].prefix(while: { $0 == " " || $0 == "\t" }).count > item.indent {
                        text += "\n" + lines[index].trimmingCharacters(in: .whitespaces)
                        index += 1
                    }
                    while let last = listIndents.last, last > item.indent { listIndents.removeLast() }
                    if listIndents.last != item.indent { listIndents.append(item.indent) }
                    add(.bullet(text, ordered: item.ordered ? item.marker.replacingOccurrences(of: ")", with: ".") : nil,
                                level: listIndents.count - 1, checked: item.checked), from: start)
                case .text:
                    if let (math, tail) = displayMath() {
                        add(.math(math), from: start)
                        // Text after a one-line block's closing mark, as in "$$E = mc^2$$ (Einstein)".
                        if let tail { add(MathSyntax.containsInlineMath(tail) ? .mathText(tail) : .paragraph(tail), from: start) }
                        continue
                    }
                    if let table = table() { add(.table(table), from: start); continue }
                    var paragraph: [String] = []
                    while index < lines.count, kinds[index] == .text, !Self.opensMath(lines[index]) {
                        if !paragraph.isEmpty, Self.startsTable(lines, at: index) { break }
                        paragraph.append(lines[index])
                        index += 1
                    }
                    // A paragraph of images only, one a line, is those images.
                    let images = paragraph.compactMap(Markdown.image(inLine:))
                    if !images.isEmpty, images.count == paragraph.count {
                        for image in images { add(.image(url: image.url, alt: image.alt), from: start) }
                        continue
                    }
                    let text = paragraph.joined(separator: "\n")
                    add(MathSyntax.containsInlineMath(text) ? .mathText(text) : .paragraph(text), from: start)
                }
            }
            return nodes
        }

        static func opensMath(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("$$") || t.hasPrefix("\\[")
        }

        static func startsTable(_ lines: [String], at i: Int) -> Bool {
            guard lines[i].contains("|"), i + 1 < lines.count,
                  let alignments = MarkdownTable.alignments(fromSeparator: lines[i + 1]) else { return false }
            return MarkdownTable.cells(lines[i]).count == alignments.count
        }

        /// $$ … $$ or \[ … \], on one line or several, and any text after a one-line block's closing mark.
        /// A block that isn't closed ends at a blank line followed by more text (TeX allows no blank line
        /// inside display math), so one stray $$ can't swallow the rest of a reply.
        mutating func displayMath() -> (String, tail: String?)? {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            guard let (open, close) = [("$$", "$$"), ("\\[", "\\]")].first(where: { trimmed.hasPrefix($0.0) }) else { return nil }
            let rest = String(trimmed.dropFirst(open.count))
            index += 1
            if let end = rest.range(of: close) {
                let tail = rest[end.upperBound...].trimmingCharacters(in: .whitespaces)
                return (String(rest[..<end.lowerBound]).trimmingCharacters(in: .whitespaces), tail.isEmpty ? nil : tail)
            }
            var body = [rest]
            var tail: String?
            while index < lines.count {
                let line = lines[index].trimmingCharacters(in: .whitespaces)
                if line.isEmpty, index + 1 < lines.count, kinds[index + 1] != .blank { break }
                index += 1
                if let end = line.range(of: close) {
                    body.append(String(line[..<end.lowerBound]))
                    let after = line[end.upperBound...].trimmingCharacters(in: .whitespaces)
                    tail = after.isEmpty ? nil : after
                    break
                }
                body.append(lines[index - 1])
            }
            return (body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), tail)
        }

        /// A GitHub table: a row of cells, then a |---| separator, then rows until a line without a pipe.
        mutating func table() -> MarkdownTable? {
            guard Self.startsTable(lines, at: index),
                  let alignments = MarkdownTable.alignments(fromSeparator: lines[index + 1]) else { return nil }
            var table = MarkdownTable(header: MarkdownTable.cells(lines[index]), alignments: alignments, rows: [])
            index += 2
            while index < lines.count {
                let row = lines[index].trimmingCharacters(in: .whitespaces)
                guard !row.isEmpty, row.contains("|") else { break }
                table.rows.append(MarkdownTable.cells(row))
                index += 1
            }
            return table
        }
    }

    // MARK: Inline

    /// Inline Markdown as an `AttributedString`, before any fonts are chosen: links (citations as
    /// `citationScheme` links), presentation intents for bold, italic, code and strike, and `Highlight`
    /// on ==highlighted== text. Remembered, so styling the same text again doesn't parse it again.
    /// `known` is the citation numbers whose sources the reply has: a bracketed number outside it stays
    /// literal text, as in "arr[0]". Nil links every citation, for a reply whose sources may still arrive.
    static func inline(_ text: String, known: Set<Int>? = nil) -> AttributedString {
        let key = (known.map { "\($0.sorted())" } ?? "*") + "\u{0}" + text
        if let hit = inlines.object(forKey: key as NSString) { return hit.value }
        let value = parseInline(text, known: known)
        inlines.setObject(CacheBox(value), forKey: key as NSString, cost: key.utf16.count)
        return value
    }

    static let citationScheme = "linda-cite"

    /// Marks ==highlighted== text.
    enum Highlight: AttributedStringKey {
        typealias Value = Bool
        static let name = "linda.highlight"
    }

    private static let inlines: NSCache<NSString, CacheBox<AttributedString>> = {
        let cache = NSCache<NSString, CacheBox<AttributedString>>()
        cache.totalCostLimit = 4 << 20
        return cache
    }()

    /// A footnote reference, [^1] or [^note], drawn as a small raised label, as Open WebUI's footnote extension does.
    enum Footnote: AttributedStringKey {
        typealias Value = Bool
        static let name = "linda.footnote"
    }

    private static let footnotePattern = try! NSRegularExpression(pattern: #"\[\^\s*([A-Za-z0-9_-]+)\s*\]"#)

    /// Turns [^id] outside code into the bare id marked as a footnote.
    private static func markFootnotes(_ result: inout AttributedString) {
        var search = result.startIndex
        while search < result.endIndex {
            let rest = String(result.characters[search...])
            guard let match = footnotePattern.firstMatch(in: rest, range: NSRange(location: 0, length: (rest as NSString).length)),
                  let whole = Range(match.range, in: rest), let id = Range(match.range(at: 1), in: rest) else { return }
            let start = result.characters.index(search, offsetBy: rest.distance(from: rest.startIndex, to: whole.lowerBound))
            let end = result.characters.index(start, offsetBy: rest.distance(from: whole.lowerBound, to: whole.upperBound))
            if result[start..<end].runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) {
                search = end
                continue
            }
            var label = AttributedString(String(rest[id]))
            if let first = result[start..<end].runs.first { label.mergeAttributes(first.attributes) }
            label[Footnote.self] = true
            let offset = result.characters.distance(from: result.startIndex, to: start)
            result.replaceSubrange(start..<end, with: label)
            search = result.characters.index(result.startIndex, offsetBy: offset + label.characters.count)
        }
    }

    private static func parseInline(_ text: String, known: Set<Int>?) -> AttributedString {
        let source = linkCitations(text, known: known)
        var result = (try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        if text.contains("[^") { markFootnotes(&result) }
        guard text.contains("==") else { return result }
        var search = result.startIndex
        while let open = result[search...].range(of: "=="), let close = result[open.upperBound...].range(of: "==") {
            guard open.upperBound < close.lowerBound else { search = close.upperBound; continue }
            // Not inside code.
            if result[open].runs.contains(where: { $0.inlinePresentationIntent?.contains(.code) == true }) { search = open.upperBound; continue }
            // The marks hug the text, on one line, so "x == 1 and y == 2" stays as written.
            let inside = result.characters[open.upperBound..<close.lowerBound]
            if inside.first?.isWhitespace != false || inside.last?.isWhitespace != false || inside.contains(where: \.isNewline) {
                search = open.upperBound
                continue
            }
            let inner = open.upperBound..<close.lowerBound
            result[inner][Highlight.self] = true
            let distance = result.characters.distance(from: result.startIndex, to: close.lowerBound) - 2
            result.removeSubrange(close)
            result.removeSubrange(open)
            search = result.index(result.startIndex, offsetByCharacters: distance)
        }
        return result
    }

    /// Open WebUI's citation syntax: [1], [1,2], [1#3] and runs like [1][2#4] (not footnotes, not links).
    private static let citationPattern = try! NSRegularExpression(
        pattern: #"\[(\d+(?:#[^,\]\s]+)?(?:,\s*\d+(?:#[^,\]\s]+)?)*)\](?!\()"#)
    /// Between two citations of one run, as in [1][2], [3], [38] or [1#52] [1#72].
    private static let citationGap = try! NSRegularExpression(pattern: #"^\s?(?:,\s?)?$"#)
    /// Between the ends of a range of one source's passages, as in [1#3]–[1#5].
    private static let citationRangeGap = try! NSRegularExpression(pattern: #"^\s*[–-]\s*$"#)

    /// Rewrites citations as Markdown links the source panel can open, leaving `code` alone.
    /// Adjacent references like [1#52][1#72] or [3], [38] become one marker. With `known`, a marker
    /// none of whose numbers is a known source stays as written.
    static func linkCitations(_ text: String, known: Set<Int>? = nil) -> String {
        guard text.contains("["), text.contains(where: \.isNumber) else { return text }
        var out = ""
        for (i, segment) in text.components(separatedBy: "`").enumerated() {
            if i > 0 { out += "`" }
            guard i % 2 == 0 else { out += segment; continue }
            out += linkSegment(segment, known: known)
        }
        return out
    }

    private static func linkSegment(_ segment: String, known: Set<Int>?) -> String {
        let ns = segment as NSString
        let matches = citationPattern.matches(in: segment, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return segment }
        func number(_ id: String) -> Int? { Int(id.split(separator: "#").first?.trimmingCharacters(in: .whitespaces) ?? "") }
        func fits(_ regex: NSRegularExpression, _ gap: String) -> Bool {
            regex.firstMatch(in: gap, range: NSRange(location: 0, length: (gap as NSString).length)) != nil
        }
        // Runs of adjacent citations: their whole range and ids.
        var runs: [(range: NSRange, ids: [String])] = []
        for match in matches {
            let ids = ns.substring(with: match.range(at: 1)).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if let last = runs.last {
                let end = NSMaxRange(last.range)
                let gap = ns.substring(with: NSRange(location: end, length: match.range.location - end))
                let sameSource = last.ids.count == 1 && ids.count == 1 && number(last.ids[0]) == number(ids[0])
                if fits(citationGap, gap) || (sameSource && fits(citationRangeGap, gap)) {
                    runs[runs.count - 1] = (NSUnionRange(last.range, match.range), last.ids + ids)
                    continue
                }
            }
            runs.append((match.range, ids))
        }
        var out = ""
        var last = 0
        for run in runs {
            out += ns.substring(with: NSRange(location: last, length: run.range.location - last))
            last = NSMaxRange(run.range)
            let numbers = run.ids.compactMap(number)
            if let known, !numbers.contains(where: known.contains) {
                out += ns.substring(with: run.range)
                continue
            }
            let label = numbers.reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }.map(String.init).joined(separator: ",")
            let ids = run.ids.joined(separator: ", ")
            let encoded = ids.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ids
            out += "[\u{200A}\(label)](\(citationScheme):\(encoded))"
        }
        out += ns.substring(from: last)
        return out
    }
}

/// A value an `NSCache` can hold.
final class CacheBox<Value> {
    let value: Value
    init(_ value: Value) { self.value = value }
}

/// Remembers values made from strings (styled text, highlighted code) so views can ask on every render.
final class StringMemo<Value> {
    private let cache = NSCache<NSString, CacheBox<Value>>()
    init(limit: Int) { cache.totalCostLimit = limit }

    func value(_ key: String, make: () -> Value) -> Value {
        if let hit = cache.object(forKey: key as NSString) { return hit.value }
        let value = make()
        cache.setObject(CacheBox(value), forKey: key as NSString, cost: key.utf16.count)
        return value
    }
}
