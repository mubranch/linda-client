import SwiftUI

#if os(macOS)
/// Everything that can be set for one chat, in one place: its model and thinking level, its machine, the screen
/// it may use, the server's features (image generation, web search, code interpreter), 1Password, its tools and filters, tool
/// permissions, and how full its context is. Opened by the gear in the chat's toolbar: a pane beside the chat, or
/// a popover when the pane is taken by a second chat. The + menu keeps only what is added to a message: files
/// and skills.
struct ChatSettingsForm: View {
    @Environment(AppModel.self) private var app
    let chat: ChatController
    @AppStorage(ToolApprovalMode.storageKey) private var approvalRaw: String?
    /// The tool or filter whose own settings (its valves) are open in a sheet.
    @State private var valvesTarget: ValvesTarget?

    private var state: ComposerState { chat.composer }

    /// Image generation needs it on for the server (and the person) and on for the chosen model.
    private var imagesUsable: Bool {
        app.imageGenerationAvailable && (app.models.first { $0.id == state.model }?.imageGeneration ?? true)
    }

    private var models: [String] { [state.model] + state.also }

    private func machineName(_ id: String) -> String {
        app.machines.first { $0.id == id }?.displayName ?? app.deviceNames[id] ?? (Machine.isDevice(id) ? "Your device" : "The machine")
    }

    private var screen: ChatComputerUse? {
        ChatComputerUse.row(driver: app.desktopDriver, cuaActive: app.cuaActive, machineId: chat.machineId, deviceName: machineName)
    }

    /// The text under Runs On: where commands run and which screen the model has, for what is picked.
    private var runsOnFooter: String {
        let terminal = chat.machineId.map(machineName)
        let offline = chat.machineId.map { app.status(ofMachine: $0) == .offline } ?? false
        switch screen {
        case .device(let name): return ChatComputerUse.footer(terminal: terminal, offline: offline, screen: name, withTerminal: true)
        case .thisMac where chat.usesThisMacsScreen: return ChatComputerUse.footer(terminal: terminal, offline: offline, screen: Self.macName)
        default: return ChatComputerUse.footer(terminal: terminal, offline: offline, screen: nil)
        }
    }

    /// This Mac's name, as System Settings shows it.
    private static let macName = Host.current().localizedName ?? "This Mac"

    /// Every picked model's switchable filters, each once.
    private var filters: [ModelFilter] {
        models.flatMap { id in app.models.first { $0.id == id }?.filters ?? [] }
            .reduce(into: [ModelFilter]()) { list, f in if !list.contains(where: { $0.id == f.id }) { list.append(f) } }
    }

    private var modelPicker: ModelPicker {
        var picker = ModelPicker(selection: Bindable(state).model, inForm: true)
        picker.also = Bindable(state).also
        return picker
    }

