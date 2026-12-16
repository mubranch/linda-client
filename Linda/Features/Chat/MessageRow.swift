import SwiftUI

struct MessageRow: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.colorScheme) private var colorScheme
    #if DEBUG
    @State private var hovering = ProcessInfo.processInfo.environment["LINDA_HOVER"] != nil
    @State private var bubbleHovering = ProcessInfo.processInfo.environment["LINDA_HOVER"] != nil
    #else
    @State private var hovering = false
    @State private var bubbleHovering = false
    #endif
    @State private var actionsHovering = false
    @State private var confirmingDelete = false
    @State private var isEditing = false
    @State private var editText = ""
    /// This reply, alone, in the reader sheet.
    @State private var reading = false
    /// A prompt a Rich UI embed asked to send, waiting for the person's yes.
    @State private var embedPrompt: String?
    let message: ChatMessage
    let chat: ChatController
    let composer: ComposerState
    let speech: SpeechPlayer

    var body: some View {
        Group {
            if message.isSubAgentReport { SubAgentReportView(content: message.content) }
            else if message.isUser { userBubble } else { reply }
        }
        .onHover { hovering = $0 }
        .sheet(isPresented: $reading) {
            ReaderView(reply: message, in: chat, scheme: colorScheme, modelName: { app.modelName($0) })
        }
        #if DEBUG
        // Screenshot hook: LINDA_READER opens the latest reply in Reader.
        .task {
            if ProcessInfo.processInfo.environment["LINDA_READER"] != nil, !message.isUser, isLatest, message.done {
                try? await Task.sleep(for: .seconds(1))
                reading = true
            }
        }
        #endif
        .confirmationDialog("Send this message?", isPresented: Binding(get: { embedPrompt != nil }, set: { if !$0 { embedPrompt = nil } }),
                            presenting: embedPrompt) { prompt in
            Button("Send") { sendPrompt(prompt) }
        } message: { prompt in
            Text("A plugin's embed in this reply wants to send:\n\n\(prompt)")
        }
        .confirmationDialog("Delete this message?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { Task { await chat.deleteMessage(message) } }
        } message: {
            Text(message.isUser ? "Its reply is deleted too." : "This can't be undone.")
        }
    }

    private var sentDate: Date? { message.timestamp.map { Date(timeIntervalSince1970: TimeInterval($0)) } }

    private var citations: [Citation] { Citation.from(message.sources) }

    /// The reply marks its claims with Open WebUI citations like [1], which show as inline pills.
    private var citesInline: Bool {
        message.text.range(of: #"\[\d+(#[^\]\s,]+)?[\],]"#, options: .regularExpression) != nil
    }

    private var isLatest: Bool { chat.path.last?.id == message.id }

    /// The row under a reply: always under the latest reply, on hover under earlier ones (desktop).
    private var showsActions: Bool {
        #if os(macOS)
        isLatest || hovering
        #else
        true
        #endif
    }

    // MARK: Question

    private var showsUserActions: Bool {
        #if os(macOS)
        message.done && (hovering || actionsHovering)
        #else
        true
        #endif
    }

    private var userBubble: some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(Array(message.files.enumerated()), id: \.offset) { _, file in
                Label(file["name"]?.string ?? "File",
                      systemImage: file["type"]?.string == "collection" ? "book" : "doc")
                    .font(look.labelFont)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.background, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.separator))
            }
            if isEditing { editor } else {
            SelectableText(text: userText, hugsWidth: true)
                .padding(.horizontal, look.userBubbles ? 16 : 0).padding(.vertical, look.userBubbles ? 11 : 0)
                .background {
                    if look.userBubbles {
                        // Hovering lightens the bubble a little.
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(look.tint)
                            .overlay {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(.white.opacity(bubbleHovering ? 0.12 : 0))
                            }
                    }
                }
                .onHover { bubbleHovering = $0 }
                .animation(.easeOut(duration: 0.12), value: bubbleHovering)
                .hangingBelow(alignment: .trailing) { userActions }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 60)
        .contextMenu {
            Button("Copy", systemImage: "square.on.square") { copy(message.content) }
            Button("Edit", systemImage: "pencil") { startEdit() }
        }
    }

    /// The row under a question: copy, edit and more, right-aligned under the bubble,
    /// with the same buttons as the row under a reply but no details.
    private var userActions: some View {
        HStack(spacing: 0) {
            branchSwitcher.padding(.trailing, 4)
            Button { copy(message.content) } label: { Image(systemName: "square.on.square") }
                .tip("Copy").accessibilityLabel("Copy")
            Button { startEdit() } label: { Image(systemName: "pencil") }
                .tip("Edit").accessibilityLabel("Edit")
                .disabled(chat.isStreaming)
            PanelMenu {
                Button("Fork from Here", systemImage: "arrow.triangle.branch") {
                    if let id = chat.chatId { Task { await app.fork(id, at: message.id) } }
                }
                .disabled(chat.isStreaming || chat.chatId == nil)
                Button("Delete Message", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .disabled(chat.isStreaming || chat.chatId == nil)
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).menuIndicator(.hidden)
            .tip("More").accessibilityLabel("More")
        }
        .buttonStyle(IconButtonStyle())
        .font(look.iconFont)
        // The last glyph lines up with the bubble's edge.
        .padding(.trailing, look.userBubbles ? 0 : -8)
        // The row hangs below the message's frame, so it keeps itself shown while the pointer is on it.
        .onHover { actionsHovering = $0 }
        .opacity(showsUserActions ? 1 : 0)
        .allowsHitTesting(showsUserActions)
        .animation(.easeOut(duration: 0.12), value: showsUserActions)
    }

    /// The question as selectable text, in the plain (not reply) font.
    private var userText: NSAttributedString {
        let builder = RichTextBuilder(look: look, citationScheme: MarkdownText.citationScheme)
        let text = builder.inline(message.content, plain: true)
        let font = builder.font(look.bodySize, weight: Look.textWeight, design: .default)
        let style = builder.paragraphStyle(lineHeight: look.lineHeight, spacingBefore: 0)
        let range = NSRange(location: 0, length: text.length)
        text.addAttribute(.paragraphStyle, value: style, range: range)
        text.addAttribute(.baselineOffset, value: max(0, (look.lineHeight - font.ascender + font.descender) / 4), range: range)
        return text
    }

    // MARK: Reply

    /// Tool calls the server saved as waiting for the person's approval.
    private var pendingCalls: [(callId: String, name: String, arguments: String?)] {
        message.output.compactMap { item in
            guard item["type"]?.string == "function_call", item["status"]?.string == "pending",
                  item["approved"]?.bool != true,
                  let id = item["call_id"]?.string ?? item["id"]?.string else { return nil }
            if item["name"]?.string == "ask_user" { return nil }
            return (id, item["name"]?.string ?? "tool", item["arguments"].flatMap(PendingQuestion.pretty))
        }
    }

    /// While the reply has no answer text yet: what it's doing now, shown inline in the reasoning chain.
    private var liveStatus: String? {
        guard !message.done, message.text.isEmpty, pendingCalls.isEmpty else { return nil }
        return message.liveStatusLine ?? ""
    }

    /// The reply's items, with thinking written inline in the text lifted out.
    private var output: [JSONValue] { message.displayOutput }

    private var reply: some View {
        replyBody
            .environment(\.replyLive, !message.done)
            .environment(\.citationLabels, Dictionary(citations.map { ($0.number, $0.label) }) { first, _ in first })
            .environment(\.selectionActions, selectionActions)
    }

    /// Highlight marks a passage of this reply on this device; Reply quotes it in the composer.
    private var selectionActions: SelectionActions {
        let store = HighlightStore.shared
        let id = message.id
        return SelectionActions(
            highlights: store.highlights(for: id),
            reply: { [composer] text in composer.quote = text },
            highlight: { store.add($0, to: id) },
            removeHighlights: { store.remove($0, from: id) })
    }

    private var replyBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            let items = output
            let segments = OutputSegment.split(items)
            if message.output.isEmpty && !ReplyContent.hasInlineSteps(message.content) {
                if !message.content.isEmpty {
                    SmoothMarkdown(message.content)
                }
            } else {
                ForEach(segments) { segment in
                    switch segment.kind {
                    case .steps(let items):
                        // The reply's one chain; the live status rides on it while the reply has no text.
                        ReasoningChainView(items: items, live: liveStatus)
                            // Leave a wider gap between the thoughts line and the answer under it.
                            .padding(.bottom, segment.id == segments.last?.id ? 0 : 6)
                    case .item(_, let item) where SubAgent.isCall(item):
                        SubAgentCallView(item: item, result: SubAgent.output(for: item, in: items), replyModel: message.model)
                    case .item(_, let item):
                        OutputItemView(item: item)
                    }
                }
            }
            // Rich UI from tools (HTMLResponse results), then from actions and `embeds` events, as Open WebUI places them.
            ForEach(Array(message.toolEmbeds.enumerated()), id: \.offset) { _, embed in
                EmbedView(embed: embed.embed, args: embed.arguments, onMessage: embedMessage)
            }
            ForEach(Array(message.embeds.enumerated()), id: \.offset) { _, embed in
                EmbedView(embed: embed, onMessage: embedMessage)
            }
            if !message.replyFiles.isEmpty {
                ReplyFilesView(files: message.replyFiles)
            }
            ForEach(pendingCalls, id: \.callId) { call in
                ApprovalCard(title: "Allow \(PendingQuestion.toolTitle(call.name))?", message: "",
                             arguments: call.arguments,
                             allowForChat: { chat.allowForChat(call.name) }) { approve in
                    Task { await chat.resolveToolCall(messageId: message.id, callId: call.callId, approve: approve) }
                }
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["LINDA_SUBAGENT"] != nil, message.id == chat.currentId {
                SubAgentCallView(item: .object(["type": .string("function_call"), "name": .string("delegate_task"), "status": .string("completed"),
                                                "arguments": .string(#"{"title":"Compare vLLM latency settings","task":"Benchmark xhigh vs high reasoning latency on the 35B model and summarize the tradeoffs."}"#)]),
                                 result: "Subagent chat: local:abc\n\nxhigh adds about 40% latency for a small quality gain on hard prompts.",
                                 replyModel: message.model)
                SubAgentReportView(content: "[ASYNC SUBAGENT COMPLETE - 2026-12-11]\nTitle: Scan release notes\nOriginal task: Scan\nSubagent chat: x\nStatus: completed\nDuration: 41s\n--- RESULT ---\nNothing urgent.")
            }
            if ProcessInfo.processInfo.environment["LINDA_LIVE_CHAIN"] != nil, message.id == chat.currentId {
                ReasoningChainView(items: [], live: "")
                ReasoningChainView(items: [.object(["type": .string("reasoning"), "status": .string("completed"),
                                                    "content": .array([.object(["text": .string("Let me look up the pages.")])])]),
                                           .object(["type": .string("function_call"), "name": .string("search_web"), "status": .string("completed"),
                                                    "arguments": .string(#"{"query":"crusoe cloud"}"#)])],
                                   live: "Reading 10 page(s)…")
            }
            // Screenshot hook: a tool's Rich UI embed, an action button and follow-ups on the latest reply.
            if ProcessInfo.processInfo.environment["LINDA_PLUGINS"] != nil, message.id == chat.currentId {
                EmbedView(embed: "<html><body style='font:14px -apple-system;margin:0;padding:16px;background:#f4efe6'><b>Rich UI embed</b><p id=a></p><button onclick=\"parent.postMessage({type:'input:prompt',text:'Hello from the embed'},'*')\">Fill composer</button><script>document.getElementById('a').textContent='args: '+window.args</script></body></html>",
                          args: #"{"city":"Berlin"}"#, onMessage: embedMessage)
                HStack(spacing: 0) {
                    ActionButton(action: ModelAction(id: "demo", name: "Summarize", description: "Sample action", icon: nil), running: false) {}
                    ActionButton(action: ModelAction(id: "demo2", name: "Running", description: "", icon: nil), running: true) {}
                }.buttonStyle(IconButtonStyle())
                FollowUpsView(followUps: ["What else should I know?", "Give me an example"]) { _ in }
                    .task { app.notify(PluginNotice(kind: "success", text: "Sample plugin notification")) }
            }
            if ProcessInfo.processInfo.environment["LINDA_APPROVAL"] != nil, message.id == chat.currentId {
                ApprovalCard(title: "Allow Web Search?", message: "",
                             arguments: "{\n  \"query\": \"qwen4 xhigh latency\"\n}", allowForChat: {}) { _ in }
            }
            #endif
            if let request = chat.secretRequest, request.messageId == message.id {
                ApprovalCard(title: "Use \(request.references.count == 1 ? "a secret" : "\(request.references.count) secrets") from 1Password?",
                             message: "The values are sent to the model for this chat only. They aren't saved in the chat.",
                             arguments: request.references.map { $0.replacingOccurrences(of: "op://", with: "") }.joined(separator: "\n"),
                             allowForChat: { Task { await chat.answerSecretRequest(allow: true, forChat: true) } }) { allow in
                    Task { await chat.answerSecretRequest(allow: allow) }
                }
            }
            if let question = chat.pendingQuestion, question.messageId == message.id || (question.messageId == nil && chat.streamingMessageId == message.id) {
                QuestionCard(question: question, answer: { chat.answer($0) }, allowForChat: { chat.allowForChat($0) })
            }
            // Before any step arrives, the live status is a chain line of its own.
            if let liveStatus, !segments.contains(where: \.isSteps) {
                ReasoningChainView(items: [], live: liveStatus)
            }
            if let error = message.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(look.labelFont).foregroundStyle(.red)
            }
            // Sources the reply doesn't cite inline still get a row of chips.
            if !citations.isEmpty, !citesInline {
                FlowLayout(spacing: 6) {
                    ForEach(citations) { citation in
                        Button {
                            app.openSource = SourceSelection(citation: citation, passages: citation.passages)
                        } label: {
                            HStack(spacing: 5) {
                                Text("\(citation.number)").foregroundStyle(Palette.secondaryText)
                                Image(systemName: citation.url != nil ? "globe" : "doc.text")
                                    .foregroundStyle(Palette.secondaryText)
                                Text(citation.title).lineLimit(1).foregroundStyle(Palette.text)
                            }
                            .font(look.captionFont)
                            .padding(.horizontal, 9).padding(.vertical, 4)
                            .frame(maxWidth: 260)
                        }
                        .buttonStyle(PillButtonStyle(compact: true))
                        .tip(citation.title)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 2)
            }
            if message.done { actions.padding(.top, 2) }
            if message.done, isLatest, !message.followUps.isEmpty, !chat.isStreaming {
                FollowUpsView(followUps: message.followUps) { sendPrompt($0) }
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == MarkdownText.citationScheme else { return .systemAction }
            let ids = String(url.absoluteString.dropFirst(MarkdownText.citationScheme.count + 1)).removingPercentEncoding ?? ""
            if let selection = SourceSelection.resolve(ids, in: citations) { app.openSource = selection }
            return .handled
        })
        #if os(macOS)
        // On iPhone a long press selects text; the same actions sit in the row under the reply.
        .contextMenu {
            Button("Copy", systemImage: "square.on.square") { copy(message.text) }
            Button("Read Aloud", systemImage: "speaker.wave.2") { readAloud() }
            Button("Open in Reader", systemImage: "doc.plaintext") { reading = true }
            Button("Regenerate", systemImage: "arrow.clockwise") { regenerate() }
        }
        #endif
    }

    /// The row under a reply: copy, read aloud, Reader, retry and more, then the reply's details
    /// (when, which model, tokens, the server's status) inline in gray.
    private var actions: some View {
        HStack(spacing: 0) {
            Button { copy(message.text) } label: { Image(systemName: "square.on.square") }
                .tip("Copy").accessibilityLabel("Copy")
            Button { readAloud() } label: {
                Image(systemName: speech.speakingId == message.id ? "stop.circle" : "speaker.wave.2")
            }
            .tip(speech.speakingId == message.id ? "Stop reading" : "Read aloud")
            .accessibilityLabel(speech.speakingId == message.id ? "Stop reading" : "Read aloud")
            Button { reading = true } label: { Image(systemName: "doc.plaintext") }
                .tip("Reader").accessibilityLabel("Open in Reader")
            Button { regenerate() } label: { Image(systemName: "arrow.clockwise") }
                .tip("Retry").accessibilityLabel("Retry")
                .disabled(chat.isStreaming)
            // The model's Action functions, as buttons beside Retry.
            ForEach(modelActions) { action in
                ActionButton(action: action, running: chat.runningActions.contains(action.id + "|" + message.id)) {
                    Task { await chat.runAction(action, on: message) }
                }
                .disabled(chat.isStreaming || chat.chatId == nil)
            }
            PanelMenu {
                Button("Fork from Here", systemImage: "arrow.triangle.branch") {
                    if let id = chat.chatId { Task { await app.fork(id, at: message.id) } }
                }
                .disabled(chat.isStreaming || chat.chatId == nil)
                Button("Delete Message", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                    .disabled(chat.isStreaming || chat.chatId == nil)
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.button).menuIndicator(.hidden)
            .tip("More").accessibilityLabel("More")
            branchSwitcher.padding(.leading, 4)
            replyDetails.padding(.leading, 8)
        }
        .buttonStyle(IconButtonStyle())
        .font(look.iconFont)
        // The first glyph lines up with the reply's text.
        .padding(.leading, -8)
        .opacity(showsActions ? 1 : 0)
        .allowsHitTesting(showsActions)
        .animation(.easeOut(duration: 0.12), value: showsActions)
    }

    /// Tokens the model wrote for this reply, and what it read, when the server reported them.
    private var tokenCounts: (input: Int?, output: Int)? {
        guard let usage = message.usage, !usage.isNull,
              let output = usage["completion_tokens"]?.int ?? usage["output_tokens"]?.int ?? usage["eval_count"]?.int,
              output > 0 else { return nil }
        return (usage["prompt_tokens"]?.int ?? usage["input_tokens"]?.int ?? usage["prompt_eval_count"]?.int, output)
    }

    /// "42 minutes ago · Qwen 3 · 512 tokens · status", one gray line.
    private var replyDetails: some View {
        HStack(spacing: 0) {
            let parts = detailParts
            if let date = sentDate {
                TimelineView(.everyMinute) { context in
                    Text(Self.relative(date, now: context.date))
                }
                .help(date.formatted(date: .abbreviated, time: .shortened))
            }
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if sentDate != nil || index > 0 { Text(" · ") }
                Text(part.text).lineLimit(1).truncationMode(.tail).help(part.help)
            }
        }
        .font(look.labelFont)
        .foregroundStyle(Palette.secondaryText)
        .lineLimit(1)
    }

    private var detailParts: [(text: String, help: String)] {
        var parts: [(String, String)] = []
        if let model = message.model { parts.append((app.modelName(model), model)) }
        if let tokens = tokenCounts {
            let output = tokens.output.formatted()
            parts.append(("\(output) tokens", tokens.input.map { "\($0.formatted()) in, \(output) out" } ?? "\(output) tokens out"))
        }
        if let status = message.statusLine { parts.append((status, status)) }
        return parts
    }

    /// "Just now", "42 minutes ago", "Yesterday"…
    static func relative(_ date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 60 { return "Just now" }
        return Date.RelativeFormatStyle(presentation: .named, unitsStyle: .wide, capitalizationContext: .beginningOfSentence).format(date)
    }

    @ViewBuilder private var branchSwitcher: some View {
        let position = chat.branchPosition(of: message)
        if position.count > 1 {
            HStack(spacing: 2) {
                Button { chat.switchBranch(of: message, by: -1) } label: { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Previous version").tip("Previous version")
                Text("\(position.index) / \(position.count)").font(look.captionFont).monospacedDigit()
                Button { chat.switchBranch(of: message, by: 1) } label: { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Next version").tip("Next version")
            }
            .disabled(chat.isStreaming)
        }
    }

    // MARK: Actions

    private func startEdit() {
        #if os(macOS)
        editText = message.content
        isEditing = true
        #else
        composer.editing = message
        composer.text = message.content
        #endif
    }

    private func saveEdit() {
        let text = editText
        isEditing = false
        Task { await chat.edit(message, newText: text, model: composer.model, codeInterpreter: composer.codeInterpreter) }
    }

    /// The question turned into an editable field in place, as in Open WebUI.
    private var editor: some View {
        VStack(alignment: .trailing, spacing: 10) {
            TextField("Message", text: $editText, axis: .vertical)
                .textFieldStyle(.plain)
                .font(look.plainFont)
                .lineLimit(1...20)
                .onSubmit(saveEdit)
                .onKeyPress(.escape) { isEditing = false; return .handled }
            HStack(spacing: 8) {
                Button("Cancel") { isEditing = false }
                    .buttonStyle(.bordered)
                Button("Send") { saveEdit() }
                    .buttonStyle(.borderedProminent)
                    .disabled(editText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || chat.isStreaming)
            }
            .controlSize(.regular)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(look.tint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var modelActions: [ModelAction] {
        app.models.first { $0.id == message.model }?.actions ?? []
    }

    /// What an embed asks of the chat: fill the composer, or send (after the person says yes).
    private func embedMessage(_ request: EmbedView.EmbedMessage) {
        switch request {
        case .prompt(let text): composer.text = text
        case .submitPrompt(let text): embedPrompt = text
        case .submit:
            let text = composer.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { embedPrompt = text }
        }
    }

    private func sendPrompt(_ text: String) {
        if composer.text.trimmingCharacters(in: .whitespacesAndNewlines) == text.trimmingCharacters(in: .whitespacesAndNewlines) {
            composer.text = ""
        }
        Task { await chat.send(text, attachments: [], model: composer.model, codeInterpreter: composer.codeInterpreter) }
    }

    private func regenerate() {
        Task { await chat.regenerate(message, model: composer.model, codeInterpreter: composer.codeInterpreter) }
    }

    private func readAloud() {
        if speech.speakingId == message.id { speech.stop(); return }
        guard let api = app.api else { return }
        Task {
            do { try await speech.speak(message.text, id: message.id, api: api, voice: app.voice) }
            catch { app.lastError = error.localizedDescription }
        }
    }

    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// Renders an answer item; thinking, tools and code go in the reasoning chain.
struct OutputItemView: View {
    let item: JSONValue

    var body: some View {
        if item["type"]?.string == "message" {
            let text = (item["content"]?.array ?? []).compactMap { $0["text"]?.string }.joined()
            if !text.isEmpty { SmoothMarkdown(text) }
        }
    }
}

private struct HangingBelow<Accessory: View>: ViewModifier {
    let alignment: HorizontalAlignment
    let accessory: Accessory

    func body(content: Content) -> some View {
        #if os(macOS)
        // Desktop: the action row sits in the gap under the message, so it never adds to message spacing.
        content.overlay(alignment: Alignment(horizontal: alignment, vertical: .bottom)) {
            accessory
                .padding(.top, 4)
                .alignmentGuide(.bottom) { $0[.top] }
        }
        #else
        VStack(alignment: alignment, spacing: 6) {
            content
            accessory
        }
        #endif
    }
}

extension View {
    func hangingBelow<A: View>(alignment: HorizontalAlignment, @ViewBuilder _ accessory: () -> A) -> some View {
        modifier(HangingBelow(alignment: alignment, accessory: accessory()))
    }
}

/// Reply output split into answer items and the reply's one group of intermediate steps (thinking,
/// tools, code). However the model interleaves them, every step goes into that single group, placed
/// where the first step came, so a reply never shows more than one "Thought process" line.
struct OutputSegment: Identifiable {
    enum Kind { case steps([JSONValue]), item(Int, JSONValue) }
    let id: Int
    let kind: Kind

    var isSteps: Bool {
        if case .steps = kind { return true }
        return false
    }

    static let stepTypes: Set<String> = ["reasoning", "function_call", "function_call_output", "tool", "open_webui:code_interpreter"]

    static func split(_ output: [JSONValue]) -> [OutputSegment] {
        var segments: [OutputSegment] = []
        var steps: [JSONValue] = []
        var stepsAt: Int?
        let subAgentCalls = Set(output.filter(SubAgent.isCall).compactMap { $0["call_id"]?.string })
        for (index, item) in output.enumerated() {
            // Their outputs are shown inside the sub-agent row.
            if item["type"]?.string == "function_call_output", let id = item["call_id"]?.string, subAgentCalls.contains(id) { continue }
            // Sub-agent calls get their own row, so they stay visible when steps are collapsed.
            if stepTypes.contains(item["type"]?.string ?? "") && !SubAgent.isCall(item) {
                if stepsAt == nil {
                    stepsAt = segments.count
                    segments.append(OutputSegment(id: index, kind: .steps([])))
                }
                steps.append(item)
            } else {
                segments.append(OutputSegment(id: index, kind: .item(index, item)))
            }
        }
        if let stepsAt {
            segments[stepsAt] = OutputSegment(id: segments[stepsAt].id, kind: .steps(steps))
        }
        return segments
    }
}

/// Approval card: what the tool wants to do, with Deny and Allow.
struct ApprovalCard: View {
    @Environment(Look.self) private var look
    let title: String
    let message: String
    let arguments: String?
    var allowForChat: (() -> Void)? = nil
    let decide: (Bool) -> Void
    @State private var showArguments = true
    @State private var sent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised").foregroundStyle(.tint)
                Text(title).font(look.uiFont.weight(.semibold))
            }
            if !message.isEmpty {
                Text(message).font(look.labelFont).foregroundStyle(Palette.secondaryText).textSelection(.enabled)
            }
            if let arguments {
                ScrollView {
                    Text(arguments).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
                .background(look.tint, in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Spacer()
                Button("Deny") { sent = true; decide(false) }
                    .keyboardShortcut(.cancelAction)
                if let allowForChat {
                    Button("Allow for this chat") { sent = true; allowForChat() }
                }
                Button(allowForChat == nil ? "Allow" : "Allow once") { sent = true; decide(true) }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .controlSize(.regular)
            .disabled(sent)
        }
        .padding(14)
        .frame(maxWidth: 560, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 2)
    }
}

/// A question a running tool asks: approve it, or type an answer.
struct QuestionCard: View {
    @Environment(Look.self) private var look
    let question: PendingQuestion
    let answer: (JSONValue) -> Void
    var allowForChat: (String) -> Void = { _ in }
    @State private var text = ""

    var body: some View {
        switch question.kind {
        case .confirm:
            ApprovalCard(title: question.title, message: question.message, arguments: question.arguments,
                         allowForChat: question.toolName.map { name in { allowForChat(name) } }) { answer(.bool($0)) }
        case .input(let input):
            VStack(alignment: .leading, spacing: 10) {
                Text(question.title).font(look.uiFont.weight(.semibold))
                if !question.message.isEmpty {
                    Text(LocalizedStringKey(question.message)).font(look.labelFont).foregroundStyle(Palette.secondaryText)
                        .textSelection(.enabled)
                }
                Group {
                    if !input.options.isEmpty {
                        Picker(input.placeholder.isEmpty ? "Choose" : input.placeholder, selection: $text) {
                            if !input.options.contains(where: { $0.value == text }) {
                                Text(input.placeholder.isEmpty ? "Select an option" : input.placeholder).tag(text)
                            }
                            ForEach(input.options, id: \.value) { Text($0.label).tag($0.value) }
                        }
                        .labelsHidden()
                    } else if input.secure {
                        SecureField(input.placeholder, text: $text).textFieldStyle(.roundedBorder)
                    } else {
                        TextField(input.placeholder, text: $text).textFieldStyle(.roundedBorder)
                    }
                }
                .onAppear { text = input.value }
                .onSubmit { answer(.string(text)) }
                HStack {
                    Spacer()
                    Button("Cancel") { answer(.bool(false)) }.keyboardShortcut(.cancelAction)
                    Button("Submit") { answer(.string(text)) }.buttonStyle(.borderedProminent)
                }
            }
            .padding(14)
            .frame(maxWidth: 560, alignment: .leading)
            .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Palette.hairline))
        }
    }
}
