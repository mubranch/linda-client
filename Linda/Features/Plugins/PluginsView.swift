import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

/// One installed Open WebUI extension: a tool, a function (pipe, filter, action) or a tool server.
struct Plugin: Identifiable, Hashable {
    enum Kind: String {
        case tool = "Tool", pipe = "Pipe", filter = "Filter", action = "Action", server = "Tool server", mcp = "MCP server"

        var icon: String {
            switch self {
            case .tool: "wrench.and.screwdriver"
            case .pipe: "cpu"
            case .filter: "line.3.horizontal.decrease"
            case .action: "bolt"
            case .server: "server.rack"
            case .mcp: "point.3.connected.trianglepath.dotted"
            }
        }
        var isFunction: Bool { self == .pipe || self == .filter || self == .action }
        var isServer: Bool { self == .server || self == .mcp }
    }

    var id: String
    var name: String
    var kind: Kind
    var description: String
    var isActive: Bool
    var isGlobal: Bool = false
    var iconURL: URL? = nil
    /// A function that no model uses: not global and not attached to any model.
    var unused = false

    /// The API collection that owns it.
    var collection: String { kind.isFunction ? "functions" : "tools" }
}

/// What a source file declares, read the same way Open WebUI does (class name and docstring header).
struct PluginSource {
    var content: String
    var kind: Plugin.Kind?
    var title: String?
    var description: String?
    var author: String?
    var version: String?

    init(_ content: String) {
        self.content = content
        func has(_ pattern: String) -> Bool { content.range(of: pattern, options: .regularExpression) != nil }
        if has(#"(?m)^class Tools\b"#) { kind = .tool }
        else if has(#"(?m)^class Pipes?\b"#) { kind = .pipe }
        else if has(#"(?m)^class Filter\b"#) { kind = .filter }
        else if has(#"(?m)^class Action\b"#) { kind = .action }

        // Frontmatter: "key: value" lines inside the leading docstring.
        if let start = content.range(of: "\"\"\""), let end = content.range(of: "\"\"\"", range: start.upperBound..<content.endIndex) {
            for line in content[start.upperBound..<end.lowerBound].split(separator: "\n") {
                let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2 else { continue }
                switch parts[0].lowercased() {
                case "title": title = parts[1]
                case "description": description = parts[1]
                case "author": author = parts[1]
                case "version": version = parts[1]
                default: break
                }
            }
        }
    }

    /// A valid Python identifier for the plugin id.
    static func identifier(from name: String) -> String {
        var id = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "_" }.reduce(into: "") { $0.append($1) }
        while id.contains("__") { id = id.replacingOccurrences(of: "__", with: "_") }
        id = id.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if id.first?.isNumber ?? true { id = "plugin_" + id }
        return id
    }
}

/// Plugins: what's installed on the Open WebUI server, and installing more (admins only). The Skills and
/// Prompts filters show Workspace › Skills and Prompts, which anyone with the permission can add to.
struct PluginsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.openURL) private var openURL

    /// Which of Open WebUI's places a Settings pane shows: Workspace › Tools, Prompts or Skills, Admin Panel ›
    /// Functions, or Admin Settings › Integrations (tool and MCP servers).
    enum Filter: String, CaseIterable, Identifiable {
        case tools = "Tools", functions = "Functions", servers = "Servers", skills = "Skills", prompts = "Prompts"
        var id: Self { self }
        /// The Settings pane that shows it.
        var pane: SettingsPane {
            switch self {
            case .tools: .tools
            case .functions: .functions
            case .servers: .integrations
            case .skills: .skills
            case .prompts: .prompts
            }
        }
        /// Workspace items rather than server plugins: their own list, editor and Add button.
        var isWorkspace: Bool { self == .skills || self == .prompts }
    }

    @State private var plugins: [Plugin] = []
    @State private var loaded = false
    @State private var query = ""
    let filter: Filter
    @State private var installing: InstallRequest?
    @State private var askingURL = false
    @State private var url = ""
    @State private var importing = false
    @State private var configuring: ValvesTarget?
    @State private var viewing: Plugin?
    @State private var deleting: Plugin?
    @State private var error: String?
    @State private var community: [CommunityPlugin] = []
    @State private var loadingCommunity = false
    @State private var listFailed = false
    @State private var iconTask: Task<Void, Never>?
    @State private var library = WorkspaceLibrary()
    #if os(iOS)
    @State private var editingSkill: SkillEditRequest?
    @State private var editingPrompt: PromptEditRequest?
    #endif
    @State private var deletingSkill: WorkspaceSkill?
    @State private var deletingPrompt: WorkspacePrompt?
    /// What the file importer is open for: a SKILL.md rather than a plugin's source.
    @State private var importingSkill = false

    private var isAdmin: Bool { app.user?.role == "admin" }

    private var shown: [Plugin] {
        plugins.filter { plugin in
            let matchesFilter = switch filter {
            case .tools: plugin.kind == .tool
            case .functions: plugin.kind.isFunction
            case .servers: plugin.kind.isServer
            case .skills, .prompts: false
            }
            return matchesFilter && (query.isEmpty || plugin.name.localizedCaseInsensitiveContains(query)
                                     || plugin.description.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        workspaceDialogs(pluginDialogs(page))
    }

    /// A Settings pane's content. The Mac's Settings scroll it and it brings its own search and Add; iPhone
    /// pushes it as a page with the search in its navigation bar and Add in its toolbar.
    private var page: some View {
        #if os(macOS)
        loading(VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PageSearchField(text: $query)
                addControl.menuStyle(.button).fixedSize()
            }
            .padding(.bottom, 20)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading))
        #else
        loading(ScrollView {
            content
                .padding(.horizontal, PageMetrics.horizontalInset)
                .padding(.top, 16).padding(.bottom, 40)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .searchable(text: $query, prompt: searchPrompt)
        .toolbar { ToolbarItem(placement: .primaryAction) { addControl } }
        .refreshable { await load(); await loadWorkspace() })
        #endif
    }

    private var searchPrompt: String {
        switch filter {
        case .skills: "Search skills"
        case .prompts: "Search prompts"
        case .functions: "Search functions"
        case .servers: "Search tool servers"
        case .tools: "Search tools"
        }
    }

    @ViewBuilder private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if filter.isWorkspace {
                workspace
            } else {
                pluginSections
            }
        }
    }

