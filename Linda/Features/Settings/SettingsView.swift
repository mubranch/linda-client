import SwiftUI

extension SettingsPane {
    var title: String {
        switch self {
        case .account: "Account"
        case .server: "Server"
        case .secrets: "Secrets"
        case .general: "General"
        case .appearance: "Appearance"
        case .reader: "Reader"
        case .personalization: "Personalization"
        case .voice: "Voice"
        case .notifications: "Notifications"
        case .quickAsk: "Quick Ask"
        case .desktop: "Computer Use"
        case .models: "Models"
        case .prompts: "Prompts"
        case .skills: "Skills"
        case .tools: "Tools"
        case .functions: "Functions"
        case .integrations: "Integrations"
        case .subagents: "Sub-agents"
        case .authoring: "Model authoring"
        case .archived: "Archived chats"
        case .data: "Data controls"
        case .webSearch: "Web Search"
        case .serverGeneral: "Server General"
        case .serverConnections: "Connections"
        case .serverUsers: "Users"
        case .serverGroups: "Groups"
        case .serverPermissions: "Default Permissions"
        case .serverSignIn: "Sign-in Methods"
        case .serverModels: "Model Defaults"
        case .serverDocuments: "Documents"
        case .serverCode: "Code Execution"
        case .serverInterface: "Interface"
        case .serverAudio: "Audio"
        case .serverImages: "Images"
        case .serverPipelines: "Pipelines"
        case .serverMachines: "Machines"
        case .serverRuntimes: "Runtimes"
        case .serverRouterModels: "Router Models"
        case .webhooks: "Notification Targets"
        case .serverEvaluations: "Evaluations"
        case .serverDatabase: "Database"
        }
    }
    var icon: String {
        switch self {
        case .account: "person"
        case .server: "server.rack"
        case .secrets: "key"
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .reader: "doc.plaintext"
        case .personalization: "sparkles"
        case .voice: "waveform"
        case .notifications: "bell"
        case .quickAsk: "bolt"
        case .desktop: "desktopcomputer"
        case .models: "cpu"
        case .prompts: "text.bubble"
        case .skills: "wand.and.stars"
        case .tools: "wrench.and.screwdriver"
        case .functions: "function"
        case .integrations: "server.rack"
        case .subagents: "square.stack.3d.up"
        case .authoring: "lock.shield"
        case .archived: "archivebox"
        case .data: "externaldrive"
        case .webSearch: "globe"
        case .serverGeneral: "server.rack"
        case .serverConnections: "cable.connector"
        case .serverUsers: "person.2"
        case .serverGroups: "person.3"
        case .serverPermissions: "checkmark.shield"
        case .serverSignIn: "person.badge.key"
        case .serverModels: "cube"
        case .serverDocuments: "doc.text.magnifyingglass"
        case .serverCode: "terminal"
        case .serverInterface: "macwindow"
        case .serverAudio: "waveform"
        case .serverImages: "photo"
        case .serverPipelines: "arrow.triangle.branch"
        case .serverMachines: "desktopcomputer"
        case .serverRuntimes: "cpu"
        case .serverRouterModels: "arrow.triangle.swap"
        case .webhooks: "bell.badge"
        case .serverEvaluations: "hand.thumbsup"
        case .serverDatabase: "cylinder.split.1x2"
        }
    }
    /// Words a search in the settings nav matches.
    var keywords: String {
        switch self {
        case .account: "account profile name bio gender birth date email role password api key log out sign out"
        case .server: "server address url open webui version connection live updates admin"
        case .secrets: "secrets 1password vault service account token api key op password"
        case .general: "general default model send return code interpreter title tags follow-up suggestions web search copy clipboard reply limits steps time minutes context summaries stop retry retries try again error continue"
        case .appearance: "appearance app icon dock home screen colors dark light auto system mode font serif text size width spacing bubbles greeting dusk neon caduceus workbench ember tide phosphor parchment"
        case .reader: "reader view theme sepia font zoom text size summarize article"
        case .personalization: "personalization system prompt instructions custom memory memories remember"
        case .voice: "voice audio speech read aloud language dictation transcription playback speed auto-send"
        case .notifications: "notifications notify alert sound reply finished"
        case .quickAsk: "quick ask floating bar shortcut screenshot model folder"
        case .desktop: "desktop control computer use screen mac tether cua driver click type apps"
        case .models: "models context window length size tokens num_ctx parameters temperature top_p top_k max tokens seed stop penalty function calling advanced"
        case .prompts: "workspace prompts slash commands / templates"
        case .skills: "workspace skills $ skill.md instructions manage"
        case .tools: "workspace tools plugins install community discover valves python"
        case .functions: "admin functions plugins pipe filter action install community discover valves"
        case .integrations: "admin integrations tool servers mcp openapi external tools connections"
        case .subagents: "sub-agents subagents delegate delegation routing models parallel background admin"
        case .authoring: "model authoring create tool skill manage model builtin security admin workspace"
        case .archived: "archived chats restore unarchive delete"
        case .data: "data controls export import archive all delete all shared links files uploads"
        case .serverConnections: "admin server connections openai ollama api key url base azure provider endpoint prefix"
        case .serverUsers: "admin server users accounts roles pending add delete archive password sign out sessions"
        case .serverGroups: "admin server groups members permissions"
        case .serverPermissions: "admin server default permissions users workspace sharing chat features allow"
        case .serverMachines: "admin server machines computers ssh terminal tether connections restart logs"
        case .serverRuntimes: "admin server runtimes local models llama download hugging face restart logs"
        case .serverRouterModels: "admin server router models routes conditions patterns decisions"
        case .webhooks: "notification targets webhook url events test server"
        case .serverPipelines: "admin server pipelines upload python filter pipe"
        case .serverEvaluations: "admin server evaluations feedback ratings export delete"
        case .serverDatabase: "admin server database export import config backup download reindex reset vector storage uploads files knowledge"
        case .serverInterface: "admin server banners prompt suggestions " + configPages.map(\.keywords).joined(separator: " ")
        case .serverImages: "admin server image connections " + configPages.map(\.keywords).joined(separator: " ")
        default: "admin server " + (configPages.map(\.keywords).joined(separator: " "))
        }
    }
    /// As Open WebUI lays them out: the user's settings, then the Workspace's Prompts, Skills and Tools, then the
    /// Admin Panel's Functions and settings (Integrations' tool servers, Sub-agents, model authoring), then data.
    static let groups: [[SettingsPane]] = [[.account, .server, .secrets],
                                           [.general, .appearance, .personalization, .reader, .voice, .notifications, .webhooks, .quickAsk, .desktop, .models],
                                           [.prompts, .skills, .tools],
                                           [.functions, .integrations, .subagents, .authoring], SettingsPane.serverAdmin, [.archived, .data]]

