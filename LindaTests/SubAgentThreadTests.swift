import Foundation
import Testing
@testable import Linda

/// A chat's sub-agent threads as Open WebUI 0.14.1 lists them (`GET /api/v1/chats/{id}/children`), a running
/// `delegate_task` call matched to its thread by title, and the list merged with what the replies show.
struct SubAgentThreadTests {
    private func call(_ args: String) -> JSONValue {
        .object(["type": .string("function_call"), "name": .string("delegate_task"), "call_id": .string("c"),
                 "arguments": .string(args)])
    }

    private func child(_ id: String, _ title: String, _ status: String = "running", type: String = "subagent") -> ChatChild {
        ChatChild(id: id, title: title, type: type, status: status, createdAt: 0)
    }

    @Test func childrenDecodeFromTheServer() throws {
        let json = #"""
        [{"id":"s2","title":"Check logs","type":"subagent","status":"waiting","created_at":20,"due_at":null},
         {"id":"p1","title":"npm test","type":"process","status":"running","created_at":10}]
        """#
        let children = try JSONDecoder().decode([ChatChild].self, from: Data(json.utf8))
        #expect(children.map(\.id) == ["s2", "p1"])
        #expect(children[0].isSubAgent && children[0].isActive && children[0].createdAt == 20)
        #expect(!children[1].isSubAgent)
    }

    @Test func serverTitleIsTheTitleOrTaskCollapsedAndCut() {
        #expect(SubAgentThread.serverTitle(of: call(#"{"title":"  Scan   the\nlogs ","task":"x"}"#)) == "Scan the logs")
        #expect(SubAgentThread.serverTitle(of: call(#"{"title":"","task":"Read\tthe README"}"#)) == "Read the README")
        let long = String(repeating: "word ", count: 30)
        #expect(SubAgentThread.serverTitle(of: call(#"{"task":"\#(long)"}"#)).count == 60)
    }

    @Test func runningCallsTakeTheirThreadsByTitleOldestFirst() {
        // Newest first, as the server lists them.
        let children = [child("s3", "Other"), child("s2", "Scan"), child("s1", "Scan"), child("s0", "Done one", "done")]
        let calls = [
            SubAgentThread.Call(callId: "a", title: "Done one", chatId: "s0"),
            SubAgentThread.Call(callId: "b", title: "Scan", chatId: nil),
            SubAgentThread.Call(callId: "c", title: "Scan", chatId: nil),
            SubAgentThread.Call(callId: "d", title: "Missing", chatId: nil),
        ]
        let chats = SubAgentThread.runningCallChats(calls, children: children)
        #expect(chats == ["b": "s1", "c": "s2"])
    }

    @Test func aThreadNamedByAResultIsNotTakenByARunningCall() {
        let calls = [SubAgentThread.Call(callId: "a", title: "Scan", chatId: "s1"),
                     SubAgentThread.Call(callId: "b", title: "Scan", chatId: nil)]
        #expect(SubAgentThread.runningCallChats(calls, children: [child("s1", "Scan")]).isEmpty)
    }

    @Test func mergeTakesTheServersStatusAndAddsItsThreads() {
        let local = [SubAgentThread(id: "s1", title: "Background", status: .running),
                     SubAgentThread(id: "s2", title: "Finished", status: .failed)]
        let children = [child("s4", "New", "waiting"), child("p", "cmd", type: "process"),
                        child("s2", "Finished", "done"), child("s1", "Background", "done"), child("s3", "Working")]
        let merged = SubAgentThread.merged(local, children: children)
        #expect(merged.map(\.id) == ["s1", "s2", "s3", "s4"])
        #expect(merged.map(\.status) == [.done, .failed, .running, .waiting])
        #expect(merged.filter(\.isActive).map(\.id) == ["s3", "s4"])
    }

    /// Open WebUI marks a `delegate_task` call completed once its arguments are in, before the sub-agent
    /// starts: without a result the call still works while its reply does, or while its thread runs.
    @Test func aCallWithoutAResultWorksWhileItsReplyOrThreadDoes() {
        func state(_ result: String? = nil, item: String? = "completed", live: Bool = true, thread: ChatChild? = nil,
                   listed: Bool = true) -> SubAgent.CallState {
            SubAgent.callState(result: result, itemStatus: item, replyLive: live, thread: thread, native: true, threadsListed: listed)
        }
        #expect(state(thread: child("s1", "Scan")) == .working)
        #expect(state(live: false, thread: child("s1", "Scan")) == .working)
        #expect(state(thread: child("s1", "Scan", "waiting")) == .waiting)
        // No thread yet, past the server's "Running at once" limit: queued; on servers without threads, working.
        #expect(state() == .queued)
        #expect(state(listed: false) == .working)
        // The reply ended without the call's result.
        #expect(state(live: false) == .stopped)
        #expect(state(item: "failed") == .failed)
        #expect(state(item: "incomplete") == .stopped)
        #expect(state("Subagent chat: s1\n\nAll good.") == .done)
        #expect(state("Error: boom\nSubagent chat: s1") == .failed)
        let dispatched = #"{"status":"dispatched","subagent_chat_id":"s1"}"#
        #expect(state(dispatched, live: false) == .background)
        #expect(state(dispatched, live: false, thread: child("s1", "Scan", "done")) == .done)
    }

    /// Four calls under a limit of two: the server lists two threads, the other two calls are queued.
    @Test func callsWithoutAThreadYetAreQueued() {
        let calls = ["1-5", "6-10", "11-15", "16-18"].map { SubAgentThread.Call(callId: $0, title: "Verify \($0)", chatId: nil) }
        let children = [child("b", "Verify 11-15"), child("a", "Verify 1-5")]
        let local = SubAgentThread.merged([], children: children)
        let all = SubAgentThread.queued(local, pending: calls.map { ($0, "qwen") }, calls: calls, children: children)
        #expect(all.map(\.id) == ["a", "b", "queued:6-10", "queued:16-18"])
        #expect(all.map(\.status) == [.running, .running, .queued, .queued])
        #expect(all.allSatisfy { $0.modelId == "qwen" && $0.isActive })
        #expect(all.map(\.hasChat) == [true, true, false, false])
        // A server that lists no threads: nothing is made up.
        #expect(SubAgentThread.queued([], pending: calls.map { ($0, nil) }, calls: calls, children: []).isEmpty)
    }
}

/// A second regular chat beside the current one (Open WebUI's split screen), in the sub-agent panel.
@MainActor
struct SplitViewTests {
    @Test func aSplitChatStaysBesideOtherPagesButNotItself() {
        let split = SubAgentPanelState.split("b")
        #expect(SubAgentPanelState.kept(split, selecting: .chat("c")) == split)
        #expect(SubAgentPanelState.kept(split, selecting: .newChat) == split)
        // Opened in the main column (Open as Chat): it leaves the panel.
        #expect(SubAgentPanelState.kept(split, selecting: .chat("b")) == nil)
        // Sub-agents belong to the chat they were opened from.
        #expect(SubAgentPanelState.kept(SubAgentPanelState(parentChatId: "a", threadId: "t"), selecting: .chat("c")) == nil)
        #expect(SubAgentPanelState.kept(nil, selecting: .chat("c")) == nil)
    }

    @Test func openInSplitViewTogglesAndSkipsTheChatAlreadyOpen() {
        let app = AppModel()
        app.selection = .chat("a")
        #expect(!app.canSplit("a"))
        app.toggleSplitChat("a")
        #expect(app.openSubAgents == nil)
        app.toggleSplitChat("b")
        #expect(app.openSubAgents == .split("b"))
        #expect(app.openSubAgents?.parentChatId == nil)
        // Another chat in the main column keeps it beside.
        app.selection = .chat("c")
        #expect(app.openSubAgents == .split("b"))
        // Opening it in the main column takes it out of the panel.
        app.selection = .chat("b")
        #expect(app.openSubAgents == nil)
        app.selection = .chat("a")
        app.toggleSplitChat("b")
        app.toggleSplitChat("b")
        #expect(app.openSubAgents == nil)
    }

    @Test func theToolbarButtonOpensAnEmptyPaneThatADroppedChatFills() {
        let app = AppModel()
        app.selection = .chat("a")
        app.toggleSplitView()
        #expect(app.isSplit && app.openSubAgents == .split(nil))
        // The empty pane stays while other chats open in the main column.
        app.selection = .chat("c")
        #expect(app.openSubAgents == .split(nil))
        // Only sidebar chat rows drop; the chat in the main column is skipped for the next one dragged with it.
        #expect(!app.dropIntoSplit(["some text"]))
        #expect(!app.dropIntoSplit([SidebarDrag.payload("c")]))
        #expect(app.openSubAgents == .split(nil))
        #expect(app.dropIntoSplit([SidebarDrag.payload("c"), SidebarDrag.payload("b")]))
        #expect(app.openSubAgents == .split("b"))
        // Another drop replaces it; the toolbar button closes the pane.
        #expect(app.dropIntoSplit([SidebarDrag.payload("d")]))
        #expect(app.openSubAgents == .split("d"))
        app.toggleSplitView()
        #expect(app.openSubAgents == nil && !app.isSplit)
    }

    @Test func splitOnNewChatOpensASecondNewChatThatFollowsItsSave() {
        let app = AppModel()
        app.newChat()
        app.toggleSplitView(onNewChat: true)
        #expect(app.openSubAgents == .splitNew && app.isSplit)
        #expect(app.splitDraft?.chatId == nil && app.splitDraft !== app.draft)
        // The main new chat saved: the second one stays beside.
        let first = app.splitDraft
        app.selection = .chat("main")
        #expect(app.openSubAgents == .splitNew && app.splitDraft === first)
        // The second one saved: it stays beside as that chat, in the controller it streams in.
        let beside = ChatController(app: app, chatId: "second")
        app.splitDraft = beside
        app.register(beside)
        #expect(app.openSubAgents == .split("second") && app.splitDraft == nil)
        #expect(app.loadedController(for: "second") === beside)
        // Closing the pane drops an unsaved second chat.
        app.toggleSplitView()
        app.newChat()
        app.toggleSplitView(onNewChat: true)
        #expect(app.splitDraft != nil)
        app.openSubAgents = nil
        #expect(app.splitDraft == nil)
    }

    /// A thread shows the model its own chat ran on, whatever the call named.
    @Test func threadsTakeTheModelTheirChatRanOn() {
        let threads = [SubAgentThread(id: "s1", title: "Scan", status: .done, modelId: "lead"),
                       SubAgentThread(id: "s2", title: "Read", status: .running, modelId: nil)]
        let shown = SubAgentThread.withModels(threads, ran: ["s1": "glimmer"])
        #expect(shown.map(\.modelId) == ["glimmer", nil])
        #expect(SubAgentThread.withModels(threads, ran: [:]) == threads)
    }

    @Test func aChatRecordNamesItsModel() {
        let made: JSONValue = ["chat": ["models": ["glimmer"], "history": ["currentId": "a", "messages": ["a": ["model": "other"]]]]]
        #expect(ChatController.model(ofChatRecord: made) == "glimmer")
        let older: JSONValue = ["chat": ["history": ["currentId": "a", "messages": ["a": ["model": "nemo"]]]]]
        #expect(ChatController.model(ofChatRecord: older) == "nemo")
        #expect(ChatController.model(ofChatRecord: ["chat": [:]]) == nil)
    }

    /// The guide Linda sends with a turn: how to write a reply always, sub-agents only where the server has them, the
    /// machine's tools only on a machine.
    @Test func agentGuideFollowsTheChat() {
        // Every chat gets the part on laying out a reply, and only that when it has no sub-agents or machine.
        #expect(AgentGuide.text(subAgents: false, machine: false) == AgentGuide.writing)
        #expect(AgentGuide.writing.contains("plain paragraphs") && AgentGuide.writing.contains("bold line as a heading"))
        let lead = AgentGuide.text(subAgents: true, machine: false)
        #expect(lead.hasPrefix(AgentGuide.writing))
        #expect(lead.contains("background to false") && lead.contains("model_id") && lead.contains("header line"))
        #expect(!lead.contains("display_file"))
        let machine = AgentGuide.text(subAgents: false, machine: true)
        #expect(machine.contains("display_file") && machine.contains("PageDown") && !machine.contains("delegate_task"))
    }
}
