import Foundation

/// A reply as the app shows it: Open WebUI's output items, with thinking and tool calls that came
/// inline in the text (`<details type="reasoning">`, `<think>`) lifted out into items of their own,
/// and nothing left marked as running once the reply is over.
extension ChatMessage {
    var displayOutput: [JSONValue] {
        var items: [JSONValue]
        if output.isEmpty {
            items = content.isEmpty ? [] : ReplyContent.items(fromText: content, finished: done, allowThink: true)
        } else {
            items = output.flatMap { item -> [JSONValue] in
                guard item["type"]?.string == "message", let parts = item["content"]?.array else { return [item] }
                let text = parts.compactMap { $0["text"]?.string }.joined()
                // Output items carry thinking as items of their own: only lift typed blocks the server wrote.
                guard ReplyContent.hasTypedDetails(text) else { return [item] }
                return ReplyContent.items(fromText: text, finished: done || item["status"]?.string == "completed", allowThink: false)
            }
        }
        // A document from when Linda had them reads as part of the reply.
        items = items.map { item in
            guard item["type"]?.string == "message", let parts = item["content"]?.array,
                  parts.contains(where: { ($0["text"]?.string ?? "").contains("<document") }), var copy = item.object else { return item }
            copy["content"] = .array(parts.map { part in
                guard let text = part["text"]?.string, var object = part.object else { return part }
                object["text"] = .string(OldDocumentTags.plain(text))
                return .object(object)
            })
            return .object(copy)
        }
        return done ? ReplyContent.settled(items) : items
    }

    /// Roughly how much of the reply has arrived, to tell a fuller copy from a staler one.
    var contentSize: Int {
        content.utf8.count + ((try? JSONEncoder().encode(output))?.count ?? 0)
    }
}

enum ReplyContent {
    /// Statuses of a step that is still going.
    static let runningStatuses: Set<String> = ["in_progress", "queued"]
    /// Statuses of a tool call that waits for the person's approval.
    static let approvalStatuses: Set<String> = ["pending", "requires_approval"]

    /// Server-written blocks lifted out of the text; any other `<details>` stays as the model wrote it.
    static let liftedDetailsTypes: Set<String> = ["reasoning", "tool_calls", "code_interpreter", "status"]

    /// Whether text from a reply without output items has thinking or tool calls written inline:
    /// a typed `<details>` block, or a raw `<think>` that opens the reply.
    static func hasInlineSteps(_ text: String) -> Bool {
        if hasTypedDetails(text) { return true }
        let start = text.drop { $0.isWhitespace }
        return start.hasPrefix("<think>") || start.hasPrefix("<thinking>")
    }

    static func hasTypedDetails(_ text: String) -> Bool {
        text.contains("<details type=\"")
    }

    /// Items with nothing left running: a running step ends as `incomplete`.
    static func settled(_ items: [JSONValue], includingApprovals: Bool = false) -> [JSONValue] {
        items.map { item in
            guard case .object(var fields) = item, let status = fields["status"]?.string,
                  runningStatuses.contains(status) || (includingApprovals && approvalStatuses.contains(status))
            else { return item }
            fields["status"] = "incomplete"
            return .object(fields)
        }
    }

    /// Splits text into message, reasoning and tool-call items. Tags inside code (fenced or inline)
    /// are left alone; a raw `<think>` counts only when `allowThink` and nothing but whitespace or
    /// lifted blocks comes before it.
    static func items(fromText text: String, finished: Bool, allowThink: Bool = false) -> [JSONValue] {
        var items: [JSONValue] = []
        var pending = ""
        var sawText = false
        let code = codeRanges(in: text)
        func flushText() {
            let trimmed = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                sawText = true
                items.append(["type": "message", "content": [["type": "output_text", "text": .string(trimmed)]]])
            }
            pending = ""
        }
        func reasoning(_ body: String, running: Bool) {
            let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty || running else { return }
            items.append(["type": "reasoning", "status": .string(running ? "in_progress" : "completed"),
                          "content": [["type": "reasoning_text", "text": .string(text)]]])
        }

