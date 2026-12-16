import Foundation

/// A file or Knowledge collection attached to the next message.
struct Attachment: Identifiable, Hashable {
    enum Kind: Hashable { case file, collection }
    enum Status: Hashable { case uploading, processing, ready, failed(String) }

    var id = UUID()
    var kind: Kind
    var name: String
    var serverId: String?
    var size: Int?
    /// For images, so Open WebUI passes them to the model as pictures.
    var contentType: String?
    var status: Status

    var isReady: Bool { status == .ready }

    var payload: JSONValue? {
        guard let serverId, isReady else { return nil }
        var object: [String: JSONValue] = [
            "type": kind == .file ? "file" : "collection",
            "id": .string(serverId),
            "name": .string(name),
        ]
        if let size { object["size"] = .number(Double(size)) }
        if let contentType {
            object["content_type"] = .string(contentType)
            object["url"] = .string(serverId)   // as Open WebUI's composer sends uploaded files
        }
        return .object(object)
    }
}

/// One conversation: its message tree, the visible branch and the reply being streamed.
@Observable
final class ChatController: Identifiable {
    let id = UUID()
    private(set) var chatId: String?
    var title: String = "New chat"
    /// Per-chat switches from the composer's tools menu.
    var webSearch = false { didSet { saveTools() } }
    var toolIds: Set<String> = [] { didSet { saveTools() } }
    /// The model's own tools the person switched off in this chat.
    var toolsOff: Set<String> = [] { didSet { saveTools() } }

    /// Tools for a reply: the ones switched on here plus the model's own, less any switched off.
    func activeToolIds(model: String) -> Set<String> {
        let defaults = Set(app?.models.first { $0.id == model }?.toolIds ?? [])
        return toolIds.union(defaults.subtracting(toolsOff))
    }

    func setTool(_ id: String, on: Bool) {
        if on { toolIds.insert(id); toolsOff.remove(id) } else { toolIds.remove(id); toolsOff.insert(id) }
    }
    var machineId: String? { didSet { saveTools() } }
    var filterIds: Set<String> = [] { didSet { saveTools() } }
    /// The model's default filters the person switched off in this chat.
    var filtersOff: Set<String> = [] { didSet { saveTools() } }
    private var restoringTools = false

    /// Switchable filters for a reply: the ones switched on here plus the model's defaults, less any
    /// switched off, limited to filters the model offers (as Open WebUI's composer keeps them).
    func activeFilterIds(model: String) -> Set<String> {
        guard let info = app?.models.first(where: { $0.id == model }) else { return filterIds }
        let offered = Set(info.filters.map(\.id))
        return filterIds.union(Set(info.defaultFilterIds).subtracting(filtersOff)).intersection(offered)
    }

    func setFilter(_ id: String, on: Bool) {
        if on { filterIds.insert(id); filtersOff.remove(id) } else { filterIds.remove(id); filtersOff.insert(id) }
    }

    /// The chat's tool switches are kept on this device, so they survive a relaunch.
    private func saveTools() {
        guard let chatId, !restoringTools else { return }
        ChatTools.save(chatId, ChatTools(webSearch: webSearch, toolIds: toolIds, toolsOff: toolsOff,
                                         machineId: machineId, filterIds: filterIds, filtersOff: filtersOff))
    }

    private func restoreTools() {
        guard let chatId, let saved = ChatTools.load(chatId) else { return }
        restoringTools = true
        webSearch = saved.webSearch
        toolIds = saved.toolIds
        toolsOff = saved.toolsOff
        machineId = saved.machineId
        filterIds = saved.filterIds
        filtersOff = saved.filtersOff ?? []
        restoringTools = false
        #if DEBUG
        if ProcessInfo.processInfo.environment["LINDA_TOOLS_LOG"] != nil {
            print("LINDA tools restored", chatId, saved.machineId ?? "-", saved.toolIds.sorted(), saved.webSearch)
        }
        #endif
    }
    /// A question a tool is waiting on (approve a call, or type an answer).
    private(set) var pendingQuestion: PendingQuestion?
    /// Tools the person allowed for the rest of this chat; their calls are approved without asking.
    private(set) var allowedTools: Set<String> = []
    private var resolvingCalls: Set<String> = []
    /// Replies the person stopped.
    private(set) var stopped: Set<String> = []
    /// Replies whose end arrived here; a reload that hasn't caught up doesn't make them run again.
    private var finished: Set<String> = []
    /// Messages sent from here that the server hasn't returned in a load yet.
    private var unsynced: Set<String> = []
    /// The reply of the turn last started here, kept on screen even if a reload says otherwise.
    private var lastTurnReplyId: String?
    /// A Stop still telling the server; the next turn waits for it, so it can't cancel the new reply.
    private var stopping: Task<Void, Never>?
    /// The latest turn on its way to the server (until the server takes it).
    private var turnRequest: Task<Void, Never>?
    /// Server runs generating the current reply, from the completion response. Stop cancels them.
    private var runIds: [String] = []
    private(set) var messages: [String: ChatMessage] = [:]
    private(set) var currentId: String?
    private(set) var isLoading = false
    private(set) var streamingMessageId: String?
    /// A cancelled request (a view went away, or a newer load replaced it) is not an error worth showing.
    var lastError: String? {
        didSet { if let lastError, ErrorText.isCancellation(lastError) { self.lastError = nil } }
    }