    var body: some View {
        Form {
            Section {
                LabeledContent { modelPicker.id(chat.id) } label: { Text("Model") }
                EffortMenu(model: Bindable(state).model, inForm: true)
            }
            // Where the chat's commands run and which screen its model has. No switches: picking is what turns
            // one on, and a screen that can't be had has no row.
            if app.machinesAvailable || screen != nil {
                Section {
                    if app.machinesAvailable {
                        LabeledContent { MachinePicker(chat: chat, inForm: true) } label: { Text("Terminal") }
                    }
                    switch screen {
                    case .thisMac:
                        // The Linda Computer Use tool's per-chat state: with None the tool isn't sent.
                        let on = chat.usesThisMacsScreen
                        LabeledContent {
                            ChatSettingsMenu(value: on ? Self.macName : ChatComputerUse.none) {
                                MenuCheck(title: ChatComputerUse.none, systemImage: "nosign", detail: ChatComputerUse.noneDetail, on: !on) {
                                    chat.setTool(CuaTool.id, on: false)
                                }
                                Section("This Mac") {
                                    MenuCheck(title: Self.macName, systemImage: "macbook", detail: ChatComputerUse.thisMacDetail, on: on) {
                                        chat.setTool(CuaTool.id, on: true)
                                    }
                                }
                            }
                            .accessibilityLabel("Screen")
                            .accessibilityValue(on ? Self.macName : ChatComputerUse.none)
                            .uiTestID("chat.settings.screen")
                        } label: { Text("Screen") }
                    case .device(let name):
                        LabeledContent {
                            Text(name).textRole(.text).foregroundStyle(Palette.text)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Screen")
                                Text(ChatComputerUse.deviceDetail).textRole(.small).foregroundStyle(Palette.secondaryText)
                            }
                        }
                        .uiTestID("chat.settings.screen")
                    case nil:
                        EmptyView()
                    }
                } header: {
                    ChatSettingsHeader("Runs On")
                } footer: {
                    ChatSettingsFooter(runsOnFooter)
                }
            }
            // A feature the server or the model doesn't offer has no row: shown or absent, never greyed out.
            Section {
                if imagesUsable {
                    Toggle(isOn: Binding(get: { chat.imageGeneration }, set: { chat.imageGeneration = $0 })) {
                        ChatSettingsLabel("Image Generation", systemImage: "photo")
                    }
                    .uiTestID("chat.settings.images")
                }
                if app.webSearchAvailable {
                    Toggle(isOn: Binding(get: { chat.webSearchActive }, set: { chat.webSearch = $0 })) {
                        ChatSettingsLabel("Web Search", systemImage: "globe")
                    }
                    .uiTestID("chat.settings.webSearch")
                }
                Toggle(isOn: Bindable(state).codeInterpreter) {
                    ChatSettingsLabel("Code Interpreter", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .uiTestID("chat.settings.codeInterpreter")
                if app.secrets.hasToken {
                    Toggle(isOn: Binding(get: { chat.onePassword }, set: { chat.onePassword = $0 })) {
                        ChatSettingsLabel("1Password", detail: "Asks for secrets from \(app.secrets.vault). You approve each one.",
                                          systemImage: "key")
                    }
                    .uiTestID("chat.settings.onePassword")
                }
            } header: {
                ChatSettingsHeader("Features")
            }
            // The server's tools, each with a switch: on for this chat's replies, the picked models' own included.
            Section {
                if app.chatTools.isEmpty {
                    Text("No tools installed on the server").foregroundStyle(Palette.secondaryText)
                }
                ForEach(app.chatTools) { tool in
                    toolRow(tool.name, id: tool.id, detail: tool.description, fallback: "wrench.and.screwdriver",
                            icon: app.api.flatMap(tool.iconURL),
                            valves: app.userValveTools.contains(tool.id) ? ValvesTarget(collection: "tools", id: tool.id, name: tool.name) : nil,
                            isOn: Binding(get: { chat.activeToolIds(models: models).contains(tool.id) },
                                          set: { chat.setTool(tool.id, on: $0) }))
                }
            } header: {
                ChatSettingsHeader("Tools")
            }
            if !filters.isEmpty {
                Section {
                    ForEach(filters) { filter in
                        toolRow(filter.name, id: filter.id, detail: filter.description, fallback: "line.3.horizontal.decrease",
                                icon: filter.icon,
                                valves: filter.hasUserValves ? ValvesTarget(collection: "functions", id: filter.id, name: filter.name) : nil,
                                isOn: Binding(get: { chat.activeFilterIds(models: models).contains(filter.id) },
                                              set: { chat.setFilter(filter.id, on: $0) }))
                    }
                } header: {
                    ChatSettingsHeader("Filters")
                }
            }
            if app.toolPermissionsEnabled {
                let mode = ToolApprovalMode.resolved(approvalRaw, autoEnabled: app.toolAutoReviewEnabled)
                Section {
                    LabeledContent {
                        ChatSettingsMenu(value: mode.title) {
                            Picker("Tool Permissions", selection: Binding(get: { mode }, set: { approvalRaw = $0.rawValue })) {
                                ForEach([ToolApprovalMode.full, .auto, .ask].filter { $0 != .auto || app.toolAutoReviewEnabled }, id: \.self) { option in
                                    Label(option.title, systemImage: option.icon).tag(option)
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                        .accessibilityLabel("Tool Permissions")
                        .uiTestID("chat.settings.toolPermissions")
                    } label: {
                        ChatSettingsLabel("Tool Permissions", systemImage: mode.icon)
                    }
                } footer: {
                    ChatSettingsFooter(mode.detail)
                }
            }
            Section {
                ChatContextRing(chat: chat, state: state, asCard: true)
            } header: {
                ChatSettingsHeader("Context")
            }
        }
        .formStyle(.grouped)
        // The panel's text is Linda's own: every row starts as the text, and a row's label, subtitle, header and
        // footer take their style from the views below, so a new row needs no font of its own.
        .textRole(.text)
        .labeledContentStyle(ChatSettingsRowStyle())
        .scrollContentBackground(.hidden)
        .uiTestContainer("chat.settings")
        .task { if app.tools.isEmpty && app.machines.isEmpty { await app.reloadTools() } }
        .sheet(item: $valvesTarget) { ValvesSheet(target: $0) }
    }
}

extension ChatSettingsForm {
    /// One tool or filter: its icon and name, a gear for its own settings where it has some, and its switch.
    fileprivate func toolRow(_ name: String, id: String, detail: String, fallback: String, icon: URL?, valves: ValvesTarget?,
                             isOn: Binding<Bool>) -> some View {
        LabeledContent {
            HStack(spacing: 8) {
                if let valves {
                    Button { valvesTarget = valves } label: { Image(systemName: "gearshape") }
                        .buttonStyle(.borderless)
                        .help("Your settings for \(name)")
                        .accessibilityLabel("Your settings for \(name)")
                }
                Toggle(name, isOn: isOn).labelsHidden().toggleStyle(.switch)
            }
        } label: {
            ChatSettingsLabel(name) {
                RemoteIcon(url: icon ?? CommunityIconCache.url(for: id), fallback: fallback)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
                    .uiTestContainer("tools.icon.\(id)")
                    // A picture has no baseline of its own: it sits on the title's line as a glyph would.
                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 4 }
            }
        }
        .help(detail.trimmingCharacters(in: .whitespacesAndNewlines))
        .uiTestID("chat.settings.tool.\(id)")
    }
}

// MARK: The panel's text and rows

/// A row's label in the chat's settings: its icon in a column of one width, so every title starts at the same
/// place, then the title in the text's style with the subtitle under it, in the small style.
struct ChatSettingsLabel<Icon: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var icon: Icon

    init(_ title: String, detail: String? = nil, @ViewBuilder icon: () -> Icon) {
        self.title = title
        self.detail = detail
        self.icon = icon()
    }

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).textRole(.text).foregroundStyle(Palette.text)
                if let detail, !detail.isEmpty {
                    Text(detail).textRole(.small).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } icon: {
            icon
        }
        .labelStyle(ChatSettingsLabelStyle())
    }
}

