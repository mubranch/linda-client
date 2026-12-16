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

/// Plugins: what's installed on the Open WebUI server, and installing more (admins only).
struct PluginsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.openURL) private var openURL

    enum Filter: String, CaseIterable, Identifiable { case all = "All", tools = "Tools", functions = "Functions", servers = "Servers"; var id: Self { self } }

    @State private var plugins: [Plugin] = []
    @State private var loaded = false
    @State private var query = ""
    @State private var filter: Filter = .all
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

    private var isAdmin: Bool { app.user?.role == "admin" }

    private var shown: [Plugin] {
        plugins.filter { plugin in
            let matchesFilter = switch filter {
            case .all: true
            case .tools: plugin.kind == .tool
            case .functions: plugin.kind.isFunction
            case .servers: plugin.kind.isServer
            }
            return matchesFilter && (query.isEmpty || plugin.name.localizedCaseInsensitiveContains(query)
                                     || plugin.description.localizedCaseInsensitiveContains(query))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !isAdmin {
                    notice("Installing and changing plugins needs an admin account on your Open WebUI server. You can still turn installed plugins on for a chat from the composer's tools menu.")
                        .padding(.bottom, 24)
                }
                if let error {
                    notice(error).foregroundStyle(.red).padding(.bottom, 24)
                }
                section("Your plugins") { installedList }
                section("Discover") { discover }.padding(.top, 36)
            }
            .padding(.horizontal, PageMetrics.horizontalInset)
            .padding(.top, 36).padding(.bottom, 40)
            .frame(maxWidth: .infinity, alignment: .leading)   // fill the width even without a full-width header
            .frame(maxWidth: PageMetrics.maxWidth)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Plugins")
        .searchable(text: $query, placement: .toolbar, prompt: "Search plugins")
        .toolbar { toolbarItems }
        .task { await load() }
        .refreshable { await load() }
        .alert("Install from URL", isPresented: $askingURL) {
            TextField("https://github.com/…/plugin.py", text: $url)
            Button("Load") { Task { await loadURL() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A GitHub or raw link to a tool or function's .py file.")
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pythonScript, .plainText, .sourceCode]) { result in
            guard case .success(let file) = result else { return }
            let scoped = file.startAccessingSecurityScopedResource()
            defer { if scoped { file.stopAccessingSecurityScopedResource() } }
            if let text = try? String(contentsOf: file, encoding: .utf8) {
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

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            Picker("Show", selection: $filter) {
                ForEach(Filter.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            .tip("Show")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button("Install from URL…", systemImage: "link") { url = ""; askingURL = true }
                Button("Import File…", systemImage: "doc.badge.plus") { importing = true }
                if let server = app.serverURL {
                    Divider()
                    Button("Add Tool or MCP Server…", systemImage: "server.rack") {
                        openURL(server.appending(path: "admin/settings/tools"))
                    }
                }
            } label: {
                Label("Add", systemImage: "plus")
            }
            .disabled(!isAdmin)
            .tip(isAdmin ? "Add a plugin" : "Adding plugins needs an admin account")
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(look.uiFont.weight(.medium)).foregroundStyle(Palette.text)
            content()
        }
    }

    private func notice(_ text: String) -> some View {
        Text(text).font(look.uiFont).foregroundStyle(Palette.secondaryText)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Installed

    @ViewBuilder private var installedList: some View {
        if !loaded {
            ProgressView().controlSize(.small).padding(.vertical, 12)
        } else if shown.isEmpty {
            Text(plugins.isEmpty ? "Nothing installed yet. Use Add to install a tool or function from a URL or a file."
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
        case .servers: []
        case .all: ["tool", "function"]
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
    private func findCommunityIcons() async {
        for index in plugins.indices where plugins[index].iconURL == nil {
            let plugin = plugins[index]
            let type: String
            switch plugin.kind {
            case .tool: type = "tool"
            case .pipe, .filter, .action: type = "function"
            default: continue
            }
            if let cached = CommunityIconCache.url(for: plugin.id) { plugins[index].iconURL = cached; continue }
            let matches = await CommunityPlugin.fetch(type: type, query: plugin.name)
            let match = matches.first { $0.pluginId == plugin.id }
                ?? matches.first { $0.name.localizedCaseInsensitiveCompare(plugin.name) == .orderedSame }
            guard let url = match?.imageURL, plugins.indices.contains(index), plugins[index].id == plugin.id else { continue }
            plugins[index].iconURL = url
            CommunityIconCache.store(url, for: plugin.id)
        }
    }

    private func load() async {
        guard let api = app.api else { return }
        var result: [Plugin] = []
        if let tools: JSONValue = try? await api.get("/api/v1/tools/list") {
            for item in tools.array ?? [] {
                guard let id = item["id"]?.string else { continue }
                result.append(Plugin(id: id, name: item["name"]?.string ?? id, kind: .tool,
                                     description: item["meta"]?["description"]?.string ?? "",
                                     isActive: item["is_active"]?.bool ?? true,
                                     iconURL: item["meta"]?["manifest"]?["icon_url"]?.string.flatMap(URL.init(string:))))
            }
        }
        // Everyone can see the server's functions (and change their own settings for them).
        if let functions: JSONValue = try? await api.get("/api/v1/functions/") {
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
        if let all: JSONValue = try? await api.get("/api/v1/tools/") {
            for item in all.array ?? [] {
                guard let id = item["id"]?.string, id.hasPrefix("server:") else { continue }
                result.append(Plugin(id: id, name: item["name"]?.string ?? id,
                                     kind: id.hasPrefix("server:mcp:") ? .mcp : .server,
                                     description: item["meta"]?["description"]?.string ?? "", isActive: true))
            }
        }
        plugins = result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        loaded = true
        await findCommunityIcons()
        await app.reloadTools()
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
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                        if let version = item.version {
                            Text("v" + version).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.secondaryText)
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
            .background(RoundedRectangle(cornerRadius: 10).fill(hovering ? PageMetrics.cardFill : .clear))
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
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.hairline))
            VStack(alignment: .leading, spacing: 4) {
                Text(plugin.name).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                HStack(spacing: 6) {
                    Text(plugin.kind.rawValue)
                        .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 5))
                    if !plugin.isActive { Text("Off").font(look.captionFont).foregroundStyle(.orange) }
                    if plugin.isGlobal { Text("· On for all models").font(look.captionFont).foregroundStyle(Palette.secondaryText) }
                    if plugin.unused {
                        Text("· Not used by any model").font(look.captionFont).foregroundStyle(.orange)
                            .tip("Choose “Use for all models” in the ⋯ menu, or add it to a model in Open WebUI.")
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
                .tip("More")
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

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                if let kind = source.kind {
                    HStack(spacing: 8) {
                        Image(systemName: kind.icon)
                        Text(kind.rawValue + [source.author.map { " by \($0)" }, source.version.map { " · v\($0)" }].compactMap { $0 }.joined())
                    }
                    .font(look.uiFont).foregroundStyle(Palette.secondaryText)
                } else {
                    Text("This file doesn't look like an Open WebUI tool or function (no Tools, Pipe, Filter or Action class).")
                        .font(look.uiFont).foregroundStyle(.red)
                }
                if let description = source.description { Text(description).font(look.uiFont) }
                Form {
                    TextField("Name", text: $name)
                    TextField("ID", text: $id)
                }
                .formStyle(.columns)
                Text("This code will run on your Open WebUI server with the server's permissions. Only install plugins you trust. From: \(request.origin)")
                    .font(look.captionFont).foregroundStyle(.orange)
                ScrollView([.vertical, .horizontal]) {
                    Text(source.content)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 8))
                if let error { Text(error).font(look.captionFont).foregroundStyle(.red) }
            }
            .padding(20)
            .navigationTitle("Install \(name.isEmpty ? "plugin" : name)")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(installing ? "Installing…" : "Install") { Task { await install() } }
                        .disabled(source.kind == nil || name.isEmpty || id.isEmpty || installing)
                }
            }
        }
        .frame(minWidth: 680, minHeight: 560)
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
        NavigationStack {
            ScrollView([.vertical, .horizontal]) {
                Text(content.isEmpty ? "Loading…" : content)
                    .font(.system(size: 11.5, design: .monospaced))
                    .textSelection(.enabled)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(plugin.name)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 680, minHeight: 520)
        .task {
            let item: JSONValue? = try? await app.api?.get("/api/v1/\(plugin.collection)/id/\(plugin.id)")
            content = item?["content"]?.string ?? "No source available."
        }
    }
}


/// A plugin's icon from the community library: a web image, or an inline data: URL (often SVG).
struct RemoteIcon: View {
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
        .task(id: url) {
            guard let url, let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            #if os(macOS)
            if let picture = NSImage(data: data) { image = Image(nsImage: picture) }
            #else
            if let picture = UIImage(data: data) { image = Image(uiImage: picture) }
            #endif
        }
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
