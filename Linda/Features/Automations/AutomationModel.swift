import Foundation

/// An automation as Open WebUI 0.14.1 keeps it (`/api/v1/automations`): a prompt (or code) run on a schedule,
/// by a webhook or by hand, whose runs land in a chat. Times on the server are in nanoseconds.
struct AutomationItem: Identifiable, Hashable, Sendable {
    var id: String
    var userId: String
    var name: String
    var isActive: Bool
    var lastRunAt: Date?
    var nextRunAt: Date?
    var expiresAt: Date?
    var triggers: [AutomationTrigger]
    var action: AutomationAction
    /// The latest run, as the list and the detail return it.
    var lastRun: AutomationRun?
    /// The next few scheduled runs (the detail only).
    var nextRuns: [Date]
    /// Whether this person may rename, reschedule, pause and run it (an automation shared with them may be
    /// read-only); nil when the server didn't say (its own are writable).
    var writeAccess: Bool?
    /// The owner's name, for one shared with this person.
    var ownerName: String?
    /// `data` as the server sent it, so an edit keeps what Linda doesn't show (code, a webhook's settings).
    var data: JSONValue
    /// The folder its chats are filed in.
    var folderId: String?
    /// Kept as it is on an edit.
    var meta: JSONValue?
    var createdAt: Date?
    var updatedAt: Date?
    /// What a code action keeps between runs.
    var state: JSONValue?
    /// Who it is shared with: sent only to its owner or an admin.
    var accessGrants: [AutomationGrant]?

    nonisolated init?(json: JSONValue) {
        guard let id = json["id"]?.string, let name = json["name"]?.string else { return nil }
        self.id = id
        self.name = name
        userId = json["user_id"]?.string ?? ""
        isActive = json["is_active"]?.bool ?? true
        lastRunAt = Self.date(json["last_run_at"])
        nextRunAt = Self.date(json["next_run_at"])
        expiresAt = Self.date(json["expires_at"])
        data = json["data"] ?? .object([:])
        triggers = (data["triggers"]?.array ?? []).map(AutomationTrigger.init(json:))
        action = AutomationAction(json: data["action"] ?? .null)
        lastRun = json["last_run"].flatMap { $0.isNull ? nil : AutomationRun(json: $0) }
        nextRuns = (json["next_runs"]?.array ?? []).compactMap(Self.date)
        writeAccess = json["write_access"]?.bool
        ownerName = json["user"]?["name"]?.string
        folderId = json["folder_id"]?.string
        meta = json["meta"].flatMap { $0.isNull ? nil : $0 }
        createdAt = Self.date(json["created_at"])
        updatedAt = Self.date(json["updated_at"])
        state = json["state"].flatMap { $0.isNull ? nil : $0 }
        accessGrants = json["access_grants"]?.array.map { $0.compactMap(AutomationGrant.init(json:)) }
    }

    /// A server time in nanoseconds (or, leniently, seconds or milliseconds) as a date.
    nonisolated static func date(_ value: JSONValue?) -> Date? {
        guard let number = value?.double, number > 0 else { return nil }
        let seconds = number > 1e17 ? number / 1e9 : number > 1e11 ? number / 1e3 : number
        return Date(timeIntervalSince1970: seconds)
    }

    nonisolated static func nanoseconds(_ date: Date) -> Int { Int(date.timeIntervalSince1970 * 1e9) }

    /// Automations from `/list`: a page with `items`, or a bare array.
    nonisolated static func list(from json: JSONValue) -> [AutomationItem] {
        (json["items"]?.array ?? json.array ?? []).compactMap(AutomationItem.init(json:))
    }

    var schedules: [String] { triggers.compactMap { if case .schedule(let rule) = $0 { rule } else { nil } } }
    var hasWebhook: Bool { triggers.contains { if case .webhook = $0 { true } else { false } } }
    /// May rename, reschedule, pause and run it: its owner, or someone it's shared with for writing.
    var canEdit: Bool { writeAccess ?? true }
    /// A prompt or a code automation can be opened in the editor by anyone who may change it.
    var editableHere: Bool { if case .other = action { false } else { canEdit } }

