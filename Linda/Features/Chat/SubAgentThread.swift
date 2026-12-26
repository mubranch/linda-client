import Foundation

/// One sub-agent's own chat, as listed in the side panel: what it was asked, how it went, and its chat id.
struct SubAgentThread: Identifiable, Hashable {
    /// `waiting`: it asked the person something and waits for the answer. `queued`: its call waits for a
    /// free place under the server's "Running at once" limit and has no chat yet.
    enum Status: Hashable { case queued, running, waiting, done, failed, stopped }

    /// The sub-agent's chat id on the server.
    var id: String
    var title: String
    var status: Status
    var modelId: String?
    var duration: String?

    var isRunning: Bool { status == .running }
    /// Still going: queued, working, or waiting for the person's answer.
    var isActive: Bool { status == .queued || status == .running || status == .waiting }
    /// It has a chat of its own to open (a queued call has none yet).
    var hasChat: Bool { status != .queued }

    /// "564.4s" as "9m 24s", to show how long a thread ran.
    static func formatted(_ duration: String) -> String? {
        guard !duration.isEmpty else { return nil }
        guard let seconds = Double(duration.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) else { return duration }
        return Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }

    /// The sub-agents a chat started, oldest first: each `delegate_task` call with a chat of its own,
    /// updated by the reports background sub-agents leave when they finish.
    static func threads(in chat: ChatController) -> [SubAgentThread] {
        var threads: [SubAgentThread] = []
        // Calls still without a result while their reply is written: their chats are found among the server's
        // threads by title, and those not found yet are queued.
        var pending: [(call: Call, modelId: String?)] = []
        var calls: [Call] = []
        func upsert(_ thread: SubAgentThread) {
            if let index = threads.firstIndex(where: { $0.id == thread.id }) {
                threads[index].status = thread.status
                if threads[index].title.isEmpty { threads[index].title = thread.title }
                if let duration = thread.duration { threads[index].duration = duration }
            } else {
                threads.append(thread)
            }
        }
        for message in chat.path {
            if message.isSubAgentReport {
                for report in SubAgent.reports(in: message.content) where !report.chatId.isEmpty {
                    let status: Status = switch report.status {
                    case "completed": .done
                    case "interrupted": .stopped
                    default: .failed
                    }
                    upsert(SubAgentThread(id: report.chatId, title: report.title, status: status,
                                          duration: formatted(report.duration)))
                }
                continue
            }
            for item in message.output where SubAgent.isCall(item) && SubAgent.source(of: item["name"]?.string ?? "") == .native {
                let callId = item["call_id"]?.string ?? item["id"]?.string ?? ""
                let result = SubAgent.output(for: item, in: message.output)
                let call = Call(callId: callId, title: serverTitle(of: item), chatId: result.flatMap(SubAgent.chatId))
                calls.append(call)
                if result == nil, !message.done, !["failed", "incomplete", "cancelled"].contains(item["status"]?.string ?? "") {
                    pending.append((call, SubAgent.json(item["arguments"])?["model_id"]?.string ?? message.model))
                }
                guard let result, let id = SubAgent.chatId(in: result) else { continue }
                let json = SubAgent.json(.string(result))
                let status: Status = if json?["status"]?.string == "dispatched" { .running }
                    else if result.hasPrefix("Error") || json?["error"] != nil { .failed }
                    else { .done }
                upsert(SubAgentThread(id: id, title: SubAgent.tasks(item).first?.title ?? "", status: status,
                                      modelId: SubAgent.json(item["arguments"])?["model_id"]?.string ?? message.model))
            }
        }
        let all = queued(merged(threads, children: chat.children), pending: pending, calls: calls, children: chat.children)
        return withModels(all, ran: chat.childModels).map { thread in
            var thread = thread
            if thread.title.isEmpty { thread.title = "Sub-agent" }
            return thread
        }
    }

