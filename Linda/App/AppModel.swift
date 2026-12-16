import Foundation
import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case account, server, secrets, general, appearance, reader, voice, models, subagents, authoring, archived
    var id: Self { self }
}

/// App-wide state: the connection to Open WebUI, the signed-in user and the lists in the sidebar.
@Observable
final class AppModel {
    enum Phase: Equatable { case starting, signedOut, signedIn }

    // Connection
    var serverURLString: String {
        didSet { UserDefaults.standard.set(serverURLString, forKey: "serverURL") }
    }
    private(set) var phase: Phase = .starting
    private(set) var user: SessionUser?
    private(set) var config: ServerConfig?
    private(set) var api: APIClient?
    let socket = SocketClient()

    // Content
    private(set) var models: [AIModel] = []
    private(set) var chats: [ChatSummary] = []
    private(set) var pinned: [ChatSummary] = []
    private(set) var knowledge: [KnowledgeBase] = []
    /// Plugins (tools, tool servers, MCP servers) and Open Terminal machines the user can turn on per chat.
    private(set) var tools: [ToolItem] = []
    private(set) var machines: [Machine] = []
    /// Tools with settings each person can change (UserValves), for the gear in the tools panel.
    private(set) var userValveTools: Set<String> = []
    /// Toasts from plugins (`notification` events), newest last; each goes away by itself.
    private(set) var notices: [PluginNotice] = []
    var webSearchAvailable: Bool { config?.feature("enable_web_search") ?? false }
    /// A cancelled request (a view went away, or a newer load replaced it) is not an error worth showing.
    var lastError: String? {
        didSet { if let lastError, ErrorText.isCancellation(lastError) { self.lastError = nil } }
    }

    // Navigation
    var selection: SidebarItem? = .newChat {
        // A source belongs to the page it was opened from; close it when moving elsewhere.
        didSet {
            guard selection != oldValue else { return }
            // Search opens as a palette over the current page rather than a page of its own.
            if selection == .search { showingSearch = true; selection = oldValue; return }
            openSource = nil; openArtifact = nil; openSubAgents = nil
            if !movingThroughHistory, let oldValue {
                // A new chat that just got its id replaces "New" rather than adding a step.
                let replacesDraft = oldValue == .newChat && selection.map { if case .chat = $0 { true } else { false } } == true && draftJustSaved
                if !replacesDraft { backStack.append(oldValue); if backStack.count > 100 { backStack.removeFirst() } }
                forwardStack.removeAll()
            }
            draftJustSaved = false
        }
    }

    // History, as in a browser: back and forward through chats and pages.
    private(set) var backStack: [SidebarItem] = []
    private(set) var forwardStack: [SidebarItem] = []
    private var movingThroughHistory = false
    /// Set when the draft chat gets its id, so the switch to it isn't a history step.
    var draftJustSaved = false
    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    func goBack() {
        guard let target = backStack.popLast() else { return }
        if let selection { forwardStack.append(selection) }
        move(to: target)
    }

    func goForward() {
        guard let target = forwardStack.popLast() else { return }
        if let selection { backStack.append(selection) }
        move(to: target)
    }

    private func move(to target: SidebarItem) {
        movingThroughHistory = true
        selection = target
        movingThroughHistory = false
    }
    /// The chat shown for `.newChat`; replaced after it gets an id.
    private(set) var draft: ChatController!
    private var controllers: [String: ChatController] = [:]
    /// The Settings sheet and the pane it opens on.
    var showingSettings = false
    /// The search palette over the window (⌘K, or Search in the sidebar).
    var showingSearch = false
    /// Text to put in the next new chat's composer (from the palette's Compose).
    var pendingComposerText: String?
    var settingsPane = SettingsPane.general
    func openSettings(_ pane: SettingsPane = .general) { settingsPane = pane; showingSettings = true }
    /// The source shown in the right-hand panel (a sheet on iPhone).
    var openSource: SourceSelection? {
        didSet { if openSource != nil { openArtifact = nil; openSubAgents = nil; panelCollapsed = false } }
    }
    /// An HTML or SVG artifact previewed in the same panel.
    var openArtifact: Artifact? {
        didSet { if openArtifact != nil { openSource = nil; openSubAgents = nil; panelCollapsed = false } }
    }
    /// Sub-agent threads in the same panel: the chat's list, or one thread to read and reply to.
    var openSubAgents: SubAgentPanelState? {
        didSet { if openSubAgents != nil { openSource = nil; openArtifact = nil; panelCollapsed = false } }
    }
    /// The artifact or source pane is tucked away; it stays open and comes back with one click.
    var panelCollapsed = false
    var hasPanel: Bool { openSource != nil || openArtifact != nil || openSubAgents != nil }
    var panelTitle: String {
        if let openArtifact { return openArtifact.title }
        if let openSource { return openSource.citation.title }
        if openSubAgents != nil { return "Sub-agents" }
        return ""
    }
    /// Secrets from the shared 1Password vault.
    let secrets = Secrets()
    /// The chat the person is looking at (an unsaved new chat has none yet).
    var currentChatId: String? {
        if case .chat(let id) = selection { return id }
        return draft?.chatId
    }
    /// Visual customization (accent, fonts, size, width, density).
    let look = Look()