    /// Loads the pane's lists when it appears.
    private func loading(_ content: some View) -> some View {
        content
            .task { await load() }
            .task(id: filter) { await loadWorkspace() }
            .onDisappear { iconTask?.cancel() }
    }

    /// The Skills and Prompts filters' sheets and dialogs.
    private func workspaceDialogs(_ content: some View) -> some View {
        content
        #if os(iOS)
        .sheet(item: $editingSkill) { request in
            SkillEditor(request: request, onSaved: { await library.skillsChanged(app) }, close: { editingSkill = nil })
                .presentationBackground(Palette.panel)
        }
        .sheet(item: $editingPrompt) { request in
            PromptEditor(request: request, onSaved: { await library.promptsChanged(app) }, close: { editingPrompt = nil })
                .presentationBackground(Palette.panel)
        }
        #endif
        .confirmationDialog("Delete \(deletingSkill?.name ?? "skill")?", isPresented: Binding(get: { deletingSkill != nil }, set: { if !$0 { deletingSkill = nil } }), presenting: deletingSkill) { skill in
            Button("Delete", role: .destructive) { Task { await library.delete(skill, app: app) } }
        } message: { _ in
            Text("This removes it from your Open WebUI server, and from chats that use it.")
        }
        .confirmationDialog("Delete \(deletingPrompt.map { "/" + $0.command } ?? "prompt")?", isPresented: Binding(get: { deletingPrompt != nil }, set: { if !$0 { deletingPrompt = nil } }), presenting: deletingPrompt) { prompt in
            Button("Delete", role: .destructive) { Task { await library.delete(prompt, app: app) } }
        } message: { _ in
            Text("This removes it from your Open WebUI server.")
        }
    }

    // MARK: Workspace

    @ViewBuilder private var workspace: some View {
        if let error = library.error {
            notice(error).foregroundStyle(.red).padding(.bottom, 24)
        }
        if filter == .skills {
            section("Your skills") {
                SkillsList(library: library, query: query, edit: { edit($0) }, delete: { deletingSkill = $0 })
                    .uiTestID("workspace.skills")
            }
        } else {
            section("Your prompts") {
                PromptsList(library: library, query: query, edit: { edit($0) }, delete: { deletingPrompt = $0 })
                    .uiTestID("workspace.prompts")
            }
        }
    }

