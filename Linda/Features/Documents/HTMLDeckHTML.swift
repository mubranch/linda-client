import Foundation

// The small HTML toolkit HTML slide decks stand on: a forgiving tokenizer that keeps every token's place in the
// source (so an edit on a rendered slide can be written back into the exact text the model wrote), entity
// decoding, and the sanitizer that turns the model's HTML and CSS into markup safe to show: no scripts, event
// handlers, frames, plugins, forms or `javascript:` links, and every image fetched through Linda.
//
// Offsets are UTF-8 byte offsets into the source, so they stay exact for any text.

// MARK: - Tokens

/// An attribute of a start tag: its name (lowercased), its value with entities decoded, and where it is.
nonisolated struct HTMLAttribute: Equatable, Sendable {
    var name: String
    var value: String
    var range: Range<Int>
}

/// One piece of HTML source.
nonisolated struct HTMLToken: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// Character data between tags (entities not yet decoded).
        case text
        /// The content of a `<style>`, `<script>`, `<textarea>` or `<title>`, which isn't markup.
        case rawText(String)
        case start(String, [HTMLAttribute], selfClosing: Bool)
        case end(String)
        case comment
        /// `<!DOCTYPE …>`, `<?…>` and other declarations.
        case declaration
        /// A tag or comment cut off by the end of the text (still streaming in).
        case incomplete
    }

    var kind: Kind
    var range: Range<Int>

    var startName: String? {
        if case .start(let name, _, _) = kind { return name }
        return nil
    }

    var endName: String? {
        if case .end(let name) = kind { return name }
        return nil
    }

    var attributes: [HTMLAttribute] {
        if case .start(_, let attributes, _) = kind { return attributes }
        return []
    }

    func attribute(_ name: String) -> String? { attributes.first { $0.name == name }?.value }
}