extension ChatSettingsLabel where Icon == Image {
    init(_ title: String, detail: String? = nil, systemImage: String) {
        self.init(title, detail: detail) { Image(systemName: systemImage) }
    }
}

/// The icon column and the title beside it, on the title's first line.
struct ChatSettingsLabelStyle: LabelStyle {
    /// Wide enough for the widest glyph the rows use at the text's size.
    static let iconWidth: CGFloat = 24

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Palette.text)
                .textRole(.text)
                .frame(width: Self.iconWidth)
            configuration.title
        }
    }
}

/// A row with a control: the label and the control centered on each other, the control at the trailing edge.
struct ChatSettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label.textRole(.text).foregroundStyle(Palette.text)
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

/// A row's choice, drawn as the panel's other values are: the chosen one in the text's size on a soft field,
/// with the system's menu under it.
struct ChatSettingsMenu<Items: View>: View {
    let value: String
    @ViewBuilder var items: Items

    var body: some View {
        Menu { items.labelStyle(.titleAndIcon) } label: {
            HStack(spacing: 6) {
                Text(value)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(SoftFieldButtonStyle())
        .lineLimit(1)
        .fixedSize()
    }
}

/// A section's heading: the title style, as the sidebar's section labels.
struct ChatSettingsHeader: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View { Text(title).textRole(.title).foregroundStyle(Palette.secondaryText) }
}

/// The line under a section: the small style.
struct ChatSettingsFooter: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).textRole(.small).foregroundStyle(Palette.secondaryText) }
}

/// The settings as the pane beside the chat.
struct ChatSettingsPanel: View {
    @Environment(AppModel.self) private var app
    let chat: ChatController

    var body: some View {
        ChatSettingsForm(chat: chat)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
            .modifier(PanelToolbar(icon: "gearshape", title: "Chat Settings", close: { app.showingChatSettings = false }) {
                ToolbarItem { EmptyView() }
            })
    }
}

/// The gear in a chat's toolbar. It opens the pane beside the chat; where the pane is a second chat (split view),
/// each chat's gear shows the same settings in a popover instead.
struct ChatSettingsButton: View {
    @Environment(AppModel.self) private var app
    let chat: ChatController
    /// This chat is the one in the pane.
    var inPane = false
    @State private var popover = false

    var body: some View {
        Button {
            if inPane || app.openSubAgents?.isSplit == true { popover.toggle() } else { app.showingChatSettings.toggle() }
        } label: {
            Label("Chat Settings", systemImage: "gearshape")
        }
        .help("Change model, machine, features and tools for this chat")
        .uiTestID("chat.settings.button")
        .popover(isPresented: $popover, arrowEdge: .bottom) {
            ChatSettingsForm(chat: chat).frame(width: 380, height: 520)
        }
    }
}
#endif