        var rest = Substring(text)
        while !rest.isEmpty {
            let thinkAllowed = allowThink && !sawText && pending.allSatisfy(\.isWhitespace)
            guard let open = nextTag(in: rest, code: code, allowThink: thinkAllowed) else { pending += rest; break }
            pending += rest[..<open.range.lowerBound]
            let afterOpen = rest[open.range.upperBound...]
            let close = afterOpen.range(of: open.closing)
            let body = close.map { afterOpen[..<$0.lowerBound] } ?? afterOpen
            rest = close.map { afterOpen[$0.upperBound...] } ?? ""
            let unclosed = close == nil

            switch open.kind {
            case .think:
                flushText()
                reasoning(String(body), running: unclosed && !finished)
            case .details(let attributes):
                switch attributes["type"] {
                case "reasoning":
                    flushText()
                    let running = (unclosed || attributes["done"] == "false") && !finished
                    reasoning(quoteStripped(summaryStripped(String(body))), running: running)
                case "tool_calls":
                    flushText()
                    // Stable across renders: the call's place in the reply.
                    let id = attributes["id"] ?? "inline-\(items.count)"
                    let running = attributes["done"] != "true" && !finished
                    items.append(["type": "function_call", "call_id": .string(id),
                                  "name": .string(attributes["name"] ?? "tool"),
                                  "arguments": .string(attributes["arguments"] ?? ""),
                                  "status": .string(running ? "in_progress" : "completed")])
                    // Rich UI and files the tool returned ride along as JSON attributes.
                    func json(_ key: String) -> [JSONValue]? {
                        guard let text = attributes[key], !text.isEmpty,
                              let value = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) else { return nil }
                        return value.array ?? value.string.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }?.array
                    }
                    let embeds = json("embeds") ?? [], files = json("files") ?? []
                    let result = attributes["result"] ?? ""
                    if !result.isEmpty || !embeds.isEmpty || !files.isEmpty {
                        var output: [String: JSONValue] = ["type": "function_call_output", "call_id": .string(id), "output": .string(result)]
                        if !embeds.isEmpty { output["embeds"] = .array(embeds) }
                        if !files.isEmpty { output["files"] = .array(files) }
                        items.append(.object(output))
                    }
                default:
                    // code_interpreter and status: shown by the server elsewhere; the raw block has
                    // nothing for the reader. (Untyped blocks are never lifted; see `nextTag`.)
                    break
                }
            }
        }
        flushText()
        return items
    }

    private enum TagKind { case think, details([String: String]) }
    private struct Tag { var range: Range<Substring.Index>; var kind: TagKind; var closing: String }

    private static func nextTag(in text: Substring, code: [Range<String.Index>], allowThink: Bool) -> Tag? {
        func outsideCode(_ index: String.Index) -> Bool { !code.contains { $0.contains(index) } }
        func find(_ needle: String, from start: Substring.Index) -> Range<Substring.Index>? {
            var from = start
            while let range = text[from...].range(of: needle) {
                if outsideCode(range.lowerBound) { return range }
                from = range.upperBound
            }
            return nil
        }
        var best: Tag?
        if allowThink {
            for name in ["think", "thinking"] {
                if let range = find("<\(name)>", from: text.startIndex),
                   text[..<range.lowerBound].allSatisfy(\.isWhitespace),
                   best.map({ range.lowerBound < $0.range.lowerBound }) ?? true {
                    best = Tag(range: range, kind: .think, closing: "</\(name)>")
                }
            }
        }
        var from = text.startIndex
        while let start = find("<details", from: from), best.map({ start.lowerBound < $0.range.lowerBound }) ?? true {
            guard let end = text[start.upperBound...].firstIndex(of: ">") else { break }
            let attributes = parseAttributes(String(text[start.upperBound..<end]))
            if let type = attributes["type"], liftedDetailsTypes.contains(type) {
                best = Tag(range: start.lowerBound..<text.index(after: end), kind: .details(attributes), closing: "</details>")
                break
            }
            from = start.upperBound
        }
        return best
    }

    /// Ranges of fenced code blocks and inline code spans, where tags are text, not markup.
    static func codeRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var fence: (mark: Character, length: Int, start: String.Index)?
        var i = text.startIndex
        while i < text.endIndex {
            let lineEnd = text[i...].firstIndex(where: \.isNewline) ?? text.endIndex
            let line = text[i..<lineEnd]
            let stripped = line.drop { $0 == " " }
            if let open = fence {
                if stripped.prefix { $0 == open.mark }.count >= open.length {
                    ranges.append(open.start..<lineEnd)
                    fence = nil
                }
            } else if let mark = stripped.first, mark == "`" || mark == "~",
                      case let run = stripped.prefix(while: { $0 == mark }).count, run >= 3 {
                fence = (mark, run, i)
            } else {
                // Inline code: a run of backticks closed by a run of the same length on the line.
                var j = line.startIndex
                while j < line.endIndex {
                    guard line[j] == "`" else { j = line.index(after: j); continue }
                    let runEnd = line[j...].firstIndex { $0 != "`" } ?? line.endIndex
                    let length = line.distance(from: j, to: runEnd)
                    var k = runEnd
                    var closed: String.Index?
                    while let tick = line[k...].firstIndex(of: "`") {
                        let end = line[tick...].firstIndex { $0 != "`" } ?? line.endIndex
                        if line.distance(from: tick, to: end) == length { closed = end; break }
                        k = end
                    }
                    if let closed {
                        ranges.append(j..<closed)
                        j = closed
                    } else {
                        j = runEnd
                    }
                }
            }
            i = lineEnd < text.endIndex ? text.index(after: lineEnd) : text.endIndex
        }
        if let open = fence { ranges.append(open.start..<text.endIndex) }
        return ranges
    }

    private static func parseAttributes(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for match in text.matches(of: /([A-Za-z_:-]+)="([^"]*)"/) {
            result[String(match.1)] = unescape(String(match.2))
        }
        return result
    }

    static func unescape(_ text: String) -> String {
        text.replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#x27;", with: "'")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func summaryStripped(_ text: String) -> String {
        text.replacing(/<summary>[\s\S]*?<\/summary>/, with: "")
    }

    /// Open WebUI writes the thinking inside a details block as a Markdown quote.
    private static func quoteStripped(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            if line.hasPrefix("> ") { return String(line.dropFirst(2)) }
            if line == ">" { return "" }
            return String(line)
        }.joined(separator: "\n")
    }
}