/// Splits HTML into tokens without ever failing: anything that isn't a tag is text, and a tag cut off by the end
/// of the text is `incomplete`.
nonisolated enum HTMLTokenizer {
    static let rawTextElements: Set<String> = ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes"]

    static func tokenize(_ text: String) -> [HTMLToken] { tokenize(Array(text.utf8)) }

    static func tokenize(_ bytes: [UInt8]) -> [HTMLToken] {
        var tokens: [HTMLToken] = []
        var i = 0
        let n = bytes.count
        var textStart: Int?

        func flushText(_ end: Int) {
            if let start = textStart, start < end { tokens.append(HTMLToken(kind: .text, range: start..<end)) }
            textStart = nil
        }

        func isLetter(_ b: UInt8) -> Bool { (b >= 65 && b <= 90) || (b >= 97 && b <= 122) }
        func isSpace(_ b: UInt8) -> Bool { b == 32 || b == 9 || b == 10 || b == 13 || b == 12 }
        func lower(_ slice: ArraySlice<UInt8>) -> String { String(decoding: slice, as: UTF8.self).lowercased() }

        /// Finds `needle` (ASCII) from `from`, case-insensitively.
        func find(_ needle: [UInt8], from: Int) -> Int? {
            guard needle.count <= n else { return nil }
            var j = from
            while j + needle.count <= n {
                var match = true
                for k in 0..<needle.count {
                    var b = bytes[j + k]
                    if b >= 65 && b <= 90 { b += 32 }
                    if b != needle[k] { match = false; break }
                }
                if match { return j }
                j += 1
            }
            return nil
        }

        while i < n {
            guard bytes[i] == UInt8(ascii: "<") else {
                if textStart == nil { textStart = i }
                i += 1
                continue
            }
            let start = i
            // Not enough to tell yet: the last byte is a lone "<".
            guard i + 1 < n else {
                flushText(start)
                tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                return tokens
            }
            let next = bytes[i + 1]
            if next == UInt8(ascii: "!") {
                flushText(start)
                if i + 3 < n, bytes[i + 2] == UInt8(ascii: "-"), bytes[i + 3] == UInt8(ascii: "-") {
                    if let close = find(Array("-->".utf8), from: i + 4) {
                        tokens.append(HTMLToken(kind: .comment, range: start..<(close + 3)))
                        i = close + 3
                    } else {
                        tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                        return tokens
                    }
                } else if n - i < 4 && Array(bytes[i..<n]).allSatisfy({ $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: "!") || $0 == UInt8(ascii: "-") }) {
                    // "<!" or "<!-" at the very end: a comment may be starting.
                    tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                    return tokens
                } else if let close = bytes[(i + 2)...].firstIndex(of: UInt8(ascii: ">")) {
                    tokens.append(HTMLToken(kind: .declaration, range: start..<(close + 1)))
                    i = close + 1
                } else {
                    tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                    return tokens
                }
                continue
            }
            if next == UInt8(ascii: "?") {
                flushText(start)
                if let close = bytes[(i + 2)...].firstIndex(of: UInt8(ascii: ">")) {
                    tokens.append(HTMLToken(kind: .declaration, range: start..<(close + 1)))
                    i = close + 1
                } else {
                    tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                    return tokens
                }
                continue
            }
            if next == UInt8(ascii: "/") {
                guard i + 2 < n else {
                    flushText(start)
                    tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                    return tokens
                }
                guard isLetter(bytes[i + 2]) else {
                    // "</ " or "</>" is text in practice.
                    if textStart == nil { textStart = i }
                    i += 1
                    continue
                }
                flushText(start)
                var j = i + 2
                while j < n, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: ">"), bytes[j] != UInt8(ascii: "/") { j += 1 }
                let name = lower(bytes[(i + 2)..<j])
                guard let close = bytes[j...].firstIndex(of: UInt8(ascii: ">")) else {
                    tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                    return tokens
                }
                tokens.append(HTMLToken(kind: .end(name), range: start..<(close + 1)))
                i = close + 1
                continue
            }
            guard isLetter(next) else {
                if textStart == nil { textStart = i }
                i += 1
                continue
            }
            // A start tag.
            flushText(start)
            var j = i + 1
            while j < n, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: ">"), bytes[j] != UInt8(ascii: "/") { j += 1 }
            let name = lower(bytes[(i + 1)..<j])
            var attributes: [HTMLAttribute] = []
            var selfClosing = false
            var closed = false
            while j < n {
                while j < n, isSpace(bytes[j]) { j += 1 }
                guard j < n else { break }
                let b = bytes[j]
                if b == UInt8(ascii: ">") { closed = true; j += 1; break }
                if b == UInt8(ascii: "/") {
                    if j + 1 < n, bytes[j + 1] == UInt8(ascii: ">") { selfClosing = true; closed = true; j += 2; break }
                    j += 1
                    continue
                }
                let attrStart = j
                while j < n, !isSpace(bytes[j]), bytes[j] != UInt8(ascii: "="), bytes[j] != UInt8(ascii: ">"),
                      !(bytes[j] == UInt8(ascii: "/") && j + 1 < n && bytes[j + 1] == UInt8(ascii: ">")) { j += 1 }
                if j == attrStart { j += 1; continue }
                let attrName = lower(bytes[attrStart..<j])
                var k = j
                while k < n, isSpace(bytes[k]) { k += 1 }
                var value = ""
                if k < n, bytes[k] == UInt8(ascii: "=") {
                    k += 1
                    while k < n, isSpace(bytes[k]) { k += 1 }
                    guard k < n else { j = n; break }
                    let quote = bytes[k]
                    if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                        guard let end = bytes[(k + 1)...].firstIndex(of: quote) else { j = n; break }
                        value = HTMLEntities.decode(String(decoding: bytes[(k + 1)..<end], as: UTF8.self))
                        j = end + 1
                    } else {
                        var end = k
                        while end < n, !isSpace(bytes[end]), bytes[end] != UInt8(ascii: ">") { end += 1 }
                        value = HTMLEntities.decode(String(decoding: bytes[k..<end], as: UTF8.self))
                        j = end
                    }
                }
                if !attributes.contains(where: { $0.name == attrName }) {
                    attributes.append(HTMLAttribute(name: attrName, value: value, range: attrStart..<j))
                }
            }
            guard closed else {
                tokens.append(HTMLToken(kind: .incomplete, range: start..<n))
                return tokens
            }
            tokens.append(HTMLToken(kind: .start(name, attributes, selfClosing: selfClosing), range: start..<j))
            i = j
            if rawTextElements.contains(name), !selfClosing {
                // Everything up to the matching end tag is the element's text.
                let needle = Array("</\(name)".utf8)
                if let end = find(needle, from: i) {
                    if end > i { tokens.append(HTMLToken(kind: .rawText(name), range: i..<end)) }
                    i = end
                } else {
                    if i < n { tokens.append(HTMLToken(kind: .rawText(name), range: i..<n)) }
                    return tokens
                }
            }
        }
        flushText(n)
        return tokens
    }
}

