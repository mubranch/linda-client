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
    /// Kept as they are on an edit (Linda doesn't file automations in folders).
    var folderId: String?
    var meta: JSONValue?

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
    var canEdit: Bool { writeAccess ?? true }
    /// Only prompt automations are edited in Linda; code ones on the web.
    var editableHere: Bool { if case .prompt = action { canEdit } else { false } }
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
        case .webhook(let token, let allowGet):
            .object(["type": .string("webhook"), "token": token.map(JSONValue.string) ?? .null, "allow_get": .bool(allowGet)])
        case .other(let json): json
        }
    }
}

/// Where a run's reply goes: a new chat each run, or one ongoing chat (or a channel, made on the web).
struct AutomationTarget: Hashable, Sendable {
    var newChat = true
    var isChannel = false
    var channelId: String?

    nonisolated init(newChat: Bool = true) { self.newChat = newChat }

    nonisolated init(json: JSONValue?) {
        isChannel = json?["type"]?.string == "channel"
        channelId = json?["channel_id"]?.string
        newChat = isChannel ? (json?["new_thread"]?.bool ?? true) : (json?["new_chat"]?.bool ?? true)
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

/// The form `/create` and `/{id}/update` take. Starting from an automation keeps the parts of its data
/// Linda doesn't edit.
struct AutomationForm: Hashable, Sendable {
    var name = ""
    var prompt = ""
    var modelId = ""
    var newChatEachRun = true
    /// A schedule as an RRULE (with its DTSTART line); nil runs by hand only.
    var schedule: String?
    var isActive = true
    var expiresAt: Date?
    var base: JSONValue?
    var folderId: String?
    var meta: JSONValue?

    init() {}

    init(_ item: AutomationItem) {
        name = item.name
        if case .prompt(let prompt, let model, let target) = item.action {
            self.prompt = prompt
            modelId = model
            newChatEachRun = target.newChat
        }
        schedule = item.schedules.first
        isActive = item.isActive
        expiresAt = item.expiresAt
        base = item.data
        folderId = item.folderId
        meta = item.meta
    }

    var isComplete: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !modelId.isEmpty
    }

    /// The request body. Other triggers (a webhook) and the action's other settings (its machine, a channel)
    /// stay as they were; the schedule replaces the first schedule trigger.
    var json: JSONValue {
        var action = base?["action"]?.object ?? [:]
        action["type"] = .string("prompt")
        action["prompt"] = .string(prompt)
        action["model_id"] = .string(modelId)
        var target = action["target"]?.object ?? ["type": .string("chat")]
        if target["type"]?.string == "channel" { target["new_thread"] = .bool(newChatEachRun) }
        else { target["type"] = .string("chat"); target["new_chat"] = .bool(newChatEachRun) }
        action["target"] = .object(target)
        // The first schedule trigger is the one edited here; the web's editor can add more, which stay.
        // Run by hand only takes every schedule away.
        var triggers = base?["triggers"]?.array ?? []
        let first = triggers.firstIndex { $0["type"]?.string == "schedule" }
        if let schedule {
            if let first { triggers[first] = AutomationTrigger.schedule(schedule).json }
            else { triggers.insert(AutomationTrigger.schedule(schedule).json, at: 0) }
        } else {
            triggers.removeAll { $0["type"]?.string == "schedule" }
        }
        return .object([
            "name": .string(name.trimmingCharacters(in: .whitespaces)),
            "data": .object(["triggers": .array(triggers), "action": .object(action)]),
            "is_active": .bool(isActive),
            "expires_at": expiresAt.map { .number(Double(AutomationItem.nanoseconds($0))) } ?? .null,
            "folder_id": folderId.map(JSONValue.string) ?? .null,
            "meta": meta ?? .null,
        ])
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
    func runAutomation(_ id: String) async throws {
        _ = try await post("/api/v1/automations/\(id)/run", as: JSONValue.self)
    }

    func deleteAutomation(_ id: String) async throws {
        try await delete("/api/v1/automations/\(id)/delete")
    }
}