    /// The threads with the model each one's own chat ran on (`ran`, by chat id), which wins over the call's
    /// `model_id` and the lead's model: a call that names no model runs on whatever the server picks.
    static func withModels(_ threads: [SubAgentThread], ran: [String: String]) -> [SubAgentThread] {
        guard !ran.isEmpty else { return threads }
        return threads.map { thread in
            guard let model = ran[thread.id] else { return thread }
            var thread = thread
            thread.modelId = model
            return thread
        }
    }
}

extension SubAgentThread {
    /// The chat's threads with what the server says of them (`children`, newest first): the server's
    /// running or waiting wins, a thread it calls done and the chat still shows running is done, and its
    /// sub-agents the chat doesn't show yet (one still working, whose call has no result) are added.
    static func merged(_ local: [SubAgentThread], children: [ChatChild]) -> [SubAgentThread] {
        var threads = local
        for child in children.reversed() where child.isSubAgent {
            let status: Status? = switch child.status {
            case "waiting": .waiting
            case "running": .running
            default: nil
            }
            if let index = threads.firstIndex(where: { $0.id == child.id }) {
                if let status { threads[index].status = status }
                else if threads[index].isActive { threads[index].status = .done }
                if threads[index].title.isEmpty { threads[index].title = child.title }
            } else {
                threads.append(SubAgentThread(id: child.id, title: child.title, status: status ?? .done))
            }
        }
        return threads
    }

    /// The threads with the calls still waiting for their result added: a call whose thread the server
    /// lists takes its model, and a call with none yet is queued (the server makes a sub-agent's chat only
    /// once it has a place under "Running at once"). Only for servers that list threads.
    static func queued(_ threads: [SubAgentThread], pending: [(call: Call, modelId: String?)], calls: [Call],
                       children: [ChatChild]) -> [SubAgentThread] {
        guard children.contains(where: \.isSubAgent) else { return threads }
        var all = threads
        let chats = runningCallChats(calls, children: children)
        for (call, modelId) in pending {
            if let id = chats[call.callId] {
                if let index = all.firstIndex(where: { $0.id == id }), all[index].modelId == nil { all[index].modelId = modelId }
            } else {
                all.append(SubAgentThread(id: "queued:\(call.callId)", title: call.title, status: .queued, modelId: modelId))
            }
        }
        return all
    }

    /// The title Open WebUI gives a `delegate_task` call's chat: its title, or else its task, with runs of
    /// whitespace made one space, cut to 60 characters.
    static func serverTitle(of item: JSONValue) -> String {
        let args = SubAgent.json(item["arguments"])
        var words = (args?["title"]?.string ?? "").split(whereSeparator: \.isWhitespace)
        if words.isEmpty { words = (args?["task"]?.string ?? "").split(whereSeparator: \.isWhitespace) }
        return String(words.joined(separator: " ").prefix(60))
    }

    struct Call: Hashable {
        var callId: String
        var title: String
        /// From the call's result, once it has one.
        var chatId: String?
    }

    /// The chats of `delegate_task` calls still without a result, by call id. The server makes a sub-agent's
    /// chat as the call starts but names it only in the result, so each such call (oldest first) takes the
    /// oldest sub-agent thread with its title that no other call has.
    static func runningCallChats(_ calls: [Call], children: [ChatChild]) -> [String: String] {
        let known = Set(calls.compactMap(\.chatId))
        var free = children.reversed().filter { $0.isSubAgent && !known.contains($0.id) }
        var chats: [String: String] = [:]
        for call in calls where call.chatId == nil {
            guard let index = free.firstIndex(where: { $0.title == call.title }) else { continue }
            chats[call.callId] = free.remove(at: index).id
        }
        return chats
    }
}

/// One of a chat's threads as the server lists them (`GET /api/v1/chats/{id}/children`).
struct ChatChild: Decodable, Hashable, Sendable {
    var id: String
    var title: String
    /// subagent, process or timer.
    var type: String
    /// waiting, running, scheduled or done.
    var status: String
    var createdAt: Int?
    var dueAt: Int?