    /// Called when a reply finishes, so lists and titles can refresh.
    var onReplyFinished: ((ChatController) -> Void)?

    private weak var app: AppModel?

    /// Whether this chat may use secrets from the 1Password vault. Off unless switched on for the chat.
    var onePassword = false {
        didSet { if let chatId { OnePasswordChats.set(chatId, onePassword) } }
    }
    /// Secrets the model asked for in its last reply, waiting for the person's yes.
    private(set) var secretRequest: SecretRequest?
    /// Values the person approved for this chat. Kept in memory only, and sent to the model
    /// with each turn without being saved in the chat.
    private var grantedSecrets: [String: String] = [:]
    private var secretsAllowedForChat = false
    private var lastCodeInterpreter = false

    struct SecretRequest: Equatable {
        var messageId: String
        var references: [String]
    }

    init(app: AppModel, chatId: String? = nil) {
        self.app = app
        self.chatId = chatId
        if let chatId { onePassword = OnePasswordChats.isOn(chatId) }
        restoreTools()
    }

    var isStreaming: Bool { streamingMessageId != nil }

    /// A message written while a reply was still coming; it is sent when the reply finishes.
    struct Queued: Identifiable, Hashable {
        let id = UUID()
        var text: String
        var attachments: [Attachment]
        var model: String
        var codeInterpreter: Bool
    }
    /// Messages waiting to send, in order. Stopping a reply holds them until the person sends again.
    var queued: [Queued] = []
    var queueHeld = false

    func enqueue(_ text: String, attachments: [Attachment], model: String, codeInterpreter: Bool) {
        queued.append(Queued(text: text, attachments: attachments, model: model, codeInterpreter: codeInterpreter))
        queueHeld = false
    }

    /// Sends the next waiting message, if no reply is coming.
    func sendNextQueued() async {
        guard !isStreaming, !queued.isEmpty else { return }
        queueHeld = false
        let next = queued.removeFirst()
        await send(next.text, attachments: next.attachments, model: next.model, codeInterpreter: next.codeInterpreter)
    }
    var isEmpty: Bool { messages.isEmpty }

    /// Messages on the visible branch, oldest first.
    var path: [ChatMessage] {
        var result: [ChatMessage] = []
        var cursor = currentId
        while let id = cursor, let message = messages[id] {
            result.append(message)
            cursor = message.parentId
        }
        return result.reversed()
    }

    /// Branch position of a message among its siblings, e.g. (2, 3).
    func branchPosition(of message: ChatMessage) -> (index: Int, count: Int) {
        let siblings = siblings(of: message)
        return ((siblings.firstIndex(of: message.id) ?? 0) + 1, siblings.count)
    }

    private func siblings(of message: ChatMessage) -> [String] {
        if let parent = message.parentId, let p = messages[parent] { return p.childrenIds }
        return messages.values.filter { $0.parentId == nil }.sorted { ($0.timestamp ?? 0) < ($1.timestamp ?? 0) }.map(\.id)
    }

    func switchBranch(of message: ChatMessage, by delta: Int) {
        let siblings = siblings(of: message)
        guard let i = siblings.firstIndex(of: message.id) else { return }
        let target = siblings[(i + delta + siblings.count) % siblings.count]
        var leaf = target
        while let next = messages[leaf]?.childrenIds.last { leaf = next }
        currentId = leaf
    }

    // MARK: Loading

    func load() async {
        guard let chatId, let api = app?.api else { return }
        isLoading = messages.isEmpty
        defer { isLoading = false }
        do {
            let record = try await api.chat(chatId)
            apply(record)
        } catch {
            lastError = error.localizedDescription
        }
        await settleUnfinishedReplies()
    }