    /// The Mac opens the editors as a palette over the window; iPhone as a sheet.
    private func edit(_ request: SkillEditRequest) {
        #if os(macOS)
        app.workspaceEditor = .skill(request, onSaved: { [library, app] in await library.skillsChanged(app) })
        #else
        editingSkill = request
        #endif
    }

    private func edit(_ request: PromptEditRequest) {
        #if os(macOS)
        app.workspaceEditor = .prompt(request, onSaved: { [library, app] in await library.promptsChanged(app) })
        #else
        editingPrompt = request
        #endif
    }

    private func loadWorkspace() async {
        switch filter {
        case .skills: await library.loadSkills(app)
        case .prompts: await library.loadPrompts(app)
        default: break
        }
    }

    // MARK: Plugins

    @ViewBuilder private var pluginSections: some View {
        if !isAdmin {
            notice("Installing and changing plugins needs an admin account on your Open WebUI server. You can still turn installed plugins on for a chat from the composer's tools menu.")
                .padding(.bottom, 24)
        }
        if let error {
            notice(error).foregroundStyle(.red).padding(.bottom, 24)
        }
        section(filter == .servers ? "Tool servers" : filter == .functions ? "Your functions" : "Your tools") { installedList.uiTestID("plugins.installed") }
        if filter != .servers {
            section("Discover") { discover }.padding(.top, 36)
        }
    }