    /// Whether `userId` owns it. Every run uses the owner's account, so only the owner changes what a run does
    /// (its action, model, destination, machine, webhook and expiry); the server ignores those from anyone else.
    func isOwner(_ user: String?) -> Bool { userId.isEmpty || user == nil || userId == user }

    /// The input variables its prompt asks for (`{{name}}`, `{{name | type}}`): Run Now asks its owner for them.
    var variables: [PromptVariable] { action.prompt.map { PromptVariable.parse($0) } ?? [] }

    /// Its owner or an admin sets who it is shared with; being able to edit it isn't enough.
    func canShare(userId: String?, role: String?) -> Bool { isOwner(userId) || role == "admin" }

    /// The values a run is sent: the filled ones, so a field left empty takes the prompt's own default.
    static func runVariables(_ values: [String: String]) -> [String: String] {
        values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    /// A code action's program.
    var code: String? { data["action"]?["code"]?.string }
    /// The tools a code action calls (`namespace.name`), as the server worked them out when it was saved.
    var tools: [String] {
        (data["action"]?["tools"]?.array ?? []).compactMap { tool in
            guard let name = tool["name"]?.string else { return nil }
            return [tool["namespace"]?.string, name].compactMap { $0 }.joined(separator: ".")
        }
    }
    var machineId: String? { data["action"]?["machine"]?["server_id"]?.string.flatMap { $0.isEmpty ? nil : $0 } }
    var machineDirectory: String? { data["action"]?["machine"]?["cwd"]?.string.flatMap { $0.isEmpty ? nil : $0 } }
    var target: AutomationTarget { AutomationTarget(json: data["action"]?["target"]) }
    /// The webhook trigger's token: only its owner is sent it.
    var webhookToken: String? {
        for case .webhook(let token?, _) in triggers where !token.isEmpty { return token }
        return nil
    }
    /// The address that starts a run (`/api/v1/automations/hooks/<id>/<token>`).
    func webhookURL(base: URL?) -> String? {
        guard let base, let token = webhookToken else { return nil }
        return base.appending(path: "/api/v1/automations/hooks/\(id)/\(token)").absoluteString
    }
}

enum AutomationTrigger: Hashable, Sendable {
    case schedule(String)
    case webhook(token: String?, allowGet: Bool)
    case other(JSONValue)

    nonisolated init(json: JSONValue) {
        switch json["type"]?.string {
        case "schedule": self = .schedule(json["rrule"]?.string ?? "")
        case "webhook": self = .webhook(token: json["token"]?.string, allowGet: json["allow_get"]?.bool ?? false)
        default: self = .other(json)
        }
    }

    var json: JSONValue {
        switch self {
        case .schedule(let rule): .object(["type": .string("schedule"), "rrule": .string(rule)])
        // The token is the server's: it keeps the one it has, whatever is sent.
        case .webhook(_, let allowGet): .object(["type": .string("webhook"), "allow_get": .bool(allowGet)])
        case .other(let json): json
        }
    }
}

/// Where a run's reply goes: a chat (a new one each run, or one ongoing chat) or a channel (a new thread
/// each run, or one ongoing thread).
struct AutomationTarget: Hashable, Sendable {
    /// A new chat (or channel thread) each run; off continues one.
    var newChat = true
    var isChannel = false
    var channelId: String?
    /// Channel only: the reply goes under the run's message. Targets saved before the option existed do.
    var replyInThread = true

    nonisolated init(newChat: Bool = true) { self.newChat = newChat }

    nonisolated init(json: JSONValue?) {
        isChannel = json?["type"]?.string == "channel"
        channelId = json?["channel_id"]?.string
        newChat = isChannel ? (json?["new_thread"]?.bool ?? true) : (json?["new_chat"]?.bool ?? true)
        replyInThread = json?["reply_in_thread"]?.bool ?? true
    }
}

enum AutomationAction: Hashable, Sendable {
    case prompt(prompt: String, modelId: String, target: AutomationTarget)
    case code(modelId: String)
    case other

