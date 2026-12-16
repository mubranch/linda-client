import Foundation

struct APIError: LocalizedError, Sendable {
    var status: Int
    var message: String
    var errorDescription: String? { message }
}

/// Thin async wrapper over Open WebUI's REST API.
final class APIClient: Sendable {
    let baseURL: URL
    let token: String?

    init(baseURL: URL, token: String?) {
        self.baseURL = baseURL
        self.token = token
    }

    func withToken(_ token: String?) -> APIClient { APIClient(baseURL: baseURL, token: token) }

    // MARK: Plumbing

    private func request(_ method: String, _ path: String, query: [String: String] = [:]) -> URLRequest {
        var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var req = URLRequest(url: components.url!)
        req.httpMethod = method
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        return req
    }

    private func send(_ req: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            var message = HTTPURLResponse.localizedString(forStatusCode: status).capitalized
            if let json = try? JSONDecoder().decode(JSONValue.self, from: data) {
                message = json["detail"]?.string ?? json["detail"]?[0]?["msg"]?.string ?? json["message"]?.string ?? message
            }
            throw APIError(status: status, message: message)
        }
        return data
    }

    func get<T: Decodable>(_ path: String, query: [String: String] = [:], as: T.Type = T.self) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await send(request("GET", path, query: query)))
    }

    @discardableResult
    func post<T: Decodable>(_ path: String, body: JSONValue? = nil, as: T.Type = T.self) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await postRaw(path, body: body))
    }

    private func postRaw(_ path: String, body: JSONValue?) async throws -> Data {
        var req = request("POST", path)
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        return try await send(req)
    }

    func delete(_ path: String) async throws {
        _ = try await send(request("DELETE", path))
    }

    private func multipart(_ path: String, fileURL: URL, fields: [String: String] = [:], query: [String: String] = [:]) async throws -> Data {
        var req = request("POST", path, query: query)
        let boundary = "linda-\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        for (key, value) in fields {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n")
        }
        let name = fileURL.lastPathComponent.replacingOccurrences(of: "\"", with: "")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\n")
        body.append("Content-Type: \(Self.mimeType(for: fileURL))\r\n\r\n")
        body.append(try Data(contentsOf: fileURL))
        body.append("\r\n--\(boundary)--\r\n")
        req.httpBody = body
        req.timeoutInterval = 600
        return try await send(req)
    }

    static func isImage(_ url: URL) -> Bool {
        ["png", "jpg", "jpeg", "heic", "gif", "webp", "tiff", "bmp"].contains(url.pathExtension.lowercased())
    }

    static func mimeType(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "pdf": "application/pdf"
        case "txt", "md", "log", "csv", "json", "yaml", "yml", "swift", "py": "text/plain"
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "heic": "image/heic"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "m4a": "audio/mp4"
        case "wav": "audio/wav"
        case "docx": "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        default: "application/octet-stream"
        }
    }

    // MARK: Auth & config

    func config() async throws -> ServerConfig { try await get("/api/config") }
    func tools() async throws -> [ToolItem] { try await get("/api/v1/tools/") }
    func machines() async throws -> [Machine] { try await get("/api/v1/machines/") }

    func signIn(email: String, password: String) async throws -> SessionUser {
        try await post("/api/v1/auths/signin", body: ["email": .string(email), "password": .string(password)])
    }

    func sessionUser() async throws -> SessionUser { try await get("/api/v1/auths/") }

    func signOut() async { _ = try? await send(request("POST", "/api/v1/auths/signout")) }

    // MARK: Models

    func models() async throws -> [AIModel] {
        let json: JSONValue = try await get("/api/models")
        let list = json["data"]?.array ?? json.array ?? []
        return list.compactMap(model(from:))
    }

    /// One entry of `/api/models`.
    func model(from item: JSONValue) -> AIModel? {
            guard let id = item["id"]?.string else { return nil }
            #if DEBUG
            if ProcessInfo.processInfo.environment["LINDA_MODELS"] != nil, Self.contextWindow(item) == nil {
                // Field names only, to find where a server puts its context size.
                func keys(_ v: JSONValue?) -> String { (v?.object?.keys.sorted() ?? []).joined(separator: ",") }
                print("LINDA keys \(id): top[\(keys(item))] openai[\(keys(item["openai"]))] meta[\(keys(item["openai"]?["meta"]))] info.params[\(keys(item["info"]?["params"]))] ollama[\(keys(item["ollama"]))]")
            }
            #endif
            return AIModel(
                id: id,
                name: item["name"]?.string ?? id,
                ownedBy: item["owned_by"]?.string,
                description: item["info"]?["meta"]?["description"]?.string,
                filters: (item["filters"]?.array ?? []).compactMap { filter in
                    guard let id = filter["id"]?.string else { return nil }
                    return ModelFilter(id: id, name: filter["name"]?.string ?? id,
                                       description: filter["description"]?.string ?? "",
                                       icon: iconURL(filter["icon"]),
                                       hasUserValves: filter["has_user_valves"]?.bool ?? false)
                },
                filterIds: (item["info"]?["meta"]?["filterIds"]?.array ?? []).compactMap(\.string),
                defaultFilterIds: (item["info"]?["meta"]?["defaultFilterIds"]?.array ?? []).compactMap(\.string),
                actions: (item["actions"]?.array ?? []).compactMap { action in
                    guard let id = action["id"]?.string else { return nil }
                    return ModelAction(id: id, name: action["name"]?.string ?? id,
                                       description: action["description"]?.string ?? "",
                                       icon: iconURL(action["icon"]))
                },
                isPipe: item["pipe"] != nil && item["pipe"]?.isNull != true,
                toolIds: (item["info"]?["meta"]?["toolIds"]?.array ?? []).compactMap(\.string),
                vision: item["info"]?["meta"]?["capabilities"]?["vision"]?.bool ?? true,
                visionExplicit: item["info"]?["meta"]?["capabilities"]?["vision"]?.bool != nil,
                efforts: Effort.sorted((item["reasoning"]?["supported_efforts"]?.array ?? item["openai"]?["reasoning"]?["supported_efforts"]?.array ?? []).compactMap(\.string)),
                contextWindow: Self.contextWindow(item)
            )
    }

    /// A plugin icon: a web URL, a data: URL, or a path on the server.
    func iconURL(_ value: JSONValue?) -> URL? {
        guard let text = value?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return URL(string: text, relativeTo: baseURL)?.absoluteURL
    }

    /// The context window from whichever field the model's server or Open WebUI fills: the model's own
    /// num_ctx setting first, then what OpenAI-style servers report (vLLM, llama.cpp, OpenRouter, Ollama).
    static func contextWindow(_ item: JSONValue) -> Int? {
        let candidates: [JSONValue?] = [
            item["info"]?["params"]?["num_ctx"], item["params"]?["num_ctx"],
            item["context_length"], item["context_window"], item["max_model_len"],
            item["openai"]?["context_length"], item["openai"]?["context_window"], item["openai"]?["max_model_len"],
            item["openai"]?["meta"]?["n_ctx"], item["openai"]?["top_provider"]?["context_length"],
            item["openai"]?["meta"]?["n_ctx_train"],
            item["ollama"]?["details"]?["context_length"],
        ]
        return candidates.lazy.compactMap { $0?.int }.first { $0 > 0 }
    }

    // MARK: Chats

    func chats(page: Int = 1) async throws -> [ChatSummary] {
        // Chats Open WebUI keeps in folders are listed with the rest.
        try await get("/api/v1/chats/", query: ["page": "\(page)", "include_folders": "true"])
    }
    func pinnedChats() async throws -> [ChatSummary] { try await get("/api/v1/chats/pinned") }
    func archivedChats() async throws -> [ChatSummary] { try await get("/api/v1/chats/archived") }
    func searchChats(_ text: String) async throws -> [ChatSummary] {
        try await get("/api/v1/chats/search", query: ["text": text])
    }
    func chat(_ id: String) async throws -> ChatRecord { try await get("/api/v1/chats/\(id)") }

    func renameChat(_ id: String, title: String) async throws {
        let _: JSONValue = try await post("/api/v1/chats/\(id)", body: ["chat": ["title": .string(title)]])
    }
    func resolveToolCall(_ callId: String, message messageId: String, chat id: String, approve: Bool) async throws {
        let _: JSONValue = try await post("/api/v1/chats/\(id)/messages/\(messageId)/resolve",
                                          body: ["call_id": .string(callId), "action": .string(approve ? "approve" : "reject")])
    }
    func deleteMessage(_ messageId: String, inChat id: String) async throws {
        try await delete("/api/v1/chats/\(id)/messages/\(messageId)")
    }
    func togglePin(_ id: String) async throws { let _: JSONValue = try await post("/api/v1/chats/\(id)/pin") }
    func toggleArchive(_ id: String) async throws { let _: JSONValue = try await post("/api/v1/chats/\(id)/archive") }
    /// Every saved model row (workspace models and overrides of connection models). Admins only.
    func modelRows() async throws -> [JSONValue] {
        let json: JSONValue = try await get("/api/v1/models/all")
        return json.array ?? []
    }
    func updateModelRow(_ row: JSONValue) async throws {
        let _: JSONValue = try await post("/api/v1/models/model/update", body: row)
    }
    func createModelRow(_ row: JSONValue) async throws {
        let _: JSONValue = try await post("/api/v1/models/create", body: row)
    }

    /// Saves a new chat from a chat JSON (history, models, title) and returns it.
    func createChat(_ chat: JSONValue) async throws -> ChatRecord {
        try await post("/api/v1/chats/new", body: ["chat": chat])
    }
    func deleteChat(_ id: String) async throws { try await delete("/api/v1/chats/\(id)") }
    func cancelRuns(chatId: String) async throws {
        let _: JSONValue = try await post("/api/v1/chats/\(chatId)/runs/cancel", body: [:])
    }

    /// Runs an Action function on a reply (`POST /api/chat/actions/{id}`). Returns what the action returned.
    func runAction(_ actionId: String, body: JSONValue) async throws -> JSONValue {
        try await post("/api/chat/actions/\(actionId)", body: body)
    }

    /// Replaces a saved message's text, as Open WebUI does with what an action returns.
    func updateMessageContent(_ messageId: String, inChat id: String, content: String) async throws {
        let _: JSONValue = try await post("/api/v1/chats/\(id)/messages/\(messageId)", body: ["content": .string(content)])
    }

    // MARK: Valves

    /// A plugin's settings: `collection` is tools or functions; `user` picks the person's own (UserValves).
    func valves(_ collection: String, id: String, user: Bool) async throws -> (spec: JSONValue?, values: JSONValue?) {
        let base = "/api/v1/\(collection)/id/\(id)/valves" + (user ? "/user" : "")
        let spec: JSONValue = try await get(base + "/spec")
        let values: JSONValue? = try? await get(base)
        return (spec.isNull ? nil : spec, values)
    }

    func updateValves(_ collection: String, id: String, user: Bool, values: JSONValue) async throws -> JSONValue {
        try await post("/api/v1/\(collection)/id/\(id)/valves" + (user ? "/user" : "") + "/update", body: values)
    }

    /// Starts a reply. Open WebUI saves the turn and streams the reply over the socket.
    func startCompletion(_ body: JSONValue) async throws -> JSONValue {
        try await post("/api/chat/completions", body: body)
    }


    // MARK: Knowledge

    func knowledgeBases() async throws -> [KnowledgeBase] {
        try await get("/api/v1/knowledge/", as: ItemsOrArray<KnowledgeBase>.self).items
    }

    // MARK: Files

    /// Images go up with `process=false`, as Open WebUI's own composer does: they're passed to the model
    /// as pictures, and document processing would reject them.
    func upload(_ fileURL: URL) async throws -> UploadedFile {
        let image = Self.isImage(fileURL)
        let data = try await multipart("/api/v1/files/", fileURL: fileURL, query: image ? ["process": "false"] : [:])
        return try JSONDecoder().decode(UploadedFile.self, from: data)
    }
    func file(_ id: String) async throws -> UploadedFile { try await get("/api/v1/files/\(id)") }
    /// Waits until the server has extracted and embedded an uploaded file.
    func waitUntilProcessed(_ id: String) async throws {
        for _ in 0..<240 {
            let status: JSONValue = try await get("/api/v1/files/\(id)/process/status")
            switch status["status"]?.string {
            case "completed": return
            case "failed": throw APIError(status: 422, message: status["error"]?.string ?? "Processing failed")
            default: try await Task.sleep(for: .milliseconds(750))
            }
        }
    }

    /// Downloads an uploaded file's bytes, with the file name the server reports.
    func fileContent(_ id: String) async throws -> (data: Data, name: String?, mimeType: String?) {
        var req = request("GET", "/api/v1/files/\(id)/content")
        req.setValue("*/*", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: req)
        let http = response as? HTTPURLResponse
        guard let http, (200..<300).contains(http.statusCode) else {
            throw APIError(status: http?.statusCode ?? 0, message: "Couldn't open the file")
        }
        var name: String?
        if let disposition = http.value(forHTTPHeaderField: "Content-Disposition") {
            if let r = disposition.range(of: "filename*=UTF-8''") {
                name = String(disposition[r.upperBound...]).components(separatedBy: ";").first?.removingPercentEncoding
            } else if let r = disposition.range(of: "filename=") {
                name = String(disposition[r.upperBound...]).components(separatedBy: ";").first?
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            }
        }
        return (data, name, http.mimeType)
    }

    // MARK: Audio

    func transcribe(_ fileURL: URL) async throws -> String {
        let data = try await multipart("/api/v1/audio/transcriptions", fileURL: fileURL)
        return (try JSONDecoder().decode(JSONValue.self, from: data))["text"]?.string ?? ""
    }

    func speech(_ text: String, voice: String?) async throws -> Data {
        var body: [String: JSONValue] = ["input": .string(text)]
        if let voice, !voice.isEmpty { body["voice"] = .string(voice) }
        return try await postRaw("/api/v1/audio/speech", body: .object(body))
    }
}

private extension Data {
    mutating func append(_ string: String) { append(Data(string.utf8)) }
}
