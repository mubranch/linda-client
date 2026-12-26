import Foundation

/// Linda once had documents: the model wrote one into its reply between `<document id="…" kind="…" title="…">`
/// and `</document>` on lines of their own. Chats still hold such replies, so their text reads as part of the
/// reply: the title in bold, then the document's Markdown as written (an older slide deck, which is HTML, as code).
enum OldDocumentTags {
    static func plain(_ text: String) -> String {
        guard text.contains("<document") else { return text }
        var out: [Substring] = []
        var fence: Substring?
        var closing: String?
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if let end = closing {
                if trimmed.hasPrefix("</document>") {
                    if !end.isEmpty { out.append(Substring(end)) }
                    closing = nil
                    let rest = trimmed.dropFirst("</document>".count)
                    if !rest.allSatisfy(\.isWhitespace) { out.append(rest) }
                } else {
                    out.append(line)
                }
                continue
            }
            // Tags in code stay as written.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                if let open = fence { if trimmed.hasPrefix(open) { fence = nil } } else { fence = trimmed.prefix(3) }
                out.append(line)
                continue
            }
            guard fence == nil, trimmed.hasPrefix("<document"), let first = trimmed.dropFirst(9).first, " >\t".contains(first),
                  let tagEnd = trimmed.firstIndex(of: ">"), !trimmed[..<tagEnd].hasSuffix("/") else {
                out.append(line)
                continue
            }
            let tag = String(trimmed[..<tagEnd])
            if let title = attribute("title", in: tag), !title.isEmpty { out.append(Substring("**\(title)**")); out.append("") }
            let deck = attribute("kind", in: tag) == "slides"
            if deck { out.append("````html") }
            closing = deck ? "````" : ""
            let rest = trimmed[trimmed.index(after: tagEnd)...]
            if let close = rest.range(of: "</document>") {
                out.append(rest[..<close.lowerBound])
                if deck { out.append("````") }
                closing = nil
            } else if !rest.allSatisfy(\.isWhitespace) {
                out.append(rest)
            }
        }
        // A deck still being read to its end.
        if let end = closing, !end.isEmpty { out.append(Substring(end)) }
        return out.joined(separator: "\n")
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        guard let match = tag.range(of: "\\b\(name)\\s*=\\s*(\"[^\"]*\"|'[^']*')", options: .regularExpression) else { return nil }
        let value = tag[match].drop { $0 != "\"" && $0 != "'" }.dropFirst().dropLast()
        return value.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }
}
