import Foundation
import Testing
@testable import Linda

/// Open WebUI tools and functions: the events they send, the questions they ask, the models they make
/// and the settings they offer.
@MainActor
struct PluginEventTests {
    private func chat() -> (ChatController, AppModel) {
        let app = AppModel()
        let chat = ChatController(app: app)
        var reply = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "", done: false)
        reply.output = []
        chat.seed([ChatMessage(id: "u", parentId: nil, role: "user", content: "Hi"), reply], chatId: "c")
        return (chat, app)
    }

    private func event(_ type: String, _ data: JSONValue) -> JSONValue {
        ["chat_id": "c", "message_id": "r", "data": ["type": .string(type), "data": data]]
    }

    private var reply: (ChatController) -> ChatMessage { { $0.messages["r"]! } }

    @Test func messageAndReplaceEventsWriteTheReply() {
        let (chat, _) = chat()
        chat.handle(event("message", ["content": "Hello"]))
        chat.handle(event("chat:message:delta", ["content": ", world"]))
        #expect(reply(chat).text == "Hello, world")
        chat.handle(event("replace", ["content": "Replaced"]))
        #expect(reply(chat).text == "Replaced")
    }

    @Test func messageEventsAddToAReplyWithOutputItems() {
        let (chat, _) = chat()
        chat.handle(event("chat:completion", ["output": [["type": "message", "content": [["type": "output_text", "text": "Start"]]]]]))
        chat.handle(event("message", ["content": " more"]))
        #expect(reply(chat).text == "Start more")
        chat.handle(event("chat:message", ["content": "New"]))
        #expect(reply(chat).text == "New")
    }

    @Test func filesEmbedsSourcesAndFollowUps() {
        let (chat, _) = chat()
        chat.handle(event("files", ["files": [["type": "image", "url": "/api/v1/files/f1/content"]]]))
        chat.handle(event("chat:message:embeds", ["embeds": ["<b>Hi</b>"]]))
        chat.handle(event("citation", ["source": ["name": "Doc"], "document": ["text"], "metadata": [["source": "Doc"]]]))
        chat.handle(event("source", ["type": "code_execution", "id": "x"]))
        chat.handle(event("chat:message:follow_ups", ["follow_ups": ["Why?", "How?"]]))
        let message = reply(chat)
        #expect(message.replyFiles.count == 1)
        #expect(ReplyFilesView.fileId(message.replyFiles[0]) == "f1")
        #expect(message.embeds == ["<b>Hi</b>"])
        #expect(message.sources.count == 1)
        #expect(message.followUps == ["Why?", "How?"])
    }

    @Test func notificationsBecomeToasts() {
        let (chat, app) = chat()
        chat.handle(event("notification", ["type": "success", "content": "Saved"]))
        #expect(app.notices.last?.text == "Saved")
        #expect(app.notices.last?.kind == "success")
    }

    @Test func inputQuestionsOfferChoicesAndPasswords() {
        let (chat, _) = chat()
        let select = event("input", ["title": "Pick", "message": "", "placeholder": "Colour",
                                     "input": ["type": "select", "options": ["Red", ["label": "Blue", "value": "b"]]],
                                     "interaction_id": "i1"])
        #expect(chat.ask(select) { _ in })
        guard case .input(let input) = chat.pendingQuestion?.kind else { Issue.record("no input"); return }
        #expect(input.options.map(\.value) == ["Red", "b"])
        #expect(input.options.map(\.label) == ["Red", "Blue"])

        // Answered on another device: the server says so and the question goes away.
        chat.handle(event("request:interaction:done", ["interaction_id": "i1"]))
        #expect(chat.pendingQuestion == nil)

        _ = chat.ask(event("input", ["title": "Key", "type": "password"])) { _ in }
        guard case .input(let secret) = chat.pendingQuestion?.kind else { Issue.record("no input"); return }
        #expect(secret.secure)
    }

    @Test func toolEmbedsComeFromToolResults() {
        var message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: "")
        message.output = [
            ["type": "function_call", "call_id": "a", "name": "chart", "arguments": #"{"n":1}"#, "status": "completed"],
            ["type": "function_call_output", "call_id": "a", "output": [], "embeds": ["<div>chart</div>"],
             "files": [["type": "image", "url": "data:image/png;base64,AA=="]]],
        ]
        #expect(message.toolEmbeds.count == 1)
        #expect(message.toolEmbeds[0].name == "chart")
        #expect(message.toolEmbeds[0].arguments == #"{"n":1}"#)
        #expect(message.replyFiles.count == 1)
    }

    @Test func toolEmbedsInLegacyDetailsMarkup() {
        let embeds = #"[&quot;&lt;p&gt;hi&lt;/p&gt;&quot;]"#
        let content = #"<details type="tool_calls" done="true" id="t1" name="widget" arguments="{}" result="&quot;ok&quot;" embeds="\#(embeds)"><summary>Tool Executed</summary></details>"#
        let message = ChatMessage(id: "r", parentId: "u", role: "assistant", content: content)
        #expect(message.toolEmbeds.map(\.embed) == ["<p>hi</p>"])
    }

    @Test func embedSources() {
        #expect(EmbedView.source("https://example.com/x") == .url(URL(string: "https://example.com/x")!))
        #expect(EmbedView.source("//example.com") == .url(URL(string: "https://example.com")!))
        #expect(EmbedView.source("<html></html>") == .html("<html></html>"))
        #expect(EmbedView.source(["type": "mcp_app"]) == nil)
    }
}

