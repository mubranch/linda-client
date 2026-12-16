import Foundation

/// One node of an Open WebUI chat history tree.
struct ChatMessage: Identifiable, Hashable {
    var id: String
    var parentId: String?
    var childrenIds: [String]
    var role: String
    var content: String
    /// Open WebUI 0.14 stores replies as output items (message, reasoning, code interpreter…).
    var output: [JSONValue]
    var model: String?
    var done: Bool
    var error: String?
    var sources: [JSONValue]
    var files: [JSONValue]
    var timestamp: Int?
    /// Status updates from tools and filters (for example token usage), newest last.
    var statusHistory: [JSONValue] = []
    /// Thumbs up (1) or down (-1) given in Open WebUI.
    var rating: Int?
    /// Open WebUI's message meta; `internal` marks messages the server added (sub-agent reports, timers).
    var meta: JSONValue?
    /// Token counts the model server reported for this reply (`usage`).
    var usage: JSONValue?
    /// Open WebUI 0.14's token counts for what it adds to the prompt: tool definitions, system prompt
    /// (including injected search results) and summary.
    var contextBreakdown: JSONValue?
    /// Rich UI from plugins (`embeds` events, Action results): HTML documents or web addresses.
    var embeds: [JSONValue] = []
    /// Suggested next questions (`chat:message:follow_ups`).
    var followUps: [String] = []

    /// Tokens Open WebUI added to this reply's prompt beyond the conversation itself.
    var addedContextTokens: Int {
        ["tools", "system", "summary"].reduce(0) { $0 + (contextBreakdown?[$1]?.int ?? 0) }
    }

    /// Characters this message puts in later prompts: its text plus its tool calls and their results.
    var promptCharacters: Int {
        output.reduce(content.count) { sum, item in
            switch item["type"]?.string {
            case "function_call": sum + (item["arguments"]?.string?.count ?? 0)
            case "function_call_output":
                sum + (item["output"]?.array?.reduce(0) { $0 + ($1["text"]?.string?.count ?? 0) } ?? item["output"]?.string?.count ?? 0)
            default: sum
            }
        }
    }

    /// Context used and the window, from a token-usage filter's status line ("📐 56.3k/262.1k (21%)").
    var contextFromStatus: (used: Int, window: Int)? {
        for status in statusHistory.reversed() {
            guard let text = status["description"]?.string,
                  let match = text.firstMatch(of: /📐\s*([\d.,]+)\s*([kKmM]?)\s*\/\s*([\d.,]+)\s*([kKmM]?)/) else { continue }
            func value(_ n: Substring, _ unit: Substring) -> Int? {
                guard let d = Double(n.replacingOccurrences(of: ",", with: "")) else { return nil }
                switch unit.lowercased() { case "k": return Int(d * 1_000); case "m": return Int(d * 1_000_000); default: return Int(d) }
            }
            if let used = value(match.1, match.2), let window = value(match.3, match.4), window > 0 { return (used, window) }
        }
        return nil
    }

    /// Tokens in the conversation as of this reply: what was sent plus what came back.
    var contextTokens: Int? {
        guard let usage, !usage.isNull else { return nil }
        if let total = usage["total_tokens"]?.int, total > 0 { return total }
        let prompt = usage["prompt_tokens"]?.int ?? usage["input_tokens"]?.int ?? usage["prompt_eval_count"]?.int ?? 0
        let output = usage["completion_tokens"]?.int ?? usage["output_tokens"]?.int ?? usage["eval_count"]?.int ?? 0
        return prompt + output > 0 ? prompt + output : nil
    }

    /// A message the server posted on the user's behalf, such as a finished sub-agent's report.
    var isInternal: Bool { meta?["internal"]?.bool == true }
    var isSubAgentReport: Bool { isInternal && meta?["type"]?.string == "subagent" || content.hasPrefix("[ASYNC SUBAGENT COMPLETE") }

