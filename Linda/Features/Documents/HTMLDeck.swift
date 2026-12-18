import Foundation

// An HTML slide deck: slides the model designs freely in HTML and CSS, as Claude's own slides are, which Linda
// still presents, exports to PDF and to an editable PowerPoint, and lets the person edit in place.
//
// It's a slide deck (DocumentKind.slides) whose text is HTML rather than Markdown, kept as one text so versions,
// the model's view of it and passage edits work as for any document:
//
//     ---
//     title: Series A
//     theme: midnight            (optional: a built-in theme, a saved theme's name, or none for the default)
//     ---
//     <style>
//       .hero h1 { font-size: var(--text-4xl); }
//     </style>
//
//     <section class="slide hero">
//       <h1>Calm software</h1>
//       <aside class="notes">Open with the story.</aside>
//     </section>
//
//     <section class="slide pad">…</section>
//
// Each top-level `<section>` is a slide, 1280×720 CSS pixels; `<style>` blocks outside the slides are the deck's
// CSS; an `<aside class="notes">` in a slide is its speaker notes. The theme's colors, fonts and sizes are CSS
// variables (`var(--accent)`), with a small utility stylesheet (HTMLDeckTheme). Everything is read forgivingly
// on every streamed chunk: a slide whose end tag hasn't arrived shows as far as it's written.

/// What an HTML deck's text is made of.
nonisolated struct HTMLDeck: Equatable, Sendable {
    /// The text, line endings made `\n`.
    let source: String
    /// The front matter's fields (keys lowercased).
    var fields: [String: String]
    var theme: SlideThemeSpec
    /// The deck's own CSS: its top-level `<style>` blocks (only finished ones), as written.
    var css: String
    var slides: [HTMLSlide]
    /// Where the front matter ends (0 without one).
    var bodyStart: Int

    static let width: Double = 1280
    static let height: Double = 720

    /// The deck's title: the front matter's `title:`, else its first slide's first heading.
    var title: String? {
        if let title = fields["title"]?.nonEmpty { return title }
        return slides.first?.title
    }
}

/// One slide of an HTML deck, with where its parts are in the deck's text (UTF-8 offsets).
nonisolated struct HTMLSlide: Equatable, Sendable, Identifiable {
    /// Its index in the deck.
    var id: Int
    /// The whole `<section>…</section>`, or to the end of the text while it's written.
    var range: Range<Int>
    /// Between the start tag and the end tag (or the end of the text).
    var inner: Range<Int>
    /// The `<section>` tag's attributes.
    var attributes: [HTMLAttribute]
    /// Its end tag has arrived.
    var complete: Bool
    /// The speaker notes as plain text, paragraphs on their own lines.
    var notes: String
    /// Between `<aside class="notes">` and its end tag.
    var notesInner: Range<Int>?
    /// The first heading's text.
    var title: String?

    /// The section's classes besides `slide`.
    var classes: [String] {
        HTMLSanitizer.classes(attributes).filter { $0 != "slide" }
    }
}

