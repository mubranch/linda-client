import Foundation

/// A reply as the app shows it: Open WebUI's output items, with thinking and tool calls that came
/// inline in the text (`<details type="reasoning">`, `<think>`) lifted out into items of their own,
/// and nothing left marked as running once the reply is over.
extension ChatMessage {
    var displayOutput: [JSONValue] {
        var items: [JSONValue]
        if output.isEmpty {
            items = content.isEmpty ? [] : ReplyContent.items(fromText: content, finished: done)
        } else {
            items = output.flatMap { item -> [JSONValue] in
                guard item["type"]?.string == "message", let parts = item["content"]?.array else { return [item] }
                let text = parts.compactMap { $0["text"]?.string }.joined()
                guard ReplyContent.hasInlineSteps(text) else { return [item] }
                return ReplyContent.items(fromText: text, finished: done || item["status"]?.string == "completed")
            }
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

    static func hasInlineSteps(_ text: String) -> Bool {
        text.contains("<details") || text.contains("<think")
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

    /// Splits text into message, reasoning and tool-call items.
    static func items(fromText text: String, finished: Bool) -> [JSONValue] {
        var items: [JSONValue] = []
        var pending = ""
        func flushText() {
            let trimmed = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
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
            guard let open = nextTag(in: rest) else { pending += rest; break }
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
                    let id = attributes["id"] ?? UUID().uuidString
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
                case "code_interpreter", "status":
                    // Shown by the server elsewhere; the raw block has nothing for the reader.
                    break
                default:
                    // Any other disclosure keeps its text, without the markup.
                    pending += quoteStripped(summaryStripped(String(body)))
                }
            }
        }
        flushText()
        return items
    }

    private enum TagKind { case think, details([String: String]) }
    private struct Tag { var range: Range<Substring.Index>; var kind: TagKind; var closing: String }

    private static func nextTag(in text: Substring) -> Tag? {
        var best: Tag?
        for name in ["think", "thinking"] {
            if let range = text.range(of: "<\(name)>"), best.map({ range.lowerBound < $0.range.lowerBound }) ?? true {
                best = Tag(range: range, kind: .think, closing: "</\(name)>")
            }
        }
        if let start = text.range(of: "<details"), best.map({ start.lowerBound < $0.range.lowerBound }) ?? true,
           let end = text[start.upperBound...].firstIndex(of: ">") {
            let attributes = parseAttributes(String(text[start.upperBound..<end]))
            best = Tag(range: start.lowerBound..<text.index(after: end), kind: .details(attributes), closing: "</details>")
        }
        return best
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