// MARK: - Entities

nonisolated enum HTMLEntities {
    static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{00A0}", "ensp": "\u{2002}",
        "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwnj": "\u{200C}", "zwj": "\u{200D}", "shy": "\u{00AD}",
        "mdash": "—", "ndash": "–", "hellip": "…", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "sbquo": "‚", "bdquo": "„", "laquo": "«", "raquo": "»", "lsaquo": "‹", "rsaquo": "›", "middot": "·",
        "bull": "•", "times": "×", "divide": "÷", "plusmn": "±", "minus": "−", "deg": "°", "copy": "©", "reg": "®",
        "trade": "™", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "sect": "§", "para": "¶", "dagger": "†",
        "Dagger": "‡", "permil": "‰", "prime": "′", "Prime": "″", "larr": "←", "rarr": "→", "uarr": "↑",
        "darr": "↓", "harr": "↔", "lArr": "⇐", "rArr": "⇒", "hArr": "⇔", "le": "≤", "ge": "≥", "ne": "≠",
        "asymp": "≈", "infin": "∞", "check": "✓", "star": "☆", "starf": "★", "hearts": "♥", "frac12": "½",
        "frac14": "¼", "frac34": "¾", "sup2": "²", "sup3": "³", "micro": "µ", "alpha": "α", "beta": "β",
        "gamma": "γ", "delta": "δ", "Delta": "Δ", "pi": "π", "sigma": "σ", "Sigma": "Σ", "lambda": "λ", "mu": "μ",
        "Omega": "Ω", "omega": "ω", "theta": "θ", "iexcl": "¡", "iquest": "¿", "eacute": "é", "egrave": "è",
        "aacute": "á", "agrave": "à", "oacute": "ó", "uacute": "ú", "iacute": "í", "ntilde": "ñ", "ccedil": "ç",
        "uuml": "ü", "ouml": "ö", "auml": "ä", "szlig": "ß", "Eacute": "É",
    ]

    /// `text` with character references decoded. An unknown or unfinished one stays as written.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var out = ""
        out.reserveCapacity(text.utf8.count)
        var i = text.startIndex
        while i < text.endIndex {
            let ch = text[i]
            guard ch == "&" else {
                out.append(ch)
                i = text.index(after: i)
                continue
            }
            // A reference ends at ";" within a short distance.
            var j = text.index(after: i)
            var name = ""
            var found = false
            while j < text.endIndex, name.count <= 32 {
                let c = text[j]
                if c == ";" { found = true; break }
                guard c.isLetter || c.isNumber || c == "#" else { break }
                name.append(c)
                j = text.index(after: j)
            }
            if found, let decoded = decodeReference(name) {
                out += decoded
                i = text.index(after: j)
            } else if !found, !name.isEmpty, let decoded = named[name], ["amp", "lt", "gt", "quot", "nbsp"].contains(name) {
                // The common ones also without their semicolon, as browsers read them.
                out += decoded
                i = j
            } else {
                out.append("&")
                i = text.index(after: i)
            }
        }
        return out
    }

    private static func decodeReference(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let digits = name.dropFirst()
            let value: UInt32?
            if digits.first == "x" || digits.first == "X" {
                value = UInt32(digits.dropFirst(), radix: 16)
            } else {
                value = UInt32(digits)
            }
            guard let value, value != 0, let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        return named[name]
    }

    /// Text made safe to put between tags: `&`, `<` and `>` escaped, and no-break spaces written as `&nbsp;`.
    static func escapeText(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for ch in text.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\u{00A0}": out += "&nbsp;"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }

    /// A value made safe to put in a double-quoted attribute.
    static func escapeAttribute(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.utf8.count)
        for ch in text.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.unicodeScalars.append(ch)
            }
        }
        return out
    }
}

// MARK: - Images