nonisolated enum HTMLDeckParser {
    /// Whether a slide deck's text is an HTML deck rather than Markdown: after any front matter (and comments), its
    /// first thing is a `<style>` or `<section>` tag, or the front matter says `format: html`.
    static func isHTMLDeck(_ text: String) -> Bool {
        let normalized = normalize(text)
        let (start, fields) = frontMatter(normalized)
        if let format = fields["format"]?.lowercased(), format == "html" || format == "html-slides" { return true }
        let bytes = Array(normalized.utf8.dropFirst(start))
        for token in HTMLTokenizer.tokenize(bytes) {
            switch token.kind {
            case .text:
                if !bytes[token.range].allSatisfy({ $0 == 32 || $0 == 10 || $0 == 9 || $0 == 13 }) { return false }
            case .comment, .declaration: continue
            case .start(let name, _, _): return name == "style" || name == "section"
            case .incomplete:
                // "<sec" while streaming: decided once the tag's name is all there.
                let written = String(decoding: bytes[token.range], as: UTF8.self).lowercased()
                return written.count > 3 && ("<section".hasPrefix(written) || "<style".hasPrefix(written)
                                             || written.hasPrefix("<section") || written.hasPrefix("<style"))
            default: return false
            }
        }
        return false
    }

    /// Line endings as `\n`, as the HTML parser has them.
    static func normalize(_ text: String) -> String {
        guard text.contains("\r") else { return text }
        return text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    /// The front matter's end (a UTF-8 offset) and fields; (0, [:]) without one.
    static func frontMatter(_ text: String) -> (Int, [String: String]) {
        guard text.hasPrefix("---") else { return (0, [:]) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard let (end, fields) = SlideDeckParser.frontMatter(lines) else { return (0, [:]) }
        // The bytes of the first `end` lines and their line breaks.
        let length = lines.prefix(end).reduce(0) { $0 + $1.utf8.count + 1 }
        return (min(length, text.utf8.count), fields)
    }

    static func parse(_ text: String) -> HTMLDeck {
        let source = normalize(text)
        let bytes = Array(source.utf8)
        let (bodyStart, fields) = frontMatter(source)
        let tokens = HTMLTokenizer.tokenize(Array(bytes[bodyStart...])).map { token -> HTMLToken in
            var shifted = token
            shifted.range = (token.range.lowerBound + bodyStart)..<(token.range.upperBound + bodyStart)
            return shifted
        }
        var css: [String] = []
        var slides: [HTMLSlide] = []
        var i = 0
        func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

        while i < tokens.count {
            let token = tokens[i]
            switch token.kind {
            case .start("style", _, _):
                // Only a finished style block: half-written CSS could hide the slides.
                if i + 2 < tokens.count, case .rawText = tokens[i + 1].kind, tokens[i + 2].endName == "style" {
                    css.append(string(tokens[i + 1].range))
                    i += 3
                    continue
                }
                i += 1
            case .start("section", let attributes, _):
                // A slide: up to its matching end tag, nested sections included.
                var depth = 0
                var j = i + 1
                var end: Int?
                var notesStart: Int?
                var notesInner: Range<Int>?
                var notesDepth = 0
                var title: String?
                var titleStart: (name: String, start: Int)?
                while j < tokens.count {
                    let t = tokens[j]
                    switch t.kind {
                    case .start("section", _, _): depth += 1
                    case .end("section"):
                        if depth == 0 { end = j } else { depth -= 1 }
                    case .start("aside", let attrs, _) where notesStart == nil && notesInner == nil
                        && HTMLSanitizer.classes(attrs).contains("notes"):
                        notesStart = t.range.upperBound
                        notesDepth = 0
                    case .start("aside", _, _) where notesStart != nil:
                        notesDepth += 1
                    case .end("aside") where notesStart != nil:
                        if notesDepth == 0, let start = notesStart {
                            notesInner = start..<t.range.lowerBound
                            notesStart = nil
                        } else {
                            notesDepth -= 1
                        }
                    case .start(let name, _, _) where title == nil && titleStart == nil && notesStart == nil
                        && ["h1", "h2", "h3"].contains(name):
                        titleStart = (name, t.range.upperBound)
                    case .end(let name) where titleStart?.name == name:
                        if let start = titleStart?.start {
                            title = plainText(String(decoding: bytes[start..<t.range.lowerBound], as: UTF8.self)).nonEmpty
                        }
                        titleStart = nil
                    default: break
                    }
                    if end != nil { break }
                    j += 1
                }
                let innerStart = token.range.upperBound
                let index = slides.count
                if let end {
                    let close = tokens[end].range
                    let notesRange = notesInner
                    slides.append(HTMLSlide(id: index, range: token.range.lowerBound..<close.upperBound,
                                            inner: innerStart..<close.lowerBound, attributes: attributes, complete: true,
                                            notes: notesRange.map { notesText(string($0)) } ?? "", notesInner: notesRange,
                                            title: title))
                    i = end + 1
                } else {
                    // Still being written: as far as the last whole tag.
                    var innerEnd = bytes.count
                    if let last = tokens.last, last.kind == .incomplete { innerEnd = last.range.lowerBound }
                    innerEnd = max(innerStart, innerEnd)
                    let notesSoFar = notesStart.map { notesText(string($0..<max($0, innerEnd))) }
                        ?? notesInner.map { notesText(string($0)) } ?? ""
                    slides.append(HTMLSlide(id: index, range: token.range.lowerBound..<bytes.count,
                                            inner: innerStart..<innerEnd, attributes: attributes,
                                            complete: false, notes: notesSoFar, notesInner: notesInner, title: title))
                    i = tokens.count
                }
            default:
                i += 1
            }
        }
        return HTMLDeck(source: source, fields: fields, theme: SlideThemeSpec(fields: fields),
                        css: css.joined(separator: "\n"), slides: slides, bodyStart: bodyStart)
    }

    /// HTML as plain text: tags removed, entities decoded, whitespace collapsed.
    static func plainText(_ html: String) -> String {
        let bytes = Array(html.utf8)
        var out = ""
        for token in HTMLTokenizer.tokenize(bytes) {
            switch token.kind {
            case .text: out += HTMLEntities.decode(String(decoding: bytes[token.range], as: UTF8.self))
            case .start("br", _, _): out += " "
            default: continue
            }
        }
        return out.split(whereSeparator: { $0.isWhitespace && $0 != "\u{00A0}" }).joined(separator: " ")
    }

    /// Speaker notes as plain text: each paragraph, list item or line break on its own line ("- " before list items).
    static func notesText(_ html: String) -> String {
        let bytes = Array(html.utf8)
        var lines: [String] = []
        var current = ""
        func breakLine() {
            let line = current.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" }).joined(separator: " ")
            if !line.isEmpty && line != "-" { lines.append(line) }
            current = ""
        }
        for token in HTMLTokenizer.tokenize(bytes) {
            switch token.kind {
            case .text:
                let text = HTMLEntities.decode(String(decoding: bytes[token.range], as: UTF8.self))
                // A blank line in plain notes is a new paragraph; a single line break joins lines, as HTML does.
                let paragraphs = text.components(separatedBy: "\n\n")
                for (n, paragraph) in paragraphs.enumerated() {
                    if n > 0 { breakLine() }
                    current += paragraph.replacingOccurrences(of: "\n", with: " ")
                }
            case .start("br", _, _), .start("p", _, _), .end("p"), .end("li"), .start("div", _, _), .end("div"):
                breakLine()
            case .start("li", _, _):
                breakLine()
                current = "- "
            default: continue
            }
        }
        breakLine()
        return lines.joined(separator: "\n")
    }
}

// MARK: - Edits

/// Changes to an HTML deck's text, each giving the new text. They touch only the part they change, so the rest
/// stays exactly as the model wrote it.
nonisolated enum HTMLDeckEdit {
    /// The text with `range` (UTF-8 offsets) replaced.
    static func replacing(_ range: Range<Int>, with replacement: String, in source: String) -> String {
        var bytes = Array(source.utf8)
        let lower = min(max(range.lowerBound, 0), bytes.count), upper = min(max(range.upperBound, lower), bytes.count)
        bytes.replaceSubrange(lower..<upper, with: Array(replacement.utf8))
        return String(decoding: bytes, as: UTF8.self)
    }

    /// Writes an edited text back: `texts` are the unit's text nodes as the person left them. Each changed text
    /// node's source is replaced by the new text, so the markup around and between them stays; when the browser
    /// has a different number of text nodes (the person removed a styled word whole), the element's content becomes
    /// the plain text.
    static func applying(_ texts: [String], to unit: HTMLEditUnit, in source: String) -> String {
        var source = source
        if texts.count == unit.textNodes.count {
            // From the end, so earlier offsets stay right.
            for index in unit.textNodes.indices.reversed() {
                let new = texts[index]
                guard new != unit.texts[index], let first = unit.textNodes[index].first,
                      let last = unit.textNodes[index].last else { continue }
                source = replacing(first.lowerBound..<last.upperBound, with: escape(new, like: unit.texts[index]), in: source)
            }
            return source
        }
        guard let inner = unit.inner else { return source }
        return replacing(inner, with: HTMLEntities.escapeText(texts.joined()), in: source)
    }

    /// New text for a text node, escaped, keeping the line breaks and indentation the source had at its ends (the
    /// browser reports them as written, but a person typing at an end may leave other whitespace there).
    static func escape(_ new: String, like old: String) -> String {
        func isSpace(_ c: Character) -> Bool { c.isWhitespace && c != "\u{00A0}" }
        let leading = String(old.prefix(while: isSpace))
        let trailing = String(old.reversed().prefix(while: isSpace).reversed())
        let newLeading = new.prefix(while: isSpace)
        let newTrailing = new.reversed().prefix(while: isSpace)
        guard newLeading.count + newTrailing.count < new.count else { return HTMLEntities.escapeText(new) }
        let core = String(new.dropFirst(newLeading.count).dropLast(newTrailing.count))
        // Whitespace the person typed at an end that had none is kept as typed.
        let keptLeading = leading.contains("\n") || newLeading.isEmpty ? leading : String(newLeading)
        let keptTrailing = trailing.contains("\n") || newTrailing.isEmpty ? trailing : String(newTrailing.reversed())
        return keptLeading + HTMLEntities.escapeText(core) + keptTrailing
    }

    /// The slide's speaker notes set to `notes` (plain text, a line per paragraph), adding the notes aside when it
    /// has none, or removing it when `notes` is empty.
    static func settingNotes(_ notes: String, slide: HTMLSlide, in source: String) -> String {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = trimmed.split(separator: "\n", omittingEmptySubsequences: true)
            .map { HTMLEntities.escapeText($0.trimmingCharacters(in: .whitespaces)) }
        let html = lines.joined(separator: "<br>\n")
        let bytes = Array(source.utf8)
        if let inner = slide.notesInner {
            guard trimmed.isEmpty else { return replacing(inner, with: html, in: source) }
            // The whole aside goes: from its start tag to its end tag, with its line.
            let before = String(decoding: bytes[slide.inner.lowerBound..<inner.lowerBound], as: UTF8.self)
            guard let open = before.range(of: "<aside", options: [.backwards, .caseInsensitive]) else {
                return replacing(inner, with: "", in: source)
            }
            var start = slide.inner.lowerBound + before[..<open.lowerBound].utf8.count
            while start > slide.inner.lowerBound, bytes[start - 1] == 32 || bytes[start - 1] == 9 { start -= 1 }
            if start > slide.inner.lowerBound, bytes[start - 1] == 10 { start -= 1 }
            let after = String(decoding: bytes[inner.upperBound..<slide.inner.upperBound], as: UTF8.self)
            guard let close = after.range(of: "</aside>", options: .caseInsensitive) else { return source }
            let end = inner.upperBound + after[..<close.upperBound].utf8.count
            return replacing(start..<end, with: "", in: source)
        }
        guard !trimmed.isEmpty, slide.complete else { return source }
        // Before the end tag, on its own line.
        var at = slide.inner.upperBound
        while at > slide.inner.lowerBound, bytes[at - 1] == 32 || bytes[at - 1] == 9 { at -= 1 }
        let lineStart = at > slide.inner.lowerBound && bytes[at - 1] == 10
        let aside = "  <aside class=\"notes\">\(html)</aside>\n"
        return replacing(at..<at, with: (lineStart ? "" : "\n") + aside, in: source)
    }

    /// A new slide after slide `index` (-1 puts it first): a title and a line of text to click and replace.
    static func insertingSlide(after index: Int, in deck: HTMLDeck) -> String {
        let slide = """
        <section class="slide pad stack">
          <h2>New slide</h2>
          <p class="lead">Click to edit this text.</p>
        </section>
        """
        return inserting(slide, after: index, in: deck)
    }

    static func duplicatingSlide(_ index: Int, in deck: HTMLDeck) -> String {
        guard let slide = deck.slides[safe: index], slide.complete else { return deck.source }
        let bytes = Array(deck.source.utf8)
        return inserting(String(decoding: bytes[slide.range], as: UTF8.self), after: index, in: deck)
    }

    static func deletingSlide(_ index: Int, in deck: HTMLDeck) -> String {
        guard let slide = deck.slides[safe: index], deck.slides.count > 1 else { return deck.source }
        let bytes = Array(deck.source.utf8)
        var start = slide.range.lowerBound
        while start > 0, bytes[start - 1] == 32 || bytes[start - 1] == 9 { start -= 1 }
        var end = slide.range.upperBound
        // The space after it goes too, so the slides stay evenly spaced.
        while end < bytes.count, bytes[end] == 10 || bytes[end] == 32 || bytes[end] == 9 { end += 1 }
        if end == bytes.count {
            // The last slide: the space before it goes instead, leaving one line break at the end.
            while start > 0, bytes[start - 1] == 10 || bytes[start - 1] == 32 || bytes[start - 1] == 9 { start -= 1 }
            return replacing(start..<end, with: "\n", in: deck.source)
        }
        return replacing(start..<end, with: "", in: deck.source)
    }

    /// Slide `index` moved one place up (-1) or down (1).
    static func movingSlide(_ index: Int, by offset: Int, in deck: HTMLDeck) -> String {
        let other = index + offset
        guard let a = deck.slides[safe: min(index, other)], let b = deck.slides[safe: max(index, other)],
              a.complete, b.complete, a.id != b.id else { return deck.source }
        let bytes = Array(deck.source.utf8)
        let first = String(decoding: bytes[a.range], as: UTF8.self)
        let between = String(decoding: bytes[a.range.upperBound..<b.range.lowerBound], as: UTF8.self)
        let second = String(decoding: bytes[b.range], as: UTF8.self)
        return replacing(a.range.lowerBound..<b.range.upperBound, with: second + between + first, in: deck.source)
    }

    private static func inserting(_ html: String, after index: Int, in deck: HTMLDeck) -> String {
        if index >= 0, let slide = deck.slides[safe: index] {
            return replacing(slide.range.upperBound..<slide.range.upperBound, with: "\n\n" + html, in: deck.source)
        }
        if let first = deck.slides.first {
            return replacing(first.range.lowerBound..<first.range.lowerBound, with: html + "\n\n", in: deck.source)
        }
        let source = deck.source
        let gap = source.isEmpty || source.hasSuffix("\n\n") ? "" : source.hasSuffix("\n") ? "\n" : "\n\n"
        return source + gap + html + "\n"
    }
}