    nonisolated init(json: JSONValue) {
        switch json["type"]?.string {
        case "prompt":
            self = .prompt(prompt: json["prompt"]?.string ?? "", modelId: json["model_id"]?.string ?? "",
                           target: AutomationTarget(json: json["target"]))
        case "code": self = .code(modelId: json["model_id"]?.string ?? "")
        default: self = .other
        }
    }

    var prompt: String? { if case .prompt(let prompt, _, _) = self { prompt } else { nil } }
    var modelId: String? {
        switch self {
        case .prompt(_, let model, _), .code(let model): model
        case .other: nil
        }
    }
}

/// One run: when, whether it worked, and the chat it answered in.
struct AutomationRun: Identifiable, Hashable, Sendable {
    var id: String
    var automationId: String
    var chatId: String?
    var succeeded: Bool
    var error: String?
    var output: String?
    var createdAt: Date

    nonisolated init?(json: JSONValue) {
        guard let id = json["id"]?.string, let created = AutomationItem.date(json["created_at"]) else { return nil }
        self.id = id
        automationId = json["automation_id"]?.string ?? ""
        chatId = json["chat_id"]?.string
        succeeded = json["status"]?.string == "success"
        error = json["error"]?.string
        output = json["output"]?.string
        createdAt = created
    }

    nonisolated init(id: String, automationId: String, chatId: String? = nil, succeeded: Bool, error: String? = nil,
                     createdAt: Date) {
        self.id = id
        self.automationId = automationId
        self.chatId = chatId
        self.succeeded = succeeded
        self.error = error
        self.createdAt = createdAt
    }

    /// A chat Linda can open: not a channel's (`channel:<id>`).
    var openableChatId: String? { chatId.flatMap { $0.hasPrefix("channel:") ? nil : $0 } }
}

/// The last run with what it answered (`GET /{id}/result`), for its notification.
struct AutomationResult: Hashable, Sendable {
    var name: String
    var succeeded: Bool?
    var chatId: String?
    var content: String?

    nonisolated init(json: JSONValue) {
        name = json["name"]?.string ?? ""
        succeeded = json["status"]?.string.map { $0 == "success" }
        chatId = json["chat_id"]?.string
        content = json["content"]?.string
    }
}

/// The form `/create` and `/{id}/update` take: everything Open WebUI 0.14.1's editor sets. Starting from an
/// automation keeps the parts of its data nothing here sets (a code action's arguments and tools, the
/// ongoing chat or thread a run made).
struct AutomationForm: Hashable, Sendable {
    enum ActionKind: String, CaseIterable, Sendable {
        case prompt, code
        var label: String { self == .prompt ? "Prompt" : "Code" }
    }

    var name = ""
    var actionKind = ActionKind.prompt
    var prompt = ""
    /// Python the server runs without a model on every trigger; a prompt it returns goes to the model.
    var code = ""
    var modelId = ""
    /// A new chat (or channel thread) each run; off continues one.
    var newChatEachRun = true
    /// The reply goes to a channel instead of a chat.
    var isChannel = false
    var channelId = ""
    /// Channel only: the reply goes under the run's message (always, in an ongoing thread).
    var replyInThread = true
    /// The folder the run's chats are filed in; a channel has none.
    var folderId: String?
    /// The machine a run can use, and the directory it starts in.
    var machineId = ""
    var machineDirectory = ""
    /// Schedules and a webhook, in order; none runs by hand only.
    var triggers: [AutomationTrigger] = []
    var isActive = true
    var expiresAt: Date?
    var base: JSONValue?
    var meta: JSONValue?

    init() {}

    init(_ item: AutomationItem) {
        name = item.name
        switch item.action {
        case .prompt(let prompt, let model, _):
            self.prompt = prompt
            modelId = model
        case .code(let model):
            actionKind = .code
            code = item.code ?? ""
            modelId = model
        case .other: break
        }
        let target = item.target
        newChatEachRun = target.newChat
        isChannel = target.isChannel
        channelId = target.channelId ?? ""
        replyInThread = target.replyInThread
        machineId = item.machineId ?? ""
        machineDirectory = item.machineDirectory ?? ""
        triggers = item.triggers
        isActive = item.isActive
        expiresAt = item.expiresAt
        base = item.data
        folderId = item.folderId
        meta = item.meta
    }