    /// The plugin filters' sheets and dialogs. One file importer serves both a plugin's .py and a SKILL.md.
    private func pluginDialogs(_ content: some View) -> some View {
        content
        .alert("Install from URL", isPresented: $askingURL) {
            TextField("https://github.com/…/plugin.py", text: $url)
            Button("Load") { Task { await loadURL() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A GitHub or raw link to a tool or function's .py file.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: importingSkill ? UTType.skillFile : [.pythonScript, .plainText, .sourceCode]) { result in
            guard case .success(let file) = result else { return }
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else {
                if importingSkill { library.error = "Couldn't read \(file.lastPathComponent)." }
                return
            }
            if importingSkill {
                var parsed = SkillFile(text)
                // A SKILL.md without a name is named after its folder (skills ship as <name>/SKILL.md), else the file.
                if parsed.name == nil {
                    let base = file.deletingPathExtension().lastPathComponent
                    parsed.name = base.uppercased() == "SKILL" ? file.deletingLastPathComponent().lastPathComponent : base
                }
                edit(SkillEditRequest(file: parsed))
            } else {
                installing = InstallRequest(source: PluginSource(text), origin: file.lastPathComponent,
                                            fallbackName: file.deletingPathExtension().lastPathComponent)
            }
        }
        .sheet(item: $installing) { request in
            InstallPluginSheet(request: request) { await load() }
        }
        .sheet(item: $configuring) { target in
            ValvesSheet(target: target)
        }
        .sheet(item: $viewing) { plugin in
            SourceSheet(plugin: plugin)
        }
        .confirmationDialog("Delete \(deleting?.name ?? "plugin")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { plugin in
            Button("Delete", role: .destructive) { Task { await delete(plugin) } }
        } message: { _ in
            Text("This removes it from your Open WebUI server for everyone.")
        }
    }

    // MARK: Header

    /// Add: a new or imported skill, a new prompt, or a plugin from a URL or a file.
    @ViewBuilder private var addControl: some View {
        if filter == .skills {
            Menu {
                Button("New Skill", systemImage: "plus") { edit(SkillEditRequest()) }
                Button("Import SKILL.md…", systemImage: "doc.badge.plus") { importingSkill = true; importing = true }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .tip("Add skill")
        } else if filter == .prompts {
            Button("New Prompt", systemImage: "plus") { edit(PromptEditRequest()) }
                .tip("Create new prompt")
        } else {
            pluginAddMenu
        }
    }

    private var pluginAddMenu: some View {
        Menu {
            Button("Install from URL…", systemImage: "link") { url = ""; askingURL = true }
            Button("Import File…", systemImage: "doc.badge.plus") { importingSkill = false; importing = true }
            if let server = app.serverURL {
                Divider()
                Button("Add Tool or MCP Server…", systemImage: "server.rack") {
                    openURL(server.appending(path: "admin/settings/integrations"))
                }
            }
        } label: {
            Label("Add", systemImage: "plus")
        }
        .disabled(!isAdmin)
        .tip(isAdmin ? "Add plugin" : "Adding plugins needs admin account")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(look.titleFont).foregroundStyle(Palette.text)
            content()
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    // MARK: Installed

    @ViewBuilder private var installedList: some View {
        if !loaded {
            ProgressView().controlSize(.small).padding(.vertical, 12)
        } else if shown.isEmpty {
            Text(plugins.isEmpty && listFailed ? "Couldn't load your plugins. Pull to refresh or try again later."
                 : plugins.isEmpty ? "Nothing installed yet. Use Add to install a tool or function from a URL or a file."
                                 : "No plugins match.")
                .font(look.uiFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 12)
        } else {
            VStack(spacing: 0) {
                ForEach(shown) { plugin in
                    PluginRow(plugin: plugin, isAdmin: isAdmin,
                              toggle: { Task { await toggle(plugin) } },
                              toggleGlobal: { Task { await toggleGlobal(plugin) } },
                              configure: { configuring = ValvesTarget(collection: plugin.collection, id: plugin.id, name: plugin.name, user: false) },
                              configureMine: { configuring = ValvesTarget(collection: plugin.collection, id: plugin.id, name: plugin.name, user: true) },
                              viewSource: { viewing = plugin },
                              delete: { deleting = plugin })
                    if plugin.id != shown.last?.id { Divider().padding(.leading, 52) }
                }
            }
        }
    }

    // MARK: Discover

    private var discover: some View {
        VStack(alignment: .leading, spacing: 14) {
            if community.isEmpty {
                if loadingCommunity {
                    ProgressView().controlSize(.small).padding(.vertical, 12)
                } else {
                    Text(query.isEmpty ? "Couldn't reach the Open WebUI community library." : "No community plugins match.")
                        .font(look.uiFont).foregroundStyle(Palette.secondaryText).padding(.vertical, 12)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 32, alignment: .top), GridItem(.flexible(), alignment: .top)],
                          alignment: .leading, spacing: 0) {
                    ForEach(community) { item in
                        CommunityCard(item: item, installed: installedIds.contains(item.pluginId)) {
                            installing = InstallRequest(source: PluginSource(item.content), origin: item.pageURL.absoluteString,
                                                        fallbackName: item.name, suggestedId: item.pluginId)
                        }
                        .disabled(!isAdmin)
                    }
                }
            }
            Text("From the Open WebUI community library. Installing shows you the source first.")
                .font(look.captionFont).foregroundStyle(Palette.secondaryText)
        }
        .task(id: "\(filter.rawValue)|\(query)") { await loadCommunity() }
    }

    private var installedIds: Set<String> { Set(plugins.map(\.id)) }

    private func loadCommunity() async {
        if !query.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }   // debounce typing
        guard !Task.isCancelled else { return }
        loadingCommunity = true
        defer { loadingCommunity = false }
        let types: [String] = switch filter {
        case .tools: ["tool"]
        case .functions: ["function"]
        case .servers, .skills, .prompts: []
        }
        var items: [CommunityPlugin] = []
        for type in types {
            items += await CommunityPlugin.fetch(type: type, query: query)
        }
        guard !Task.isCancelled else { return }
        community = items.sorted { $0.downloads > $1.downloads }
    }

    // MARK: Data

    /// Plugins without their own icon get the one from their openwebui.com page (matched by id, then name).
    /// Iterates a snapshot and finds each row again by id after every await: `load()` can replace `plugins` meanwhile.
    private func findCommunityIcons() async {
        for plugin in plugins where plugin.iconURL == nil {
            guard !Task.isCancelled else { return }
            let type: String
            switch plugin.kind {
            case .tool: type = "tool"
            case .pipe, .filter, .action: type = "function"
            default: continue
            }
            if let cached = CommunityIconCache.url(for: plugin.id) {
                if let index = plugins.firstIndex(where: { $0.id == plugin.id }) { plugins[index].iconURL = cached }
                continue
            }
            let matches = await CommunityPlugin.fetch(type: type, query: plugin.name)
            guard !Task.isCancelled else { return }
            let match = matches.first { $0.pluginId == plugin.id }
                ?? matches.first { $0.name.localizedCaseInsensitiveCompare(plugin.name) == .orderedSame }
            guard let url = match?.imageURL, let index = plugins.firstIndex(where: { $0.id == plugin.id }) else { continue }
            plugins[index].iconURL = url
            CommunityIconCache.store(url, for: plugin.id)
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        iconTask?.cancel()
        var result: [Plugin] = []
        var failure: Error?
        func fetch(_ path: String) async -> JSONValue? {
            do { return try await api.get(path) as JSONValue } catch { if failure == nil { failure = error }; return nil }
        }
        if let tools = await fetch("/api/v1/tools/list") {
            for item in tools.array ?? [] {
                guard let id = item["id"]?.string else { continue }
                result.append(Plugin(id: id, name: item["name"]?.string ?? id, kind: .tool,
                                     description: item["meta"]?["description"]?.string ?? "",
                                     isActive: item["is_active"]?.bool ?? true,
                                     iconURL: item["meta"]?["manifest"]?["icon_url"]?.string.flatMap(URL.init(string:))))
            }
        }
        // Everyone can see the server's functions (and change their own settings for them).
        if let functions = await fetch("/api/v1/functions/") {
            for item in functions.array ?? [] {
                guard let id = item["id"]?.string else { continue }
                let kind: Plugin.Kind = switch item["type"]?.string { case "filter": .filter; case "action": .action; default: .pipe }
                result.append(Plugin(id: id, name: item["name"]?.string ?? id, kind: kind,
                                     description: item["meta"]?["description"]?.string ?? "",
                                     isActive: item["is_active"]?.bool ?? false,
                                     isGlobal: item["is_global"]?.bool ?? false,
                                     iconURL: item["meta"]?["manifest"]?["icon_url"]?.string.flatMap(URL.init(string:)),
                                     unused: kind == .filter && item["is_global"]?.bool != true
                                        && !app.models.contains { $0.filterIds.contains(id) }))
            }
        }
        // Tool and MCP servers are configured in the admin panel; listed here so everything is in one place.
        if let all = await fetch("/api/v1/tools/") {
            for item in all.array ?? [] {
                guard let id = item["id"]?.string, id.hasPrefix("server:") else { continue }
                result.append(Plugin(id: id, name: item["name"]?.string ?? id,
                                     kind: id.hasPrefix("server:mcp:") ? .mcp : .server,
                                     description: item["meta"]?["description"]?.string ?? "", isActive: true))
            }
        }
        if let failure {
            // Keep the previous list rather than reporting that nothing is installed.
            if !(failure is CancellationError) && (failure as? URLError)?.code != .cancelled {
                error = "Couldn't load your plugins: \(failure.localizedDescription)"
                listFailed = true
            }
        } else {
            plugins = result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            listFailed = false
            if error?.hasPrefix("Couldn't load your plugins") == true { error = nil }
        }
        loaded = true
        await app.reloadTools()
        iconTask?.cancel()
        iconTask = Task { await findCommunityIcons() }
    }

    private func run(_ action: () async throws -> Void) async {
        do { try await action(); error = nil } catch { self.error = error.localizedDescription }
        await load()
    }

    private func toggle(_ plugin: Plugin) async {
        guard let api = app.api else { return }
        await run { let _: JSONValue = try await api.post("/api/v1/\(plugin.collection)/id/\(plugin.id)/toggle") }
    }

    private func toggleGlobal(_ plugin: Plugin) async {
        guard let api = app.api else { return }
        await run { let _: JSONValue = try await api.post("/api/v1/functions/id/\(plugin.id)/toggle/global") }
    }

    private func delete(_ plugin: Plugin) async {
        guard let api = app.api else { return }
        await run { try await api.delete("/api/v1/\(plugin.collection)/id/\(plugin.id)/delete") }
    }

    private func loadURL() async {
        guard let api = app.api, let link = URL(string: url.trimmingCharacters(in: .whitespaces)), link.scheme?.hasPrefix("http") == true else {
            error = "That doesn't look like a web link."
            return
        }
        do {
            // The server fetches the file (and turns GitHub page links into raw links).
            let loaded: JSONValue = try await api.post("/api/v1/functions/load/url", body: ["url": .string(link.absoluteString)])
            guard let content = loaded["content"]?.string else { throw APIError(status: 0, message: "No code at that link.") }
            error = nil
            installing = InstallRequest(source: PluginSource(content), origin: link.absoluteString,
                                        fallbackName: loaded["name"]?.string ?? "plugin")
        } catch {
            self.error = "Couldn't load that link: \(error.localizedDescription)"
        }
    }
}

struct InstallRequest: Identifiable {
    let id = UUID()
    var source: PluginSource
    var origin: String
    var fallbackName: String
    var suggestedId: String? = nil
}

/// A tool or function shared on openwebui.com (its public API at api.openwebui.com).
struct CommunityPlugin: Identifiable, Hashable {
    var id: String
    var slug: String
    var type: String
    var pluginId: String
    var name: String
    var description: String
    var author: String
    var downloads: Int
    var content: String
    var version: String?
    var votes: Int
    var updatedAt: Date?
    var imageURL: URL?

    var kind: Plugin.Kind { type == "tool" ? .tool : (PluginSource(content).kind ?? .pipe) }
    var pageURL: URL { URL(string: "https://openwebui.com/posts/\(slug)")! }

    static func fetch(type: String, query: String) async -> [CommunityPlugin] {
        var components = URLComponents(string: "https://api.openwebui.com/api/v1/posts/" + (query.isEmpty ? "feed" : "search"))!
        components.queryItems = [URLQueryItem(name: "type", value: type), URLQueryItem(name: "sort", value: "top"),
                                 URLQueryItem(name: "page", value: "1")]
        if !query.isEmpty { components.queryItems?.append(URLQueryItem(name: "query", value: query)) }
        guard let url = components.url,
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        let posts = json.array ?? json["items"]?.array ?? []
        return posts.compactMap { post in
            let plugin = post["data"]?[type]
            guard let id = post["id"]?.string, let content = plugin?["content"]?.string, let pluginId = plugin?["id"]?.string else { return nil }
            let name = plugin?["name"]?.string ?? post["title"]?.string ?? pluginId
            return CommunityPlugin(id: id, slug: post["slug"]?.string ?? id, type: type, pluginId: pluginId, name: name,
                                   description: plugin?["meta"]?["description"]?.string ?? "",
                                   author: post["user"]?["name"]?.string ?? post["user"]?["username"]?.string ?? "",
                                   downloads: post["downloads"]?.int ?? 0, content: content,
                                   version: plugin?["meta"]?["manifest"]?["version"]?.string,
                                   votes: (post["upvotes"]?.int ?? 0) - (post["downvotes"]?.int ?? 0),
                                   updatedAt: post["updatedAt"]?.double.map { Date(timeIntervalSince1970: $0) },
                                   imageURL: (plugin?["meta"]?["manifest"]?["icon_url"]?.string ?? post["user"]?["profileImageUrl"]?.string)
                                       .flatMap(URL.init(string:)))
        }
    }
}

/// A community plugin as a card, like the reference app's connector cards.
private struct CommunityCard: View {
    @Environment(Look.self) private var look
    let item: CommunityPlugin
    let installed: Bool
    let install: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: install) {
            HStack(alignment: .top, spacing: 14) {
                RemoteIcon(url: item.imageURL, fallback: item.kind.icon)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.hairline))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                        if let version = item.version {
                            Text("v" + version).textRole(.smallCode).foregroundStyle(Palette.secondaryText)
                        }
                        if installed {
                            Image(systemName: "checkmark.circle").font(.system(size: 12, weight: .light))
                                .foregroundStyle(Palette.secondaryText).tip("Installed")
                        }
                    }
                    if !item.description.isEmpty {
                        Text(item.description).font(look.uiFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                    Text([item.kind.rawValue, item.author.isEmpty ? nil : item.author,
                          "\(item.votes) votes",
                          "\(item.downloads.formatted(.number.notation(.compactName))) downloads",
                          item.updatedAt?.formatted(.relative(presentation: .named))].compactMap { $0 }.joined(separator: " · "))
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 14)
            .padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(hovering ? Palette.hover : .clear))
            .overlay(alignment: .bottom) { Rectangle().fill(Palette.hairline).frame(height: 0.5).padding(.leading, 58) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .tip(installed ? "Already installed" : "Review and install")
    }
}

