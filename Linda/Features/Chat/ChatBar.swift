//
//  ChatBar.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI
import UniformTypeIdentifiers

@Observable
final class ComposerState {
    var text = ""
    var attachments: [Attachment] = []
    var model = ""
    var codeInterpreter = false
    /// Set while editing an earlier question (sends as a new branch).
    var editing: ChatMessage?
    /// Text picked from a reply with Reply; it goes out as a quote above the message.
    var quote: String?

    /// The message to send: the quote, if any, as a Markdown block quote above what was typed.
    var outgoingText: String {
        guard let quote, !quote.isEmpty else { return text }
        let quoted = quote.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
        return quoted + "\n\n" + text
    }
}

/// The chat bar: `.inline` under a conversation, `.large` on a new chat's page.
/// Both share the text, attachments, queue, tools and the model pickers.
struct ChatBar: View {
    enum Style {
        case inline, large
    }

    @Environment(Look.self) private var look
    @Environment(AppModel.self) private var app
    let style: Style
    @Bindable var state: ComposerState
    let chat: ChatController
    /// The empty text field's prompt under a conversation.
    var placeholder = "Reply"
    var onVoice: () -> Void

    #if DEBUG
    @State private var showingTools = ProcessInfo.processInfo.environment["LINDA_TOOLS"] != nil
    #else
    @State private var showingTools = false
    #endif
    @State private var importing = false
    @State private var valvesTarget: ValvesTarget?
    @State private var recorder = AudioRecorder()
    @State private var transcribing = false
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            switch style {
            case .inline:
                inlineBody
            case .large:
                largeBody
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { urls.forEach(upload) }
        }
        .background {
            Button("Upload or add files") { importing = true }
                .keyboardShortcut("u", modifiers: .command)
                .hidden()
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in upload(url) } }
                }
            }
            return true
        }
        .onChange(of: state.editing) { _, editing in if editing != nil { focused = true } }
        .onChange(of: state.quote) { _, quote in if quote != nil { focused = true } }
    }

    // MARK: Layouts

    var inlineBody: some View {
        // The model row sits 15 pt under the box, as in the reference.
        VStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 10) {
                header
                HStack(alignment: .bottom) {
                    addMenu
                    toolsButton
                    textField(placeholder: placeholder)
                        .lineLimit(6)
                    micButton
                    voiceButton
                    sendButtons
                }
            }
            .padding(8)
            .glassEffect(.regular, in: .rect(cornerRadius: 15))
            // A visible 1 pt edge, as in the reference app.
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.15), lineWidth: 1) }

            HStack {
                Spacer()
                pickers
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
        }
    }

    var largeBody: some View {
        VStack {
            VStack(alignment: .leading, spacing: 10) {
                header
                textField(placeholder: "How can I help you today?")
                    .lineLimit(2...6)
                HStack {
                    addMenu
                    toolsButton
                    Spacer()
                    micButton
                    voiceButton
                    sendButtons
                }
            }
            .padding(8)
            .glassEffect(.regular, in: .rect(cornerRadius: 15))
            // A visible 1 pt edge, as in the reference app.
            .overlay { RoundedRectangle(cornerRadius: 15).strokeBorder(.primary.opacity(0.15), lineWidth: 1) }

            HStack {
                Spacer()
                pickers
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
        }
    }

    // MARK: Pieces

    /// Queued messages, the message being edited and attachments, above the text.
    @ViewBuilder var header: some View {
        if !chat.queued.isEmpty { queueList }
        if let editing = state.editing {
            HStack {
                Label("Editing your message", systemImage: "pencil")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") {
                    state.editing = nil
                    state.text = ""
                }
                .font(.caption)
                .buttonStyle(HoverButtonStyle())
            }
            .id(editing.id)
        }
        if let quote = state.quote { quoteRow(quote) }
        if !state.attachments.isEmpty { attachmentStrip }
    }

    /// The passage being replied to: a quote mark, two lines of it, and a way to drop it.
    private func quoteRow(_ quote: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "quote.opening")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            Text(quote)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Remove Quote", systemImage: "xmark") { state.quote = nil }
                .labelStyle(.iconOnly)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(HoverButtonStyle())
                .help("Remove Quote")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.hover, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    func textField(placeholder: String) -> some View {
        TextField(placeholder, text: $state.text, axis: .vertical)
            .textFieldStyle(.plain)
            // A standard system font: its line height is measured right, so one line isn't clipped.
            .font(.system(size: look.bodySize))
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: ChatBarButtonStyle.size, alignment: .leading)
            .focused($focused)
            .onSubmit { if app.sendWithReturn { send() } }
            #if os(macOS)
            .onKeyPress(.return, phases: .down) { press in
                if !app.sendWithReturn || press.modifiers.contains(.shift) { return .ignored }
                send()
                return .handled
            }
            #endif
    }

    /// Tool permissions, the model, its thinking level and how full the context is.
    var pickers: some View {
        HStack(spacing: 4) {
            if app.toolPermissionsEnabled { ApprovalModePicker() }
            ModelPicker(selection: $state.model)
            EffortPicker(model: $state.model)
            contextRing
        }
    }

    /// The latest reply's usage against the model's window; a token-usage filter's status line fills in
    /// what the server leaves out. When neither reports, it estimates: what Open WebUI added to the latest
    /// prompt (tools, system, search results) plus the conversation's text and tool results at ~4 characters a token.
    /// Hidden until the chat has a reply, so a new chat shows no empty ring.
    @ViewBuilder var contextRing: some View {
        let reply = chat.path.last { !$0.isUser && ($0.contextTokens != nil || $0.contextFromStatus != nil) }
        let status = reply?.contextFromStatus
        let window = app.contextWindows[state.model] ?? app.models.first(where: { $0.id == state.model })?.contextWindow ?? status?.window
        if let used = status?.used ?? reply?.contextTokens {
            ContextRing(used: used, window: window)
        } else if chat.path.contains(where: { !$0.isUser }) {
            let added = chat.path.last { $0.contextBreakdown != nil }?.addedContextTokens ?? 0
            ContextRing(used: max(1, added + chat.path.reduce(0) { $0 + $1.promptCharacters } / 4) + state.text.count / 4,
                        window: window, estimated: true)
        }
    }

    var addMenu: some View {
        PanelMenu(edge: .above, debugName: "add") {
            Button { importing = true } label: {
                Label {
                    HStack {
                        Text("Upload or add files")
                        Spacer(minLength: 16)
                        Text("⌘U").foregroundStyle(Palette.secondaryText)
                    }
                } icon: {
                    Image(systemName: "paperclip")
                }
            }
            if !app.knowledge.isEmpty {
                PanelSubmenu("Use Knowledge", systemImage: "book") {
                    ForEach(app.knowledge) { base in
                        Button(base.name) { attach(base) }
                    }
                }
            }
        } label: {
            Image(systemName: "plus")
                .iconStyle()
        }
        .menuStyle(.button)
        .buttonStyle(ChatBarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Add files and more")
        .accessibilityLabel("Add files or knowledge")
    }

    var micButton: some View {
        Button(action: {
            Task { await toggleDictation() }
        }) {
            if transcribing {
                ProgressView()
                    .controlSize(.small)
            } else if recorder.isRecording {
                Image(systemName: "stop.circle.fill")
                    .iconStyle()
                    .foregroundStyle(.red)
                    .symbolEffect(.pulse)
            } else {
                Image(systemName: "microphone")
                    .iconStyle()
            }
        }
        .buttonStyle(ChatBarButtonStyle())
        .help(recorder.isRecording ? "Stop dictation" : "Dictate")
        .accessibilityLabel(recorder.isRecording ? "Stop dictation" : "Dictate")
    }

    var voiceButton: some View {
        Button(action: onVoice) {
            Image(systemName: "waveform")
                .iconStyle()
        }
        .buttonStyle(ChatBarButtonStyle())
        .help("Voice mode")
        .accessibilityLabel("Voice mode")
    }

    /// Messages waiting for the reply to finish, oldest first.
    private var queueList: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(chat.queueHeld ? "Queued · paused after Stop" : "Queued · sends when the reply finishes")
                    .font(.caption).foregroundStyle(Palette.secondaryText)
                Spacer()
                if chat.queueHeld && !chat.isStreaming {
                    Button("Send Now") { Task { await chat.sendNextQueued() } }
                        .font(.caption).buttonStyle(HoverButtonStyle())
                }
            }
            ForEach(chat.queued) { item in
                HStack(spacing: 8) {
                    Image(systemName: "clock").font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    Text(item.text).font(look.labelFont).foregroundStyle(Palette.text).lineLimit(2)
                    if !item.attachments.isEmpty {
                        Image(systemName: "paperclip").font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                    }
                    Spacer(minLength: 4)
                    Button {
                        // Back into the composer to change it; it leaves the queue.
                        chat.queued.removeAll { $0.id == item.id }
                        state.text = item.text
                        state.attachments = item.attachments
                        focused = true
                    } label: { Image(systemName: "pencil").font(.system(size: 12)) }
                        .buttonStyle(HoverButtonStyle()).tip("Edit")
                    Button { chat.queued.removeAll { $0.id == item.id } } label: { Image(systemName: "xmark").font(.system(size: 11)) }
                        .buttonStyle(HoverButtonStyle()).tip("Remove from queue")
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
    }

    /// Stop while a reply streams; Send once there's text (it queues while streaming).
    @ViewBuilder var sendButtons: some View {
        if chat.isStreaming {
            Button(action: {
                Task { await chat.stop() }
            }) {
                Image(systemName: "stop.fill")
                    .iconStyle()
            }
            .buttonStyle(ChatBarButtonStyle())
            .help("Stop")
            .accessibilityLabel("Stop")
        }

        if !state.text.isEmpty && !(chat.isStreaming && state.editing != nil) {
            Button(action: send) {
                Image(systemName: "arrow.turn.down.left")
                    .iconStyle()
            }
            .buttonStyle(ChatBarButtonStyle())
            .disabled(!canSend)
            .help(chat.isStreaming ? "Queue: sends when the reply finishes" : "Send")
            .accessibilityLabel(chat.isStreaming ? "Queue" : "Send")
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(state.attachments) { attachment in
                    HStack(spacing: 6) {
                        Image(systemName: attachment.kind == .collection ? "book" : "doc")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(attachment.name).lineLimit(1).font(.callout)
                            switch attachment.status {
                            case .uploading: Text("Uploading…").font(.caption2).foregroundStyle(.secondary)
                            case .processing: Text("Processing…").font(.caption2).foregroundStyle(.secondary)
                            case .failed(let message): Text(message).font(.caption2).foregroundStyle(.red).lineLimit(1)
                            case .ready: EmptyView()
                            }
                        }
                        Button {
                            state.attachments.removeAll { $0.id == attachment.id }
                        } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(HoverButtonStyle(inset: 2))
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Remove \(attachment.name)")
                            .tip("Remove")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                }
            }
        }
    }

    // MARK: Actions

    private var canSend: Bool {
        !state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !state.model.isEmpty
            && !state.attachments.contains { $0.status == .uploading || $0.status == .processing }
    }

    private var activeToolCount: Int {
        (state.codeInterpreter ? 1 : 0) + (chat.webSearch ? 1 : 0) + (chat.onePassword ? 1 : 0) + (chat.machineId == nil ? 0 : 1) + chat.activeToolIds(model: state.model).count + chat.activeFilterIds(model: state.model).count
    }

    /// Code interpreter, web search, Open Terminal and plugins, each switched on for this chat.
    var toolsButton: some View {
        Button(action: {
            showingTools.toggle()
        }) {
            Image(systemName: "slider.horizontal.3")
                .iconStyle()
        }
        .buttonStyle(ChatBarButtonStyle())
        .fixedSize()
        .help(activeToolCount > 0 ? "Tools (\(activeToolCount) on)" : "Tools")
        .accessibilityLabel("Tools")
        .floatingPanel(isPresented: $showingTools, edge: .above, width: 330) { toolsPanel }
        .sheet(item: $valvesTarget) { ValvesSheet(target: $0) }
        .task { if app.tools.isEmpty && app.machines.isEmpty { await app.reloadTools() } }
    }

    /// Tools panel: one row per tool with its icon and a switch.
    @ViewBuilder private var toolsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelToggleRow(title: "Code interpreter",
                           isOn: Binding(get: { state.codeInterpreter }, set: { state.codeInterpreter = $0 })) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 13, weight: .light)).foregroundStyle(Palette.text)
            }
            PanelToggleRow(title: "Web search",
                           detail: app.webSearchAvailable ? nil : "Turned off on the server",
                           isOn: Binding(get: { chat.webSearch }, set: { chat.webSearch = $0 }),
                           enabled: app.webSearchAvailable) {
                Image(systemName: "globe").font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
            }
            PanelToggleRow(title: "1Password",
                           detail: app.secrets.hasToken
                               ? "Lets this chat ask for secrets from \(app.secrets.vault). You approve each one."
                               : "Connect a vault in Settings → Secrets",
                           isOn: Binding(get: { chat.onePassword }, set: { chat.onePassword = $0 }),
                           enabled: app.secrets.hasToken) {
                Image(systemName: "key").font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
            }

            if !app.machines.isEmpty {
                PanelDivider()
                PanelSectionLabel("Open Terminal")
                ForEach(app.machines) { machine in
                    PanelToggleRow(title: machine.name,
                                   isOn: Binding(get: { chat.machineId == machine.id },
                                                 set: { chat.machineId = $0 ? machine.id : nil })) {
                        Image(systemName: "terminal").font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
                    }
                }
            }

            let filters = app.models.first { $0.id == state.model }?.filters ?? []
            if !filters.isEmpty {
                PanelDivider()
                PanelSectionLabel("Filters")
                ForEach(filters) { filter in
                    PanelToggleRow(title: filter.name, detail: Self.usefulDetail(filter.description),
                                   isOn: Binding(get: { chat.activeFilterIds(model: state.model).contains(filter.id) },
                                                 set: { chat.setFilter(filter.id, on: $0) }),
                                   settings: filter.hasUserValves ? { openValves(.init(collection: "functions", id: filter.id, name: filter.name)) } : nil) {
                        pluginIcon(filter.id, fallback: "line.3.horizontal.decrease", url: filter.icon)
                    }
                }
            }

            PanelDivider()
            PanelSectionLabel("Plugins")
            if app.tools.isEmpty {
                Text("No tools installed on the server")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            }
            ForEach(app.tools) { tool in
                PanelToggleRow(title: tool.name, detail: Self.usefulDetail(tool.description),
                               isOn: Binding(get: { chat.activeToolIds(model: state.model).contains(tool.id) },
                                             set: { chat.setTool(tool.id, on: $0) }),
                               settings: app.userValveTools.contains(tool.id) ? { openValves(.init(collection: "tools", id: tool.id, name: tool.name)) } : nil) {
                    pluginIcon(tool.id, fallback: "wrench.and.screwdriver",
                               url: tool.meta?["manifest"]?["icon_url"]?.string.flatMap(URL.init(string:)))
                }
            }

        }
    }

    /// A plugin's per-person settings, opened from its row; the panel closes so the sheet has the window.
    private func openValves(_ target: ValvesTarget) {
        showingTools = false
        valvesTarget = target
    }

    private func pluginIcon(_ id: String, fallback: String, url: URL? = nil) -> some View {
        RemoteIcon(url: url ?? CommunityIconCache.url(for: id), fallback: fallback)
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
    }

    /// A description worth showing: real words, not placeholders like ">".
    static func usefulDetail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 3 && trimmed.contains(where: \.isLetter) ? trimmed : nil
    }

    private func send() {
        guard canSend else { return }
        if chat.isStreaming {
            // Written while a reply is coming: wait in the queue.
            guard state.editing == nil else { return }
            chat.enqueue(state.outgoingText, attachments: state.attachments, model: state.model, codeInterpreter: state.codeInterpreter)
            state.text = ""
            state.quote = nil
            state.attachments = []
            return
        }
        let text = state.editing == nil ? state.outgoingText : state.text
        let attachments = state.attachments
        let editing = state.editing
        state.text = ""
        state.quote = nil
        state.attachments = []
        state.editing = nil
        Task {
            if let editing {
                await chat.edit(editing, newText: text, model: state.model, codeInterpreter: state.codeInterpreter)
            } else {
                await chat.send(text, attachments: attachments, model: state.model, codeInterpreter: state.codeInterpreter)
            }
        }
    }

    private func attach(_ base: KnowledgeBase) {
        guard !state.attachments.contains(where: { $0.serverId == base.id }) else { return }
        state.attachments.append(Attachment(kind: .collection, name: base.name, serverId: base.id, status: .ready))
    }

    private func upload(_ url: URL) {
        let attachment = Attachment(kind: .file, name: url.lastPathComponent, status: .uploading)
        state.attachments.append(attachment)
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            await runUpload(attachment.id, url: url)
        }
    }

    private func runUpload(_ id: UUID, url: URL) async {
        guard let api = app.api else { return }
        do {
            let file = try await api.upload(url)
            if APIClient.isImage(url) {
                // Images skip document processing; the model gets them as pictures.
                update(id) { $0.serverId = file.id; $0.size = file.size; $0.contentType = APIClient.mimeType(for: url) }
            } else {
                update(id) { $0.serverId = file.id; $0.size = file.size; $0.status = .processing }
                try await api.waitUntilProcessed(file.id)
            }
            update(id) { $0.status = .ready }
        } catch {
            update(id) { $0.status = .failed(error.localizedDescription) }
        }
    }

    private func update(_ id: UUID, _ change: (inout Attachment) -> Void) {
        guard let index = state.attachments.firstIndex(where: { $0.id == id }) else { return }
        change(&state.attachments[index])
    }

    private func toggleDictation() async {
        if recorder.isRecording {
            guard let url = recorder.stop(), let api = app.api else { return }
            transcribing = true
            defer { transcribing = false }
            do {
                let text = try await api.transcribe(url)
                state.text += (state.text.isEmpty ? "" : " ") + text
                focused = true
            } catch {
                app.lastError = error.localizedDescription
            }
            try? FileManager.default.removeItem(at: url)
        } else {
            do { try await recorder.start() } catch { app.lastError = error.localizedDescription }
        }
    }
}