    var isUser: Bool { role == "user" }

    init(id: String, parentId: String?, role: String, content: String, model: String? = nil,
         done: Bool = true, files: [JSONValue] = []) {
        self.id = id
        self.parentId = parentId
        self.childrenIds = []
        self.role = role
        self.content = content
        self.output = []
        self.model = model
        self.done = done
        self.error = nil
        self.sources = []
        self.files = files
        self.timestamp = Int(Date().timeIntervalSince1970)
    }

    init?(json: JSONValue) {
        guard let id = json["id"]?.string else { return nil }
        self.id = id
        parentId = json["parentId"]?.string
        childrenIds = json["childrenIds"]?.array?.compactMap(\.string) ?? []
        role = json["role"]?.string ?? "assistant"
        content = json["content"]?.string ?? ""
        output = json["output"]?.array ?? []
        model = json["model"]?.string
        done = json["done"]?.bool ?? true
        error = json["error"]?["content"]?.string ?? json["error"]?.string
        sources = json["sources"]?.array ?? []
        files = json["files"]?.array ?? []
        timestamp = json["timestamp"]?.int
        statusHistory = json["statusHistory"]?.array ?? []
        rating = json["annotation"]?["rating"]?.int
        meta = json["meta"]
        usage = json["usage"]
        contextBreakdown = json["contextBreakdown"]
        embeds = json["embeds"]?.array ?? []
        followUps = (json["followUps"]?.array ?? json["follow_ups"]?.array ?? []).compactMap(\.string)
    }

    /// Rich UI a tool returned (an HTMLResponse), with the call's name and arguments, in call order.
    var toolEmbeds: [(name: String, arguments: String?, embed: JSONValue)] {
        let items = displayOutput
        let calls = Dictionary(items.filter { $0["type"]?.string == "function_call" }
            .compactMap { item in item["call_id"]?.string.map { ($0, item) } }, uniquingKeysWith: { a, _ in a })
        return items.flatMap { item -> [(String, String?, JSONValue)] in
            guard item["type"]?.string == "function_call_output", let embeds = item["embeds"]?.array else { return [] }
            let call = item["call_id"]?.string.flatMap { calls[$0] }
            return embeds.map { (call?["name"]?.string ?? "", call?["arguments"]?.string, $0) }
        }
    }

    /// Files a reply carries for the reader: the message's own (`files` events) and those tool results attached.
    var replyFiles: [JSONValue] {
        files + displayOutput.flatMap { $0["type"]?.string == "function_call_output" ? ($0["files"]?.array ?? []) : [] }
    }

    /// A plugin's `message` event: adds text to the reply.
    mutating func appendContent(_ text: String) {
        content += text
        guard let index = output.lastIndex(where: { $0["type"]?.string == "message" }), var item = output[index].object else {
            if !output.isEmpty { output.append(["type": "message", "content": [["type": "output_text", "text": .string(text)]]]) }
            return
        }
        var parts = item["content"]?.array ?? []
        if let last = parts.indices.last, var part = parts[last].object {
            part["text"] = .string((part["text"]?.string ?? "") + text)
            parts[last] = .object(part)
        } else {
            parts.append(["type": "output_text", "text": .string(text)])
        }
        item["content"] = .array(parts)
        output[index] = .object(item)
    }

    /// A plugin's `replace` event: the reply's text becomes this.
    mutating func replaceContent(_ text: String) {
        content = text
        guard !output.isEmpty else { return }
        output.removeAll { $0["type"]?.string == "message" }
        output.append(["type": "message", "content": [["type": "output_text", "text": .string(text)]]])
    }

    /// The latest visible status line, as Open WebUI shows under a reply. Under a finished reply a
    /// status that was still in progress ("Writing answer…") is stale, so it is skipped.
    var statusLine: String? {
        statusHistory.last { status in
            guard status["hidden"]?.bool != true, let text = status["description"]?.string,
                  !text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
            return !done || !Self.isInProgress(status)
        }?["description"]?.string
    }