    /// Replies saved as unfinished: the current one is shown as streaming when the server still runs
    /// it (started earlier, or on another device), so Stop is there for it; any other one ended without
    /// a final save (stopped, or the server restarted) and is shown as finished, with nothing spinning.
    private func settleUnfinishedReplies() async {
        let running: Set<String> = streamingMessageId.map { [$0] } ?? []
        guard !ChatHistoryMerge.abandoned(in: messages, except: running).isEmpty,
              let chatId, let api = app?.api,
              let runs: JSONValue = try? await api.get("/api/v1/chats/\(chatId)/runs") else { return }
        let ids = runs["run_ids"]?.array?.compactMap(\.string) ?? []
        if !ids.isEmpty, streamingMessageId == nil, let id = currentId, let reply = messages[id],
           reply.role == "assistant", !reply.done, !stopped.contains(id) {
            runIds = ids
            streamingMessageId = id
        }
        let live: Set<String> = streamingMessageId.map { [$0] } ?? []
        for id in ChatHistoryMerge.abandoned(in: messages, except: live) {
            messages[id]?.markStopped()
        }
    }

    private func apply(_ record: ChatRecord) {
        title = record.title
        var loaded: [String: ChatMessage] = [:]
        for (_, value) in record.chat["history"]?["messages"]?.object ?? [:] {
            if let message = ChatMessage(json: value) { loaded[message.id] = message }
        }
        unsynced.subtract(loaded.keys)
        messages = ChatHistoryMerge.merge(server: loaded, local: messages, stopped: stopped,
                                          finished: finished, unsynced: unsynced)
        let serverCurrent = record.chat["history"]?["currentId"]?.string
        if let streaming = streamingMessageId, messages[streaming] != nil {
            currentId = streaming
        } else if let mine = lastTurnReplyId, currentId == mine, messages[mine] != nil {
            // The turn just taken here stays in view, even when the server's pointer lags behind it.
        } else if let serverCurrent, messages[serverCurrent] != nil {
            currentId = serverCurrent
        }
        if let streaming = streamingMessageId, messages[streaming]?.done == true {
            streamingMessageId = nil
        }
    }

    // MARK: Sending