    // Preferences
    var selectedModelId: String {
        didSet { UserDefaults.standard.set(selectedModelId, forKey: "defaultModel") }
    }
    var codeInterpreterDefault: Bool {
        didSet { UserDefaults.standard.set(codeInterpreterDefault, forKey: "codeInterpreterDefault") }
    }
    /// Context windows set by hand in Settings › Models, by model id; they win over what the server reports.
    var contextWindows: [String: Int] = (UserDefaults.standard.dictionary(forKey: "contextWindows") as? [String: Int]) ?? [:] {
        didSet { UserDefaults.standard.set(contextWindows, forKey: "contextWindows") }
    }
    /// The context window to measure a chat against: the one set in Settings, else the server's.
    func contextWindow(for modelId: String) -> Int? {
        contextWindows[modelId] ?? models.first { $0.id == modelId }?.contextWindow
    }

    var sendWithReturn: Bool {
        didSet { UserDefaults.standard.set(sendWithReturn, forKey: "sendWithReturn") }
    }
    var appearance: String {
        didSet { UserDefaults.standard.set(appearance, forKey: "appearance") }
    }
    var voice: String {
        didSet { UserDefaults.standard.set(voice, forKey: "voice") }
    }
    var autoReadReplies: Bool {
        didSet { UserDefaults.standard.set(autoReadReplies, forKey: "autoReadReplies") }
    }

    /// The server the sign-in screen starts with: LINDA_DEFAULT_SERVER in Config/Local.xcconfig, or empty.
    static let defaultServer = Bundle.main.object(forInfoDictionaryKey: "LindaDefaultServer") as? String ?? ""

    init() {
        let d = UserDefaults.standard
        serverURLString = d.string(forKey: "serverURL") ?? Self.defaultServer
        selectedModelId = d.string(forKey: "defaultModel") ?? ""
        codeInterpreterDefault = d.bool(forKey: "codeInterpreterDefault")
        sendWithReturn = d.object(forKey: "sendWithReturn") as? Bool ?? true
        appearance = d.string(forKey: "appearance") ?? "system"
        voice = d.string(forKey: "voice") ?? ""
        autoReadReplies = d.bool(forKey: "autoReadReplies")
        draft = ChatController(app: self)
        socket.onEvent = { [weak self] event in self?.route(event) }
        socket.onCall = { [weak self] event, reply in self?.routeCall(event, reply: reply) }
    }

    var serverURL: URL? {
        var text = serverURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        while text.hasSuffix("/") { text.removeLast() }
        if !text.contains("://") { text = "https://" + text }
        return URL(string: text)
    }

    var colorScheme: ColorScheme? {
        switch appearance {
        case "light": .light
        case "dark": .dark
        default: nil
        }
    }