/// Merges a freshly loaded chat history with the copy on screen, so a reload never loses what the
/// person has just seen: a stopped reply keeps its partial text even when the server saved less,
/// and a turn the server hasn't recorded yet stays in place with its version links.
enum ChatHistoryMerge {
    static func merge(server: [String: ChatMessage], local: [String: ChatMessage],
                      stopped: Set<String>, finished: Set<String>, unsynced: Set<String>) -> [String: ChatMessage] {
        var result = server
        var kept: [String] = []

        // Replies the person stopped, or that ended here: the fuller of the two copies, never left running.
        for id in stopped.union(finished) {
            guard let mine = local[id] else { continue }
            if var theirs = result[id] {
                // A stopped reply keeps the fuller copy; a finished one only replaces a save that hasn't
                // caught up (an outlet filter may have rewritten the finished reply on the server).
                if !theirs.done || (stopped.contains(id) && mine.contentSize > theirs.contentSize) {
                    let children = theirs.childrenIds
                    theirs = mine
                    theirs.childrenIds = children + mine.childrenIds.filter { !children.contains($0) }
                }
                if stopped.contains(id) { theirs.markStopped() } else { theirs.done = theirs.done || mine.done }
                result[id] = theirs
            } else if unsynced.contains(id) {
                var copy = mine
                if stopped.contains(id) { copy.markStopped() }
                result[id] = copy
                kept.append(id)
            }
        }
        // Turns sent from here that the server doesn't have yet.
        for id in unsynced where result[id] == nil {
            guard let mine = local[id] else { continue }
            result[id] = mine
            kept.append(id)
        }
        // Each kept message stays among its parent's versions.
        for id in kept {
            guard let parent = result[id]?.parentId, result[parent] != nil,
                  result[parent]?.childrenIds.contains(id) == false else { continue }
            result[parent]?.childrenIds.append(id)
        }
        return result
    }

    /// Replies saved as unfinished that are not running: they ended without a final save (stopped,
    /// or the server went away). Replies waiting on a tool approval are left alone.
    static func abandoned(in messages: [String: ChatMessage], except running: Set<String>) -> [String] {
        messages.values.filter { message in
            message.role == "assistant" && !message.done && !running.contains(message.id)
                && !message.output.contains { ReplyContent.approvalStatuses.contains($0["status"]?.string ?? "") }
        }.map(\.id)
    }
}