    func send(_ text: String, attachments: [Attachment], model: String, codeInterpreter: Bool) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }
        let files = attachments.compactMap(\.payload)
        let user = ChatMessage(id: UUID().uuidString.lowercased(), parentId: currentId, role: "user",
                               content: trimmed, files: files)
        await start(user: user, isNewUserMessage: true, model: model, codeInterpreter: codeInterpreter, files: files)
    }

    /// Asks for another reply to the same question (a new branch).
    func regenerate(_ reply: ChatMessage, model: String? = nil, codeInterpreter: Bool) async {
        guard let parent = reply.parentId, let user = messages[parent], !isStreaming else { return }
        await start(user: user, isNewUserMessage: false, model: model ?? reply.model ?? app?.selectedModelId ?? "",
                    codeInterpreter: codeInterpreter, files: user.files)
    }

    /// Sends an edited copy of a question as a new branch.
    func edit(_ message: ChatMessage, newText: String, model: String, codeInterpreter: Bool) async {
        let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isStreaming else { return }
        let user = ChatMessage(id: UUID().uuidString.lowercased(), parentId: message.parentId, role: "user",
                               content: trimmed, files: message.files)
        await start(user: user, isNewUserMessage: true, model: model, codeInterpreter: codeInterpreter, files: message.files)
    }

    private func start(user: ChatMessage, isNewUserMessage: Bool, model: String, codeInterpreter: Bool,
                       files: [JSONValue]) async {
        guard app?.api != nil else { return }
        lastError = nil
        let replyId = UUID().uuidString.lowercased()
        secretRequest = nil

        // Show the turn right away; the server's copy replaces it when the reply ends.
        var userMessage = user
        if isNewUserMessage {
            if let parent = user.parentId { messages[parent]?.childrenIds.append(user.id) }
            userMessage.childrenIds = [replyId]
        } else {
            userMessage.childrenIds.append(replyId)
        }
        messages[user.id] = userMessage
        messages[replyId] = ChatMessage(id: replyId, parentId: user.id, role: "assistant", content: "",
                                        model: model, done: false)
        currentId = replyId
        streamingMessageId = replyId
        lastTurnReplyId = replyId
        unsynced.formUnion(isNewUserMessage ? [user.id, replyId] : [replyId])
        runIds = []
        let turn = path.dropLast()

        // One turn reaches the server at a time: an earlier turn stopped before the server answered
        // cancels its run first, and so does a Stop still telling the server, so neither cancels this reply.
        let earlier = [turnRequest, stopping].compactMap { $0 }
        let work = Task { [weak self] in
            for task in earlier { await task.value }
            await self?.request(user: user, replyId: replyId, turn: Array(turn), model: model,
                                codeInterpreter: codeInterpreter, files: files)
        }
        turnRequest = work
        await work.value
        if turnRequest == work { turnRequest = nil }
    }

    /// Sends a turn shown by `start` to the server.
    private func request(user: ChatMessage, replyId: String, turn: [ChatMessage], model: String,
                         codeInterpreter: Bool, files: [JSONValue]) async {
        guard let app, let api = app.api, !stopped.contains(replyId) else { return }
        await app.socket.waitUntilConnected()

        var history = turn.map { m -> JSONValue in
            ["role": .string(m.role), "content": .string(m.isUser ? m.content : m.text)]
        }
        if history.isEmpty { history = [["role": "user", "content": .string(user.content)]] }
        // Tells the model how to write documents the app opens beside the chat (Open WebUI merges it
        // with the model's own system prompt).
        lastCodeInterpreter = codeInterpreter
        if onePassword, app.secrets.hasToken {
            await addSecrets(to: &history)
        }

        var userPayload: [String: JSONValue] = [
            "id": .string(user.id),
            "parentId": user.parentId.map { .string($0) } ?? .null,
            "childrenIds": [],
            "role": "user",
            "content": .string(user.content),
            "timestamp": .number(Double(Int(Date().timeIntervalSince1970))),
            "models": [.string(model)],
        ]
        if !files.isEmpty { userPayload["files"] = .array(files) }

        var body: [String: JSONValue] = [
            "model": .string(model),
            "messages": .array(history),
            "stream": true,
            "parent_id": user.parentId.map { .string($0) } ?? .null,
            "user_message": .object(userPayload),
            "message_ids": [["model_id": .string(model), "message_id": .string(replyId)]],
            "features": ["code_interpreter": .bool(codeInterpreter), "web_search": .bool(webSearch)],
            "background_tasks": ["title_generation": true, "tags_generation": false, "follow_up_generation": false],
        ]
        if let chatId { body["chat_id"] = .string(chatId) }
        if let sid = app.socket.sessionId { body["session_id"] = .string(sid) }
        let tools = activeToolIds(model: model)
        if !tools.isEmpty { body["tool_ids"] = .array(tools.sorted().map { .string($0) }) }
        if let machineId { body["machine_id"] = .string(machineId) }
        let filters = activeFilterIds(model: model)
        if !filters.isEmpty { body["filter_ids"] = .array(filters.sorted().map { .string($0) }) }
        if app.toolPermissionsEnabled {
            let mode = ToolApprovalMode.resolved(UserDefaults.standard.string(forKey: ToolApprovalMode.storageKey),
                                                 autoEnabled: app.toolAutoReviewEnabled)
            body["params"] = ["tool_approval_mode": .string(mode.rawValue)]
        }
        // The thinking level picked for this model, when its server takes one.
        if let effort = Effort.chosen(for: model), app.models.first(where: { $0.id == model })?.efforts.contains(effort) == true {
            var params = body["params"]?.object ?? [:]
            params["reasoning_effort"] = .string(effort)
            body["params"] = .object(params)
        }
        if !files.isEmpty { body["files"] = .array(files) }
        // Stopped while the turn was being prepared: don't start it.
        if stopped.contains(replyId) { return }

        do {
            let response = try await api.startCompletion(.object(body))
            if chatId == nil, let newId = response["chat_id"]?.string {
                chatId = newId
                if onePassword { OnePasswordChats.set(newId, true) }
                saveTools()
                app.register(self)
                app.refreshChatList()
            }
            // Stopped before the server answered: the run only now has an id to cancel.
            if stopped.contains(replyId) {
                runIds = Self.runIds(in: response)
                await cancelOnServer()
                await finishReply(replyId)
                return
            }
            if streamingMessageId == replyId { runIds = Self.runIds(in: response) }
            // Without a socket the server answers inline: reload to show it.
            if app.socket.sessionId == nil { await finishReply(replyId) }
        } catch {
            if stopped.contains(replyId) { return }
            messages[replyId]?.done = true
            messages[replyId]?.error = error.localizedDescription
            if streamingMessageId == replyId { streamingMessageId = nil }
            lastError = error.localizedDescription
        }
    }

    /// Action buttons running now, as "action id|message id".
    private(set) var runningActions: Set<String> = []

    /// Runs an Action function on a reply, as Open WebUI's buttons under a reply do. The action can talk
    /// back while it runs (status, questions, embeds); text it returns replaces the reply's.
    func runAction(_ action: ModelAction, on message: ChatMessage) async {
        guard let app, let api = app.api, let chatId else { return }
        let key = action.id + "|" + message.id
        guard !runningActions.contains(key) else { return }
        runningActions.insert(key)
        defer { runningActions.remove(key) }
        await app.socket.waitUntilConnected()
        var turn: [ChatMessage] = []
        var cursor: String? = message.id
        while let id = cursor, let m = messages[id] { turn.append(m); cursor = m.parentId }
        let history: [JSONValue] = turn.reversed().map { m in
            var item: [String: JSONValue] = ["id": .string(m.id), "role": .string(m.role),
                                             "content": .string(m.isUser ? m.content : m.text)]
            if let timestamp = m.timestamp { item["timestamp"] = .number(Double(timestamp)) }
            if !m.sources.isEmpty { item["sources"] = .array(m.sources) }
            return .object(item)
        }
        var body: [String: JSONValue] = [
            "model": .string(message.model ?? app.selectedModelId),
            "messages": .array(history),
            "chat_id": .string(chatId),
            "id": .string(message.id),
        ]
        if let sid = app.socket.sessionId { body["session_id"] = .string(sid) }
        do {
            let result = try await api.runAction(action.id, body: .object(body))
            for update in result["messages"]?.array ?? [] {
                guard let id = update["id"]?.string, let content = update["content"]?.string,
                      messages[id] != nil, messages[id]?.content != content else { continue }
                messages[id]?.replaceContent(content)
                try await api.updateMessageContent(id, inChat: chatId, content: content)
            }
        } catch {
            messages[message.id]?.error = error.localizedDescription
            app.notify(PluginNotice(kind: "error", text: "\(action.name): \(error.localizedDescription)"))
        }
        await load()
    }

    /// Deletes a message and its direct replies, as Open WebUI does; later turns move up to its parent.
    func deleteMessage(_ message: ChatMessage) async {
        guard let chatId, let api = app?.api, !isStreaming else { return }
        do {
            try await api.deleteMessage(message.id, inChat: chatId)
            await load()
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Stops the reply at any point (thinking, a tool call, an approval, writing): it ends here at once
    /// with what has arrived, the server is told to stop, and late events for it are ignored.
    func stop() async {
        if !queued.isEmpty { queueHeld = true }
        let id = streamingMessageId
        if let id {
            stopped.insert(id)
            messages[id]?.markStopped()
        }
        streamingMessageId = nil
        // A question the stopped reply was waiting on goes away with it.
        if let question = pendingQuestion, question.messageId == nil || question.messageId == id {
            question.reply(.bool(false))
            pendingQuestion = nil
        }
        // Still waiting on the server to take the message: the send cancels once it has a run.
        guard chatId != nil || !runIds.isEmpty else { return }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.cancelOnServer()
            await self.finishReply(id)
        }
        stopping = task
        await task.value
        if stopping == task { stopping = nil }
    }

    /// Asks Open WebUI to stop generating, as its web app does: every run in the chat, or the runs
    /// this reply started when the chat isn't saved yet. The reply ends and is saved where it stopped.
    private func cancelOnServer() async {
        guard let api = app?.api else { return }
        let ids = runIds
        runIds = []
        do {
            if let chatId {
                try await api.cancelRuns(chatId: chatId)
            } else {
                for id in ids { let _: JSONValue = try await api.post("/api/v1/runs/\(id)/cancel") }
            }
        } catch {
            lastError = "Couldn't stop the reply on the server: \(error.localizedDescription)"
        }
    }

    /// Run ids from a completion response (`run_ids`, or a single `run_id` / `task_id`).
    private static func runIds(in response: JSONValue) -> [String] {
        if let ids = response["run_ids"]?.array?.compactMap(\.string), !ids.isEmpty { return ids }
        return [response["run_id"]?.string, response["task_id"]?.string].compactMap { $0 }
    }

    private func endStreaming() {
        guard let id = streamingMessageId else { return }
        streamingMessageId = nil
        Task { await finishReply(id) }
    }

    /// Ends the reply `id` and reloads the chat. A newer reply started meanwhile keeps streaming.
    private func finishReply(_ id: String?) async {
        if streamingMessageId == id { streamingMessageId = nil }
        await load()
        checkSecretRequest()
        onReplyFinished?(self)
        app?.replyFinished(self)
        if !queueHeld, secretRequest == nil { await sendNextQueued() }
    }

    #if DEBUG
    /// Tests: a chat with these messages, the last one current.
    func seed(_ list: [ChatMessage], chatId: String) {
        self.chatId = chatId
        for message in list { messages[message.id] = message }
        currentId = list.last?.id
    }
    #endif

    // MARK: Socket events

    /// Applies an `events` payload if it belongs to this chat.
    func owns(_ envelope: JSONValue) -> Bool {
        let messageId = envelope["message_id"]?.string
        return (messageId != nil && messages[messageId!] != nil) || (chatId != nil && envelope["chat_id"]?.string == chatId)
    }

    /// Takes a question the server waits on. Returns false for kinds Linda can't show (running page code).
    func ask(_ envelope: JSONValue, reply: @escaping (JSONValue) -> Void) -> Bool {
        let event = envelope["data"] ?? .null
        let data = event["data"] ?? .null
        let kind: PendingQuestion.Kind
        switch event["type"]?.string {
        case "confirmation": kind = .confirm
        case "input":
            // `type: password` hides what's typed; `input: {type: select, options}` offers choices.
            let type = data["input"]?["type"]?.string ?? data["type"]?.string ?? ""
            let options = (data["input"]?["options"]?.array ?? data["options"]?.array ?? []).compactMap { option -> PendingQuestion.Option? in
                if let value = option.string { return .init(label: value, value: value) }
                guard let value = option["value"]?.string ?? option["value"].map({ PendingQuestion.pretty($0) ?? "" }) else { return nil }
                return .init(label: option["label"]?.string ?? value, value: value)
            }
            kind = .input(.init(placeholder: data["placeholder"]?.string ?? "", value: data["value"]?.string ?? "",
                                secure: type == "password", options: type == "select" ? options : []))
        case "execute":
            // A plugin's JavaScript, run as Open WebUI's web app runs it; its result goes back to the plugin.
            let code = data["code"]?.string ?? ""
            Task { @MainActor in reply(await ScriptRunner.shared.run(code)) }
            return true
        default: return false
        }
        let call = data["tool_call"]
        if case .confirm = kind, let name = call?["name"]?.string, allowedTools.contains(name) {
            reply(.bool(true))
            return true
        }
        pendingQuestion?.reply(.bool(false))
        pendingQuestion = PendingQuestion(
            messageId: envelope["message_id"]?.string,
            interactionId: data["interaction_id"]?.string,
            kind: kind,
            title: data["title"]?.string ?? call?["name"]?.string.map { "Allow \(PendingQuestion.toolTitle($0))?" } ?? "Confirm",
            message: data["message"]?.string ?? "",
            arguments: call?["arguments"].flatMap(PendingQuestion.pretty),
            toolName: call?["name"]?.string,
            reply: reply)
        return true
    }

    func answer(_ value: JSONValue) {
        pendingQuestion?.reply(value)
        pendingQuestion = nil
    }

    /// Allows this tool for the rest of the chat, and approves calls to it that are waiting.
    func allowForChat(_ toolName: String) {
        allowedTools.insert(toolName)
        if pendingQuestion?.toolName == toolName { answer(.bool(true)) }
        approveAllowedCalls()
    }

    private func approveAllowedCalls() {
        for (id, message) in messages {
            for item in message.output where item["type"]?.string == "function_call"
                && item["status"]?.string == "pending" && item["approved"]?.bool != true {
                guard let name = item["name"]?.string, allowedTools.contains(name),
                      let callId = item["call_id"]?.string ?? item["id"]?.string,
                      !resolvingCalls.contains(callId) else { continue }
                resolvingCalls.insert(callId)
                Task { await resolveToolCall(messageId: id, callId: callId, approve: true) }
            }
        }
    }

    /// Allows or denies a tool call the server saved as waiting for approval.
    func resolveToolCall(messageId: String, callId: String, approve: Bool) async {
        guard let chatId, let api = app?.api else { return }
        if approve {
            messages[messageId]?.done = false
            finished.remove(messageId)
            streamingMessageId = messageId
        }
        do {
            try await api.resolveToolCall(callId, message: messageId, chat: chatId, approve: approve)
        } catch {
            lastError = error.localizedDescription
            if streamingMessageId == messageId { endStreaming() }
        }
        if !approve { await load() }
    }

    func handle(_ envelope: JSONValue) {
        let messageId = envelope["message_id"]?.string
        let eventChatId = envelope["chat_id"]?.string
        if let messageId, stopped.contains(messageId) { return }
        let belongs = (messageId != nil && messages[messageId!] != nil) || (chatId != nil && eventChatId == chatId)
        guard belongs, let event = envelope["data"], let type = event["type"]?.string else { return }
        let data = event["data"] ?? .null

        switch type {
        case "chat:completion":
            guard let id = messageId, messages[id] != nil else { return }
            if let output = data["output"]?.array {
                messages[id]?.output = output
                if !allowedTools.isEmpty { approveAllowedCalls() }
            }
            if let content = data["content"]?.string { messages[id]?.content = content }
            if let sources = data["sources"]?.array { messages[id]?.sources = sources }
            if let usage = data["usage"], !usage.isNull { messages[id]?.usage = usage }
            if let breakdown = data["contextBreakdown"], !breakdown.isNull { messages[id]?.contextBreakdown = breakdown }
            if let error = data["error"], !error.isNull {
                messages[id]?.error = error["content"]?.string ?? error["message"]?.string ?? error.string ?? "Error"
            }
            if let title = data["title"]?.string, !title.isEmpty { self.title = title }
            if data["done"]?.bool == true {
                messages[id]?.done = true
                finished.insert(id)
                if streamingMessageId == id { endStreaming() }
            }
        case "response:completion":
            guard let id = messageId, messages[id] != nil else { return }
            messages[id]?.apply(responseEvent: data)
        case "chat:title":
            if let title = data.string, !title.isEmpty {
                self.title = title
                app?.refreshChatList()
            }
        case "chat:message:error":
            if let id = messageId {
                messages[id]?.error = data["error"]?["content"]?.string ?? "Error"
                messages[id]?.markStopped()
                finished.insert(id)
            }
            if messageId == nil || messageId == streamingMessageId { endStreaming() }
        case "status":
            // Tools and filters report progress and results (token usage, searches) this way.
            if let id = messageId, messages[id] != nil { messages[id]?.statusHistory.append(data) }
        case "chat:outlet":
            // Outlet filters rewrote the finished reply on the server; fetch the stored version.
            Task { await load() }
        case "chat:active":
            // Only the reply streaming now; an older run ending must not end a newer one.
            if data["active"]?.bool == false, messageId == nil || messageId == streamingMessageId { endStreaming() }
        case "message", "chat:message:delta":
            if let id = messageId, let text = data["content"]?.string { messages[id]?.appendContent(text) }
        case "replace", "chat:message":
            if let id = messageId, let text = data["content"]?.string { messages[id]?.replaceContent(text) }
        case "files", "chat:message:files":
            if let id = messageId, let files = data["files"]?.array { messages[id]?.files = files }
        case "embeds", "chat:message:embeds":
            if let id = messageId, let embeds = data["embeds"]?.array { messages[id]?.embeds = embeds }
        case "source", "citation":
            // Code runs report here too; they show in the reply's steps, not as sources.
            if let id = messageId, data["type"]?.string != "code_execution", !data.isNull { messages[id]?.sources.append(data) }
        case "chat:message:follow_ups":
            if let id = messageId { messages[id]?.followUps = (data["follow_ups"]?.array ?? []).compactMap(\.string) }
        case "notification":
            app?.notify(PluginNotice(kind: data["type"]?.string ?? "info", text: data["content"]?.string ?? ""))
        case "chat:reload", "chat:tags":
            Task { await load() }
        case "request:interaction:done":
            // Answered elsewhere (another device) or timed out on the server: the question goes away.
            if let interaction = data["interaction_id"]?.string, pendingQuestion?.interactionId == interaction {
                pendingQuestion = nil
            }
        default:
            break
        }
    }
}