@MainActor
struct PluginModelTests {
    private let api = APIClient(baseURL: URL(string: "https://owui.test")!, token: nil)

    @Test func pipesActionsAndFiltersFromTheModelList() throws {
        let item: JSONValue = [
            "id": "my_pipe.gpt", "name": "My Pipe GPT", "pipe": ["type": "pipe"],
            "actions": [["id": "summarize.short", "name": "Short", "description": "Sum", "icon": "/static/a.svg"],
                        ["id": "translate", "name": "Translate", "icon": "data:image/svg+xml;base64,PHN2Zy8+"]],
            "filters": [["id": "deep", "name": "Deep", "description": "", "icon": "https://x.test/i.png", "has_user_valves": true]],
            "info": ["meta": ["filterIds": ["deep"], "defaultFilterIds": ["deep"]]],
        ]
        let model = try #require(api.model(from: item))
        #expect(model.isPipe)
        #expect(model.actions.map(\.id) == ["summarize.short", "translate"])
        #expect(model.actions[0].functionId == "summarize")
        #expect(model.actions[0].icon?.absoluteString == "https://owui.test/static/a.svg")
        #expect(model.actions[1].icon?.scheme == "data")
        #expect(model.filters[0].hasUserValves)
        #expect(model.defaultFilterIds == ["deep"])
        #expect(api.model(from: ["id": "plain", "pipe": nil])?.isPipe == false)
    }
}

struct ValveFieldTests {
    @Test func controlsFollowTheSchema() {
        let spec: JSONValue = [
            "required": ["api_key"],
            "properties": [
                "api_key": ["type": "string", "title": "API key", "input": ["type": "password"]],
                "mode": ["type": "string", "enum": ["fast", "slow"], "default": "fast"],
                "region": ["type": "string", "input": ["type": "select", "options": [["value": "eu", "label": "Europe"]]]],
                "tags": ["type": "array", "items": ["type": "string"], "input": ["type": "multiselect", "options": ["a", "b"]]],
                "hosts": ["type": "array", "items": ["type": "string"]],
                "level": ["type": "integer", "minimum": 1, "maximum": 5, "input": ["type": "range"]],
                "temp": ["anyOf": [["type": "number"], ["type": "null"]], "default": nil],
                "on": ["type": "boolean", "default": true],
                "accent": ["type": "string", "input": ["type": "color"]],
            ],
        ]
        let fields = Dictionary(uniqueKeysWithValues: ValveField.fields(from: spec).map { ($0.key, $0) })
        #expect(ValveField.fields(from: spec).first?.key == "api_key")   // required first
        #expect(fields["api_key"]?.control == .password)
        #expect(fields["mode"]?.control == .choice([.init(label: "fast", value: "fast"), .init(label: "slow", value: "slow")]))
        #expect(fields["region"]?.control == .choice([.init(label: "Europe", value: "eu")]))
        #expect(fields["tags"]?.control == .multiChoice([.init(label: "a", value: "a"), .init(label: "b", value: "b")]))
        #expect(fields["hosts"]?.control == .list)
        #expect(fields["level"]?.control == .range(min: 1, max: 5, step: 1))
        #expect(fields["temp"]?.control == .number(integer: false))
        #expect(fields["temp"]?.nullable == true)
        #expect(fields["on"]?.control == .toggle)
        #expect(fields["accent"]?.control == .color)

        #expect(fields["hosts"]?.outgoing("a.com, b.com ,") == ["a.com", "b.com"])
        #expect(fields["temp"]?.outgoing("0.5") == .number(0.5))
        #expect(fields["temp"]?.outgoing("") == .null)
        #expect(fields["mode"]?.outgoing(.null) == .null)   // Default
    }
}

@MainActor
struct ScriptRunnerTests {
    /// `execute` runs the code as an async function body and returns its value.
    @Test func runsAsyncCode() async {
        #expect(await ScriptRunner.shared.run("return 1 + 2") == .number(3))
        let value = await ScriptRunner.shared.run("await Promise.resolve(); return {ok: true, n: [1, 'a']}")
        #expect(value == ["ok": true, "n": [1, "a"]], "\(value)")
        let timed = await ScriptRunner.shared.run("await new Promise(r => setTimeout(r, 10)); return 'later'")
        #expect(timed == "later", "\(timed)")
    }
}
