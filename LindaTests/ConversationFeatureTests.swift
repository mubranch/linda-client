import Foundation
import Testing
@testable import Linda

/// Ask-the-user and elicitation answers, the server queue, Continue, guided regenerate, ratings and edits,
/// event sequence numbers and the socket events Linda now takes, checked against Open WebUI 0.14's web app.
@MainActor
struct ConversationFeatureTests {
    private func chat(_ list: [ChatMessage] = []) -> ChatController {
        let chat = ChatController(app: AppModel())
        chat.seed(list, chatId: "c")
        return chat
    }

    private func reply(_ id: String = "r", parent: String = "u", done: Bool = false) -> ChatMessage {
        ChatMessage(id: id, parentId: parent, role: "assistant", content: "", model: "m", done: done)
    }

    private func envelope(_ type: String, _ data: JSONValue, message: String = "r") -> JSONValue {
        ["chat_id": "c", "message_id": .string(message), "data": ["type": .string(type), "data": data]]
    }

    // MARK: Ask the user

    private let questions: JSONValue = [
        "questions": [
            ["id": "lang", "header": "Language", "question": "Which one?",
             "options": [["label": "Swift", "description": "Native"], ["label": "Rust", "description": "Fast"]]],
            ["id": "size", "header": "Size", "question": "How big?", "options": [["label": "Small", "description": ""]],
             "allow_other": false],
        ],
        "timeout_ms": 90000,
    ]