    /// Admin Panel panes: only for admins, as in Open WebUI.
    static let adminOnly: Set<SettingsPane> = Set([.functions, .integrations, .subagents, .authoring] + serverAdmin)

    /// Panes this user can open.
    static func groups(isAdmin: Bool, allows: (String) -> Bool = { _ in true }, feature: (String) -> Bool = { _ in true }) -> [[SettingsPane]] {
        groups.map { $0.filter { pane in
            (isAdmin || !adminOnly.contains(pane)) && pane.onThisPlatform && (pane.permissions.isEmpty || pane.permissions.contains(where: allows))
                && (pane.feature.map(feature) ?? true)
        } }.filter { !$0.isEmpty }
    }

    /// The server feature a pane needs turned on; without it the server has no such routes.
    var feature: String? {
        switch self {
        case .serverRuntimes: "enable_runtimes"
        case .webhooks: "enable_user_webhooks"
        default: nil
        }
    }

    /// The Open WebUI permissions a pane is about: an account with none of them doesn't see the pane.
    var permissions: [String] {
        switch self {
        case .personalization: ["chat.system_prompt", "features.memories"]
        case .voice: ["chat.tts", "chat.stt"]
        case .prompts: ["workspace.prompts"]
        case .skills: ["workspace.skills"]
        case .tools: ["workspace.tools"]
        case .webhooks: ["features.webhooks"]
        default: []
        }
    }

    /// Quick Ask is the Mac's floating bar, and only the Mac chooses what controls a desktop; iPhone has neither.
    var onThisPlatform: Bool {
        #if os(macOS)
        true
        #else
        self != .quickAsk && self != .desktop
        #endif
    }

    /// The plugins or workspace list this pane shows, if it's one.
    var pluginsFilter: PluginsView.Filter? {
        switch self {
        case .prompts: .prompts
        case .skills: .skills
        case .tools: .tools
        case .functions: .functions
        case .integrations: .servers
        default: nil
        }
    }
}