/// Image addresses in a deck: every image goes through Linda's own `linda-image:` scheme, so the slide's web view
/// never reaches the network itself, and an image on the Open WebUI server is fetched with the session.
nonisolated enum HTMLDeckImageURL {
    static let scheme = "linda-image"

    /// The address the web view uses for an image written as `source`: `data:image/…` stays as written, an
    /// `http(s)` link or a path on the server goes through `linda-image:`; nil for anything else (which is dropped).
    static func rewrite(_ source: String) -> String? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("data:") {
            return lower.hasPrefix("data:image/") && !lower.hasPrefix("data:image/svg") ? trimmed : nil
        }
        if lower.hasPrefix("\(scheme):") { return trimmed }
        if lower.hasPrefix("https://") || lower.hasPrefix("http://") || (trimmed.hasPrefix("/") && !trimmed.hasPrefix("//")) {
            return wrap(trimmed)
        }
        return nil
    }

    /// `linda-image://i/<the address, base64url>`.
    static func wrap(_ source: String) -> String {
        let encoded = Data(source.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "\(scheme)://i/\(encoded)"
    }

    /// The address a `linda-image:` URL stands for.
    static func original(_ url: URL) -> String? {
        guard url.scheme?.lowercased() == scheme else { return nil }
        var encoded = url.lastPathComponent.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while encoded.count % 4 != 0 { encoded += "=" }
        guard let data = Data(base64Encoded: encoded) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

// MARK: - CSS

nonisolated enum HTMLDeckCSS {
    /// The model's CSS made safe to put in a `<style>`: `@import` and `@font-face` rules removed, every `url()`
    /// sent through `linda-image:` (or removed when it isn't an image address), and nothing that could close the
    /// style element.
    static func sanitize(_ css: String) -> String {
        var text = css
        text = removeAtRules(text, named: "import")
        text = removeAtRules(text, named: "font-face")
        text = removeAtRules(text, named: "charset")
        text = rewriteURLs(text)
        // `</style` (or any `</`) would end the element early.
        text = text.replacingOccurrences(of: "</", with: "<\\/")
        text = text.replacingOccurrences(of: "<!--", with: "")
        return text
    }

    /// A `style` attribute's declarations made safe.
    static func sanitizeDeclarations(_ css: String) -> String {
        rewriteURLs(css).replacingOccurrences(of: "</", with: "<\\/")
    }

    /// Removes `@name …;` and `@name … { … }` rules.
    static func removeAtRules(_ css: String, named name: String) -> String {
        var out = ""
        var rest = Substring(css)
        while let at = rest.range(of: "@" + name, options: .caseInsensitive) {
            out += rest[..<at.lowerBound]
            var i = at.upperBound
            var depth = 0
            var ended = false
            while i < rest.endIndex {
                let c = rest[i]
                if c == "{" { depth += 1 }
                if c == "}" {
                    depth -= 1
                    if depth <= 0 { i = rest.index(after: i); ended = true; break }
                }
                if c == ";" && depth == 0 { i = rest.index(after: i); ended = true; break }
                i = rest.index(after: i)
            }
            rest = ended ? rest[i...] : rest[rest.endIndex...]
        }
        return out + rest
    }

    /// Every `url(…)` through `linda-image:`, or `none` when it isn't an image address.
    static func rewriteURLs(_ css: String) -> String {
        guard css.range(of: "url(", options: .caseInsensitive) != nil else { return css }
        var out = ""
        var rest = Substring(css)
        while let open = rest.range(of: "url(", options: .caseInsensitive) {
            out += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].firstIndex(of: ")") else {
                rest = rest[rest.endIndex...]
                break
            }
            let raw = rest[open.upperBound..<close].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if let safe = HTMLDeckImageURL.rewrite(raw) {
                out += "url(\"\(safe.replacingOccurrences(of: "\"", with: "%22"))\")"
            } else {
                out += "none"
            }
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }
}

// MARK: - Sanitizer

/// One text the person can edit on a rendered slide: an element that holds text directly, with the text nodes the
/// browser makes inside it (in order), each as the source ranges of the text it came from.
nonisolated struct HTMLEditUnit: Equatable, Sendable {
    /// The id the rendered element carries as `data-lid`.
    var id: String
    /// Between the element's start and end tags in the source; nil when its end tag hasn't arrived.
    var inner: Range<Int>?
    /// Each text node of the element (descendants included), as the source ranges of the text tokens it joins.
    var textNodes: [[Range<Int>]]
    /// Each text node's text as the browser has it (entities decoded).
    var texts: [String]
}