    /// The first schedule's rule. Setting one replaces it (or adds it first); setting none takes every schedule away.
    var schedule: String? {
        get { for case .schedule(let rule) in triggers { return rule }; return nil }
        set {
            let first = triggers.firstIndex { if case .schedule = $0 { true } else { false } }
            if let newValue {
                if let first { triggers[first] = .schedule(newValue) } else { triggers.insert(.schedule(newValue), at: 0) }
            } else {
                triggers.removeAll { if case .schedule = $0 { true } else { false } }
            }
        }
    }

    /// What Save needs, in the server's order: a name, a prompt or code, a model, and a channel when it answers in one.
    var missing: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "Give it a name." }
        switch actionKind {
        case .prompt: if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write its prompt." }
        case .code: if code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write its code." }
        }
        if modelId.trimmingCharacters(in: .whitespaces).isEmpty { return "Choose a model." }
        if isChannel, channelId.isEmpty { return "Choose a channel." }
        return nil
    }

    var isComplete: Bool { missing == nil }

    /// The request body, built as the web's editor builds it.
    var json: JSONValue {
        let stored = base?["action"]?.object ?? [:]
        // A code action goes back as it is (its arguments, and its tools, which the server works out again).
        var action = stored["type"]?.string == actionKind.rawValue ? stored : [:]
        action["type"] = .string(actionKind.rawValue)
        switch actionKind {
        case .prompt:
            action["prompt"] = .string(prompt.trimmingCharacters(in: .whitespacesAndNewlines))
        case .code:
            action["code"] = .string(code)
            if action["tools"]?.array == nil { action["tools"] = .array([]) }
        }
        action["model_id"] = .string(modelId.trimmingCharacters(in: .whitespaces))

        if machineId.isEmpty {
            action["machine"] = .null
        } else {
            var machine = stored["machine"]?["server_id"]?.string == machineId ? stored["machine"]?.object ?? [:] : [:]
            machine["server_id"] = .string(machineId)
            let directory = machineDirectory.trimmingCharacters(in: .whitespaces)
            machine["cwd"] = directory.isEmpty ? nil : .string(directory)
            action["machine"] = .object(machine)
        }

        // The ongoing chat or thread is the server's: it keeps the one a run made while the target still continues there.
        let storedTarget = stored["target"]?.object ?? [:]
        var target = (storedTarget["type"]?.string ?? "chat") == (isChannel ? "channel" : "chat") ? storedTarget : [:]
        if isChannel {
            target["type"] = .string("channel")
            target["channel_id"] = .string(channelId)
            target["new_thread"] = .bool(newChatEachRun)
            // Unset means in a thread: leave it unset until it is switched off.
            if target["reply_in_thread"]?.bool != nil || !replyInThread { target["reply_in_thread"] = .bool(replyInThread) }
        } else {
            target["type"] = .string("chat")
            target["new_chat"] = .bool(newChatEachRun)
        }
        action["target"] = .object(target)

        return .object([
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "data": .object(["triggers": .array(triggers.map(\.json)), "action": .object(action)]),
            "is_active": .bool(isActive),
            "expires_at": expiresAt.map { .number(Double(AutomationItem.nanoseconds($0))) } ?? .null,
            "folder_id": isChannel ? .null : folderId.flatMap { $0.isEmpty ? nil : JSONValue.string($0) } ?? .null,
            "meta": meta ?? .null,
        ])
    }
}

/// One grant as the server keeps it: a person, a group or a team, and read or write.
struct AutomationGrant: Hashable, Sendable {
    var principalType: String
    var principalId: String
    var permission: String

    nonisolated init?(json: JSONValue) {
        guard let type = json["principal_type"]?.string, let id = json["principal_id"]?.string else { return nil }
        principalType = type
        principalId = id
        permission = json["permission"]?.string ?? "read"
    }