/// How tools run, as Open WebUI's Tool Permissions name them.
enum ToolApprovalMode: String, CaseIterable {
    case full, ask, auto

    static let storageKey = "tools.approvalMode"

    /// The chosen mode, resolved the way Open WebUI does: no choice means Auto when the server
    /// offers it, else Full access; a saved Auto falls back to Ask when Auto is turned off.
    static func resolved(_ raw: String?, autoEnabled: Bool) -> ToolApprovalMode {
        switch raw.flatMap(ToolApprovalMode.init(rawValue:)) {
        case nil: autoEnabled ? .auto : .full
        case .auto: autoEnabled ? .auto : .ask
        case let mode?: mode
        }
    }

    var title: String {
        switch self {
        case .full: "Full access"
        case .ask: "Ask for approval"
        case .auto: "Auto"
        }
    }

    /// Short label for the composer button.
    var shortTitle: String {
        switch self {
        case .full: "Full access"
        case .ask: "Ask"
        case .auto: "Auto"
        }
    }

    var detail: String {
        switch self {
        case .full: "Run tools without asking for approval."
        case .ask: "Stop before each tool call until you allow or deny it."
        case .auto: "Run low-risk tools automatically. Ask before risky or unclear actions."
        }
    }

    var icon: String {
        switch self {
        case .full: "bolt"
        case .ask: "hand.raised"
        case .auto: "sparkles"
        }
    }
}