private struct PluginRow: View {
    @Environment(Look.self) private var look
    let plugin: Plugin
    let isAdmin: Bool
    let toggle: () -> Void
    let toggleGlobal: () -> Void
    let configure: () -> Void
    let configureMine: () -> Void
    let viewSource: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 14) {
            RemoteIcon(url: plugin.iconURL, fallback: plugin.kind.icon)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.hairline))
            VStack(alignment: .leading, spacing: 4) {
                Text(plugin.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: 6) {
                    Text(plugin.kind.rawValue)
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    if !plugin.isActive { Text("Off").font(look.captionFont).foregroundStyle(.orange) }
                    if plugin.isGlobal { Text("· On for all models").font(look.captionFont).foregroundStyle(Palette.secondaryText) }
                    if plugin.unused {
                        Text("· Not used by any model").font(look.captionFont).foregroundStyle(.orange)
                            .tip("Choose “Use for all models” in ⋯ menu, or add to model in Open WebUI")
                    }
                    if !plugin.description.isEmpty {
                        Text("· " + plugin.description).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 8)
            if !plugin.kind.isServer {
                PanelMenu {
                    if isAdmin {
                        Button(plugin.isActive ? "Turn off" : "Turn on", systemImage: plugin.isActive ? "pause.circle" : "play.circle", action: toggle)
                        if plugin.kind.isFunction {
                            Button(plugin.isGlobal ? "Stop using for all models" : "Use for all models", systemImage: "globe", action: toggleGlobal)
                        }
                        Button("Settings…", systemImage: "slider.horizontal.3", action: configure)
                    }
                    // UserValves: what each person sets for themselves (Open WebUI's chat Controls › Valves).
                    Button("Your settings…", systemImage: "person.crop.circle", action: configureMine)
                    if isAdmin {
                        Button("View source", systemImage: "chevron.left.forwardslash.chevron.right", action: viewSource)
                        MenuDivider()
                        Button("Delete…", systemImage: "trash", role: .destructive, action: delete)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(look.iconFont)
                }
                .menuStyle(.button).buttonStyle(IconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .opacity(hovering ? 1 : 0.6)
                .tip("Show more actions")
                .accessibilityLabel("More actions for \(plugin.name)")
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}

/// Shows the code that will run on the server and asks before installing it.
private struct InstallPluginSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    let request: InstallRequest
    let onInstalled: () async -> Void

    @State private var name = ""
    @State private var id = ""
    @State private var installing = false
    @State private var error: String?

    private var source: PluginSource { request.source }

    private var kindLine: String? {
        source.kind.map { kind in
            kind.rawValue + [source.author.map { " by \($0)" }, source.version.map { " · v\($0)" }].compactMap { $0 }.joined()
        }
    }

    var body: some View {
        SheetContainer("Install \(name.isEmpty ? "Plugin" : name)", subtitle: kindLine, width: .code, height: 600,
                       primary: SheetAction(title: "Install", isEnabled: source.kind != nil && !name.isEmpty && !id.isEmpty, isBusy: installing) {
                           Task { await install() }
                       },
                       error: error, id: "plugin.install") {
            if source.kind == nil {
                SheetNote(text: "This file doesn't look like an Open WebUI tool or function (no Tools, Pipe, Filter or Action class).",
                          kind: .error)
            }
            if let description = source.description { SheetNote(text: description) }
            SheetSection {
                SheetField("Name") { TextField("Name", text: $name) }
                SheetField("ID") { TextField("ID", text: $id) }
            }
            SheetNote(text: "This code runs on your Open WebUI server with the server's permissions. Only install plugins you trust. From \(request.origin).",
                      kind: .warning)
            SheetSection("Source") { SheetCode(text: source.content) }
        }
        .onAppear {
            name = source.title ?? request.fallbackName.replacingOccurrences(of: "_", with: " ").capitalized
            id = request.suggestedId ?? PluginSource.identifier(from: source.title ?? request.fallbackName)
        }
    }

    private func install() async {
        guard let api = app.api, let kind = source.kind else { return }
        installing = true
        defer { installing = false }
        let collection = kind.isFunction ? "functions" : "tools"
        let body: JSONValue = [
            "id": .string(PluginSource.identifier(from: id)),
            "name": .string(name),
            "content": .string(source.content),
            "meta": ["description": .string(source.description ?? ""), "manifest": [:]],
        ]
        do {
            let created: JSONValue = try await api.post("/api/v1/\(collection)/create", body: body)
            // Functions arrive switched off; turn the new one on so it's usable right away.
            if kind.isFunction, let newId = created["id"]?.string, created["is_active"]?.bool != true {
                let _: JSONValue = try await api.post("/api/v1/functions/id/\(newId)/toggle")
            }
            await onInstalled()
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct SourceSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let plugin: Plugin
    @State private var content = ""

    var body: some View {
        SheetContainer(plugin.name, subtitle: "Source", width: .code, height: 560, id: "plugin.source") {
            if content.isEmpty {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity)
            } else {
                SheetCode(text: content)
            }
        }
        .task {
            let item: JSONValue? = try? await app.api?.get("/api/v1/\(plugin.collection)/id/\(plugin.id)")
            content = item?["content"]?.string ?? "No source available."
        }
    }
}


/// A plugin's icon (a tool's, a filter's, an action's or one from the community library): a web image, a path
/// on the server (fetched with the session), or an inline data: URL (often SVG); its symbol while it loads,
/// and for good when there's none or it doesn't load.
struct RemoteIcon: View {
    @Environment(AppModel.self) private var app
    let url: URL?
    let fallback: String
    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: fallback).font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
            }
        }
        // Tests: whether the image or the symbol shows.
        .uiTestID(image == nil ? "pluginIcon.symbol" : "pluginIcon.image")
        .task(id: url) {
            image = nil
            guard let url else { return }
            image = await PluginIconCache.shared.image(for: url.absoluteString, api: app.api)
        }
    }
}