    @Test func askUserReadsQuestionsAndOther() {
        let prompt = AskUserPrompt(questions)
        #expect(prompt.questions.map(\.id) == ["lang", "size"])
        #expect(prompt.questions[0].options.map(\.label) == ["Swift", "Rust"])
        #expect(prompt.allowsOther(prompt.questions[0]))
        #expect(!prompt.allowsOther(prompt.questions[1]))
        #expect(prompt.timeoutMs == 90000)
        // A saved ask_user call's arguments come as a JSON string and have no timeout.
        let saved = AskUserPrompt(AskUserPrompt.arguments(of: ["arguments": #"{"questions":[{"id":"a","header":"A","question":"?","options":[]}],"allow_other":false}"#]),
                                  timeout: false)
        #expect(saved.questions.map(\.id) == ["a"])
        #expect(!saved.allowOther)
        #expect(saved.timeoutMs == nil)
    }

    @Test func askUserAnswersAsTheWebSendsThem() throws {
        let prompt = AskUserPrompt(questions)
        var answers: [String: AskUserPrompt.Answer] = ["lang": .option(index: 1, label: "Rust", description: "Fast")]
        #expect(prompt.answeredReply(answers) == nil)
        answers["size"] = .other("   ")
        #expect(!prompt.isComplete(answers))
        answers["size"] = .other("  Huge ")
        let reply = try #require(prompt.answeredReply(answers))
        #expect(reply["status"]?.string == "answered")
        #expect(reply["answers"]?["lang"] == ["type": "option", "option_index": 1, "label": "Rust", "description": "Fast"])
        #expect(reply["answers"]?["size"] == ["type": "other", "text": "Huge"])
        #expect(AskUserPrompt.cancelledReply == ["status": "cancelled", "answers": [:]])
    }

    @Test func socketQuestionsAreShownAndCancelledByKind() {
        let chat = chat([ChatMessage(id: "u", parentId: nil, role: "user", content: "Hi"), reply()])
        var replies: [JSONValue] = []
        #expect(chat.ask(envelope("request:user_input", questions), reply: { replies.append($0) }))
        #expect(chat.ask(envelope("request:elicitation", ["server_name": "Docs", "message": "Sign in",
                                                          "requestedSchema": ["properties": [:]]]), reply: { replies.append($0) }))
        if case .askUser(let prompt) = chat.pendingQuestion?.kind { #expect(prompt.questions.count == 2) } else { Issue.record("not ask-user") }
        // The server ends the run: both questions are cancelled the way each kind is.
        chat.handle(envelope("chat:runs:cancel", [:]))
        #expect(replies == [AskUserPrompt.cancelledReply, ElicitationRequest.cancelReply])
        #expect(chat.questions.isEmpty)
        #expect(chat.messages["r"]?.done == true)
    }

    // MARK: Elicitation

    @Test func elicitationFormAndReplies() {
        let request = ElicitationRequest([
            "server_name": "Tracker", "message": "Details?",
            "requestedSchema": [
                "properties": [
                    "name": ["type": "string", "title": "Name"],
                    "count": ["type": "integer", "default": 2],
                    "color": ["type": "string", "enum": ["r", "g"], "enumNames": ["Red", "Green"]],
                    "tags": ["type": "array", "items": ["anyOf": [["const": "a", "title": "A"]]], "minItems": 1],
                ],
                "required": ["name"],
            ],
        ])
        #expect(request.isSupported)
        #expect(request.fields.map(\.name) == ["color", "count", "name", "tags"])
        #expect(request.fields[0].choices == [.init(value: "r", title: "Red"), .init(value: "g", title: "Green")])
        #expect(request.initialValues == ["count": 2])
        #expect(request.problem(["count": 2]) == "Name: required")
        #expect(request.problem(["name": "x", "tags": []]) == "tags: Invalid value")
        #expect(request.problem(["name": "x", "tags": ["a"]]) == nil)
        #expect(request.acceptReply(["name": "x", "gone": .null]) == ["action": "accept", "content": ["name": "x"]])
        #expect(ElicitationRequest.number("4", integer: true) == 4)
        #expect(ElicitationRequest.number("4.5", integer: true) == nil)
        #expect(ElicitationRequest.declineReply == ["action": "decline"])
        #expect(!ElicitationRequest(["requestedSchema": ["properties": ["x": ["type": "object"]]]]).isSupported)
    }

    // MARK: Queue, Continue, guided regenerate

    @Test func serverQueueDecision() {
        #expect(ChatController.usesServerQueue(chatId: "c", files: []))
        #expect(!ChatController.usesServerQueue(chatId: nil, files: []))
        #expect(!ChatController.usesServerQueue(chatId: "local:abc", files: []))
        #expect(!ChatController.usesServerQueue(chatId: "c", files: [["type": "filesystem"]]))
        #expect(ChatController.queueOutcome(["status": true, "queued": true, "chat_id": "c"]) == .queued)
        #expect(ChatController.queueOutcome(["status": true, "task_id": "t"]) == .startedTurn)
        #expect(ChatController.queueOutcome(["detail": "Not found"]) == .failed)
        #expect(ChatController.queueOutcome(nil) == .failed)
        #expect(ChatController.queueFields(under: "r") == ["queue": true, "parent_id": "r"])
    }

    @Test func continueAndGuidedRegenerateFields() {
        #expect(ChatController.continueFields(replyId: "r") == ["assistant_message_id": "r"])
        #expect(ChatController.guidedRegenerationFields(prompt: "Shorter", replyId: "r")
                == ["regeneration_prompt": "Shorter", "regeneration_message_id": "r"])
        let done = reply(done: true)
        #expect(ChatController.canContinue(done, isLatest: true, isStreaming: false))
        #expect(!ChatController.canContinue(done, isLatest: false, isStreaming: false))
        #expect(!ChatController.canContinue(reply(), isLatest: true, isStreaming: false))
        #expect(!ChatController.canContinue(done, isLatest: true, isStreaming: true))
    }

    // MARK: Ratings and edits

    @Test func ratingFormWritesReasonCommentAndScore() {
        let message: JSONValue = ["id": "r", "content": "x", "annotation": ["rating": -1, "tags": ["a"]]]
        let saved = ChatEdits.annotated(message, reason: "too_verbose", comment: "Shorter", score: 3)
        #expect(saved["annotation"] == ["rating": -1, "tags": ["a"], "reason": "too_verbose", "comment": "Shorter",
                                        "details": ["rating": 3]])
        let parsed = ChatMessage(json: saved)
        #expect(parsed?.ratingReason == "too_verbose" && parsed?.ratingComment == "Shorter" && parsed?.ratingScore == 3)
        #expect(RatingForm.allows(3, rating: -1) && !RatingForm.allows(6, rating: -1))
        #expect(RatingForm.allows(6, rating: 1) && !RatingForm.allows(5, rating: 1))
    }

    @Test func ratingWritesAnnotation() {
        let message: JSONValue = ["id": "r", "content": "x", "annotation": ["rating": 1, "reason": "good", "tags": ["a"]]]
        let same = ChatEdits.rated(message, rating: 1)
        #expect(same["annotation"]?["reason"]?.string == "good")
        let changed = ChatEdits.rated(message, rating: -1)
        #expect(changed["annotation"]?["rating"]?.int == -1)
        #expect(changed["annotation"]?["reason"]?.isNull == true)
        #expect(changed["annotation"]?["tags"] == ["a"])
        #expect(ChatMessage(json: changed)?.rating == -1)
        let feedback = ChatEdits.feedback(message: ["id": "r", "model": "m", "annotation": ["rating": 1]],
                                          siblings: [["model": "n"]], messageIndex: 2, chatId: "c",
                                          chat: ["id": "c"], baseModels: ["m": .null])
        #expect(feedback["type"]?.string == "rating")
        #expect(feedback["data"] == ["rating": 1, "model_id": "m", "sibling_model_ids": ["n"]])
        #expect(feedback["meta"]?["message_index"]?.int == 2)
        #expect(feedback["meta"]?["chat_id"]?.string == "c")
        #expect(feedback["snapshot"] == ["chat": ["id": "c"]])
    }

    /// A reply whose thinking and tool calls are written in its text keeps them when its words are edited, as the
    /// web's editor puts them back; Linda saved only the edited words and the steps were gone.
    @Test func editingAReplyKeepsItsInlineSteps() {
        let thought = "<details type=\"reasoning\" done=\"true\"><summary>Thought</summary>\n> hmm\n</details>"
        let call = "<details type=\"tool_calls\" done=\"true\" id=\"t\" name=\"search\"><summary>Tool</summary>\n</details>"
        let reply: JSONValue = ["id": "r", "content": .string(thought + "\nHello " + call + "\nWorld")]
        let edited = ChatEdits.editedReply(reply, content: "Hi")
        let content = edited["content"]?.string ?? ""
        #expect(content.contains(thought))
        #expect(content.contains(call))
        #expect(content.hasSuffix("Hi"))
        #expect(!content.contains("Hello"))
        #expect(ChatMessage(json: edited)?.text == "Hi")
        // Save As Copy keeps them too, and so does a reply that opens with a raw <think>.
        let copy = ChatEdits.replyCopy(reply, id: "r2", content: "Hi")
        #expect(copy["content"]?.string?.contains(thought) == true)
        let raw: JSONValue = ["id": "r", "content": "<think>pondering</think>\nHello"]
        let rawEdited = ChatEdits.editedReply(raw, content: "Hi")
        #expect(rawEdited["content"]?.string?.hasPrefix("<think>pondering</think>") == true)
        #expect(ChatMessage(json: rawEdited)?.text == "Hi")
    }

    @Test func editsKeepTheOriginalAndCopiesAreNew() {
        let plain: JSONValue = ["id": "r", "parentId": "u", "content": "Old", "annotation": ["rating": 1], "feedbackId": "f"]
        let edited = ChatEdits.editedReply(plain, content: "New")
        #expect(edited["content"]?.string == "New")
        #expect(edited["originalContent"]?.string == "Old")
        let output: JSONValue = ["id": "r", "content": "AB", "output": [
            ["type": "reasoning", "content": []],
            ["type": "message", "content": [["type": "output_text", "text": "A"]]],
            ["type": "message", "content": [["type": "output_text", "text": "B"]]],
        ]]
        let rewritten = ChatEdits.editedReply(output, content: "C")
        #expect(rewritten["content"]?.string == "C")
        #expect(rewritten["output"]?[1]?["content"] == [])
        #expect(rewritten["output"]?[2]?["content"]?[0]?["text"]?.string == "C")
        #expect(ChatMessage(json: rewritten)?.text == "C")
        let copy = ChatEdits.replyCopy(plain, id: "r2", content: "Copy", now: Date(timeIntervalSince1970: 10))
        #expect(copy["id"]?.string == "r2")
        #expect(copy["parentId"]?.string == "u")
        #expect(copy["annotation"] == nil && copy["feedbackId"] == nil)
        #expect(copy["content"]?.string == "Copy")
        #expect(copy["timestamp"]?.int == 10)
        #expect(ChatEdits.editedQuestion(["id": "u", "content": "a"], content: "b")["content"]?.string == "b")
    }

    // MARK: Sequence numbers

    @Test func sequenceSteps() {
        typealias C = ChatController
        let delta: JSONValue = ["type": "response.output_text.delta", "delta": "x", "sequence": 5]
        #expect(C.sequenceStep(type: "response:completion", data: delta, last: 4, messageDone: false) == .init(action: .apply, last: 5))
        #expect(C.sequenceStep(type: "response:completion", data: delta, last: 5, messageDone: false) == .init(action: .skip, last: 5))
        #expect(C.sequenceStep(type: "response:completion", data: delta, last: 2, messageDone: false) == .init(action: .gap, last: 2))
        #expect(C.sequenceStep(type: "response:completion", data: delta, last: 2, messageDone: false, allowGap: false) == .init(action: .apply, last: 5))
        #expect(C.sequenceStep(type: "response:completion", data: delta, last: 4, messageDone: true).action == .skip)
        let snapshot: JSONValue = ["output": [], "sequence": 7]
        #expect(C.sequenceStep(type: "chat:completion", data: snapshot, last: 7, messageDone: false).action == .skip)
        #expect(C.sequenceStep(type: "chat:completion", data: snapshot, last: 3, messageDone: false) == .init(action: .apply, last: 7))
        #expect(C.sequenceStep(type: "chat:completion", data: ["output": []], last: 3, messageDone: false) == .init(action: .apply, last: nil))
        #expect(C.sequenceStep(type: "chat:completion", data: ["done": true], last: 3, messageDone: true) == .init(action: .apply, last: nil))
    }

    @Test func repeatedDeltaIsAppliedOnce() {
        let chat = chat([ChatMessage(id: "u", parentId: nil, role: "user", content: "Hi"), reply()])
        let event = envelope("response:completion", ["type": "response.output_text.delta", "delta": "Hello",
                                                     "output_index": 0, "content_index": 0, "sequence": 1])
        chat.handle(event)
        chat.handle(event)
        chat.handle(envelope("response:completion", ["type": "response.output_text.delta", "delta": "!",
                                                     "output_index": 0, "content_index": 0, "sequence": 2]))
        #expect(chat.messages["r"]?.text == "Hello!")
    }

    // MARK: Other events

    @Test func todosCompactionAndFavorite() {
        let chat = chat([ChatMessage(id: "u", parentId: nil, role: "user", content: "Hi"), reply()])
        chat.handle(envelope("chat:message:todos", ["todos": [["id": "1", "content": "Plan", "status": "completed"],
                                                              ["id": "2", "content": "Build", "status": "in_progress"]]]))
        #expect(chat.todos.map(\.status) == ["completed", "in_progress"])
        #expect(TodoItem.hasActive(chat.todos))
        #expect(!TodoItem.hasActive([TodoItem(id: "1", content: "x", status: "completed")]))
        chat.handle(envelope("context_compaction", ["checkpoint_message_id": "u", "context_summary": "Earlier: hello"]))
        #expect(chat.messages["u"]?.contextSummary == "Earlier: hello")
        chat.handle(envelope("chat:message:favorite", ["favorite": true]))
        #expect(chat.messages["r"]?.favorite == true)
    }

    /// A provider's error, which the server saves as an object, shows its message, as the web's Error.svelte reads it.
    @Test func aProvidersErrorObjectShowsItsMessage() {
        let saved: JSONValue = ["id": "r1", "role": "assistant", "content": "", "done": true,
                                "error": ["content": ["error": ["message": "rate limited", "code": 429]]]]
        #expect(ChatMessage(json: saved)?.error == "rate limited")
        #expect(ChatMessage.errorText(["detail": "Model not found"]) == "Model not found")
        #expect(ChatMessage.errorText(["message": "Bad key"]) == "Bad key")
        #expect(ChatMessage.errorText("Plain") == "Plain")
        #expect(ChatMessage.errorText(["code": 500]) == #"{"code":500}"#)
    }

    /// A hidden last status hides the status line, as the web's StatusHistory does, rather than showing the one before.
    @Test func aHiddenLastStatusClearsTheLine() {
        var reply = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "", done: false)
        reply.statusHistory = [["description": "Generating image…", "done": false],
                               ["description": "", "done": true, "hidden": true]]
        #expect(reply.liveStatusLine == nil)
        reply.statusHistory = [["description": "Searched 5 sites", "done": true],
                               ["description": "Generating image…", "done": true, "hidden": true]]
        reply.done = true
        #expect(reply.statusLine == nil)
    }
}
