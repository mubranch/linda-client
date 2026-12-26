#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import Linda

/// Pictures of everything in a chat that isn't plain text (code, tables, steps, cards, notices), drawn by the
/// chat's own views from sample data, for reviewing the look without starting chats or running tools.
/// Off unless LINDA_REPLY_RENDERS is set; the PNGs are attachments of the test run.
@MainActor
struct ComponentRenderTests {
    /// A titled group of labeled views in the chat column, as a PNG at 2x.
    static func board<Content: View>(_ title: String, dark: Bool, wait: TimeInterval = 0.5, @ViewBuilder content: () -> Content) -> Data? {
        let look = Look().transient()
        look.lightReplies = dark
        let app = AppModel()
        let width: CGFloat = 760
        let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
        var data: Data?
        let content = content()
        appearance.performAsCurrentDrawingAppearance {
            let view = VStack(alignment: .leading, spacing: 22) {
                Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Palette.text)
                content
            }
            .padding(28)
            .frame(width: width, alignment: .leading)
            .background(Palette.canvas)
            .environment(look)
            .environment(app)
            .environment(\.colorScheme, dark ? .dark : .light)
            let host = NSHostingView(rootView: view)
            host.appearance = appearance
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 100), styleMask: [.borderless],
                                  backing: .buffered, defer: false)
            window.appearance = appearance
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(wait))
            let size = CGSize(width: width, height: max(40, host.fittingSize.height))
            window.setContentSize(size)
            host.frame = CGRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            host.layoutSubtreeIfNeeded()
            guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                             bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                             colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
            rep.size = size
            host.cacheDisplay(in: host.bounds, to: rep)
            data = rep.representation(using: .png, properties: [:])
        }
        return data
    }

    /// One component under the name it goes by.
    struct Item<Content: View>: View {
        let name: String
        @ViewBuilder var content: Content
        init(_ name: String, @ViewBuilder content: () -> Content) { self.name = name; self.content = content() }
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Text(name.uppercased()).font(.system(size: 10, weight: .semibold)).kerning(0.6).foregroundStyle(.orange)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func call(_ name: String, _ arguments: String, status: String = "completed", id: String = UUID().uuidString) -> JSONValue {
        ["type": "function_call", "name": .string(name), "status": .string(status), "call_id": .string(id), "id": .string(id),
         "arguments": .string(arguments)]
    }
    static func result(_ id: String, _ text: String) -> JSONValue {
        ["type": "function_call_output", "call_id": .string(id), "output": [["type": "input_text", "text": .string(text)]]]
    }
    static func thought(_ text: String, status: String = "completed") -> JSONValue {
        ["type": "reasoning", "status": .string(status), "content": [["text": .string(text)]]]
    }
    static func say(_ text: String) -> JSONValue {
        ["type": "message", "content": [["type": "output_text", "text": .string(text)]]]
    }

    /// Text, thinking and tools in turn, with every thought left "in_progress" and the last one empty.
    static var alternating: [JSONValue] {
        [thought("Checking what the question needs.", status: "in_progress"),
         call("delegate_task", #"{"title":"Current China chip controls","task":"Find the current rules."}"#, id: "d1"), result("d1", "Done."),
         say("I found that January is still in the future, so I'm checking the official rules first."),
         ["type": "reasoning", "status": "in_progress", "content": []],
         say("The official rules use performance thresholds. I'm verifying the current entries before summarizing them."),
         call("search_web", #"{"query":"current entries"}"#, id: "s1"), result("s1", "Three results."),
         ["type": "reasoning", "status": "in_progress", "content": []],
         say("I have enough verified material to respond."),
         ["type": "reasoning", "status": "in_progress", "content": []]]
    }

    /// A reply drawn by the chat's own row, alone in a chat.
    static func row(_ reply: ChatMessage, question: String = "A question", streaming: Bool = false, showQuestion: Bool = false) -> some View {
        let app = AppModel()
        let chat = ChatController(app: app)
        var q = ChatMessage(id: "q", parentId: nil, role: "user", content: question)
        q.childrenIds = [reply.id]
        chat.seed([q, reply], chatId: "render")
        if streaming { chat.streamForTesting(reply.id) }
        let message = chat.messages[showQuestion ? "q" : reply.id] ?? reply
        return MessageRow(message: message, chat: chat, composer: ComposerState(), speech: SpeechPlayer(),
                          isLatest: true, branch: chat.branchPosition(of: message))
            .environment(app)
    }

    static func reply(_ content: String = "", output: [JSONValue] = [], done: Bool = true) -> ChatMessage {
        var m = ChatMessage(id: "a", parentId: "q", role: "assistant", content: content)
        m.output = output
        m.done = done
        m.model = "NemoChonk (local)"
        return m
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LINDA_REPLY_RENDERS"] != nil))
    func renderComponents() throws {
        // Steps open, for this process only (never saved).
        UserDefaults.standard.setVolatileDomain(["look.expandDetails": true], forName: UserDefaults.argumentDomain)
        // Steps folded, as a chat shows them, for the reply that goes between text, thinking and tools.
        UserDefaults.standard.setVolatileDomain(["look.expandDetails": false], forName: UserDefaults.argumentDomain)
        for dark in [true, false] {
            let png = Self.board("A reply that goes between text, thinking and tools", dark: dark) {
                Item("Running; the server left every thought open") {
                    Self.row(Self.reply(output: Self.alternating, done: false), streaming: true)
                }
                Item("The same reply, ended") { Self.row(Self.reply(output: Self.alternating, done: true)) }
            }
            if let png { Attachment.record(Attachment(png, named: "5-running-reply-\(dark ? "dark" : "light").png")) }
        }
        for dark in [true, false] {
            let png = Self.board("What the accent color colors", dark: dark) {
                Item("The sidebar's picked row") { SidebarSample().frame(width: 280, height: 150) }
                Item("Send") {
                    Button {} label: { Image(systemName: "arrow.up").iconStyle() }.buttonStyle(SendButtonStyle())
                }
                Item("A link the model cited, and two with a semicolon between") {
                    MarkdownText("Confirmed by [Wikipedia](https://en.wikipedia.org/wiki/K2) [1].\n\nSources: [Wikipedia](https://en.wikipedia.org/wiki/K2) [1]; [Thomas Cook](https://www.thomascook.in/blog) [2].\n\nSee [the docs](https://example.com/docs).")
                }
            }
            if let png { Attachment.record(Attachment(png, named: "6-accent-\(dark ? "dark" : "light").png")) }
        }
        UserDefaults.standard.setVolatileDomain(["look.expandDetails": true], forName: UserDefaults.argumentDomain)
        for dark in [true, false] {
            let mode = dark ? "dark" : "light"
            func record(_ name: String, _ data: Data?) throws {
                Attachment.record(try #require(data), named: "\(name)-\(mode).png")
            }

            try record("1-text-blocks", Self.board("Blocks inside a reply's text", dark: dark) {
                Item("Code block") {
                    MarkdownText("```python\ndef fits(model_gb, memory_gb, headroom=0.8):\n    # leave room for the system\n    return model_gb <= memory_gb * headroom\n```")
                }
                Item("Code block without a language") { MarkdownText("```\nbrew install ollama\nollama run qwen3\n```") }
                Item("Inline code") { MarkdownText("Check what you have with `sysctl hw.memsize` before you pick one, then set `OLLAMA_KEEP_ALIVE=30m`.") }
                Item("Table") {
                    MarkdownText("| Memory | Model size | Speed |\n|---|---|---|\n| 16 GB | Small | Fast |\n| 64 GB | Mid-size | Usable |\n| 128 GB | Large | Slow |")
                }
                Item("Task list") { MarkdownText("- [x] Install the runner\n- [x] Pull a mid-size model\n- [ ] Measure tokens per second\n- [ ] Try a larger model") }
                Item("Quote") { MarkdownText("> The whole model has to fit in memory, so memory matters more than the processor.\n> Check before you buy.") }
                Item("Highlight, strike and link") { MarkdownText("This is ==highlighted==, this is ~~struck~~, and this is [a link](https://example.com).") }
                Item("Rule") { MarkdownText("Above the rule.\n\n---\n\nBelow the rule.") }
            })

            let searchId = "c1", fetchId = "c2", failId = "c3"
            let steps: [JSONValue] = [
                Self.thought("The person wants a comparison. I should look up current prices first."),
                Self.call("search_web", #"{"query":"home battery prices 2026"}"#, id: searchId),
                Self.result(searchId, "10 results"),
                Self.call("fetch_url", #"{"url":"https://example.com/batteries"}"#, id: fetchId),
                Self.result(fetchId, "Page text"),
            ]
            try record("2-steps", Self.board("Thinking, tool steps and sub-agents", dark: dark) {
                Item("Steps, finished") { ReasoningChainView(items: steps) }
                Item("Steps, running") {
                    ReasoningChainView(items: [Self.thought("Let me look up the pages."),
                                               Self.call("search_web", #"{"query":"crusoe cloud"}"#, status: "in_progress")],
                                       live: "Reading 10 pages…")
                }
                Item("Thinking, before any step") { ReasoningChainView(items: [], live: "") }
                Item("Thinking, running") { ReasoningChainView(items: [Self.thought("Working out which numbers matter.", status: "in_progress")], live: "") }
                Item("Steps, waiting for an answer") { ReasoningChainView(items: steps, waiting: true) }
                Item("Step that failed") {
                    ReasoningChainView(items: [Self.call("fetch_url", #"{"url":"https://example.com/missing"}"#, status: "failed", id: failId),
                                               Self.result(failId, "Error: 404 Not Found")])
                }
                Item("Code that ran") {
                    ReasoningChainView(items: [["type": "open_webui:code_interpreter", "status": "completed", "lang": "python",
                                                "code": "print(sum(range(10)))", "output": ["stdout": "45"]]])
                }
                Item("Sub-agent, running") {
                    SubAgentCallView(item: Self.call("delegate_task", #"{"title":"Compare warranty terms","task":"Read the three warranty documents and compare them."}"#, status: "in_progress"),
                                     result: nil, replyModel: "NemoChonk (local)").environment(\.replyLive, true)
                }
                Item("Sub-agent, running, in a narrow chat") {
                    SubAgentCallView(item: Self.call("delegate_task", #"{"title":"Current China chip controls","task":"Find the current rules."}"#, status: "in_progress"),
                                     result: nil, replyModel: "NemoChonk (local)").environment(\.replyLive, true)
                        .frame(width: 290)
                }
                Item("Sub-agent, done") {
                    SubAgentCallView(item: Self.call("delegate_task", #"{"title":"Compare vLLM latency settings","task":"Benchmark xhigh vs high reasoning latency and summarize."}"#),
                                     result: "Subagent chat: local:abc\n\nxhigh adds about 40% latency for a small quality gain on hard prompts.",
                                     replyModel: "NemoChonk (local)")
                }
                Item("Sub-agents, several at once") {
                    SubAgentCallView(item: Self.call("sub_agent_run_parallel_sub_agents", #"{"tasks":[{"description":"Read installer quotes","prompt":"Read"},{"description":"Check prices","prompt":"Check"},{"description":"Compare warranties","prompt":"Compare"}]}"#, status: "in_progress"),
                                     result: nil, replyModel: "NemoChonk (local)").environment(\.replyLive, true)
                }
                Item("Sub-agent report") {
                    SubAgentReportView(content: "[ASYNC SUBAGENT COMPLETE - 2026-12-11]\nTitle: Scan release notes\nOriginal task: Scan\nSubagent chat: x\nStatus: completed\nDuration: 41s\n--- RESULT ---\nThree breaking changes, all in the audio module.")
                }
                Item("Command finished and command failed") {
                    ProcessReportView(content: "[BACKGROUND PROCESS COMPLETE - p1]\nCommand: swift build\nStatus: done   Exit code: 0\n--- OUTPUT ---\nBuild complete!\n[BACKGROUND PROCESS COMPLETE - p2]\nCommand: swift test\nStatus: done   Exit code: 1\n--- OUTPUT ---\n2 tests failed")
                }
                Item("Timer") { TimerMessageView(content: "Check the build in 10 minutes") }
                Item("Message from another chat") {
                    ChatNoteView(content: "<message from=\"abc\" title=\"Home battery research\">\nThe quotes are in. The cheapest installer is 14% under the others.\n</message>")
                }
                Item("Context compacted") { ContextCompactionLabel(summary: "Earlier we compared three batteries and settled on usable capacity as the main measure.") }
            })

            let askPrompt = AskUserPrompt(["questions": [
                ["id": "lang", "header": "Language", "question": "Which language should the tool be written in?",
                 "options": [["label": "Swift", "description": "Native, and matches the rest of the app"],
                             ["label": "Rust", "description": "Fast, with a larger toolchain"],
                             ["label": "Python", "description": "Quickest to write"]]],
                ["id": "size", "header": "Size", "question": "How big?", "options": [["label": "Small", "description": ""]]],
            ]])
            let form = ElicitationRequest([
                "server_name": "Tracker", "message": "A few details for the new issue.",
                "requestedSchema": ["properties": [
                    "name": ["type": "string", "title": "Title"],
                    "count": ["type": "integer", "title": "Estimate (days)", "default": 2],
                    "color": ["type": "string", "title": "Label", "enum": ["r", "g"], "enumNames": ["Bug", "Feature"]],
                    "urgent": ["type": "boolean", "title": "Urgent"],
                ], "required": ["name"]],
            ])
            try record("3-asks", Self.board("Approvals and questions", dark: dark) {
                Item("Approval, waiting") {
                    ApprovalCard(title: "Allow Web Search?", message: "", arguments: "{\n  \"query\": \"qwen4 xhigh latency\"\n}", allowForChat: {}) { _ in }
                }
                Item("Approval with a note (secrets)") {
                    ApprovalCard(title: "Use 2 secrets from 1Password?",
                                 message: "The values are sent to the model for this chat only. They aren't saved in the chat.",
                                 arguments: "Private/GitHub/token\nPrivate/OpenAI/key", argumentsLabel: "Secrets", allowForChat: {}) { _ in }
                }
                Item("Approval in a reply, as the server saved it") {
                    Self.row(Self.reply(output: [Self.thought("I need to run this command."),
                                                 Self.call("run_command", #"{"command":"rm -rf build/"}"#, status: "pending")], done: false))
                }
                Item("Confirmation from a tool") {
                    QuestionCard(question: PendingQuestion(messageId: nil, interactionId: nil, kind: .confirm, title: "Delete 3 files?",
                                                           message: "This removes them from the project folder.", arguments: nil, toolName: nil, reply: { _ in }),
                                 answer: { _ in })
                }
                Item("Input from a tool") {
                    QuestionCard(question: PendingQuestion(messageId: nil, interactionId: nil,
                                                           kind: .input(.init(placeholder: "Branch name", value: "")), title: "Which branch?",
                                                           message: "The tool needs a branch to push to.", arguments: nil, toolName: nil, reply: { _ in }),
                                 answer: { _ in })
                }
                Item("Question with choices") { AskUserCard(prompt: askPrompt, submit: { _ in }, cancel: {}) }
                Item("Form from a connector") { ElicitationCard(request: form, reply: { _ in }) }
            })

            let pages = ["https://www.lenovo.com/us/en/thinkpad", "https://www.apple.com/macbook-pro", "https://en.wikipedia.org/wiki/Laptop"]
            let sources: [JSONValue] = pages.map { page in
                ["source": ["name": .string(page)], "document": ["A passage from the page."],
                 "metadata": [["source": .string(page), "name": .string(page)]]]
            }
            var cited = Self.reply("Memory matters more than the processor for local models. [1][2] A ThinkPad with 64 GB runs mid-size models at a usable speed. [3]")
            cited.sources = sources
            var uncited = Self.reply("Memory matters more than the processor for local models.")
            uncited.sources = sources
            var failed = Self.reply("I started on the comparison, then")
            failed.error = "The server closed the connection."
            var follow = Self.reply("A heat pump is usually cheaper to run in Denver.")
            follow.followUps = ["What rebates apply in Colorado?", "How does it do below 0°F?"]
            var files = Self.reply("Here is the spreadsheet and the notes.")
            files.files = [["type": "file", "name": "battery-comparison.xlsx", "url": "/api/v1/files/1", "size": 48213],
                           ["type": "file", "name": "notes.md", "url": "/api/v1/files/2", "size": 2210]]
            let todos = ["List the three candidates", "Check prices", "Compare warranties", "Write the recommendation"].enumerated().map {
                TodoItem(id: "\($0)", content: $1, status: $0 < 1 ? "completed" : $0 == 1 ? "in_progress" : "pending")
            }
            try record("4-reply-parts", Self.board("Sources, cards, files and notices", dark: dark, wait: 1) {
                Item("Source chips in the text") { Self.row(cited) }
                Item("Source row under a reply that cites nothing inline") { Self.row(uncited) }
                Item("To-do list") { TodoListView(todos: todos) }
                Item("To-do list, in the toolbar") { TodoListView(todos: todos, inToolbar: true) }
                Item("Files on a reply") { Self.row(files) }
                Item("Follow-ups") { FollowUpsView(followUps: ["What rebates apply in Colorado?", "How does it do below 0°F?"]) { _ in } }
                Item("Error notice") { Self.row(failed) }
                Item("The person's message") { Self.row(Self.reply("Sure."), question: "Compare three home battery options for a 6 kW solar roof and recommend one.", showQuestion: true) }
            })
        }
    }
}

/// Three sidebar rows with the middle one picked.
private struct SidebarSample: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        List(selection: Binding<SidebarItem?>(get: { app.selection }, set: { app.selection = $0 })) {
            ForEach(["Heat pump vs gas furnace", "Tallest Mountains", "Email to Landlord"], id: \.self) { title in
                Text(title).tag(SidebarItem.chat(title)).themedSidebarRow(.chat(title))
            }
        }
        .listStyle(.sidebar)
        .onAppear { app.selection = .chat("Tallest Mountains") }
    }
}
#endif
