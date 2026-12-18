import Foundation

/// Documents the model writes straight into its reply, between `<document id="…" kind="…" title="…">` and
/// `</document>` on lines of their own. Written as reply text they stream in token by token (tool call
/// arguments often arrive only once the call is complete), so this is how new documents and full rewrites
/// are made; targeted edits go through the documents tool. Each block becomes an item of its own in the
/// reply (shown as a card, opened in the panel) and leaves the text around it as it was.
enum DocumentTags {
    /// One block found in a reply's text.
    struct Block: Equatable {
        var attributes: [String: String]
        var content: String
        /// Its closing tag has arrived.
        var closed: Bool
        /// The opening tag is complete (its `>` has arrived).
        var opened: Bool
    }

    enum Piece: Equatable {
        case text(String)
        case document(Block)
    }

    /// Whether text has a document block (or the start of one) on a line of its own.
    static func has(_ text: String) -> Bool {
        guard text.contains("<document") else { return false }
        return pieces(text).contains { if case .document = $0 { true } else { false } }
    }

    /// The text split into its plain parts and document blocks, in order. Tags inside code fences are text.
    static func pieces(_ text: String) -> [Piece] {
        guard text.contains("<document") else { return [.text(text)] }
        var pieces: [Piece] = []
        var plain: [Substring] = []
        var fence: Substring?
        var block: Block?
        var body: [Substring] = []

        func flushPlain() {
            if !plain.isEmpty { pieces.append(.text(plain.joined(separator: "\n"))) }
            plain = []
        }

        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for line in lines {
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            if var open = block {
                if let end = trimmed.range(of: "</document>"), trimmed[..<end.lowerBound].allSatisfy(\.isWhitespace) {
                    open.content = body.joined(separator: "\n")
                    open.closed = true
                    pieces.append(.document(open))
                    block = nil
                    body = []
                    let after = trimmed[end.upperBound...]
                    if !after.trimmingCharacters(in: .whitespaces).isEmpty { plain.append(after) }
                } else {
                    body.append(line)
                }
                continue
            }
            // Fences outside documents: tags in code stay text.
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let marker = trimmed.prefix(3)
                if let open = fence { if marker == open.prefix(3) { fence = nil } } else { fence = trimmed.prefix(3) }
                plain.append(line)
                continue
            }
            if fence == nil, trimmed.hasPrefix("<document"), trimmed.count == 9 || [" ", ">", "\t"].contains(trimmed.dropFirst(9).first.map(String.init) ?? " ") {
                let tagEnd = Self.tagEnd(in: trimmed)
                // `<document … />` names a document (as the model is shown them) rather than writing one.
                if let tagEnd, trimmed[..<tagEnd].hasSuffix("/") { plain.append(line); continue }
                flushPlain()
                let tag = tagEnd.map { trimmed[..<$0] } ?? trimmed
                var opened = Block(attributes: attributes(String(tag)), content: "", closed: false, opened: tagEnd != nil)
                // Content may start on the same line after `>`; a one-line block closes there too.
                if let tagEnd {
                    var rest = trimmed[trimmed.index(after: tagEnd)...]
                    if let close = rest.range(of: "</document>") {
                        opened.content = String(rest[..<close.lowerBound])
                        opened.closed = true
                        pieces.append(.document(opened))
                        rest = rest[close.upperBound...]
                        if !rest.trimmingCharacters(in: .whitespaces).isEmpty { plain.append(rest) }
                        continue
                    }
                    if !rest.trimmingCharacters(in: .whitespaces).isEmpty { body.append(rest) }
                }
                block = opened
                continue
            }
            plain.append(line)
        }
        if var open = block {
            open.content = body.joined(separator: "\n")
            pieces.append(.document(open))
        }
        flushPlain()
        return pieces
    }

    /// The `>` that ends an opening tag: the first one outside a quoted attribute value.
    static func tagEnd(in line: Substring) -> Substring.Index? {
        var quote: Character?
        var index = line.startIndex
        while index < line.endIndex {
            let c = line[index]
            if let open = quote { if c == open { quote = nil } }
            else if c == "\"" || c == "'" { quote = c }
            else if c == ">" { return index }
            index = line.index(after: index)
        }
        return nil
    }

    static func attributes(_ tag: String) -> [String: String] {
        var result: [String: String] = [:]
        let pattern = #"([A-Za-z_][\w-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return result }
        let ns = tag as NSString
        for match in regex.matches(in: tag, range: NSRange(location: 0, length: ns.length)) {
            let key = ns.substring(with: match.range(at: 1)).lowercased()
            let valueRange = match.range(at: 2).location != NSNotFound ? match.range(at: 2) : match.range(at: 3)
            result[key] = unescape(ns.substring(with: valueRange))
        }
        return result
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    /// A reply's items with each message item that holds document blocks split into its text and one item
    /// per block: a `function_call` to `create_document` carrying the block in `document`, so the rest of
    /// the app treats it as the tool's own call (its card, the panel, versions).
    static func expand(_ items: [JSONValue], messageId: String, done: Bool) -> [JSONValue] {
        guard items.contains(where: { item in
            item["type"]?.string == "message" && (item["content"]?.array ?? []).contains { ($0["text"]?.string ?? "").contains("<document") }
        }) else { return items }
        var result: [JSONValue] = []
        var blockIndex = 0
        for item in items {
            guard item["type"]?.string == "message", let parts = item["content"]?.array else { result.append(item); continue }
            let text = parts.compactMap { $0["text"]?.string }.joined()
            let found = pieces(text)
            guard found.contains(where: { if case .document = $0 { true } else { false } }) else { result.append(item); continue }
            let running = !done && item["status"]?.string != "completed"
            for piece in found {
                switch piece {
                case .text(let plain):
                    guard !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                    var copy = item.object ?? [:]
                    copy["content"] = [["type": "output_text", "text": .string(plain.trimmingCharacters(in: .newlines))]]
                    result.append(.object(copy))
                case .document(let block):
                    var fields: [String: JSONValue] = ["content": .string(block.content)]
                    for (key, value) in block.attributes { fields[key] = .string(value) }
                    fields["_complete"] = .bool(block.closed || !running)
                    fields["_idComplete"] = .bool(block.opened || !running)
                    result.append(["type": "function_call", "name": "create_document",
                                   "call_id": .string("\(messageId)-document-\(blockIndex)"),
                                   "status": .string(block.closed || !running ? "completed" : "in_progress"),
                                   "document": .object(fields)])
                    blockIndex += 1
                }
            }
        }
        return result
    }
}

extension DocumentTool {
    /// A call's fields as far as they've come: a tag block's attributes and content, or the tool call's
    /// (possibly still streaming) JSON arguments.
    static func fields(of item: JSONValue) -> [String: PartialJSON.Field] {
        if let document = item["document"]?.object {
            let complete = document["_complete"]?.bool ?? true
            let idComplete = document["_idComplete"]?.bool ?? true
            var out: [String: PartialJSON.Field] = [:]
            for (key, value) in document where !key.hasPrefix("_") {
                guard let text = value.string else { continue }
                out[key] = PartialJSON.Field(value: text, complete: key == "content" ? complete : idComplete)
            }
            return out
        }
        if let text = item["arguments"]?.string { return PartialJSON.fields(text) }
        if let object = item["arguments"]?.object {
            return object.compactMapValues { $0.string.map { PartialJSON.Field(value: $0, complete: true) } }
        }
        return [:]
    }
}