/// Settings: on the Mac a window laid out as System Settings (a sidebar of panes with square colored icons, the pane
/// beside it); a list of panes on iPhone.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        #if os(macOS)
        @Bindable var app = app
        NavigationSplitView {
            List(selection: Binding(get: { app.settingsPane }, set: { if let pane = $0 { app.settingsPane = pane } })) {
                ForEach(Array(filteredGroups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { pane in
                            NavigationLink(value: pane) {
                                Label { Text(pane.title) } icon: { SettingsIcon(pane: pane) }
                            }
                            .accessibilityAddTraits(app.settingsPane == pane ? .isSelected : [])
                            .uiTestID("settings.nav.\(pane.rawValue)")
                        }
                    } header: {
                        if let header = SettingsPane.header(of: group) { Text(header) }
                    }
                }
            }
            .listStyle(.sidebar)
            .searchable(text: $query, placement: .sidebar, prompt: "Search")
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(215)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let error = app.userSettings.lastError {
                        SettingsNotice(text: error) { app.userSettings.lastError = nil }
                    }
                    pane(app.settingsPane)
                        .uiTestContainer("settings.pane.\(app.settingsPane.rawValue)")
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(app.settingsPane)
            .background(Palette.canvas)
            .navigationTitle(app.settingsPane.title)
        }
        .frame(minWidth: 760, minHeight: 460)
        // A prompt, skill or tool opened from a pane is edited over this window.
        .overlay {
            if let editor = app.workspaceEditor {
                WorkspaceEditorOverlay(editor: editor).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.12), value: app.workspaceEditor?.id)
        .onAppear { app.showingSettings = true }
        .onDisappear { app.showingSettings = false }
        #else
        List {
            if let error = app.userSettings.lastError {
                Section {
                    SettingsNotice(text: error) { app.userSettings.lastError = nil }
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }
            ForEach(SettingsPane.groups(isAdmin: app.user?.role == "admin", allows: app.allows, feature: { app.config?.feature($0) ?? false }), id: \.self) { group in
                Section {
                    ForEach(group) { pane in
                        NavigationLink { self.pane(pane).navigationTitle(pane.title) } label: {
                            Label(pane.title, systemImage: pane.icon)
                        }
                    }
                } header: {
                    if let header = SettingsPane.header(of: group) { Text(header) }
                }
            }
        }
        .navigationTitle("Settings")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
        #endif
    }

    @ViewBuilder private func pane(_ pane: SettingsPane) -> some View {
        switch pane {
        case .account: AccountSettings()
        case .server: ServerSettings()
        case .secrets: SecretsSettings()
        case .general: GeneralSettings()
        case .appearance: AppearanceSettings()
        case .reader: ReaderSettings()
        case .personalization: PersonalizationSettings()
        case .voice: VoiceSettings()
        case .notifications: NotificationSettings()
        case .quickAsk:
            #if os(macOS)
            QuickAskSettings()
            #else
            EmptyView()
            #endif
        case .desktop:
            #if os(macOS)
            DesktopSettings()
            #else
            EmptyView()
            #endif
        case .models: ModelSettings()
        case .subagents: SubAgentSettings()
        case .authoring: AuthoringSettings()
        case .prompts, .skills, .tools, .functions, .integrations: PluginsView(filter: pane.pluginsFilter!)
        case .archived: ArchivedChatsView()
        case .data: DataSettings()
        case .webSearch, .serverGeneral, .serverConnections, .serverUsers, .serverGroups, .serverPermissions, .serverSignIn, .serverModels, .serverDocuments, .serverCode, .serverInterface, .serverAudio, .serverImages, .serverPipelines, .serverEvaluations, .serverDatabase, .serverMachines, .serverRuntimes, .serverRouterModels: ServerAdminPane(pane: pane)
        case .webhooks: NotificationTargetsPane()
        }
    }

    #if os(macOS)
    private var filteredGroups: [[SettingsPane]] {
        let groups = SettingsPane.groups(isAdmin: app.user?.role == "admin", allows: app.allows, feature: { app.config?.feature($0) ?? false })
        guard !query.isEmpty else { return groups }
        let q = query.lowercased()
        return groups
            .map { $0.filter { $0.title.lowercased().contains(q) || $0.keywords.contains(q) } }
            .filter { !$0.isEmpty }
    }
    #endif
}

// MARK: - Building blocks

/// A pane: a scrolling column of groups on macOS, a grouped Form on iPhone.
struct SettingsPage<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 22) { content }
        #else
        Form { content }
        #endif
    }
}

struct SettingsGroup<Content: View>: View {
    @Environment(Look.self) private var look
    let title: String?
    @ViewBuilder var content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title).textRole(.title).foregroundStyle(Palette.text)
                    .padding(.bottom, 6)
            }
            // The rows in one rounded box, as System Settings groups them.
            VStack(alignment: .leading, spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Divider() }
                        row
                    }
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        #else
        if let title { Section(title) { content } } else { Section { content } }
        #endif
    }
}

/// A title with an optional tag and gray description, and a control on the right.
struct SettingRow<Control: View>: View {
    @Environment(Look.self) private var look
    let title: String
    var tag: String? = nil
    var detail: String? = nil
    @ViewBuilder var control: Control

    init(_ title: String, tag: String? = nil, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.tag = tag
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title).font(look.settingsFont).foregroundStyle(Palette.text)
                    if let tag {
                        Text(tag).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    }
                }
                if let detail {
                    Text(detail).font(look.settingsFont).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        #if os(macOS)
        .padding(.vertical, 10)
        #endif
    }
}