/// A slide's HTML made safe, with the editable texts it marks.
nonisolated struct HTMLSanitized: Equatable, Sendable {
    var html: String
    var units: [HTMLEditUnit]
    /// `<style>` blocks found among the slide's markup, sanitized.
    var css: String
}

nonisolated enum HTMLSanitizer {
    /// Dropped with everything in them.
    static let droppedWithContent: Set<String> = [
        "script", "style", "iframe", "frame", "frameset", "object", "embed", "applet", "noscript", "template",
        "base", "meta", "link", "title", "head", "foreignobject", "math", "video", "audio", "source", "track",
        "canvas", "textarea", "select", "option", "button", "input", "dialog", "portal", "xmp", "noembed", "noframes",
        "param", "animate", "set", "animatemotion", "animatetransform", "discard", "use-element", "script-src",
    ]

    /// Dropped, keeping their content.
    static let unwrapped: Set<String> = ["html", "body", "form", "fieldset", "legend", "label", "details", "summary",
                                         "font", "center", "marquee", "blink", "slot", "datalist", "output", "optgroup"]

    static let voidElements: Set<String> = ["area", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param",
                                            "source", "track", "wbr"]

    /// HTML elements that hold flowing text without being blocks of their own.
    static let inlineElements: Set<String> = ["a", "abbr", "b", "bdi", "bdo", "br", "cite", "code", "data", "del", "dfn",
                                              "em", "i", "ins", "kbd", "mark", "q", "s", "samp", "small", "span",
                                              "strong", "sub", "sup", "time", "u", "var", "wbr"]

    /// Elements whose start closes an open `<p>`, as the HTML parser does.
    static let closesParagraph: Set<String> = ["address", "article", "aside", "blockquote", "details", "div", "dl",
                                               "fieldset", "figcaption", "figure", "footer", "form", "h1", "h2", "h3",
                                               "h4", "h5", "h6", "header", "hgroup", "hr", "main", "menu", "nav", "ol",
                                               "p", "pre", "section", "table", "ul"]

    /// Attributes whose value is a link or a document, kept only when they're safe (or dropped).
    static let urlAttributes: Set<String> = ["href", "xlink:href", "src", "action", "formaction", "poster", "background",
                                             "ping", "lowsrc", "dynsrc", "srcdoc", "srcset", "codebase", "data", "cite",
                                             "longdesc", "manifest", "icon", "usemap"]

    /// Attributes Linda sets itself, so the model's are dropped.
    static let reserved: Set<String> = ["data-lid", "contenteditable", "autofocus", "data-slide", "data-raster",
                                        "data-linda", "is", "nonce"]

    /// The HTML of `bytes[range]` made safe, with ids on the texts that can be edited (`idPrefix` then a number).
    /// `editable` false marks none. A tag cut off at the end is left out.
    static func sanitize(_ bytes: [UInt8], range: Range<Int>, idPrefix: String, editable: Bool = true) -> HTMLSanitized {
        let tokens = HTMLTokenizer.tokenize(Array(bytes[range])).map { token -> HTMLToken in
            var shifted = token
            shifted.range = (token.range.lowerBound + range.lowerBound)..<(token.range.upperBound + range.lowerBound)
            if case .start(let name, let attributes, let selfClosing) = token.kind {
                shifted.kind = .start(name, attributes.map {
                    HTMLAttribute(name: $0.name, value: $0.value,
                                  range: ($0.range.lowerBound + range.lowerBound)..<($0.range.upperBound + range.lowerBound))
                }, selfClosing: selfClosing)
            }
            return shifted
        }
        return sanitize(tokens: tokens, bytes: bytes, idPrefix: idPrefix, editable: editable)
    }

    // A small tree first, so each element knows whether it holds text before its start tag is written.
    private final class Node {
        enum Kind { case element, text, comment }
        var kind: Kind
        var name = ""
        var attributes: [HTMLAttribute] = []
        var children: [Node] = []
        weak var parent: Node?
        /// The source ranges a text node joins.
        var ranges: [Range<Int>] = []
        var text = ""
        var commentText = ""
        /// Between the start and end tags.
        var innerStart = 0
        var innerEnd: Int?
        /// Inside an element that's dropped with its content: its text isn't drawn.
        var dropped = false
        var unwrapped = false
        var notes = false
        init(_ kind: Kind) { self.kind = kind }
    }

    static func sanitize(tokens: [HTMLToken], bytes: [UInt8], idPrefix: String, editable: Bool) -> HTMLSanitized {
        let root = Node(.element)
        root.name = "#root"
        var stack: [Node] = [root]
        var css: [String] = []
        /// How deep inside dropped elements the tree is (their content is skipped).
        var dropDepth: [String] = []

        func text(_ slice: Range<Int>) -> String { String(decoding: bytes[slice], as: UTF8.self) }

        for token in tokens {
            if let open = dropDepth.last {
                // Skipping a dropped element: only its end tag (or a raw text's end) matters.
                if case .end(let name) = token.kind, name == open { dropDepth.removeLast() }
                if case .start(let name, _, let selfClosing) = token.kind, name == open, !selfClosing,
                   !voidElements.contains(name), !HTMLTokenizer.rawTextElements.contains(name) {
                    dropDepth.append(name)
                }
                continue
            }
            switch token.kind {
            case .text:
                let parent = stack[stack.count - 1]
                if let last = parent.children.last, last.kind == .text {
                    last.ranges.append(token.range)
                    last.text += HTMLEntities.decode(text(token.range))
                } else {
                    let node = Node(.text)
                    node.ranges = [token.range]
                    node.text = HTMLEntities.decode(text(token.range))
                    node.parent = parent
                    parent.children.append(node)
                }
            case .rawText(let name):
                if name == "style" { css.append(HTMLDeckCSS.sanitize(text(token.range))) }
            case .comment, .declaration, .incomplete:
                continue
            case .end(let name):
                // Close up to the matching element, if one is open; a stray end tag is ignored.
                guard let index = stack.lastIndex(where: { $0.name == name }), index > 0 else {
                    if name == "p" || name == "br" {
                        // `</p>` with no `<p>` open makes an empty paragraph; `</br>` a line break. Rare; ignored.
                    }
                    continue
                }
                stack[index].innerEnd = token.range.lowerBound
                stack.removeSubrange(index...)
            case .start(let name, let attributes, let selfClosing):
                if name == "style" {
                    continue
                }
                if droppedWithContent.contains(name) {
                    if !selfClosing && !voidElements.contains(name) && !HTMLTokenizer.rawTextElements.contains(name) {
                        dropDepth.append(name)
                    }
                    continue
                }
                if closesParagraph.contains(name), let p = stack.lastIndex(where: { $0.name == "p" }), p > 0,
                   !stack[(p + 1)...].contains(where: { ["table", "button"].contains($0.name) }) {
                    stack[p].innerEnd = token.range.lowerBound
                    stack.removeSubrange(p...)
                }
                if name == "li", let li = stack.lastIndex(where: { $0.name == "li" }), li > 0,
                   !stack[(li + 1)...].contains(where: { ["ul", "ol"].contains($0.name) }) {
                    stack[li].innerEnd = token.range.lowerBound
                    stack.removeSubrange(li...)
                }
                let node = Node(.element)
                node.name = name
                node.attributes = attributes
                node.innerStart = token.range.upperBound
                node.unwrapped = unwrapped.contains(name)
                let parent = stack[stack.count - 1]
                node.parent = parent
                node.notes = parent.notes || (name == "aside" && classes(attributes).contains("notes"))
                parent.children.append(node)
                if !selfClosing && !voidElements.contains(name) {
                    stack.append(node)
                } else {
                    node.innerEnd = token.range.upperBound
                }
            }
        }

        // Units: the outermost elements that hold text directly.
        var units: [HTMLEditUnit] = []
        var unitIds: [ObjectIdentifier: String] = [:]
        func holdsText(_ node: Node) -> Bool {
            node.children.contains { $0.kind == .text && !$0.text.allSatisfy(\.isWhitespace) }
        }
        func textNodes(_ node: Node, into nodes: inout [Node]) {
            for child in node.children {
                if child.kind == .text { nodes.append(child) } else if child.kind == .element { textNodes(child, into: &nodes) }
            }
        }
        func mark(_ node: Node) {
            for child in node.children where child.kind == .element {
                guard !child.notes, !["svg", "pre", "img"].contains(child.name) else {
                    if child.name == "pre", editable, holdsText(child) || child.children.contains(where: { $0.kind == .element }) {
                        addUnit(child)
                    }
                    continue
                }
                if editable && holdsText(child) && !child.unwrapped {
                    addUnit(child)
                } else {
                    mark(child)
                }
            }
        }
        func addUnit(_ node: Node) {
            var nodes: [Node] = []
            textNodes(node, into: &nodes)
            guard !nodes.isEmpty else { return }
            let id = "\(idPrefix)\(units.count)"
            unitIds[ObjectIdentifier(node)] = id
            units.append(HTMLEditUnit(id: id, inner: node.innerEnd.map { node.innerStart..<$0 },
                                      textNodes: nodes.map(\.ranges), texts: nodes.map(\.text)))
        }
        mark(root)

        // Writing it out.
        var out = ""
        func write(_ node: Node) {
            switch node.kind {
            case .text:
                out += HTMLEntities.escapeText(node.text)
            case .comment:
                break
            case .element:
                if node.name == "#root" || node.unwrapped {
                    node.children.forEach(write)
                    return
                }
                guard let tag = startTag(node.name, node.attributes, id: unitIds[ObjectIdentifier(node)]) else { return }
                out += tag
                if voidElements.contains(node.name) { return }
                // The parser drops a newline right after `<pre>`: one of Linda's own, so the model's stays.
                if node.name == "pre" || node.name == "listing" { out += "\n" }
                node.children.forEach(write)
                out += "</\(node.name)>"
            }
        }
        write(root)
        return HTMLSanitized(html: out, units: units, css: css.joined(separator: "\n"))
    }

    static func classes(_ attributes: [HTMLAttribute]) -> [String] {
        (attributes.first { $0.name == "class" }?.value ?? "").split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
    }

    /// A start tag with only safe attributes; nil drops the element (an image without a safe address).
    static func startTag(_ name: String, _ attributes: [HTMLAttribute], id: String?) -> String? {
        guard name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" }) else { return nil }
        var parts: [String] = []
        for attribute in attributes {
            guard let value = safeAttribute(attribute, element: name) else { continue }
            parts.append(value.isEmpty && booleanAttribute(attribute.name)
                         ? attribute.name : "\(attribute.name)=\"\(HTMLEntities.escapeAttribute(value))\"")
        }
        if name == "img" && !attributes.contains(where: { $0.name == "src" && safeAttribute($0, element: name) != nil }) {
            return nil
        }
        if name == "a" { parts.append("draggable=\"false\"") }
        if let id { parts.append("data-lid=\"\(id)\"") }
        return parts.isEmpty ? "<\(name)>" : "<\(name) \(parts.joined(separator: " "))>"
    }

    private static func booleanAttribute(_ name: String) -> Bool {
        ["reversed", "hidden", "open"].contains(name)
    }

    /// The value an attribute keeps, or nil to drop it.
    static func safeAttribute(_ attribute: HTMLAttribute, element: String) -> String? {
        let name = attribute.name
        guard !name.isEmpty, name.first?.isLetter == true,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ":" || $0 == "." }),
              !name.hasPrefix("on"), !reserved.contains(name) else { return nil }
        if name == "style" { return HTMLDeckCSS.sanitizeDeclarations(attribute.value) }
        if urlAttributes.contains(name) {
            switch (element, name) {
            case ("img", "src"), ("image", "href"), ("image", "xlink:href"), ("feimage", "href"):
                return HTMLDeckImageURL.rewrite(attribute.value)
            case ("a", "href"):
                let lower = attribute.value.trimmingCharacters(in: .whitespaces).lowercased()
                return lower.hasPrefix("https://") || lower.hasPrefix("http://") || lower.hasPrefix("mailto:") ? attribute.value : nil
            case (_, "href"), (_, "xlink:href"):
                // An SVG reference inside the slide (`<use href="#icon">`, a gradient's `href`).
                return attribute.value.trimmingCharacters(in: .whitespaces).hasPrefix("#") ? attribute.value : nil
            default:
                return nil
            }
        }
        // `url(#gradient)` in SVG presentation attributes stays; any other url() goes through the image scheme.
        if attribute.value.range(of: "url(", options: .caseInsensitive) != nil,
           !attribute.value.replacingOccurrences(of: " ", with: "").lowercased().hasPrefix("url(#") {
            return HTMLDeckCSS.rewriteURLs(attribute.value)
        }
        if attribute.value.lowercased().contains("javascript:") { return nil }
        return attribute.value
    }
}