/// Plugin icons by URL: in memory for the session and on disk across launches (Caches/PluginIcons), so a
/// menu of plugins doesn't fetch them again; one that failed isn't asked for again this session.
@MainActor
final class PluginIconCache {
    static let shared = PluginIconCache()
    private var memory: [String: Image] = [:]
    private var failed: Set<String> = []
    private var loading: [String: Task<Image?, Never>] = [:]
    let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "PluginIcons", directoryHint: .isDirectory)
    }

    /// The disk file for an icon's link: its SHA-256, so any URL (data: ones too) makes a safe file name.
    nonisolated static func fileName(for link: String) -> String {
        SHA256.hash(data: Data(link.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// An image from icon bytes, or nil when they aren't one (an error page, an empty body).
    nonisolated static func decode(_ data: Data) -> Image? {
        #if os(macOS)
        guard !data.isEmpty, let picture = NSImage(data: data), picture.size.width > 0 else { return nil }
        return Image(nsImage: picture)
        #else
        guard !data.isEmpty, let picture = UIImage(data: data), picture.size.width > 0 else { return nil }
        return Image(uiImage: picture)
        #endif
    }

    func image(for link: String, api: APIClient?) async -> Image? {
        if let image = memory[link] { return image }
        if failed.contains(link) { return nil }
        if let task = loading[link] { return await task.value }
        let file = directory.appending(path: Self.fileName(for: link))
        let task = Task<Image?, Never> {
            if let data = try? Data(contentsOf: file), let image = Self.decode(data) { return image }
            guard let api, let data = try? await api.markdownImage(link), let image = Self.decode(data) else { return nil }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return image
        }
        loading[link] = task
        let image = await task.value
        loading[link] = nil
        if let image { memory[link] = image } else { failed.insert(link) }
        return image
    }
}

/// Remembers community icons found for installed plugins, so rows don't search again.
enum CommunityIconCache {
    private static let key = "plugins.communityIcons"
    static func url(for id: String) -> URL? {
        (UserDefaults.standard.dictionary(forKey: key)?[id] as? String).flatMap(URL.init(string:))
    }
    static func store(_ url: URL, for id: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[id] = url.absoluteString
        UserDefaults.standard.set(all, forKey: key)
    }
}
