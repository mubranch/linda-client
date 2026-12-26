import SwiftUI

/// What the permissions of Open WebUI (Admin › Users › Groups › Default permissions) are called. The rows come
/// from the keys the server sent, so a permission Linda has no name for still shows, titled from its key.
nonisolated enum PermissionCatalog {
    nonisolated struct Row: Equatable, Identifiable, Sendable {
        /// Section key, then permission key.
        var path: ConfigPath
        var title: String
        var id: String { path.joined(separator: ".") }
    }

    nonisolated struct Section: Equatable, Identifiable, Sendable {
        var key: String
        var title: String
        var rows: [Row]
        var id: String { key }
    }

    /// The server's sections in the order Open WebUI shows them.
    nonisolated static let sectionOrder = ["workspace", "sharing", "access_grants", "chat", "features", "settings"]

    nonisolated private static let sectionTitles: [String: String] = [
        "workspace": "Workspace", "sharing": "Sharing", "access_grants": "Access grants",
        "chat": "Chat", "features": "Features", "settings": "Settings",
    ]

    /// Each section's permissions in the order they're listed, with their titles.
    ///
    /// `models_hidden` keeps the title made from its key: the server stores it and hands it to its apps but
    /// never reads it itself, so what it allows can't be told from the server. `open_chats` is the server's
    /// "anyone" audience for a shared chat: readers who aren't signed in. `public_chats` is everyone who is.
    nonisolated private static let titles: [String: [(key: String, title: String)]] = [
        "workspace": [
            ("models", "Models"), ("knowledge", "Knowledge"), ("prompts", "Prompts"), ("tools", "Tools"), ("skills", "Skills"),
            ("models_import", "Import models"), ("models_export", "Export models"), ("models_hidden", fallbackTitle("models_hidden")),
            ("prompts_import", "Import prompts"), ("prompts_export", "Export prompts"),
            ("tools_import", "Import tools"), ("tools_export", "Export tools"),
            ("skills_import", "Import skills"), ("skills_export", "Export skills"),
        ],
        "sharing": [
            ("models", "Share models"), ("public_models", "Share models with everyone"),
            ("knowledge", "Share knowledge"), ("public_knowledge", "Share knowledge with everyone"),
            ("prompts", "Share prompts"), ("public_prompts", "Share prompts with everyone"),
            ("tools", "Share tools"), ("public_tools", "Share tools with everyone"),
            ("skills", "Share skills"), ("public_skills", "Share skills with everyone"),
            ("notes", "Share notes"), ("public_notes", "Share notes with everyone"),
            ("canvas", "Share canvases"), ("public_canvas", "Share canvases with everyone"),
            ("artifacts", "Share artifacts"), ("public_artifacts", "Share artifacts with everyone"),
            ("folders", "Share folders"), ("automations", "Share automations"),
            ("public_chats", "Share chats with everyone"), ("open_chats", "Share chats with people who aren't signed in"),
            ("public_calendars", "Share calendars with everyone"),
        ],
        "access_grants": [
            ("allow_users", "Give access to people"), ("allow_groups", "Give access to groups"), ("allow_teams", "Give access to teams"),
        ],
        "chat": [
            ("controls", "Chat controls"), ("valves", "Valves"), ("system_prompt", "System prompt"), ("params", "Advanced parameters"),
            ("file_upload", "Upload files"), ("web_upload", "Attach web pages"),
            ("delete", "Delete chats"), ("delete_message", "Delete messages"), ("edit", "Edit messages"),
            ("continue_response", "Continue a reply"), ("regenerate_response", "Regenerate a reply"), ("rate_response", "Rate a reply"),
            ("share", "Share chats"), ("export", "Export chats"), ("import", "Import chats"),
            ("stt", "Dictation"), ("tts", "Read aloud"), ("call", "Voice calls"),
            ("multiple_models", "Several models in one chat"), ("temporary", "Temporary chats"),
            ("temporary_enforced", "Only temporary chats"), ("side_chat", "Side chats"),
        ],
        "features": [
            ("api_keys", "API keys"), ("notes", "Notes"), ("canvas", "Canvases"), ("artifacts", "Artifacts"),
            ("channels", "Channels"), ("encrypted_channels", "Encrypted channels"), ("teams", "Teams"), ("folders", "Folders"),
            ("web_search", "Web search"), ("image_generation", "Image generation"), ("video_generation", "Video generation"),
            ("code_interpreter", "Code interpreter"), ("memories", "Memories"), ("subagents", "Sub-agents"),
            ("automations", "Automations"), ("calendar", "Calendar"), ("webhooks", "Webhooks"), ("tether", "Tether"),
        ],
        "settings": [("interface", "Interface settings")],
    ]

    nonisolated static func sectionTitle(_ key: String) -> String { sectionTitles[key] ?? fallbackTitle(key) }

    /// A permission's title: Linda's own for the ones it knows, otherwise made from the key.
    nonisolated static func title(section: String, key: String) -> String {
        titles[section]?.first { $0.key == key }?.title ?? fallbackTitle(key)
    }

    /// "public_notes" → "Public notes".
    nonisolated static func fallbackTitle(_ key: String) -> String {
        let words = key.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The rows to show for `permissions`. `shape` adds the permissions another object has (the server's
    /// defaults, for a group that stores only some), which read as off until they're set. Known sections and
    /// permissions come in Open WebUI's order, the others after them by name. Only yes/no values get a row.
    nonisolated static func sections(of permissions: JSONValue, shape: JSONValue? = nil) -> [Section] {
        let own = permissions.object ?? [:], extra = shape?.object ?? [:]
        let keys = Set(own.keys).union(extra.keys)
        let ordered = sectionOrder.filter(keys.contains) + keys.subtracting(sectionOrder).sorted()
        return ordered.compactMap { section in
            var names = Set<String>()
            for source in [own[section], extra[section]] {
                for (key, value) in source?.object ?? [:] where value.bool != nil { names.insert(key) }
            }
            // A value of the object itself that isn't yes/no has no switch, whatever the shape says.
            names = names.filter { own[section]?[$0].map { $0.bool != nil } ?? true }
            guard !names.isEmpty else { return nil }
            let known = (titles[section] ?? []).map(\.key).filter(names.contains)
            let rows = (known + names.subtracting(known).sorted()).map {
                Row(path: [section, $0], title: title(section: section, key: $0))
            }
            return Section(key: section, title: sectionTitle(section), rows: rows)
        }
    }

    /// A permission that isn't stored reads as off.
    nonisolated static func isOn(_ permissions: JSONValue, _ path: ConfigPath) -> Bool {
        permissions.value(at: path)?.bool ?? false
    }
}

/// Switches for a permissions object, one group per section. Works on a binding (a group's permissions) or
/// on a settings store (the default permissions). Only the switches that are flipped change the object.
struct ServerPermissionsEditor: View {
    private let permissions: JSONValue
    private let shape: JSONValue?
    private let set: (ConfigPath, Bool) -> Void
    private let inSheet: Bool

    /// `shape`: an object whose permissions are listed too, off until set. `inSheet`: flat rows, as sheets have them.
    init(permissions: Binding<JSONValue>, shape: JSONValue? = nil, inSheet: Bool = false) {
        self.permissions = permissions.wrappedValue
        self.shape = shape
        self.inSheet = inSheet
        self.set = { path, on in
            let current = permissions.wrappedValue
            permissions.wrappedValue = (current.object == nil ? JSONValue.object([:]) : current).setting(path, to: .bool(on))
        }
    }

    init(store: ServerConfigStore) {
        self.permissions = store.draft
        self.shape = nil
        self.inSheet = false
        self.set = { path, on in store.set(path, .bool(on)) }
    }

    var body: some View {
        ForEach(PermissionCatalog.sections(of: permissions, shape: shape)) { section in
            if inSheet {
                SheetSection(section.title) {
                    ForEach(section.rows) { row in SheetField(row.title) { toggle(row) } }
                }
            } else {
                SettingsGroup(section.title) {
                    ForEach(section.rows) { row in SettingRow(row.title) { toggle(row) } }
                }
            }
        }
    }

    private func toggle(_ row: PermissionCatalog.Row) -> some View {
        Toggle(row.title, isOn: Binding(get: { PermissionCatalog.isOn(permissions, row.path) }, set: { set(row.path, $0) }))
            .labelsHidden().toggleStyle(.switch)
            .uiTestID("settings.server.permission.\(row.id)")
    }
}

/// Admin › Users › Groups › Default permissions: what everybody who isn't an admin may do, before their groups add to it.
struct ServerDefaultPermissionsPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var store = ServerConfigStore(endpoint: ServerConfigEndpoint("/api/v1/users/default/permissions"))

    var body: some View {
        SettingsPage {
            ServerConfigStatus(store: store)
            if store.phase == .ready {
                Text("What people who aren't admins may do. A group can allow its members more.")
                    .font(look.settingsFont).foregroundStyle(Palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                ServerPermissionsEditor(store: store)
                ServerConfigSaveBar(store: store)
            }
        }
        .task { if let api = app.api { await store.load(api: api) } }
    }
}