    nonisolated init(principalType: String, principalId: String, permission: String) {
        self.principalType = principalType
        self.principalId = principalId
        self.permission = permission
    }
}

/// Who an automation is shared with, as its Share sheet edits it: one entry per person or group, who can
/// view it and its runs, or also change it (its name, its schedules and whether it's on). Sent as Open WebUI's
/// own sharing sends it: a read grant for each, and a write grant beside it for those who can change it.
struct AutomationShare: Hashable, Sendable {
    struct Principal: Hashable, Sendable, Identifiable {
        var type: String
        var id: String
        var name: String
        var detail: String?
        var key: String { type + ":" + id }
    }

    struct Entry: Hashable, Sendable, Identifiable {
        var principal: Principal
        var canEdit: Bool
        var id: String { principal.key }
    }

    var entries: [Entry] = []

    nonisolated init(_ grants: [AutomationGrant] = []) {
        for grant in grants {
            let key = grant.principalType + ":" + grant.principalId
            if let index = entries.firstIndex(where: { $0.id == key }) {
                if grant.permission == "write" { entries[index].canEdit = true }
            } else {
                entries.append(Entry(principal: Principal(type: grant.principalType, id: grant.principalId, name: ""),
                                     canEdit: grant.permission == "write"))
            }
        }
    }

    func contains(_ principal: Principal) -> Bool { entries.contains { $0.id == principal.key } }

    mutating func add(_ principal: Principal) {
        guard !contains(principal) else { return }
        entries.append(Entry(principal: principal, canEdit: false))
    }

    var json: JSONValue {
        .array(entries.flatMap { entry in
            (entry.canEdit ? ["read", "write"] : ["read"]).map { permission -> JSONValue in
                ["principal_type": .string(entry.principal.type), "principal_id": .string(entry.principal.id), "permission": .string(permission)]
            }
        })
    }
}

/// A model an agent on a machine offers (`GET /automations/models`), beside the server's own models.
struct AutomationAgentModel: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
}

/// A channel a run can post in (`GET /api/v1/channels/`), direct messages left out.
struct AutomationChannel: Identifiable, Hashable, Sendable {
    var id: String
    var name: String

