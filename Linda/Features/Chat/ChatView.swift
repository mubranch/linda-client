import SwiftUI

struct ChatView: View {
    @Environment(Look.self) private var look
    @Environment(AppModel.self) private var app
    let chat: ChatController

    @State private var composer = ComposerState()
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var showingVoice = false
    @State private var emptyHeight: CGFloat = 600
    @State private var speech = SpeechPlayer()

    var body: some View {
        Group {
            if chat.isEmpty && !chat.isLoading {
                emptyState
            } else {
                conversation
            }
        }
        .navigationTitle(chat.chatId == nil ? "" : chat.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbarTitleMenu {
            if let id = chat.chatId {
                chatActions(id)
            }
        }
        #if os(iOS)
        .toolbar {
            if chat.chatId != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Chat", systemImage: "square.and.pencil") {
                        app.newChat()
                    }
                }
            }
        }
        #endif
        .onChange(of: app.pendingComposerText, initial: true) { _, text in
            guard let text, chat.chatId == nil else { return }
            composer.text = text
            app.pendingComposerText = nil
        }
        .task {
            if composer.model.isEmpty {
                composer.model = chat.path.last(where: { !$0.isUser })?.model ?? app.selectedModelId
                composer.codeInterpreter = app.codeInterpreterDefault
            }
            await chat.load()
            if let last = chat.path.last(where: { !$0.isUser })?.model { composer.model = last }
        }
        .onChange(of: app.selectedModelId) { _, new in if chat.isEmpty { composer.model = new } }
        .onChange(of: chat.streamingMessageId) { old, new in
            // Read finished replies aloud when that's switched on.
            guard app.autoReadReplies, let old, new == nil, !showingVoice,
                  let reply = chat.messages[old], let api = app.api else { return }
            Task { try? await speech.speak(reply.text, id: reply.id, api: api, voice: app.voice) }
        }
        .sheet(isPresented: $showingVoice) {
            VoiceModeView(chat: chat, model: composer.model, codeInterpreter: composer.codeInterpreter)
        }
        .alert("Rename Chat", isPresented: $renaming) {
            TextField("Title", text: $newTitle)
            Button("Rename") { if let id = chat.chatId { Task { await app.rename(id, to: newTitle) } } }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Empty state

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 22) {
                HStack(spacing: 12) {
                    if look.showGreetingIcon {
                        Image("Logo").resizable().scaledToFit().frame(width: 44, height: 44).foregroundStyle(.primary)
                            .accessibilityHidden(true)
                    }
                    Text(app.greeting).font(look.greetingFont).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                LargeChatBar(state: composer, chat: chat, onVoice: { showingVoice = true })
                    .frame(maxWidth: Look.newChatComposerWidth)
                if !app.chats.isEmpty {
                    recents.frame(maxWidth: Look.newChatComposerWidth)
                }
            }
            // Room on each side as in the reference: the composer never runs to the window's edges.
            .padding(.horizontal, 72)
            .padding(.vertical, 40)
            // Greeting and composer sit in the middle of the window.
            .frame(maxWidth: .infinity, minHeight: emptyHeight, alignment: .center)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { emptyHeight = $0 }
        .scrollDismissesKeyboard(.interactively)
    }


    private var recents: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Recents").font(look.captionFont).foregroundStyle(Palette.secondaryText).padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(app.chats.prefix(4)) { summary in
                Button { app.selection = .chat(summary.id) } label: {
                    HStack {
                        Image(systemName: "bubble.left").foregroundStyle(Palette.secondaryText)
                        Text(summary.title).foregroundStyle(Palette.text).lineLimit(1)
                        Spacer()
                        Text(Date(timeIntervalSince1970: TimeInterval(summary.updatedAt)),
                             format: .relative(presentation: .named, unitsStyle: .abbreviated))
                            .foregroundStyle(Palette.secondaryText)
                    }
                    .font(look.labelFont)
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(RowHoverButtonStyle())
            }
        }
    }

    // MARK: Conversation

    var conversation: some View {
        ChatScrollView(messageCount: chat.path.count) {
            ForEach(chat.path) { message in
                MessageRow(message: message, chat: chat, composer: composer, speech: speech)
                    .id(message.id)
            }
        } bar: {
            VStack(spacing: 6) {
                if let error = chat.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                InlineChatBar(state: composer, chat: chat, onVoice: { showingVoice = true })
            }
            .frame(maxWidth: look.composerWidth)
            .padding([.horizontal, .bottom])
            .frame(maxWidth: .infinity)
            .background(Palette.canvas)
            // The transcript fades out above the bar instead of running into it.
            .background(alignment: .top) {
                LinearGradient(colors: [Palette.canvas.opacity(0), Palette.canvas], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                    .offset(y: -24)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if chat.isLoading {
                ProgressView()
            }
        }
    }

    // MARK: Toolbar

    /// The chat's actions, in the menu on its title: pin, rename, fork, archive and delete.
    @ViewBuilder func chatActions(_ id: String) -> some View {
        Button(
            app.isPinned(id) ? "Unpin" : "Pin",
            systemImage: app.isPinned(id) ? "pin.slash" : "pin"
        ) {
            Task { await app.togglePin(id) }
        }
        .keyboardShortcut("p", modifiers: [])
        Button("Rename…", systemImage: "pencil") {
            newTitle = chat.title
            renaming = true
        }
        .keyboardShortcut("r", modifiers: [])
        Button("Fork", systemImage: "arrow.triangle.branch") {
            Task { await app.fork(id) }
        }
        .keyboardShortcut("f", modifiers: [])
        Divider()
        Button("Archive", systemImage: "archivebox") {
            Task { await app.archive(id) }
        }
        .keyboardShortcut("a", modifiers: [])
        Button("Delete", systemImage: "trash", role: .destructive) {
            Task { await app.delete(id) }
        }
        .keyboardShortcut(.delete, modifiers: [])
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var leading = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX + (leading ? 0 : (bounds.width - row.width) / 2)
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !rows[rows.count - 1].indices.isEmpty, rows[rows.count - 1].width + spacing + size.width > width {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width += (row.indices.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows
    }
}

/// A plain row with a soft fill on hover.
struct RowHoverButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { RowHoverBody(configuration: configuration) }
    private struct RowHoverBody: View {
        let configuration: Configuration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(configuration.isPressed ? Palette.pressed : hovering ? Palette.hover : .clear,
                            in: RoundedRectangle(cornerRadius: 8))
                .onHover { hovering = $0 }
        }
    }
}

/// Outlined pill with a soft fill on hover.
struct PillButtonStyle: ButtonStyle {
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, compact: compact)
    }

    private struct PillBody: View {
        let configuration: Configuration
        let compact: Bool
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.callout)
                .foregroundStyle(.primary)
                .padding(.horizontal, compact ? 0 : 14).padding(.vertical, compact ? 0 : 7)
                .background(configuration.isPressed ? Palette.pressed : hovering ? Palette.hover : .clear, in: Capsule())
                .overlay(Capsule().strokeBorder(Palette.composerBorder))
                .contentShape(Capsule())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}