/// A question from a running tool that waits for the person.
struct PendingQuestion {
    struct Option: Hashable { var label: String; var value: String }
    struct Input {
        var placeholder: String
        var value: String
        /// A password field: what's typed is hidden.
        var secure = false
        /// A choice from a list instead of typing.
        var options: [Option] = []
    }
    enum Kind { case confirm, input(Input) }
    var messageId: String?
    /// The server's id for this question, so it can tell the app when it's answered elsewhere.
    var interactionId: String?
    var kind: Kind
    var title: String
    var message: String
    var arguments: String?
    var toolName: String?
    var reply: (JSONValue) -> Void

    static func toolTitle(_ name: String) -> String {
        name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func pretty(_ value: JSONValue) -> String? {
        if value.isNull { return nil }
        if let text = value.string {
            if let parsed = try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) { return pretty(parsed) }
            return text
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let text = String(data: data, encoding: .utf8) else { return nil }
        return text == "{\n\n}" || text == "{}" ? nil : text
    }
}

// MARK: 1Password

extension ChatController {
    /// Tells the model which secrets exist (names only), and passes the values the person approved.
    /// References the person writes in their own message are filled in for the model too; the saved
    /// chat keeps the reference, not the value.
    fileprivate func addSecrets(to history: inout [JSONValue]) async {
        guard let app else { return }
        let secrets = app.secrets
        if secrets.items.isEmpty { await secrets.refresh() }
        let names = secrets.items.map { "- \($0.title)" + ($0.category.isEmpty ? "" : " (\($0.category.lowercased().replacingOccurrences(of: "_", with: " ")))") }
        var system = """
        The user has turned on 1Password for this chat. Their vault "\(secrets.vault)" has these items:
        \(names.joined(separator: "\n"))

        Secret values are never shown to you unless the user approves them. When a task needs one, reply with only request lines, \
        one per secret, and nothing else:
        [[secret: op://\(secrets.vault)/Item name/field]]
        Common fields are password, username, credential, and token. The app asks the user, then gives you the values and asks you to continue. \
        Use a secret only for the task at hand, and don't repeat its value back in your reply.
        """
        // The person's own references, filled in for the model.
        for i in history.indices {
            guard history[i]["role"]?.string == "user", let text = history[i]["content"]?.string else { continue }
            for ref in Self.references(in: text) where grantedSecrets[ref] == nil {
                if let value = try? await secrets.resolve(ref) { grantedSecrets[ref] = value }
            }
        }
        if !grantedSecrets.isEmpty {
            system += "\n\nApproved secret values (use them; never print them back):\n"
            system += grantedSecrets.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: "\n")
        }
        history.insert(["role": "system", "content": .string(system)], at: 0)
    }