/// The light gray "Edit" style button used on the right of rows; darker on hover and press.
struct SettingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SettingButtonBody(configuration: configuration) }

    private struct SettingButtonBody: View {
        @Environment(Look.self) private var look
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(look.settingsFont)
                .foregroundStyle(configuration.role == .destructive ? Color.red : Palette.text)
                .opacity(isEnabled ? 1 : 0.45)
                .padding(.horizontal, 12).frame(height: 30)
                .background(configuration.isPressed ? Palette.text.opacity(0.12) : hovering ? PageMetrics.cardHover : PageMetrics.cardFill,
                            in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .contentShape(Rectangle())
                .onHover { hovering = isEnabled && $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// A dismissible line of text above a pane, for a setting that couldn't be saved.
struct SettingsNotice: View {
    @Environment(Look.self) private var look
    let text: String
    var dismiss: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
            Text(text).font(look.settingsFont).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button { dismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(HoverButtonStyle()).foregroundStyle(Palette.secondaryText)
                .accessibilityLabel("Dismiss").tip("Dismiss")
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }
}

/// Settings › General › Default machine: the machine a new chat starts on until one is picked in a chat.
private struct DefaultMachineRow: View {
    @Environment(AppModel.self) private var app
    @AppStorage(MachineDefault.settingKey) private var raw = ""
    /// The last pick in a chat, which Automatic follows: read so that the row is drawn again when it changes.
    @AppStorage(ChatController.lastMachineKey) private var lastPick: String?
    @AppStorage(MachineDefault.pickedNoneKey) private var pickedNone = false

    private func name(_ id: String?) -> String {
        id.flatMap { id in app.machines.first { $0.id == id }?.displayName } ?? "none"
    }

    var body: some View {
        let setting = MachineDefault.Setting(raw: raw)
        let servers = MachineDefault.offered(app.machines)
        let pick: MachineDefault.Pick = lastPick.map { .machine($0) } ?? (pickedNone ? .none : .never)
        let automatic = MachineDefault.forNewChat(pick: pick, machines: app.machines, available: true)
        // A chosen machine that left the server's list stays in the menu, and new chats use Automatic meanwhile.
        let gone: String? = if case .machine(let id) = setting, !servers.contains(where: { $0.id == id }) { id } else { nil }
        SettingRow("Default machine", detail: gone == nil
                   ? "New chats start on it. Automatic is the machine you last picked in a chat, and until you pick one, the machine on the server's own computer."
                   : "It is no longer on the server, so new chats use Automatic (\(name(automatic))).") {
            Picker("Default machine", selection: Binding(get: { raw }, set: { raw = $0; app.applyDefaultMachine() })) {
                Text("Automatic (\(name(automatic)))").tag("")
                Text("No Machine").tag(MachineDefault.Setting.noneRaw)
                if !servers.isEmpty {
                    Divider()
                    ForEach(servers) { Text($0.displayName).tag($0.id) }
                }
                if let gone { Text("Unavailable Machine").tag(gone) }
            }
            .labelsHidden().fixedSize()
            .uiTestID("settings.defaultMachine")
        }
    }
}

// MARK: - Panes

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage("menubar.enabled") private var menuBarItem = true
    @AppStorage(FollowUpLimit.key) private var followUpLimit = FollowUpLimit.all
    @AppStorage(TurnLimit.stepsKey) private var limitSteps = TurnLimit.defaultSteps
    @AppStorage(TurnLimit.minutesKey) private var limitMinutes = TurnLimit.defaultMinutes
    @AppStorage(TurnLimit.summariesKey) private var limitSummaries = TurnLimit.defaultSummaries
    @AppStorage(ReplyRetry.key) private var replyRetries = ReplyRetry.defaultCount

    var body: some View {
        @Bindable var app = app
        @Bindable var prefs = app.userSettings
        SettingsPage {
            SettingsGroup("Chats") {
                SettingRow("Default model", detail: "Used for new chats.") {
                    ModelPicker(selection: Binding(get: { app.selectedModelId }, set: { app.setDefaultModel($0) }), inForm: true)
                }
                if app.machinesAvailable { DefaultMachineRow() }
                #if os(macOS)
                SettingRow("Send with Return", detail: "Press Shift-Return for a new line.") {
                    Toggle("Send with Return", isOn: $app.sendWithReturn).labelsHidden().toggleStyle(.switch)
                }
                #endif
                if app.allows("features.code_interpreter") {
                    SettingRow("Code interpreter", detail: "Turn it on for new chats by default.") {
                        Toggle("Code interpreter", isOn: $app.codeInterpreterDefault).labelsHidden().toggleStyle(.switch)
                    }
                }
                if app.webSearchAvailable {
                    SettingRow("Web search", tag: "Server", detail: "Turn web search on for new chats by default.") {
                        Toggle("Web search", isOn: $prefs.webSearchByDefault).labelsHidden().toggleStyle(.switch)
                    }
                }
                SettingRow("Auto-copy replies", detail: "Copy each finished reply to the clipboard.") {
                    Toggle("Auto-copy replies", isOn: $prefs.responseAutoCopy).labelsHidden().toggleStyle(.switch)
                }
            }
            if app.allows("settings.interface") {
            SettingsGroup("Generated for you") {
                SettingRow("Chat titles", tag: "Server", detail: "Name new chats from their first messages.") {
                    Toggle("Chat titles", isOn: $prefs.titleAuto).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Tags", tag: "Server", detail: "Tag new chats by topic.") {
                    Toggle("Tags", isOn: $prefs.autoTags).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Follow-ups", tag: "Server", detail: "Suggest questions to ask next under the latest reply.") {
                    Toggle("Follow-up suggestions", isOn: $prefs.autoFollowUps).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Follow-ups to show", detail: "The most to list under a reply, on this device.") {
                    Picker("Follow-ups to show", selection: $followUpLimit) {
                        ForEach(FollowUpLimit.choices, id: \.self) { Text(FollowUpLimit.title($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .disabled(!prefs.autoFollowUps)
                    .uiTestID("settings.followUps.limit")
                }
                SettingRow("Insert follow-ups", tag: "Server", detail: "Clicking a follow-up puts it in the message field instead of sending it.") {
                    Toggle("Insert follow-ups", isOn: $prefs.insertFollowUpPrompt).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Keep follow-ups", tag: "Server", detail: "Keep follow-ups under earlier replies; one sent there starts a branch.") {
                    Toggle("Keep follow-ups", isOn: $prefs.keepFollowUpPrompts).labelsHidden().toggleStyle(.switch)
                }
            }
            }
            // Linda stops a reply that passes one of these and says which; kept on this device, for every chat.
            SettingsGroup("Reply Limits") {
                SettingRow("Steps", detail: "Stop a reply after this many tool calls.") {
                    limitPicker("Steps", value: $limitSteps, choices: TurnLimit.stepChoices, unit: "steps")
                        .uiTestID("settings.limitSteps")
                }
                SettingRow("Time", detail: "Stop a reply that runs longer than this.") {
                    limitPicker("Time", value: $limitMinutes, choices: TurnLimit.minuteChoices, unit: "minutes")
                        .uiTestID("settings.limitMinutes")
                }
                SettingRow("Context summaries", detail: "Stop a reply after its context was summarized this often. These limits apply to every chat on this device.") {
                    limitPicker("Context summaries", value: $limitSummaries, choices: TurnLimit.summaryChoices, unit: "times")
                        .uiTestID("settings.limitSummaries")
                }
                SettingRow("Try again after an error", detail: "Ask again by itself when a reply fails before it used a tool. A reply that fails after using one shows Continue instead, so nothing is done twice.") {
                    Picker("Try again after an error", selection: $replyRetries) {
                        ForEach((ReplyRetry.choices + [replyRetries]).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }.sorted(), id: \.self) { choice in
                            Text(ReplyRetry.label(choice)).tag(choice)
                        }
                    }
                    .labelsHidden().fixedSize()
                    .uiTestID("settings.replyRetries")
                }
            }
            #if os(macOS)
            SettingsGroup("Screenshot and ask") {
                SettingRow("Menu bar item", detail: "Ask about part of your screen from anywhere. Shortcut: \(QuickAsk.shortcut). The first capture asks for Screen Recording permission.") {
                    Toggle("Menu bar item", isOn: $menuBarItem).labelsHidden().toggleStyle(.switch)
                        .onChange(of: menuBarItem) { _, on in QuickAsk.shared.setMenuBarItem(on) }
                }
            }
            #endif
        }
    }
}

extension GeneralSettings {
    /// One limit as a menu of round values, Off first; a saved value outside them is listed too.
    fileprivate func limitPicker(_ title: String, value: Binding<Int>, choices: [Int], unit: String) -> some View {
        Picker(title, selection: value) {
            ForEach((choices + [value.wrappedValue]).reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }.sorted(), id: \.self) { choice in
                Text(TurnLimit.label(choice, unit: unit)).tag(choice)
            }
        }
        .labelsHidden().fixedSize()
    }
}

private struct AppearanceSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @AppStorage(StreamPace.key) private var streamPace = StreamPace.natural

    var body: some View {
        @Bindable var app = app
        @Bindable var look = look
        SettingsPage {
            SettingsGroup("Preview") { AppearancePreview() }
            SettingsGroup("Appearance") {
                AppearanceModePicker()
            }
            if AppIcons.supported {
                SettingsGroup("App Icon") { AppIconPicker() }
            }
            // No accent color to pick (he asked for it gone): Linda takes the Mac's accent, and its own orange
            // on Multicolor and on iPhone and iPad.
            SettingsGroup("Text") {
                SettingRow("Reply font", detail: "The typeface for replies.") {
                    Picker("Reply font", selection: $look.replyFont) {
                        ForEach(Look.FontStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Heading font", detail: "Page titles, the greeting and reply headings.") {
                    Picker("Heading font", selection: $look.headingFont) {
                        ForEach(Look.FontStyle.allCases.filter { $0 != .mono && $0 != .legible }) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Text size", detail: "Scales chat text.") {
                    HStack {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(Palette.secondaryStyle)
                        Slider(value: $look.textScale, in: 0.85...1.4, step: 0.05).frame(width: 160)
                        Image(systemName: "textformat.size.larger").foregroundStyle(Palette.secondaryStyle)
                    }
                }
            }
            SettingsGroup("Layout") {
                SettingRow("Conversation width") {
                    Picker("Conversation width", selection: $look.width) {
                        ForEach(Look.Width.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Spacing") {
                    Picker("Spacing", selection: $look.density) {
                        ForEach(Look.Density.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingRow("Reply speed", detail: "How quickly words appear while a reply streams.") {
                    Picker("Reply speed", selection: $streamPace) {
                        ForEach(StreamPace.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingRow("Message bubbles", detail: "Show your messages in bubbles.") {
                    Toggle("Message bubbles", isOn: $look.userBubbles).labelsHidden().toggleStyle(.switch)
                }
                // The Mac's new chat has no greeting.
                #if !os(macOS)
                SettingRow("Greeting icon", detail: "Show an icon next to the greeting.") {
                    Toggle("Greeting icon", isOn: $look.showGreetingIcon).labelsHidden().toggleStyle(.switch)
                }
                #endif
                SettingRow("Collapse intermediate steps", detail: "Fold thinking and tool calls into one line above the answer.") {
                    Toggle("Collapse intermediate steps", isOn: $look.collapseSteps).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Always expand details", detail: "Open thinking and tool details by default.") {
                    Toggle("Always expand details", isOn: $look.expandDetails).labelsHidden().toggleStyle(.switch)
                }
                SettingRow("Restore defaults", detail: "Put every appearance setting back.") {
                    Button("Restore") { look.reset(); app.appearance = "system" }.buttonStyle(SettingButtonStyle())
                }
            }
        }
    }
}

/// A tiny conversation rendered with the current settings.
private struct AppearancePreview: View {
    @Environment(Look.self) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: look.density.messageSpacing * 0.6) {
            Text("Can you summarize this in two lines?")
                .font(look.plainFont)
                .padding(.horizontal, look.userBubbles ? 12 : 0).padding(.vertical, look.userBubbles ? 8 : 0)
                .background(look.userBubbles ? AnyShapeStyle(Palette.userBubble) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .frame(maxWidth: .infinity, alignment: .trailing)
            Text("Summary").font(look.heading(3))
            Text("The report finds usage doubled this quarter. Most of the growth came from **Search**, with Plugins close behind.")
                .font(look.readingFont)
                .exactLineHeight(look.lineHeight, fontSize: look.bodySize)
            HStack {
                Button("Regenerate", systemImage: "arrow.clockwise") {}
                Spacer()
                Text("Accent").foregroundStyle(look.accent)
            }
            .textRole(.small)
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 6)
    }
}

private struct VoiceSettings: View {
    @Environment(AppModel.self) private var app
    @State private var voices: [(id: String, name: String)] = []

    var body: some View {
        @Bindable var app = app
        @Bindable var prefs = app.userSettings
        SettingsPage {
            if app.allows("chat.tts") {
            SettingsGroup("Reading aloud") {
                SettingRow("Voice", tag: "Server", detail: "Uses your Open WebUI server's speech.") {
                    if voices.isEmpty {
                        TextField("Voice", text: $app.voice, prompt: Text("Server default"))
                            .textFieldStyle(.roundedBorder).frame(width: 200).labelsHidden()
                    } else {
                        Picker("Voice", selection: $app.voice) {
                            Text("Server default").tag("")
                            if !app.voice.isEmpty, !voices.contains(where: { $0.id == app.voice }) {
                                Text(app.voice).tag(app.voice)
                            }
                            ForEach(voices, id: \.id) { Text($0.name).tag($0.id) }
                        }
                        .labelsHidden().frame(maxWidth: 220)
                    }
                }
                SettingRow("Speed", detail: "How fast replies are read.") {
                    HStack(spacing: 10) {
                        Slider(value: $prefs.playbackRate, in: 0.5...2, step: 0.25).frame(width: 160)
                        Text(prefs.playbackRate.formatted(.number.precision(.fractionLength(0...2))) + "×")
                            .monospacedDigit().foregroundStyle(Palette.secondaryText).frame(width: 40, alignment: .trailing)
                    }
                }
                SettingRow("Read replies aloud", tag: "Server", detail: "Speak each new reply automatically.") {
                    Toggle("Read replies aloud", isOn: $app.autoReadReplies).labelsHidden().toggleStyle(.switch)
                }
            }
            }
            if app.allows("chat.stt") {
            SettingsGroup("Dictation") {
                SettingRow("Language", tag: "Server", detail: "The language you speak, as a code such as en or de. Leave empty to detect it.") {
                    TextField("Language", text: $prefs.speechLanguage, prompt: Text("Detect"))
                        .textFieldStyle(.roundedBorder).frame(width: 120).labelsHidden()
                }
                SettingRow("Send after dictation", tag: "Server", detail: "Send your message as soon as it's transcribed.") {
                    Toggle("Send after dictation", isOn: $prefs.speechAutoSend).labelsHidden().toggleStyle(.switch)
                }
            }
            }
        }
        .task { voices = (try? await app.api?.voices()) ?? [] }
    }
}

private struct ServerSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsPage {
            SettingsGroup("Server") {
                SettingRow("Address") { value(app.serverURL?.absoluteString) }
                SettingRow("Open WebUI version") { value(app.config?.version) }
                SettingRow("Live updates", detail: "Streaming replies and sidebar changes.") {
                    value(app.socket.isConnected ? "Connected" : "Reconnecting…")
                }
                SettingRow("Refresh", detail: refreshDetail) {
                    Button { Task { await app.refresh() } } label: {
                        if app.isRefreshing { ProgressView().controlSize(.small) } else { Text("Refresh") }
                    }
                    .buttonStyle(SettingButtonStyle())
                    .disabled(app.isRefreshing)
                }
                if let url = app.serverURL {
                    SettingRow("Admin panel", detail: "Manage models, users and server settings in Open WebUI.") {
                        Link("Open", destination: url.appending(path: "admin")).buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
    }
}

private extension ServerSettings {
    var refreshDetail: String {
        var parts = ["Reload models, plugins and Open Terminal from the server."]
        #if os(macOS)
        parts.append("⌘R.")
        #endif
        if let last = app.lastRefresh { parts.append("Last refreshed " + last.formatted(.relative(presentation: .named)) + ".") }
        return parts.joined(separator: " ")
    }
}

func value(_ text: String?) -> some View {
    Text(text ?? "–").foregroundStyle(Palette.secondaryText).textSelection(.enabled).lineLimit(1)
}

/// The shared 1Password vault: connect with a service-account token, browse item references, and point settings at them.
private struct SecretsSettings: View {
    @Environment(AppModel.self) private var app
    @State private var token = ""
    @State private var expanded: String?
    @State private var keyCheck: String?
    @State private var copiedRef: String?

    private var secrets: Secrets { app.secrets }

    var body: some View {
        @Bindable var secrets = app.secrets
        SettingsPage {
            SettingsGroup("1Password") {
                #if os(macOS)
                SettingRow("Vault", detail: "The vault shared with Linda. Its service account should only be able to read this vault.") {
                    TextField("Vault name", text: $secrets.vault)
                        .textFieldStyle(.roundedBorder).frame(width: 160)
                        .onSubmit { Task { await secrets.refresh() } }
                }
                if secrets.hasToken {
                    SettingRow("Service account", detail: statusDetail) {
                        HStack {
                            Button("Check") { Task { await secrets.refresh() } }.buttonStyle(SettingButtonStyle())
                            Button("Remove", role: .destructive) { secrets.disconnect() }.buttonStyle(SettingButtonStyle())
                        }
                    }
                } else {
                    SettingRow("Service account token", detail: "Paste the token from 1Password → Developer → Service Accounts. It's kept in this Mac's Keychain and isn't shown again.") {
                        HStack {
                            SecureField("ops_…", text: $token).textFieldStyle(.roundedBorder).frame(width: 200)
                            Button("Connect") { Task { await secrets.connect(token: token); token = "" } }
                                .buttonStyle(SettingButtonStyle()).disabled(token.isEmpty)
                        }
                    }
                }
                if Secrets.opPath == nil {
                    SettingRow("1Password CLI", detail: "Linda uses the op command-line tool. Install it with Homebrew: brew install 1password-cli") {
                        value("Not installed")
                    }
                }
                #else
                SettingRow("Vault", detail: "Connect the vault in Linda on your Mac. Values it looks up sync here through iCloud Keychain.") {
                    value(secrets.vault)
                }
                #endif
            }
            SettingsGroup("Use secrets") {
                SettingRow("Open WebUI API key", detail: "Sign in with an API key from the vault (Open WebUI → Settings → Account → API keys) instead of a password. Use a reference like op://\(secrets.vault)/Open WebUI/credential.") {
                    HStack {
                        TextField("op://\(secrets.vault)/…", text: $secrets.openWebUIKeyRef)
                            .textFieldStyle(.roundedBorder).frame(width: 220)
                        Button("Test") { Task { await test() } }
                            .buttonStyle(SettingButtonStyle()).disabled(secrets.openWebUIKeyRef.isEmpty)
                    }
                }
                if let keyCheck {
                    Text(keyCheck).textRole(.small).foregroundStyle(Palette.secondaryText)
                }
            }
            #if os(macOS)
            if case .connected = secrets.status, !secrets.items.isEmpty {
                SettingsGroup("Items in \(secrets.vault)") {
                    ForEach(secrets.items) { item in
                        DisclosureGroup(isExpanded: Binding(get: { expanded == item.id }, set: { open in
                            expanded = open ? item.id : nil
                            if open, item.fields == nil { Task { await secrets.loadFields(item) } }
                        })) {
                            if let fields = item.fields {
                                ForEach(fields, id: \.reference) { field in
                                    HStack {
                                        Text(field.label).foregroundStyle(Palette.text)
                                        Spacer()
                                        Text(field.reference).textRole(.smallCode).foregroundStyle(Palette.secondaryText)
                                            .lineLimit(1).truncationMode(.middle)
                                        Button(copiedRef == field.reference ? "Copied" : "Copy Reference") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(field.reference, forType: .string)
                                            copiedRef = field.reference
                                        }
                                        .buttonStyle(SettingButtonStyle())
                                    }
                                }
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        } label: {
                            HStack {
                                Text(item.title).foregroundStyle(Palette.text)
                                Text(item.category.replacingOccurrences(of: "_", with: " ").capitalized)
                                    .textRole(.small).foregroundStyle(Palette.secondaryText)
                            }
                        }
                    }
                }
            }
            #endif
        }
        .task { if case .notSetUp = secrets.status { await secrets.refresh() } }
    }

    private var statusDetail: String {
        switch secrets.status {
        case .notSetUp: "Not connected."
        case .checking: "Checking…"
        case .connected(let summary): "Connected: \(summary)."
        case .failed(let message): message
        }
    }

    /// Looks the key up and checks it with the server, without showing it.
    private func test() async {
        keyCheck = "Checking…"
        do {
            let key = try await secrets.resolve(secrets.openWebUIKeyRef)
            guard let url = app.serverURL else { keyCheck = "Found the key. Add a server address to check it."; return }
            let user = try await APIClient(baseURL: url, token: key).sessionUser()
            keyCheck = "Works: signs in as \(user.name)."
        } catch {
            let failure = error as? APIError
            keyCheck = AppModel.apiKeyRefusal(status: failure?.status, message: failure?.message) ?? error.localizedDescription
        }
    }
}

private struct ArchivedChatsView: View {
    @Environment(AppModel.self) private var app
    @State private var chats: [ChatSummary] = []
    @State private var error: String?
    @State private var deleting: ChatSummary?

    var body: some View {
        SettingsPage {
            if let error {
                SettingsNotice(text: error) { self.error = nil }
            }
            SettingsGroup("Archived chats") {
                if chats.count > 1 {
                    SettingRow("Restore all", detail: "Move every archived chat back to Recents.") {
                        Button("Restore All") { Task { await restoreAll() } }
                            .buttonStyle(SettingButtonStyle())
                    }
                }
                if chats.isEmpty, error == nil {
                    SettingRow("No archived chats", detail: "Chats you archive appear here.") { EmptyView() }
                }
                ForEach(chats) { chat in
                    SettingRow(chat.title) {
                        HStack(spacing: 6) {
                            Button("Restore") { Task { await app.archive(chat.id, archived: true); await load() } }
                            Button("Delete…", role: .destructive) { deleting = chat }
                        }
                        .buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
        .navigationTitle("Archived Chats")
        .task { await load() }
        .alert("Delete chat?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { chat in
            Button("Delete", role: .destructive) { Task { await app.delete(chat.id); await load() } }
            Button("Cancel", role: .cancel) {}
        } message: { chat in
            Text("This deletes \u{201C}\(chat.title)\u{201D} and its threads. It can't be undone.")
        }
    }

    private func load() async {
        // A failed load says so, rather than showing "No archived chats" as if they were gone.
        do {
            chats = try await app.api?.archivedChats() ?? []
            error = nil
        } catch {
            if !ErrorText.isCancellation(error.localizedDescription) { self.error = error.localizedDescription }
        }
    }

    private func restoreAll() async {
        do {
            try await app.api?.unarchiveAllChats()
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        await load()
        await app.reloadChats()
    }
}

#if os(macOS)
/// A pane's icon in the Settings sidebar, as System Settings draws them: a white symbol on a colored rounded square.
struct SettingsIcon: View {
    let pane: SettingsPane

    var body: some View {
        RoundedRectangle(cornerRadius: Radius.small, style: .continuous)
            .fill(pane.iconColor.gradient)
            .frame(width: 20, height: 20)
            .overlay {
                Image(systemName: pane.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolVariant(.fill)
            }
    }
}

extension SettingsPane {
    var iconColor: Color {
        switch self {
        case .account: .blue
        case .server: .indigo
        case .secrets: .gray
        case .general: .gray
        case .appearance: .pink
        case .personalization: .purple
        case .reader: .orange
        case .voice: .red
        case .notifications: .red
        case .quickAsk: .orange
        case .desktop: .indigo
        case .models: .teal
        case .prompts: .green
        case .skills: .purple
        case .tools: .gray
        case .functions: .indigo
        case .integrations: .cyan
        case .subagents: .mint
        case .authoring: .green
        case .archived: .brown
        case .data: .gray
        case .webSearch: .blue
        case .serverGeneral: .gray
        case .serverConnections: .green
        case .serverUsers: .blue
        case .serverGroups: .indigo
        case .serverPermissions: .green
        case .serverSignIn: .orange
        case .serverModels: .purple
        case .serverDocuments: .teal
        case .serverCode: .indigo
        case .serverInterface: .blue
        case .serverAudio: .pink
        case .serverImages: .orange
        case .serverPipelines: .teal
        case .serverMachines: .gray
        case .serverRuntimes: .purple
        case .serverRouterModels: .mint
        case .webhooks: .red
        case .serverEvaluations: .yellow
        case .serverDatabase: .red
        }
    }
}
#endif
