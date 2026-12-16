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
        case .voice: "Voice"
        case .models: "Models"
        case .subagents: "Sub-agents"
        case .authoring: "Model authoring"
        case .archived: "Archived chats"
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
        case .voice: "waveform"
        case .models: "cpu"
        case .subagents: "person.2"
        case .authoring: "lock.shield"
        case .archived: "archivebox"
        }
    }
    /// Words a search in the settings nav matches.
    var keywords: String {
        switch self {
        case .account: "account name email role log out sign out"
        case .server: "server address url open webui version connection live updates admin"
        case .secrets: "secrets 1password vault service account token api key op password"
        case .general: "general default model send return code interpreter"
        case .appearance: "appearance theme dark light mode accent color font serif text size width spacing bubbles greeting"
        case .reader: "reader view theme sepia font zoom text size summarize article"
        case .voice: "voice speech read aloud"
        case .models: "models context window length size tokens num_ctx"
        case .subagents: "sub-agents subagents delegate delegation routing models parallel background admin"
        case .authoring: "model authoring create tool skill manage model builtin security admin workspace"
        case .archived: "archived chats restore delete"
        }
    }
    static let groups: [[SettingsPane]] = [[.account, .server, .secrets], [.general, .appearance, .reader, .voice, .models], [.subagents, .authoring], [.archived]]

    /// Panes this user can open: server settings like Sub-agents are for admins.
    static func groups(isAdmin: Bool) -> [[SettingsPane]] {
        groups.map { $0.filter { isAdmin || ($0 != .subagents && $0 != .authoring) } }.filter { !$0.isEmpty }
    }
}

/// Settings: a centered sheet with a nav on the left (macOS), a list of panes on iPhone.
struct SettingsView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            HStack {
                Text("Settings").font(Look.font(Look.baseUISize + 1, weight: 500)).foregroundStyle(Palette.text)
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("Close").tip("Close", shortcut: "esc")
            }
            .padding(.horizontal, 18).frame(height: 50)
            Divider()
            HStack(spacing: 0) {
                nav.frame(width: 220)
                Divider()
                ScrollView {
                    pane(app.settingsPane)
                        .padding(.horizontal, 18).padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(app.settingsPane)
            }
        }
        .frame(width: 900, height: 640)
        .background(Palette.canvas)
        #else
        List {
            ForEach(SettingsPane.groups(isAdmin: app.user?.role == "admin"), id: \.self) { group in
                Section {
                    ForEach(group) { pane in
                        NavigationLink { self.pane(pane).navigationTitle(pane.title) } label: {
                            Label(pane.title, systemImage: pane.icon)
                        }
                    }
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
        case .voice: VoiceSettings()
        case .models: ModelSettings()
        case .subagents: SubAgentSettings()
        case .authoring: AuthoringSettings()
        case .archived: ArchivedChatsView()
        }
    }

    #if os(macOS)
    private var nav: some View {
        @Bindable var app = app
        return VStack(alignment: .leading, spacing: 0) {
            PageSearchField(text: $query).padding(.bottom, 12)
            ForEach(Array(filteredGroups.enumerated()), id: \.offset) { index, group in
                if index > 0 { Divider().padding(.horizontal, 10).padding(.vertical, 8) }
                ForEach(group) { pane in
                    Button { app.settingsPane = pane } label: {
                        HStack(spacing: 12) {
                            Image(systemName: pane.icon).fontWeight(.light).frame(width: 18)
                            Text(pane.title)
                            Spacer()
                        }
                        .font(look.uiFont)
                        .foregroundStyle(Palette.text)
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(app.settingsPane == pane ? Palette.selection.opacity(0.7) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(HoverButtonStyle(inset: 0, cornerRadius: 8))
                    .accessibilityAddTraits(app.settingsPane == pane ? .isSelected : [])
                }
            }
            Spacer()
        }
        .padding(16)
    }

    private var filteredGroups: [[SettingsPane]] {
        let groups = SettingsPane.groups(isAdmin: app.user?.role == "admin")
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
        VStack(alignment: .leading, spacing: 30) { content }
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
                Text(title).font(Look.font(Look.baseUISize + 1, weight: 500)).foregroundStyle(Palette.text)
                    .padding(.bottom, 6)
            }
            Group(subviews: content) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { Divider() }
                    row
                }
            }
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
                    Text(title).font(look.uiFont).foregroundStyle(Palette.text)
                    if let tag {
                        Text(tag).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 5))
                    }
                }
                if let detail {
                    Text(detail).font(look.uiFont).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        #if os(macOS)
        .padding(.vertical, 14)
        #endif
    }
}

/// The light gray "Edit" style button used on the right of rows.
struct SettingButtonStyle: ButtonStyle {
    @Environment(Look.self) private var look
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(look.uiFont)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Palette.text)
            .padding(.horizontal, 12).frame(height: 30)
            .background(configuration.isPressed ? PageMetrics.cardHover : PageMetrics.cardFill,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
    }
}