    var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let part = hour < 5 ? "Good evening" : hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening"
        let first = user?.name.split(separator: " ").first.map(String.init)
        return first.map { "\(part), \($0)" } ?? part
    }

    // MARK: Session

    func start() async {
        guard let url = serverURL else { phase = .signedOut; return }
        guard let token = Keychain.load(account: url.absoluteString) else {
            // No session: sign in with the API key from the vault, when one is set up.
            if !secrets.openWebUIKeyRef.isEmpty, (try? await signIn(apiKey: secrets.openWebUIKeyRef)) != nil { return }
            phase = .signedOut
            return
        }
        let api = APIClient(baseURL: url, token: token)
        do {
            var user = try await api.sessionUser()
            user.token = token
            await signedIn(api: api, user: user)
        } catch let error as APIError where error.status == 401 || error.status == 403 {
            Keychain.delete(account: url.absoluteString)
            phase = .signedOut
        } catch {
            // Offline: keep the token and let the person retry.
            lastError = error.localizedDescription
            phase = .signedOut
        }
    }

    func signIn(email: String, password: String) async throws {
        guard let url = serverURL else { throw APIError(status: 0, message: "Enter a valid server address.") }
        let user = try await APIClient(baseURL: url, token: nil).signIn(email: email, password: password)
        guard let token = user.token else { throw APIError(status: 0, message: "The server did not return a session.") }
        if user.role == "pending" {
            throw APIError(status: 403, message: "Your account is waiting for an administrator to approve it.")
        }
        Keychain.save(token, account: url.absoluteString)
        await signedIn(api: APIClient(baseURL: url, token: token), user: user)
    }

    /// Signs in with an Open WebUI API key, or an op:// reference to one. The key isn't stored: it's looked up each launch.
    func signIn(apiKey: String) async throws {
        guard let url = serverURL else { throw APIError(status: 0, message: "Enter a valid server address.") }
        let key = try await secrets.resolve(apiKey)
        let api = APIClient(baseURL: url, token: key)
        var user = try await api.sessionUser()
        user.token = key
        await signedIn(api: api, user: user)
    }

    private func signedIn(api: APIClient, user: SessionUser) async {
        self.api = api
        self.user = user
        phase = .signedIn
        if let token = api.token { socket.connect(baseURL: api.baseURL, token: token) }
        await refreshAll()
        #if DEBUG
        // LINDA_PROBE: what the server offers as plugins, for checking tool and function support.
        if ProcessInfo.processInfo.environment["LINDA_PROBE"] != nil {
            for model in models where model.isPipe || !model.actions.isEmpty || !model.filters.isEmpty {
                print("LINDA probe model \(model.id) pipe=\(model.isPipe) actions=\(model.actions.map(\.id)) filters=\(model.filters.map(\.id)) defaults=\(model.defaultFilterIds)")
            }
            await reloadTools()
            print("LINDA probe tools \(tools.map(\.id)) userValves=\(userValveTools.sorted())")
            for id in userValveTools.sorted() {
                if let v = try? await api.valves("tools", id: id, user: true), let spec = v.spec,
                   let data = try? JSONEncoder().encode(spec) {
                    print("LINDA probe uservalves \(id) \(String(decoding: data, as: UTF8.self)) fields=\(ValveField.fields(from: spec).map { "\($0.key):\($0.control)" })")
                }
            }
            for tool in tools where !tool.id.hasPrefix("server:") {
                if let item: JSONValue = try? await api.get("/api/v1/tools/id/\(tool.id)"), let code = item["content"]?.string {
                    let events = code.matches(of: /["']type["']\s*:\s*["']([a-z:_]+)["']/).map { String($0.1) }
                    print("LINDA probe source \(tool.id) events=\(Set(events).sorted()) html=\(code.contains("HTMLResponse"))")
                }
            }
            if let functions: JSONValue = try? await api.get("/api/v1/functions/") {
                for f in functions.array ?? [] {
                    print("LINDA probe function \(f["id"]?.string ?? "") type=\(f["type"]?.string ?? "") active=\(f["is_active"]?.bool ?? false) global=\(f["is_global"]?.bool ?? false)")
                }
            }
        }
        #endif
    }

    func signOut() async {
        await api?.signOut()
        if let url = serverURL { Keychain.delete(account: url.absoluteString) }
        socket.disconnect()
        api = nil
        user = nil
        chats = []; pinned = []; knowledge = []; models = []
        controllers = [:]
        draft = ChatController(app: self)
        selection = .newChat
        phase = .signedOut
    }

    // MARK: Lists

    private(set) var lastRefresh: Date?
    private(set) var isRefreshing = false

    /// Reloads from the server, at most once a minute unless forced (app activation calls it unforced).
    func refresh(force: Bool = true) async {
        guard phase == .signedIn, !isRefreshing else { return }
        if !force, let last = lastRefresh, Date().timeIntervalSince(last) < 60 { return }
        isRefreshing = true
        await refreshAll()
        isRefreshing = false
    }

    func refreshAll() async {
        guard let api else { return }
        defer { lastRefresh = Date() }
        async let config = try? api.config()
        async let models = try? api.models()
        self.config = await config
        let loaded = await models ?? []
        self.models = loaded.sorted { ($0.isCloudBridge ? 1 : 0, $0.name) < ($1.isCloudBridge ? 1 : 0, $1.name) }
        #if DEBUG
        if ProcessInfo.processInfo.environment["LINDA_MODELS"] != nil {
            for m in self.models { print("LINDA model \(m.id) | \(m.name) | vision=\(m.vision) explicit=\(m.visionExplicit) ctx=\(m.contextWindow.map(String.init) ?? "-")") }
        }
        #endif
        if !self.models.contains(where: { $0.id == selectedModelId }), let first = self.models.first {
            selectedModelId = first.id
        }
        await reloadChats()
        await reloadKnowledge()
        await reloadTools()
        // Once a launch: built-in tool, skill and model authoring off on any model that doesn't say yet.
        if !authoringChecked, user?.role == "admin", !self.models.isEmpty {
            authoringChecked = true
            do {
                let changed = try await Authoring.enforceDefaults(api: api, models: self.models)
                if changed > 0 { print("Linda: turned off built-in authoring on \(changed) models") }
                #if DEBUG
                if ProcessInfo.processInfo.environment["LINDA_AUTHORING_LOG"] != nil {
                    for state in try await Authoring.states(api: api, models: self.models) {
                        print("LINDA authoring", state.id, state.flags.map { "\($0)" } ?? "no row")
                    }
                }
                #endif
            } catch {
                authoringChecked = false
                print("Linda: authoring check failed:", error.localizedDescription)
            }
        }
    }
    @ObservationIgnored private var authoringChecked = false

    func reloadTools() async {
        guard let api else { return }
        tools = ((try? await api.tools()) ?? []).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        machines = config?.feature("enable_tool_servers") == false ? [] : ((try? await api.machines()) ?? [])
        var withValves: Set<String> = []
        await withTaskGroup(of: String?.self) { group in
            for tool in tools where !tool.id.hasPrefix("server:") {
                group.addTask {
                    let spec: JSONValue? = try? await api.get("/api/v1/tools/id/\(tool.id)/valves/user/spec")
                    return (spec?["properties"]?.object?.isEmpty ?? true) ? nil : tool.id
                }
            }
            for await id in group { if let id { withValves.insert(id) } }
        }
        userValveTools = withValves
    }

    /// Shows a plugin's toast for a few seconds.
    func notify(_ notice: PluginNotice) {
        guard !notice.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        notices.append(notice)
        if notices.count > 4 { notices.removeFirst() }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(notice.kind == "error" ? 8 : 5))
            dismiss(notice)
        }
    }

    func dismiss(_ notice: PluginNotice) { notices.removeAll { $0.id == notice.id } }

    func reloadChats() async {
        guard let api else { return }
        async let all = try? api.chats()
        async let pins = try? api.pinnedChats()
        pinned = await pins ?? pinned
        let pinnedIds = Set(pinned.map(\.id))
        chats = (await all ?? chats).filter { !pinnedIds.contains($0.id) }
    }

    func refreshChatList() { Task { await reloadChats() } }

    func reloadKnowledge() async {
        guard let api else { return }
        if let list = try? await api.knowledgeBases() { knowledge = list }
    }

    var localModels: [AIModel] { models.filter { !$0.isCloudBridge } }
    var bridgeModels: [AIModel] { models.filter(\.isCloudBridge) }

    func modelName(_ id: String?) -> String {
        guard let id else { return "" }
        return models.first { $0.id == id }?.name ?? id
    }

    // MARK: Chats

    func controller(for chatId: String) -> ChatController {
        if let existing = controllers[chatId] { return existing }
        let controller = ChatController(app: self, chatId: chatId)
        controllers[chatId] = controller
        return controller
    }

    /// Starts a fresh chat.
    func newChat() {
        draft = ChatController(app: self)
        selection = .newChat
    }

    /// Called once a new chat has its server id: keep it and show it in the sidebar.
    func register(_ controller: ChatController) {
        guard let id = controller.chatId else { return }
        controllers[id] = controller
        if controller === draft {
            draftJustSaved = selection == .newChat
            selection = .chat(id)
            draft = ChatController(app: self)
        }
    }

    func replyFinished(_ controller: ChatController) {
        Task {
            await reloadChats()
            // A reply may have made or attached a tool; pick it up for the next message.
            if let models = try? await api?.models(), !models.isEmpty {
                let byId = Dictionary(models.map { ($0.id, $0.toolIds) }, uniquingKeysWith: { a, _ in a })
                for i in self.models.indices { self.models[i].toolIds = byId[self.models[i].id] ?? self.models[i].toolIds }
            }
            await reloadTools()
        }
    }

    /// Server questions that wait for an answer go to the chat that owns the message.
    private func routeCall(_ event: JSONValue, reply: @escaping (JSONValue) -> Void) {
        let owner = ([draft] + Array(controllers.values)).first { $0.owns(event) }
        guard let owner, owner.ask(event, reply: reply) else {
            reply(["error": "Linda can't answer this request."])
            return
        }
    }

    /// Open WebUI's Tool Permissions (Admin › Settings › Interface); off means tools always run.
    var toolPermissionsEnabled: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.environment["LINDA_APPROVAL"] != nil { return true }
        #endif
        return config?.features?["enable_tool_permissions"]?.bool == true
    }
    /// Open WebUI's built-in sub-agents (Admin › Settings › Sub-agents): the model can hand work to `delegate_task`.
    var subAgentsEnabled: Bool { config?.features?["enable_subagents"]?.bool == true }
    var toolAutoReviewEnabled: Bool { config?.features?["enable_tool_permissions_auto"]?.bool == true }

    private func route(_ event: JSONValue) {
        draft.handle(event)
        for controller in controllers.values { controller.handle(event) }
        if event["data"]?["type"]?.string == "chat:title" || event["data"]?["type"]?.string == "chat:list" {
            refreshChatList()
        }
    }

    func perform(_ action: () async throws -> Void) async {
        do { try await action() } catch { lastError = error.localizedDescription }
    }

    func rename(_ chatId: String, to title: String) async {
        await perform { try await api?.renameChat(chatId, title: title) }
        controllers[chatId]?.title = title
        await reloadChats()
    }

    func togglePin(_ chatId: String) async {
        await perform { try await api?.togglePin(chatId) }
        await reloadChats()
    }

    /// A copy of a chat, holding the conversation up to `messageId`
    /// (the whole visible branch when nil). The copy opens; the original is unchanged.
    func fork(_ chatId: String, at messageId: String? = nil) async {
        guard let api else { return }
        await perform {
            let record = try await api.chat(chatId)
            guard case .object(var chat) = record.chat,
                  let all = record.chat["history"]?["messages"]?.object else { return }
            guard let leaf = messageId ?? record.chat["history"]?["currentId"]?.string, all[leaf] != nil else { return }
            // The path from the first message to the fork point.
            var path: [String] = []
            var cursor: String? = leaf
            while let id = cursor, let message = all[id], !path.contains(id) {
                path.insert(id, at: 0)
                cursor = message["parentId"]?.string
            }
            var kept: [String: JSONValue] = [:]
            for (index, id) in path.enumerated() {
                guard case .object(var message) = all[id]! else { continue }
                message["childrenIds"] = .array(index + 1 < path.count ? [.string(path[index + 1])] : [])
                kept[id] = .object(message)
            }
            let title = record.title + " (fork)"
            chat["title"] = .string(title)
            chat["history"] = .object(["messages": .object(kept), "currentId": .string(leaf)])
            chat["messages"] = .array(path.compactMap { kept[$0] })
            chat["id"] = nil
            let created = try await api.createChat(.object(chat))
            // The fork keeps the chat's tool switches.
            if let tools = ChatTools.load(chatId) { ChatTools.save(created.id, tools) }
            if OnePasswordChats.isOn(chatId) { OnePasswordChats.set(created.id, true) }
            await reloadChats()
            selection = .chat(created.id)
        }
    }

    func archive(_ chatId: String) async {
        await perform { try await api?.toggleArchive(chatId) }
        if selection == .chat(chatId) { selection = .newChat }
        await reloadChats()
    }

    func delete(_ chatId: String) async {
        await perform { try await api?.deleteChat(chatId) }
        controllers[chatId] = nil
        if selection == .chat(chatId) { selection = .newChat }
        await reloadChats()
    }

    func isPinned(_ chatId: String) -> Bool { pinned.contains { $0.id == chatId } }
}