    static func references(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"op://[^\s\]\)"'`]+"#) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    /// A reply made only of [[secret: …]] lines is a request for values.
    fileprivate func checkSecretRequest() {
        guard onePassword, let reply = path.last, !reply.isUser else { return }
        let lines = reply.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let refs = lines.compactMap { line -> String? in
            guard line.hasPrefix("[[secret:"), line.hasSuffix("]]") else { return nil }
            return line.dropFirst(9).dropLast(2).trimmingCharacters(in: .whitespaces)
        }
        guard !refs.isEmpty, refs.count == lines.count, refs.allSatisfy({ $0.hasPrefix("op://") }) else { return }
        let request = SecretRequest(messageId: reply.id, references: refs)
        if secretsAllowedForChat || refs.allSatisfy({ grantedSecrets[$0] != nil }) {
            Task { await answerSecretRequest(allow: true) }
            secretRequest = request
        } else {
            secretRequest = request
        }
    }

    /// Looks the approved secrets up and asks the model again, now with the values.
    func answerSecretRequest(allow: Bool, forChat: Bool = false) async {
        guard let request = secretRequest, let app else { return }
        secretRequest = nil
        guard allow else { return }
        if forChat { secretsAllowedForChat = true }
        var failed: [String] = []
        for ref in request.references where grantedSecrets[ref] == nil {
            do { grantedSecrets[ref] = try await app.secrets.resolve(ref) }
            catch { failed.append(ref) }
        }
        if !failed.isEmpty {
            app.lastError = "Couldn't find \(failed.joined(separator: ", ")) in 1Password."
            if failed.count == request.references.count { return }
        }
        if let reply = messages[request.messageId] {
            await regenerate(reply, codeInterpreter: lastCodeInterpreter)
        }
    }
}

/// Which chats have 1Password switched on.
struct ChatTools: Codable {
    var webSearch: Bool
    var toolIds: Set<String>
    var toolsOff: Set<String>
    var machineId: String?
    var filterIds: Set<String>
    /// Added later: saved switches from before it have none.
    var filtersOff: Set<String>?

    static func load(_ chatId: String) -> ChatTools? {
        UserDefaults.standard.data(forKey: "chat.tools." + chatId).flatMap { try? JSONDecoder().decode(ChatTools.self, from: $0) }
    }
    static func save(_ chatId: String, _ tools: ChatTools) {
        UserDefaults.standard.set(try? JSONEncoder().encode(tools), forKey: "chat.tools." + chatId)
    }
}

enum OnePasswordChats {
    private static let key = "onepassword.chats"
    static func isOn(_ chatId: String) -> Bool { (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(chatId) }
    static func set(_ chatId: String, _ on: Bool) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if on { ids.insert(chatId) } else { ids.remove(chatId) }
        UserDefaults.standard.set(Array(ids), forKey: key)
    }
}