// MARK: - Panes

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage("menubar.enabled") private var menuBarItem = true

    var body: some View {
        @Bindable var app = app
        SettingsPage {
            SettingsGroup("Chats") {
                SettingRow("Default model", detail: "Used for new chats.") {
                    ModelPicker(selection: $app.selectedModelId, inForm: true)
                }
                #if os(macOS)
                SettingRow("Send with Return", detail: "Press Shift-Return for a new line.") {
                    Toggle("Send with Return", isOn: $app.sendWithReturn).labelsHidden().toggleStyle(.accentSwitch)
                }
                #endif
                SettingRow("Code interpreter", detail: "Turn it on for new chats by default.") {
                    Toggle("Code interpreter", isOn: $app.codeInterpreterDefault).labelsHidden().toggleStyle(.accentSwitch)
                }
            }
            #if os(macOS)
            SettingsGroup("Screenshot and ask") {
                SettingRow("Menu bar item", detail: "Ask about part of your screen from anywhere. Shortcut: \(QuickAsk.shortcut). The first capture asks for Screen Recording permission.") {
                    Toggle("Menu bar item", isOn: $menuBarItem).labelsHidden().toggleStyle(.accentSwitch)
                        .onChange(of: menuBarItem) { _, on in QuickAsk.shared.setMenuBarItem(on) }
                }
            }
            #endif
        }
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
            SettingsGroup("Theme") {
                SettingRow("Mode", detail: "Follow the system, or always light or dark.") {
                    Picker("Mode", selection: $app.appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                SettingRow("Accent color", detail: "Buttons, links and citation markers.") {
                    HStack(spacing: 8) {
                        ForEach(Look.swatches) { swatch in
                            let color = Color(hex: swatch.hex) ?? Color("AccentColor")
                            Button { look.accentHex = swatch.hex } label: {
                                Circle().fill(color).frame(width: 20, height: 20)
                                    .overlay {
                                        if look.accentHex.uppercased() == swatch.hex.uppercased() {
                                            Image(systemName: "checkmark").font(.caption2.bold()).foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .tip(swatch.name)
                            .accessibilityLabel(swatch.name)
                        }
                        ColorPicker("Custom", selection: Binding(
                            get: { look.accent },
                            set: { look.accentHex = $0.hexString }
                        ), supportsOpacity: false)
                        .labelsHidden()
                        .tip("Custom color")
                    }
                }
            }
            SettingsGroup("Text") {
                SettingRow("Reply font", detail: "The typeface for replies.") {
                    Picker("Reply font", selection: $look.replyFont) {
                        ForEach(Look.FontStyle.allCases) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Heading font", detail: "Page titles, the greeting and reply headings.") {
                    Picker("Heading font", selection: $look.headingFont) {
                        ForEach(Look.FontStyle.allCases.filter { $0 != .mono }) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingRow("Text size", detail: "Scales chat text.") {
                    HStack {
                        Image(systemName: "textformat.size.smaller").foregroundStyle(.secondary)
                        Slider(value: $look.textScale, in: 0.85...1.4, step: 0.05).frame(width: 160)
                        Image(systemName: "textformat.size.larger").foregroundStyle(.secondary)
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
                    Toggle("Message bubbles", isOn: $look.userBubbles).labelsHidden().toggleStyle(.accentSwitch)
                }
                SettingRow("Greeting icon", detail: "Show an icon next to the greeting.") {
                    Toggle("Greeting icon", isOn: $look.showGreetingIcon).labelsHidden().toggleStyle(.accentSwitch)
                }
                SettingRow("Collapse intermediate steps", detail: "Fold thinking and tool calls into one line above the answer.") {
                    Toggle("Collapse intermediate steps", isOn: $look.collapseSteps).labelsHidden().toggleStyle(.accentSwitch)
                }
                SettingRow("Always expand details", detail: "Open thinking and tool details by default.") {
                    Toggle("Always expand details", isOn: $look.expandDetails).labelsHidden().toggleStyle(.accentSwitch)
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
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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
            .font(.callout)
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 6)
    }
}

private struct VoiceSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var app = app
        SettingsPage {
            SettingsGroup("Voice") {
                SettingRow("Voice", tag: "Server", detail: "Uses your Open WebUI server's speech. Leave empty for the server default.") {
                    TextField("Voice", text: $app.voice, prompt: Text("Server default"))
                        .textFieldStyle(.roundedBorder).frame(width: 200).labelsHidden()
                }
                SettingRow("Read replies aloud", detail: "Speak each new reply automatically.") {
                    Toggle("Read replies aloud", isOn: $app.autoReadReplies).labelsHidden().toggleStyle(.accentSwitch)
                }
            }
        }
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        SettingsPage {
            SettingsGroup("Account") {
                SettingRow("Name") { value(app.user?.name) }
                SettingRow("Email") { value(app.user?.email) }
                SettingRow("Role") { value(app.user?.role.capitalized) }
                SettingRow("Log out", detail: "Sign out of this server on this device.") {
                    Button("Log out", role: .destructive) { Task { await app.signOut() } }
                        .buttonStyle(SettingButtonStyle())
                }
            }
        }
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

private func value(_ text: String?) -> some View {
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
                    Text(keyCheck).font(.callout).foregroundStyle(Palette.secondaryText)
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
                                        Text(field.reference).font(.caption.monospaced()).foregroundStyle(Palette.secondaryText)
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
                                    .font(.caption).foregroundStyle(Palette.secondaryText)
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
            keyCheck = error.localizedDescription
        }
    }
}

private struct ArchivedChatsView: View {
    @Environment(AppModel.self) private var app
    @State private var chats: [ChatSummary] = []

    var body: some View {
        SettingsPage {
            SettingsGroup("Archived chats") {
                if chats.isEmpty {
                    SettingRow("No archived chats", detail: "Chats you archive appear here.") { EmptyView() }
                }
                ForEach(chats) { chat in
                    SettingRow(chat.title) {
                        HStack(spacing: 6) {
                            Button("Restore") { Task { await app.archive(chat.id); await load() } }
                            Button("Delete", role: .destructive) { Task { await app.delete(chat.id); await load() } }
                        }
                        .buttonStyle(SettingButtonStyle())
                    }
                }
            }
        }
        .navigationTitle("Archived Chats")
        .task { await load() }
    }

    private func load() async {
        chats = (try? await app.api?.archivedChats()) ?? []
    }
}
