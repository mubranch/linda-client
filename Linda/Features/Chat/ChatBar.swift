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
    /// Models picked beside `model` (the model menu's checkboxes): each answers, side by side.
    var also: [String] = []
    var codeInterpreter = false
    /// Set while editing an earlier question (sends as a new branch).
    var editing: ChatMessage?
    /// Text picked from a reply with Reply; it goes out as a quote above the message.
    var quote: String?
    /// Skills picked with `$` or `/`, shown as chips above the text; they go out as `<$id|Name>` ahead of it.
    var mentions: [SkillMention] = []
    /// Whether the text field has the focus, and when a bar holding it went away: the bar that replaces
    /// it (a new chat's large bar giving way to the one under the conversation, or the page reopening as
    /// the saved chat) takes the focus over, so what's typed right after Send lands in the field.
    var isFocused = false
    var focusLeftAt: Date?
    /// Set for a new chat on the Mac: its bar takes the focus when it shows.
    var wantsFocus = false
    /// When the field last took the focus: of two chats side by side, the later one has the toolbar's controls.
    var focusedAt: Date?

    /// Whether a bar appearing now should take the focus.
    var focusHandedOver: Bool {
        isFocused || focusLeftAt.map { Date().timeIntervalSince($0) < 1 } == true
    }

    /// Whether there's anything to send: typed text, or skill mentions on their own.
    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !mentions.isEmpty
    }

    /// What was typed with the mentions' tokens ahead of it.
    var mentionedText: String { SkillMentions.outgoing(text, mentions: mentions) }

    /// The message to send: the quote, if any, as a Markdown block quote above the mentions and what was typed.
    var outgoingText: String {
        guard let quote, !quote.isEmpty else { return mentionedText }
        let quoted = quote.split(separator: "\n", omittingEmptySubsequences: false).map { "> \($0)" }.joined(separator: "\n")
        return quoted + "\n\n" + mentionedText
    }

    /// Puts a saved message back in the composer: its mention tokens become chips, the rest is the text.
    func load(_ content: String, skills: [SkillItem]) {
        let parts = SkillMentions.extract(content, skills: skills)
        text = parts.text
        mentions = parts.mentions
    }

    /// Hands a message back to the composer after what is being typed, as Open WebUI's draftPrompt does.
    func restore(_ content: String, skills: [SkillItem]) {
        let parts = SkillMentions.extract(content, skills: skills)
        let draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = draft.isEmpty ? parts.text : text.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression) + "\n\n" + parts.text
        mentions += parts.mentions.filter { new in !mentions.contains(new) }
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

    @State private var importing = false
    #if !os(macOS)
    @State private var valvesTarget: ValvesTarget?
    #endif
    @State private var recorder = AudioRecorder()
    @State private var transcribing = false
    @State private var slashMenu = SlashCommandMenu()
    #if os(iOS)
    /// Whether the text field is first responder; `ComposerTextView` keeps it and UIKit in step.
    @State private var focused = false
    #else
    @FocusState private var focused: Bool
    #endif

    /// The one box holding the field and its buttons: a new chat's large bar, and every bar off the Mac.
    private var box: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            HStack(alignment: .bottom) {
                if style == .inline {
                    addMenu
                }
                textField(placeholder: style == .inline ? placeholder : "How can I help you today?")
                    .lineLimit(style == .inline ? 1...6 : 2...6)
                if style == .inline {
                    micButton
                    sendButtons
                }
            }
            if style == .large {
                HStack {
                    addMenu
                    Spacer()
                    micButton
                    sendButtons
                }
            }
        }
        .padding(8)
        .glassPanel(cornerRadius: Self.cornerRadius)
        // A visible 1 pt edge, as in the reference app.
        .overlay { RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous).strokeBorder(Palette.chatBarBorder, lineWidth: 1) }
        .slashCommandMenu(slashMenu, text: $state.text, mentions: $state.mentions, focus: Binding(get: { focused }, set: { focused = $0 }))
    }

    #if os(macOS)
    /// One piece of the bar under a conversation: glass with fully round ends at one line's height.
    private struct BarPiece: ViewModifier {
        static let inset: CGFloat = 4
        static var radius: CGFloat { (ChatBarButtonStyle.size + inset * 2) / 2 }
        func body(content: Content) -> some View {
            content
                .padding(Self.inset)
                .glassPanel(cornerRadius: Self.radius)
                .overlay { RoundedRectangle(cornerRadius: Self.radius, style: .continuous).strokeBorder(Palette.chatBarBorder, lineWidth: 1).allowsHitTesting(false) }
        }
    }
    #endif

    /// The bar's corners. On the Mac, half the height of a one-line bar, so the bar under a conversation is the
    /// system's capsule, and stays round-cornered (not a pill around a block of text) as it grows by lines.
    static var cornerRadius: CGFloat {
        #if os(macOS)
        (ChatBarButtonStyle.size + 16) / 2
        #else
        Radius.sheet
        #endif
    }

    var body: some View {
        // One layout for both styles, with the text field always in the same place: a new chat's large bar
        // turning into the one under the conversation keeps the same field, its focus and what's typed,
        // so a second message typed straight after the first Send isn't lost in the swap.
        VStack(spacing: 4) {
            #if os(macOS)
            // As wide as the field under a conversation (between the + and the microphone), else as the box.
            queueCard
                .padding(.horizontal, style == .inline ? ChatBarButtonStyle.size + BarPiece.inset * 2 + 8 : 0)
                .padding(.bottom, 4)
            #else
            queueCard.padding(.bottom, 4)
            #endif
            #if os(macOS)
            if style == .inline {
                // Under a conversation, as the system's own ask bars: a round + button, the field as a capsule,
                // and the microphone round beside it. Send and Stop sit inside the field's end.
                HStack(alignment: .bottom, spacing: 8) {
                    addMenu.modifier(BarPiece())
                    VStack(alignment: .leading, spacing: 10) {
                        header
                        HStack(alignment: .bottom) {
                            textField(placeholder: placeholder)
                                .lineLimit(1...6)
                                .padding(.leading, 6)
                            sendButtons
                        }
                    }
                    .modifier(BarPiece())
                    .slashCommandMenu(slashMenu, text: $state.text, mentions: $state.mentions, focus: Binding(get: { focused }, set: { focused = $0 }))
                    micButton.modifier(BarPiece())
                }
            } else {
                box
            }
            #else
            box
            #endif

            #if !os(macOS)
            // The row under the box: the chat's machine on the left, the model on the right. On the Mac these are in
            // the window's toolbar (`ChatControls`).
            HStack {
                if app.machinesAvailable { MachinePicker(chat: chat) }
                Spacer(minLength: 8)
                pickers
            }
            .lineLimit(1)
            .padding(.horizontal, 8)
            #endif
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
        .onAppear { if state.focusHandedOver { refocus() } }
        // A new chat's bar takes the focus, whether the bar is new or was showing the chat before this one.
        .task(id: ObjectIdentifier(state)) {
            guard state.wantsFocus else { return }
            state.wantsFocus = false
            refocus()
        }
        .onDisappear {
            if state.isFocused { state.focusLeftAt = Date() }
            state.isFocused = false
            // Dictation still running when the chat is left: what was said goes into this chat's composer (it
            // belongs to the chat, not to this view), and the microphone and audio session are let go.
            if recorder.isRecording { Task { await toggleDictation() } }
        }
        .onChange(of: focused) { _, now in
            state.isFocused = now
            if now { state.focusedAt = Date(); app.noteFocus(chat) }
        }
        .onChange(of: state.editing) { _, editing in if editing != nil { focused = true } }
        .onChange(of: state.quote) { _, quote in if quote != nil { focused = true } }
    }

    // MARK: Pieces

    /// The message being edited and attachments, above the text. (Queued messages are in `queueCard`, over the bar.)
    @ViewBuilder var header: some View {
        if let editing = state.editing {
            HStack {
                Label("Editing your message", systemImage: "square.and.pencil")
                    .textRole(.small)
                    .foregroundStyle(Palette.secondaryStyle)
                Spacer()
                Button("Cancel") {
                    state.editing = nil
                    state.text = ""
                    state.mentions = []
                }
                .textRole(.small)
                .buttonStyle(HoverButtonStyle())
                .uiTestID("chat.editCancel")
                // Changes the question in place, with no new reply (Send asks again as a new version).
                Button("Save") {
                    let text = state.mentionedText
                    state.editing = nil
                    state.text = ""
                    state.mentions = []
                    Task { await chat.saveQuestion(editing, newText: text) }
                }
                .textRole(.small)
                .buttonStyle(HoverButtonStyle())
                .disabled(!state.hasContent)
                .uiTestID("chat.editSave")
            }
            .id(editing.id)
        }
        if let quote = state.quote { quoteRow(quote) }
        if !state.mentions.isEmpty { SkillMentionChips(mentions: $state.mentions) }
        if !state.attachments.isEmpty { attachmentStrip }
    }

    /// The passage being replied to: a quote mark, two lines of it, and a way to drop it.
    private func quoteRow(_ quote: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "quote.opening")
                .font(.caption)
                .foregroundStyle(Palette.secondaryStyle)
                .padding(.top, 2)
            Text(quote)
                .textRole(.small)
                .foregroundStyle(Palette.secondaryStyle)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Remove Quote", systemImage: "xmark") { state.quote = nil }
                .labelStyle(.iconOnly)
                .textRole(.title)
                .foregroundStyle(Palette.secondaryStyle)
                .buttonStyle(HoverButtonStyle())
                .help("Remove quote")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.hover, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    func textField(placeholder: String) -> some View {
        #if os(iOS)
        // Return sends without the field ever ending editing, so the keyboard stays up and what's typed
        // right after Send lands in the field (see `ComposerTextView`).
        ComposerTextView(text: $state.text, isFocused: $focused, fontSize: look.fieldSize, family: look.uiFamily, weight: look.uiWeight,
                         lines: style == .inline ? 1...6 : 2...6,
                         onReturn: { returnPressed(hasMarkedText: $0) },
                         onKey: { slashMenu.handle($0, text: $state.text, mentions: $state.mentions, app: app) })
            .overlay(alignment: .topLeading) {
                if state.text.isEmpty {
                    Text(placeholder)
                        .font(look.plainFont)
                        .foregroundStyle(ThemeStore.shared.theme.map { $0.secondaryText.opacity(0.8) } ?? Color(uiColor: .placeholderText))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .accessibilityLabel(placeholder)
            .uiTestID("chat.field")
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: ChatBarButtonStyle.size, alignment: .leading)
        #else
        TextField(placeholder, text: $state.text, axis: .vertical)
            .uiTestID("chat.field")
            .textFieldStyle(.plain)
            .font(look.plainFont)
            .foregroundStyle(Palette.primaryStyle)
            .padding(.horizontal, 7)
            .frame(maxWidth: .infinity, minHeight: ChatBarButtonStyle.size, alignment: .leading)
            .focused($focused)
            // Inside the Return handler below, so Return picks from the slash command list before it can send.
            .slashCommandKeys(slashMenu, text: $state.text, mentions: $state.mentions)
            .onSubmit { if app.sendWithReturn { send() } }
            .onKeyPress(.return, phases: .down) { press in
                if !app.sendWithReturn || press.modifiers.contains(.shift) { return .ignored }
                // The slash command list has rows: Return is its to handle (a message alone leaves it to Send).
                if !slashMenu.matches(state.text, app: app).isEmpty { return .ignored }
                // Return that confirms an input method's marked text (Japanese, Chinese, Korean) isn't Send.
                if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.hasMarkedText() { return .ignored }
                send()
                return .handled
            }
        #endif
    }

    #if os(iOS)
    /// Return in the field: picks from the `/` list when it has rows, sends when Return sends, else a new line.
    private func returnPressed(hasMarkedText: Bool) -> ComposerReturn {
        let action = ComposerReturn.action(hasMarkedText: hasMarkedText,
                                           listHasRows: !slashMenu.matches(state.text, app: app).isEmpty,
                                           sendWithReturn: app.sendWithReturn)
        switch action {
        case .pick: _ = slashMenu.handle(.pick, text: $state.text, mentions: $state.mentions, app: app)
        case .send: send()
        case .newline: break
        }
        return action
    }
    #endif

    /// Tool permissions, the model, its thinking level and how full the context is.
    var pickers: some View {
        HStack(spacing: 4) {
            if app.toolPermissionsEnabled { ApprovalModePicker() }
            ModelPicker(selection: $state.model, also: $state.also)
            EffortPicker(model: $state.model)
            ChatContextRing(chat: chat, state: state)
        }
    }

    /// The + menu. On the Mac it holds what is added to a message (files and knowledge); the chat's tools and
    /// switches are in its settings. Elsewhere, with no chat settings, it holds those too, as Open WebUI's + does.
    var addMenu: some View {
        #if os(macOS)
        nativeAddMenu
        #else
        panelAddMenu
        #endif
    }

    #if os(macOS)
    /// The + on the Mac: a system menu of files and knowledge, or, with no knowledge to offer, a plain button
    /// that opens the file picker. Tools are in the chat's settings.
    @ViewBuilder private var nativeAddMenu: some View {
        if app.knowledge.isEmpty {
            // Nothing else to choose: the + opens the file picker itself, with no menu of one item.
            Button { importing = true } label: {
                Image(systemName: "plus")
                    .iconStyle()
            }
            .buttonStyle(ChatBarButtonStyle())
            .fixedSize()
            .help("Upload or add files")
            .accessibilityLabel("Upload or add files")
            .uiTestID("chat.add")
            .task { await app.loadSkillsIfStale() }
        } else {
            Menu {
                // Each item with its icon. The chat's switches (image generation, web search, code interpreter,
                // 1Password), its tools and filters and tool permissions are in the chat's settings, behind the gear
                // in its toolbar (ChatSettingsForm). Skills aren't picked here: the model loads the ones it needs,
                // and $ in the field names one.
                Group {
                    Button("Upload or Add Files…", systemImage: "paperclip") { importing = true }
                    Menu("Use Knowledge", systemImage: "book") {
                        ForEach(app.knowledge) { base in
                            Button(base.name, systemImage: "book.closed") { attach(base) }
                        }
                    }
                }
                .labelStyle(.titleAndIcon)
            } label: {
                Image(systemName: "plus")
                    .iconStyle()
            }
            .task { await app.loadSkillsIfStale() }
            .menuStyle(.button)
            .buttonStyle(ChatBarButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Add files and knowledge")
            .accessibilityLabel("Add files and knowledge")
            .uiTestID("chat.add")
        }
    }
    #else
    private var panelAddMenu: some View {
        PanelMenu(edge: .above, width: 330, debugName: "add") {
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
                        Button(base.name, systemImage: "book.closed") { attach(base) }
                    }
                }
            }
            MenuDivider()
            let toolsOn = chat.activeToolIds(models: [state.model] + state.also).count + chat.activeFilterIds(models: [state.model] + state.also).count
            PanelSubmenu("Tools", systemImage: "wrench.and.screwdriver", detail: toolsOn > 0 ? "\(toolsOn) on" : nil,
                         testID: "add.tools") {
                toolRows
            }
            MenuDivider()
            switchRows
        } label: {
            Image(systemName: "plus")
                .iconStyle()
        }
        // Skills, so a mention in a message shows the skill's name; tools, for the Tools submenu.
        .task { await app.loadSkillsIfStale() }
        .task { if app.tools.isEmpty && app.machines.isEmpty { await app.reloadTools() } }
        .sheet(item: $valvesTarget) { ValvesSheet(target: $0) }
        .menuStyle(.button)
        .buttonStyle(ChatBarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .help(activeToolCount > 0 ? "Add files, tools and more (\(activeToolCount) on)" : "Add files, tools and more")
        .accessibilityLabel("Add files, tools and more")
        .uiTestID("chat.add")
    }
    #endif

    /// One microphone, no chevron: a click opens a menu with Dictate and Voice Mode. While dictation records or
    /// transcribes it is a plain button that stops it.
    @ViewBuilder var micButton: some View {
        if recorder.isRecording || transcribing {
            Button(action: { Task { await toggleDictation() } }) {
                if transcribing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "stop.circle.fill")
                        .iconStyle()
                        .foregroundStyle(.red)
                        .symbolEffect(.pulse)
                }
            }
            .buttonStyle(ChatBarButtonStyle())
            .help("Stop dictation")
            .accessibilityLabel("Stop dictation")
            .uiTestID("chat.mic")
        } else {
            SystemMenu(edge: .above, debugName: "voice") {
                Button("Dictate", systemImage: "microphone") { Task { await toggleDictation() } }
                Button("Voice Mode", systemImage: "waveform", action: onVoice)
            } panel: {
                Button("Dictate", systemImage: "microphone") { Task { await toggleDictation() } }
                    .uiTestID("chat.mic.dictate")
                Button("Voice Mode", systemImage: "waveform", action: onVoice)
                    .uiTestID("chat.voiceMode.open")
            } label: {
                Image(systemName: "microphone").iconStyle()
            }
            .buttonStyle(ChatBarButtonStyle())
            .help("Dictate or start voice mode")
            .accessibilityLabel("Voice")
            .uiTestID("chat.mic")
        }
    }

    /// Messages waiting for the reply to finish, oldest first, in a card of their own above the bar: the bar
    /// keeps its one-line shape, and the card's text starts where the field's text starts. Each message can
    /// only be sent now or cancelled.
    @ViewBuilder private var queueCard: some View {
        if !chat.queued.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(queueCaption)
                        .textRole(.small).foregroundStyle(Palette.secondaryText)
                    Spacer()
                    if chat.queueHeld && !chat.isStreaming {
                        Button("Send Now") { Task { await chat.sendNextQueued() } }.uiTestID("chat.sendNow")
                            .textRole(.small).buttonStyle(HoverButtonStyle())
                    }
                }
                .padding(.bottom, 2)
                ForEach(chat.queued) { item in
                    if item.id != chat.queued.first?.id {
                        Rectangle().fill(Palette.hairline).frame(height: 1)
                    }
                    HStack(spacing: 8) {
                        Text(SkillMentions.readable(item.text, skills: app.skills)).font(look.labelFont).foregroundStyle(Palette.text).lineLimit(2)
                        if !item.attachments.isEmpty {
                            Image(systemName: "paperclip").font(.system(size: 11)).foregroundStyle(Palette.secondaryText)
                        }
                        Spacer(minLength: 4)
                        if item.state == .sending {
                            ProgressView().controlSize(.mini).frame(width: Self.queueButton, height: Self.queueButton)
                        } else {
                            Button { Task { await chat.sendQueuedNow(item.id) } } label: {
                                Image(systemName: "arrow.up").font(.system(size: Self.queueIcon, weight: .medium))
                                    .frame(width: Self.queueButton, height: Self.queueButton)
                            }
                            .buttonStyle(HoverButtonStyle(inset: 0))
                            .tip(chat.isStreaming ? "Stop reply and send this now" : "Send now")
                            .accessibilityLabel("Send now")
                            .uiTestID("chat.queued.sendNow")
                        }
                        Button { Task { await chat.removeQueued(item) } } label: {
                            Image(systemName: "xmark").font(.system(size: Self.queueIcon, weight: .medium))
                                .frame(width: Self.queueButton, height: Self.queueButton)
                        }
                        .buttonStyle(HoverButtonStyle(inset: 0))
                        .tip("Cancel")
                        .accessibilityLabel("Cancel")
                        .uiTestID("chat.queued.remove")
                    }
                    .foregroundStyle(Palette.text)
                    .uiTestContainer("chat.queued")
                    .padding(.vertical, 6)
                }
            }
            .padding(.top, 9).padding(.bottom, 2)
            .padding(.leading, Self.queueInset).padding(.trailing, 6)
            .glassPanel(cornerRadius: Radius.card)
            .overlay { RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.chatBarBorder, lineWidth: 1).allowsHitTesting(false) }
        }
    }

    #if os(macOS)
    /// Where the field's text starts, from the field's edge.
    private static let queueInset: CGFloat = 16
    private static let queueButton: CGFloat = 24
    private static let queueIcon: CGFloat = 11
    #else
    private static let queueInset: CGFloat = 14
    private static let queueButton: CGFloat = 32
    private static let queueIcon: CGFloat = 13
    #endif

    /// What the queue's heading says: where its messages wait.
    private var queueCaption: String {
        if chat.queued.allSatisfy({ $0.state != .local }) { return "Queued · the reply reads it at its next step" }
        return chat.queueHeld ? "Queued · paused" : "Queued · sends when the reply finishes"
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
            .help("Stop reply")
            .accessibilityLabel("Stop")
            .uiTestID("chat.stop")
        }

        if (!state.text.isEmpty || !state.mentions.isEmpty) && !(chat.isStreaming && state.editing != nil) {
            Button(action: send) {
                Image(systemName: "arrow.up")
                    .iconStyle()
            }
            .buttonStyle(SendButtonStyle())
            .disabled(!canSend)
            .help(chat.isStreaming ? "Send when reply finishes" : "Send message")
            .accessibilityLabel(chat.isStreaming ? "Queue" : "Send")
            .uiTestID("chat.send")
        }
    }

    private var attachmentStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(state.attachments) { attachment in
                    HStack(spacing: 6) {
                        Image(systemName: attachment.kind == .collection ? "book" : "doc")
                        VStack(alignment: .leading, spacing: 0) {
                            Text(attachment.name).lineLimit(1).textRole(.small)
                            switch attachment.status {
                            case .uploading: Text("Uploading…").textRole(.small).foregroundStyle(Palette.secondaryStyle)
                            case .processing: Text("Processing…").textRole(.small).foregroundStyle(Palette.secondaryStyle)
                            case .failed(let message): Text(message).textRole(.small).foregroundStyle(.red).lineLimit(1)
                            case .ready: EmptyView()
                            }
                        }
                        Button {
                            state.attachments.removeAll { $0.id == attachment.id }
                        } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(HoverButtonStyle(inset: 2))
                            .foregroundStyle(Palette.secondaryStyle)
                            .accessibilityLabel("Remove \(attachment.name)")
                            .tip("Remove attachment")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Palette.softFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
            }
        }
    }

    // MARK: Actions

    private var canSend: Bool {
        state.hasContent
            && !state.model.isEmpty
            // A failed attachment blocks sending (it would be left out without a word): remove it to send.
            && !state.attachments.contains { $0.status != .ready }
    }

    #if !os(macOS)
    private var activeToolCount: Int {
        (state.codeInterpreter ? 1 : 0) + (chat.webSearchActive ? 1 : 0) + (imagesUsable && chat.imageGeneration ? 1 : 0) + (chat.onePassword ? 1 : 0) + chat.activeToolIds(models: [state.model] + state.also).count + chat.activeFilterIds(models: [state.model] + state.also).count
    }

    /// Image generation needs it on for the server (and the person) and on for the chosen model.
    private var imagesUsable: Bool {
        app.imageGenerationAvailable && (app.models.first { $0.id == state.model }?.imageGeneration ?? true)
    }

    private var imagesDetail: String? {
        if !app.imageGenerationAvailable { return "Turned off on the server" }
        if !imagesUsable { return "Turned off for this model" }
        return nil
    }

    /// The + menu's switches, in Open WebUI's order (Image, Web Search, Code Interpreter), then 1Password.
    @ViewBuilder private var switchRows: some View {
            PanelToggleRow(title: "Image generation",
                           detail: imagesDetail,
                           isOn: Binding(get: { imagesUsable && chat.imageGeneration }, set: { chat.imageGeneration = $0 }),
                           enabled: imagesUsable) {
                Image(systemName: "photo").font(.system(size: 14, weight: .light)).foregroundStyle(Palette.text)
            }
            .uiTestID("add.images")
            PanelToggleRow(title: "Web search",
                           detail: app.webSearchAvailable ? nil : "Turned off on the server",
                           isOn: Binding(get: { chat.webSearchActive }, set: { chat.webSearch = $0 }),
                           enabled: app.webSearchAvailable) {
                Image(systemName: "globe").font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
            }
            .uiTestID("add.webSearch")
            PanelToggleRow(title: "Code interpreter",
                           isOn: Binding(get: { state.codeInterpreter }, set: { state.codeInterpreter = $0 })) {
                Image(systemName: "chevron.left.forwardslash.chevron.right").font(.system(size: 13, weight: .light)).foregroundStyle(Palette.text)
            }
            .uiTestID("add.codeInterpreter")
            PanelToggleRow(title: "1Password",
                           detail: app.secrets.hasToken
                               ? "Lets this chat ask for secrets from \(app.secrets.vault). You approve each one."
                               : "Connect a vault in Settings → Secrets",
                           isOn: Binding(get: { chat.onePassword }, set: { chat.onePassword = $0 }),
                           enabled: app.secrets.hasToken) {
                Image(systemName: "key").font(.system(size: 15, weight: .light)).foregroundStyle(Palette.text)
            }
    }

    /// The Tools submenu: every picked model's filters, then the server's plugins, each with a switch.
    @ViewBuilder private var toolRows: some View {
            // Every picked model's switchable filters, each once.
            let filters = ([state.model] + state.also).flatMap { id in app.models.first { $0.id == id }?.filters ?? [] }
                .reduce(into: [ModelFilter]()) { list, f in if !list.contains(where: { $0.id == f.id }) { list.append(f) } }
            if !filters.isEmpty {
                PanelDivider()
                PanelSectionLabel("Filters")
                ForEach(filters) { filter in
                    PanelToggleRow(title: filter.name, detail: Self.usefulDetail(filter.description),
                                   isOn: Binding(get: { chat.activeFilterIds(models: [state.model] + state.also).contains(filter.id) },
                                                 set: { chat.setFilter(filter.id, on: $0) }),
                                   settings: filter.hasUserValves ? { openValves(.init(collection: "functions", id: filter.id, name: filter.name)) } : nil) {
                        pluginIcon(filter.id, fallback: "line.3.horizontal.decrease", url: filter.icon)
                        .uiTestContainer("tools.icon.\(filter.id)")
                    }
                }
            }

            PanelDivider()
            PanelSectionLabel("Plugins")
            if app.chatTools.isEmpty {
                Text("No tools installed on the server")
                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            }
            ForEach(app.chatTools) { tool in
                PanelToggleRow(title: tool.name, detail: Self.usefulDetail(tool.description),
                               isOn: Binding(get: { chat.activeToolIds(models: [state.model] + state.also).contains(tool.id) },
                                             set: { chat.setTool(tool.id, on: $0) }),
                               settings: app.userValveTools.contains(tool.id) ? { openValves(.init(collection: "tools", id: tool.id, name: tool.name)) } : nil) {
                    pluginIcon(tool.id, fallback: "wrench.and.screwdriver", url: app.api.flatMap(tool.iconURL))
                        .uiTestContainer("tools.icon.\(tool.id)")
                }
            }
    }

    /// A plugin's per-person settings, opened from its row (the row closes the panel, so the sheet has the window).
    private func openValves(_ target: ValvesTarget) {
        valvesTarget = target
    }

    private func pluginIcon(_ id: String, fallback: String, url: URL? = nil) -> some View {
        RemoteIcon(url: url ?? CommunityIconCache.url(for: id), fallback: fallback)
            .frame(width: 20, height: 20)
            .clipShape(RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
    }

    /// A description worth showing: real words, not placeholders like ">".
    static func usefulDetail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > 3 && trimmed.contains(where: \.isLetter) ? trimmed : nil
    }

    #endif

    /// Puts the focus back in the text field after Send, as the web app's composer keeps it (on iPhone and
    /// iPad the field never lets it go on Return; this covers Send tapped while the field had the focus).
    private func refocus() {
        focused = true
        state.isFocused = true
        Task { @MainActor in focused = true }
    }

    private func send() {
        guard canSend else { return }
        // Typing goes on in the field after Send.
        if focused || state.isFocused { refocus() }
        if chat.isStreaming {
            // Written while a reply is coming: wait in the queue.
            guard state.editing == nil else { return }
            chat.enqueue(state.outgoingText, attachments: state.attachments, model: state.model, also: state.also,
                         codeInterpreter: state.codeInterpreter)
            state.text = ""
            state.quote = nil
            state.mentions = []
            state.attachments = []
            return
        }
        let text = state.editing == nil ? state.outgoingText : state.mentionedText
        let attachments = state.attachments
        let editing = state.editing
        state.text = ""
        state.quote = nil
        state.mentions = []
        state.attachments = []
        state.editing = nil
        Task {
            if let editing {
                await chat.edit(editing, newText: text, model: state.model, also: state.also, codeInterpreter: state.codeInterpreter)
            } else {
                await chat.send(text, attachments: attachments, model: state.model, also: state.also,
                                codeInterpreter: state.codeInterpreter)
            }
        }
    }

    private func attach(_ base: KnowledgeBase) {
        guard !state.attachments.contains(where: { $0.serverId == base.id }) else { return }
        state.attachments.append(Attachment(kind: .collection, name: base.name, serverId: base.id, status: .ready))
    }

    private func upload(_ url: URL) {
        let attachment = Attachment(kind: .file, name: url.lastPathComponent, status: .uploading)
        // Files and collections count, as in the web's list; a failed one isn't kept there, so it doesn't count.
        let attached = state.attachments.filter { if case .failed = $0.status { false } else { true } }.count
        state.attachments.append(attachment)
        Task {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // The admin's size and count limits, checked before anything is read or sent.
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            let asked = ([state.model] + state.also).compactMap { id in app.models.first { $0.id == id } }
            if let refusal = app.config?.uploadRefusal(size: size, attached: attached)
                ?? (APIClient.isImage(url) ? AIModel.imageRefusal(asked) : nil) {
                update(attachment.id) { $0.status = .failed(refusal) }
                return
            }
            await runUpload(attachment.id, url: url)
        }
    }

    private func runUpload(_ id: UUID, url: URL) async {
        guard let api = app.api else { return }
        do {
            // An HEIC photo goes up as a JPEG, which every model reads.
            let converted = await APIClient.uploadableImage(url)
            defer { if let converted { try? FileManager.default.removeItem(at: converted.deletingLastPathComponent()) } }
            let sent = converted ?? url
            let file = try await api.upload(sent)
            if APIClient.isImage(sent) {
                // Images skip document processing; the model gets them as pictures.
                update(id) { $0.serverId = file.id; $0.size = file.size; $0.contentType = APIClient.mimeType(for: sent) }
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
                let text = try await api.transcribe(url, language: app.userSettings.speechLanguage.isEmpty ? nil : app.userSettings.speechLanguage)
                state.text += (state.text.isEmpty ? "" : " ") + text
                focused = true
                // Settings › Voice: send what was said straight away.
                if app.userSettings.speechAutoSend, !text.isEmpty { send() }
            } catch {
                app.lastError = error.localizedDescription
            }
            try? FileManager.default.removeItem(at: url)
        } else {
            do { try await recorder.start() } catch { app.lastError = error.localizedDescription }
        }
    }
}
