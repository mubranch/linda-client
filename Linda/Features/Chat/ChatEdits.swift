import Foundation

/// Changes to stored messages made the way Open WebUI's web app makes them (Messages.svelte's
/// rateMessage and editMessage, ResponseMessage.svelte's feedbackHandler), on the message's raw JSON so
/// nothing Linda doesn't read is lost when it is saved back.
enum ChatEdits {
    /// The text of a reply's message items, as structuredOutput.getOutputText joins them.
    static func outputText(_ output: [JSONValue]) -> String {
        output.filter { $0["type"]?.string == "message" }
            .map { ($0["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined() }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")
    }

    /// structuredOutput.setOutputText: the last message item says `text`, earlier ones are emptied, and
    /// a reply with no message item gets one.
    static func settingOutputText(_ output: [JSONValue], _ text: String) -> [JSONValue] {
        if text == outputText(output) { return output }
        guard let last = output.lastIndex(where: { $0["type"]?.string == "message" }) else {
            return output + [["type": "message", "role": "assistant", "content": [["type": "output_text", "text": .string(text)]]]]
        }
        return output.enumerated().map { index, item in
            guard item["type"]?.string == "message", var object = item.object else { return item }
            object["content"] = index == last ? [["type": "output_text", "text": .string(text)]] : []
            return .object(object)
        }
    }

    /// Thumbs up (1), down (-1) or none (nil) in `annotation.rating`; a changed rating clears the reason and
    /// details given for the old one.
    static func rated(_ message: JSONValue, rating: Int?) -> JSONValue {
        guard var object = message.object else { return message }
        var annotation = object["annotation"]?.object ?? [:]
        let old = annotation["rating"]?.int
        annotation["rating"] = rating.map { .number(Double($0)) } ?? .null
        if rating != nil, rating != old {
            annotation["reason"] = .null
            annotation["details"] = .null
        }
        object["annotation"] = .object(annotation)
        return .object(object)
    }

    /// What the rating form adds, as Open WebUI's RateComment saves it into `annotation`: a reason (one of
    /// the web app's keys, such as `too_verbose`), a comment and a 1–10 score in `details.rating`; the rating
    /// and any tags stay as they were.
    static func annotated(_ message: JSONValue, reason: String?, comment: String, score: Int?) -> JSONValue {
        guard var object = message.object else { return message }
        var annotation = object["annotation"]?.object ?? [:]
        annotation["reason"] = .string(reason ?? "")
        annotation["comment"] = .string(comment)
        if annotation["tags"] == nil { annotation["tags"] = .array([]) }
        annotation["details"] = ["rating": score.map { .number(Double($0)) } ?? .null]
        object["annotation"] = .object(annotation)
        return .object(object)
    }

    /// A question changed in place (Save beside Send): only its text, no new reply.
    static func editedQuestion(_ message: JSONValue, content: String) -> JSONValue {
        guard var object = message.object else { return message }
        object["content"] = .string(content)
        return .object(object)
    }

    /// A reply rewritten in place: the text it had is kept as `originalContent`; a reply with output
    /// items gets the new text in its last message item, as the web's editor writes them.
    static func editedReply(_ message: JSONValue, content: String) -> JSONValue {
        guard var object = message.object else { return message }
        object["originalContent"] = object["content"] ?? ""
        if let output = object["output"]?.array, !output.isEmpty {
            let edited = settingOutputText(output, content)
            object["output"] = .array(edited)
            object["content"] = .string(outputText(edited))
        } else {
            // Thinking and tool calls written in the text stay, ahead of the edited words: the editor shows only
            // the words, and the web's editor puts the blocks back the same way.
            object["content"] = .string(withInlineSteps(of: object["content"]?.string ?? "", content))
        }
        return .object(object)
    }

    /// The edited words with the old text's thinking and tool-call blocks ahead of them.
    static func withInlineSteps(of old: String, _ content: String) -> String {
        let steps = inlineSteps(old)
        return steps.isEmpty ? content : steps.joined(separator: "\n") + "\n" + content
    }

    /// The server-written `<details>` blocks (thinking, tool calls…) in a reply's text, whole and in order.
    static func inlineSteps(_ text: String) -> [String] {
        var blocks: [String] = []
        // A raw <think> that opens the reply, as ChatMessage.text leaves it out.
        let start = text.drop { $0.isWhitespace }
        for name in ["think", "thinking"] where start.hasPrefix("<\(name)>") {
            if let close = start.range(of: "</\(name)>") { blocks.append(String(start[..<close.upperBound])) }
        }
        guard ReplyContent.hasTypedDetails(text) else { return blocks }
        var from = text.startIndex
        while let open = text.range(of: "<details type=\"", range: from..<text.endIndex) {
            let typeEnd = text[open.upperBound...].firstIndex(of: "\"") ?? text.endIndex
            let type = String(text[open.upperBound..<typeEnd])
            // The matching close, past any blocks nested inside.
            var depth = 0
            var cursor = open.upperBound
            var end: String.Index?
            while let close = text.range(of: "</details>", range: cursor..<text.endIndex) {
                if let inner = text.range(of: "<details", range: cursor..<close.lowerBound) {
                    depth += 1
                    cursor = inner.upperBound
                } else if depth == 0 {
                    end = close.upperBound
                    break
                } else {
                    depth -= 1
                    cursor = close.upperBound
                }
            }
            guard let blockEnd = end else { break }
            if ReplyContent.liftedDetailsTypes.contains(type) { blocks.append(String(text[open.lowerBound..<blockEnd])) }
            from = blockEnd
        }
        return blocks
    }

    /// Save As Copy: a new reply beside the old one with the edited text, without the old one's files,
    /// rating or feedback, as Messages.svelte makes it.
    static func replyCopy(_ message: JSONValue, id: String, content: String, now: Date = Date()) -> JSONValue {
        guard var object = message.object else { return message }
        object["id"] = .string(id)
        object["childrenIds"] = []
        for key in ["files", "annotation", "feedbackId", "originalContent"] { object[key] = nil }
        if let output = object["output"]?.array, !output.isEmpty {
            let edited = settingOutputText(output, content)
            object["output"] = .array(edited)
            object["content"] = .string(outputText(edited))
        } else {
            object["content"] = .string(withInlineSteps(of: object["content"]?.string ?? "", content))
        }
        object["timestamp"] = .number(Double(Int(now.timeIntervalSince1970)))
        return .object(object)
    }

    /// The feedback item the web app saves with a rating (type `rating`), for Admin › Evaluations.
    static func feedback(message: JSONValue, siblings: [JSONValue], messageIndex: Int, chatId: String,
                         chat: JSONValue, baseModels: [String: JSONValue]) -> JSONValue {
        let modelId = message["selectedModelId"]?.string ?? message["model"]?.string ?? ""
        var data = message["annotation"]?.object ?? [:]
        data["model_id"] = .string(modelId)
        if !siblings.isEmpty {
            data["sibling_model_ids"] = .array(siblings.map { .string($0["selectedModelId"]?.string ?? $0["model"]?.string ?? "") })
        }
        return [
            "type": "rating",
            "data": .object(data),
            "meta": [
                "strategy": message["strategy"] ?? .null,
                "model_id": message["model"] ?? .null,
                "message_id": message["id"] ?? .null,
                "message_index": .number(Double(messageIndex)),
                "chat_id": .string(chatId),
                "base_models": .object(baseModels),
            ],
            "snapshot": ["chat": chat],
        ]
    }
}

/// One item of the agent's to-do list (Open WebUI's `todos`): pending, in_progress, completed or cancelled.
struct TodoItem: Identifiable, Hashable {
    var id: String
    var content: String
    var status: String

    static func list(_ items: [JSONValue]) -> [TodoItem] {
        items.enumerated().compactMap { index, item in
            guard let content = item["content"]?.string else { return nil }
            return TodoItem(id: item["id"]?.string ?? item["id"]?.int.map(String.init) ?? "\(index)",
                            content: content, status: item["status"]?.string ?? "pending")
        }
    }

    /// Open WebUI shows the list only while something on it is still to do.
    static func hasActive(_ todos: [TodoItem]) -> Bool {
        todos.contains { $0.status == "pending" || $0.status == "in_progress" }
    }
}