    nonisolated static func list(from json: JSONValue) -> [AutomationChannel] {
        (json.array ?? []).compactMap { channel in
            guard let id = channel["id"]?.string, channel["type"]?.string != "dm" else { return nil }
            return AutomationChannel(id: id, name: channel["name"]?.string.flatMap { $0.isEmpty ? nil : $0 } ?? "Channel")
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

// MARK: - Server

extension APIClient {
    /// One page of automations (`view`: all, mine or shared).
    func automations(query: String = "", view: String = "all", page: Int = 1) async throws -> [AutomationItem] {
        var params = ["view": view, "page": String(page)]
        if !query.isEmpty { params["query"] = query }
        return AutomationItem.list(from: try await get("/api/v1/automations/list", query: params, as: JSONValue.self, reportsUnauthorized: false))
    }

    func automation(_ id: String) async throws -> AutomationItem? {
        AutomationItem(json: try await get("/api/v1/automations/\(id)", as: JSONValue.self, reportsUnauthorized: false))
    }

    /// Runs, newest first (`succeeded` filters by outcome).
    func automationRuns(_ id: String, skip: Int = 0, limit: Int = 50, succeeded: Bool? = nil) async throws -> [AutomationRun] {
        var params = ["skip": String(skip), "limit": String(limit), "direction": "desc"]
        if let succeeded { params["status"] = succeeded ? "success" : "error" }
        let json = try await get("/api/v1/automations/\(id)/runs", query: params, as: JSONValue.self, reportsUnauthorized: false)
        return (json.array ?? []).compactMap(AutomationRun.init(json:))
    }

    func automationResult(_ id: String) async throws -> AutomationResult {
        AutomationResult(json: try await get("/api/v1/automations/\(id)/result", as: JSONValue.self, reportsUnauthorized: false))
    }

    func createAutomation(_ form: AutomationForm) async throws -> AutomationItem? {
        AutomationItem(json: try await post("/api/v1/automations/create", body: form.json, as: JSONValue.self))
    }

    func updateAutomation(_ id: String, _ form: AutomationForm) async throws -> AutomationItem? {
        AutomationItem(json: try await post("/api/v1/automations/\(id)/update", body: form.json, as: JSONValue.self))
    }

    /// Pauses or resumes it; the server answers with it as it now is.
    func toggleAutomation(_ id: String) async throws -> AutomationItem? {
        AutomationItem(json: try await post("/api/v1/automations/\(id)/toggle", as: JSONValue.self))
    }

    /// Runs it now; the run goes on on the server and ends with `automation:result` on the socket.
    /// Starts a run now. `variables` fill the prompt's input variables for this run; only its owner may send any.
    func runAutomation(_ id: String, variables: [String: String] = [:]) async throws {
        if variables.isEmpty {
            _ = try await post("/api/v1/automations/\(id)/run", as: JSONValue.self)
        } else {
            let body: JSONValue = ["variables": .object(variables.mapValues(JSONValue.string))]
            _ = try await post("/api/v1/automations/\(id)/run", body: body, as: JSONValue.self)
        }
    }

    /// Replaces who it is shared with; the server answers with it as it now is.
    func updateAutomationAccess(_ id: String, _ share: AutomationShare) async throws -> AutomationItem? {
        AutomationItem(json: try await post("/api/v1/automations/\(id)/access/update", body: ["access_grants": share.json], as: JSONValue.self))
    }

    /// The groups this person can share with (all of them for an admin).
    func shareGroups() async throws -> [AutomationShare.Principal] {
        let json = try await get("/api/v1/groups/", query: ["share": "true"], as: JSONValue.self, reportsUnauthorized: false)
        return (json.array ?? []).compactMap { group in
            guard let id = group["id"]?.string else { return nil }
            return AutomationShare.Principal(type: "group", id: id, name: group["name"]?.string ?? id)
        }
    }

    /// People by name or email, for sharing.
    func shareUsers(matching query: String) async throws -> [AutomationShare.Principal] {
        let json = try await get("/api/v1/users/search", query: ["query": query], as: JSONValue.self, reportsUnauthorized: false)
        return (json["users"]?.array ?? []).compactMap { user in
            guard let id = user["id"]?.string else { return nil }
            return AutomationShare.Principal(type: "user", id: id, name: user["name"]?.string ?? id, detail: user["email"]?.string)
        }
    }

    func shareUserName(_ id: String) async throws -> String? {
        try await get("/api/v1/users/\(id)/info", as: JSONValue.self, reportsUnauthorized: false)["name"]?.string
    }

    /// Makes the webhook a new address; the old one stops working. The server answers with it as it now is.
    func regenerateAutomationToken(_ id: String) async throws -> AutomationItem? {
        AutomationItem(json: try await post("/api/v1/automations/\(id)/token/regenerate", as: JSONValue.self))
    }

    /// The models an agent on `machine` offers, for the model menu (the owner's own machine context for a saved one).
    func automationModels(machine: String, directory: String, automation: String?) async throws -> [AutomationAgentModel] {
        var params = ["machine_id": machine]
        if !directory.isEmpty { params["cwd"] = directory }
        if let automation { params["automation_id"] = automation }
        let json = try await get("/api/v1/automations/models", query: params, as: JSONValue.self, reportsUnauthorized: false)
        return (json.array ?? json["data"]?.array ?? []).compactMap { model in
            model["id"]?.string.map { AutomationAgentModel(id: $0, name: model["name"]?.string ?? $0) }
        }
    }

    /// The channels this person can see, for an automation that answers in one.
    func automationChannels() async throws -> [AutomationChannel] {
        AutomationChannel.list(from: try await get("/api/v1/channels/", as: JSONValue.self, reportsUnauthorized: false))
    }

    func deleteAutomation(_ id: String) async throws {
        try await delete("/api/v1/automations/\(id)/delete")
    }
}