    static func isInProgress(_ status: JSONValue) -> Bool {
        if status["done"]?.bool == false { return true }
        let text = (status["description"]?.string ?? "").trimmingCharacters(in: .whitespaces)
        return text.hasSuffix("…") || text.hasSuffix("...")
    }

    /// The latest status that hasn't finished, for the live line while the reply works.
    var liveStatusLine: String? {
        guard let last = statusHistory.last(where: { $0["hidden"]?.bool != true && !($0["description"]?.string ?? "").isEmpty }),
              last["done"]?.bool != true else { return nil }
        return last["description"]?.string
    }

    /// The reply's plain text: its message items, without thinking or tool calls written inline.
    var text: String {
        if output.isEmpty && !ReplyContent.hasInlineSteps(content) { return content }
        let fromOutput = displayOutput.compactMap { item -> String? in
            guard item["type"]?.string == "message" else { return nil }
            let text = (item["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined()
            return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
        }.joined(separator: "\n")
        return fromOutput.isEmpty && output.isEmpty ? "" : fromOutput.isEmpty ? content : fromOutput
    }

    /// Unique source names for the citation chips.
    var sourceNames: [String] {
        var seen = Set<String>()
        return sources.compactMap { s in
            let name = s["source"]?["name"]?.string
                ?? s["metadata"]?[0]?["name"]?.string
                ?? s["metadata"]?[0]?["source"]?.string
            guard let name, seen.insert(name).inserted else { return nil }
            return name
        }
    }

    // MARK: Streaming updates (Responses-style events)

    mutating func apply(responseEvent e: JSONValue) {
        let type = e["type"]?.string ?? ""
        if let usage = e["response"]?["usage"], !usage.isNull { self.usage = usage }
        let index = e["output_index"]?.int ?? max(output.count - 1, 0)
        if type.hasSuffix("output_item.added") || type.hasSuffix("output_item.done"), let item = e["item"] {
            setItem(item, at: index)
        } else if type.hasSuffix(".delta"), let delta = e["delta"]?.string {
            if type.contains("code") {
                appendCode(delta, at: index)
            } else {
                appendText(delta, at: index, contentIndex: e["content_index"]?.int ?? 0,
                           reasoning: type.contains("reasoning"))
            }
        }
    }

    private mutating func setItem(_ item: JSONValue, at index: Int) {
        while output.count <= index { output.append(["type": "message", "content": []]) }
        output[index] = item
    }

    private mutating func appendText(_ delta: String, at index: Int, contentIndex: Int, reasoning: Bool) {
        while output.count <= index {
            output.append(reasoning ? ["type": "reasoning", "content": []] : ["type": "message", "content": []])
        }
        guard var item = output[index].object else { return }
        var parts = item["content"]?.array ?? []
        while parts.count <= contentIndex {
            parts.append(["type": reasoning ? "reasoning_text" : "output_text", "text": ""])
        }
        if var part = parts[contentIndex].object {
            part["text"] = .string((part["text"]?.string ?? "") + delta)
            parts[contentIndex] = .object(part)
        }
        item["content"] = .array(parts)
        output[index] = .object(item)
    }

    private mutating func appendCode(_ delta: String, at index: Int) {
        guard output.indices.contains(index), var item = output[index].object else { return }
        item["code"] = .string((item["code"]?.string ?? "") + delta)
        output[index] = .object(item)
    }
}

extension ChatMessage {
    /// Ends a reply the person stopped: done, with no step still shown as running or waiting for approval,
    /// and no status left saying it is still working.
    mutating func markStopped() {
        done = true
        output = ReplyContent.settled(output, includingApprovals: true)
        statusHistory = statusHistory.map { status in
            guard case .object(var fields) = status, fields["done"]?.bool == false else { return status }
            fields["done"] = true
            return .object(fields)
        }
    }
}