    enum CodingKeys: String, CodingKey {
        case id, title, type, status
        case createdAt = "created_at"
        case dueAt = "due_at"
    }

    var isSubAgent: Bool { type == "subagent" }
    var isActive: Bool { status != "done" }
}

/// What the sub-agent panel shows: the list of a chat's sub-agents, one of their threads, or (split
/// view) a second regular chat beside the one in the main column.
struct SubAgentPanelState: Hashable {
    /// The chat whose sub-agents are listed.
    var parentChatId: String?
    /// The thread open in the panel; nil shows the list.
    var threadId: String?
    /// A regular chat opened beside the current one, as Open WebUI's split screen: no list to go back
    /// to, and it stays open while other chats are opened in the main column.
    var isSplit = false
    /// A new chat beside the New chat page (Split View pressed there), so two fresh prompts can start side
    /// by side; it becomes `.split(id)` once its first message saves it.
    var isNew = false

    /// A new, empty chat beside the New chat page.
    static var splitNew: SubAgentPanelState { SubAgentPanelState(isSplit: true, isNew: true) }

    /// A second chat beside the current one; nil for the empty pane waiting for a chat dropped on it.
    static func split(_ chatId: String?) -> SubAgentPanelState {
        SubAgentPanelState(threadId: chatId, isSplit: true)
    }

    /// What's left in the panel when `selection` opens in the main column: a split chat stays beside the
    /// newly opened page (unless that page is the split chat itself, which then leaves the panel);
    /// sub-agents belong to the chat they were opened from and close.
    static func kept(_ state: SubAgentPanelState?, selecting selection: SidebarItem?) -> SubAgentPanelState? {
        guard let state, state.isSplit else { return nil }
        if let id = state.threadId, selection == .chat(id) { return nil }
        return state
    }
}

extension AppModel {
    /// Opens a sub-agent's thread beside the current chat.
    func openSubAgentThread(_ chatId: String) {
        openSubAgents = SubAgentPanelState(parentChatId: currentChatId, threadId: chatId)
    }

    /// Opens a regular chat beside the current one (split view), or closes it when it's already there.
    func toggleSplitChat(_ chatId: String) {
        if openSubAgents == .split(chatId) { openSubAgents = nil; return }
        guard currentChatId != chatId else { return }
        openSubAgents = .split(chatId)
    }

    /// Whether a chat can open beside the current page: not the chat already in the main column.
    func canSplit(_ chatId: String) -> Bool { selection != .chat(chatId) }

    /// Whether the window is split, with a chat beside the current one or the empty pane waiting for one.
    var isSplit: Bool { openSubAgents?.isSplit == true }

    /// The toolbar's Split View button: on an open chat it splits the window with an empty pane to drop a
    /// chat on; on the New chat page, with a second new chat, so two fresh prompts start side by side.
    /// Pressed again it closes the pane (and the chat in it).
    func toggleSplitView(onNewChat: Bool = false) {
        if isSplit {
            openSubAgents = nil
            splitDraft = nil
        } else if onNewChat {
            splitDraft = ChatController(app: self)
            openSubAgents = .splitNew
        } else {
            openSubAgents = .split(nil)
        }
    }

    /// Chats dragged from the sidebar and dropped on the split pane: the first one that isn't the chat in
    /// the main column opens there. False when none could, so the drop is refused.
    @discardableResult
    func dropIntoSplit(_ items: [String]) -> Bool {
        guard let id = SidebarDrag.chatIds(items).first(where: canSplit) else { return false }
        openSubAgents = .split(id)
        return true
    }

    /// Shows the current chat's sub-agents in the side panel.
    func showSubAgents() {
        openSubAgents = SubAgentPanelState(parentChatId: currentChatId)
    }
}
