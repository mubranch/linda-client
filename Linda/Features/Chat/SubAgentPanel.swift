import SwiftUI

/// The side panel for sub-agents: the chat's sub-agents as a list,
/// or one sub-agent's whole thread with a chat bar to send it more.
struct SubAgentPanel: View {
    @Environment(AppModel.self) private var app
    let state: SubAgentPanelState

    // Made when the panel was opened; making them here would change state during the view update.
    private var parent: ChatController? { state.parentChatId.map { app.loadedController(for: $0) ?? app.controller(for: $0) } }
    private var threads: [SubAgentThread] { parent.map(SubAgentThread.threads) ?? [] }

    /// The chat this pane shows, if it shows one.
    private var beside: ChatController? {
        if state.isNew { return app.splitDraft }
        return state.threadId.map { app.loadedController(for: $0) ?? app.controller(for: $0) }
    }

    var body: some View {
        Group {
            if state.isNew, let draft = app.splitDraft {
                SubAgentThreadView(thread: SubAgentThread(id: "", title: "New Chat", status: .done),
                                   chat: draft, back: nil)
                    // Keyed by its controller, as the main column is: when its first message saves it, it stays the
                    // same pane (its composer, with what was typed meanwhile) rather than being rebuilt.
                    .id(draft.id)
            } else if state.isSplit, state.threadId == nil {
                SplitDropPane()
            } else if let threadId = state.threadId {
                SubAgentThreadView(thread: threads.first { $0.id == threadId }
                                   ?? SubAgentThread(id: threadId, title: "", status: .done),
                                   chat: app.loadedController(for: threadId) ?? app.controller(for: threadId),
                                   back: state.isSplit ? nil : { app.openSubAgents?.threadId = nil })
                    .id((app.loadedController(for: threadId) ?? app.controller(for: threadId)).id)
            } else {
                SubAgentThreadList(threads: threads, open: { app.openSubAgents?.threadId = $0.id },
                                   stop: parent.map { parent in { thread in Task { await parent.stopSubAgent(thread.id) } } })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        // A click anywhere in the split's pane makes it the one in use, as typing in its field does.
        .onClickInside { if state.isSplit, !app.splitFocused { app.splitFocused = true } }
        .bareWindowToolbar()
        .modifier(PanelToolbar(icon: state.isSplit ? "square.split.2x1" : "square.stack.3d.up",
                               title: state.isSplit ? "Split View" : "Sub-agents", close: { app.openSubAgents = nil }) {
            #if os(macOS)
            // A sub-agent's thread: back to the list of them, where the strip over the thread had it.
            if state.threadId != nil, !state.isSplit {
                ToolbarItem {
                    Button { app.openSubAgents?.threadId = nil } label: { Label("All Sub-agents", systemImage: "chevron.left") }
                        .help("Go back to all sub-agents")
                        .keyboardShortcut("[", modifiers: .command)
                        .uiTestID("panel.back")
                }
            }
            if let beside { ChatControls(app: app, chat: beside, placement: .automatic, inPane: true) }
            #endif
            if let threadId = state.threadId {
                ToolbarItem {
                    Button { app.selection = .chat(threadId) } label: { Label("Open as Chat", systemImage: "arrow.up.left.and.arrow.down.right") }
                        .help("Open as chat")
                        .uiTestID("panel.openAsChat.toolbar")
                }
            }
        })
    }
}

/// The split view's empty pane: a chat dragged from the sidebar and dropped here opens in it.
struct SplitDropPane: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.split.2x1").font(.system(size: 28, weight: .light))
            Text("Drop a chat here").font(look.uiFont)
            Text("Drag one from the sidebar to open it beside this chat.")
                .font(look.captionFont).multilineTextAlignment(.center)
        }
        .foregroundStyle(Palette.secondaryText)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(targeted ? Palette.primary : Palette.hairline, style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [6, 5]))
                .background(targeted ? Palette.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .padding(16)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in app.dropIntoSplit(items) } isTargeted: { targeted = $0 }
        .uiTestID("split.dropPane")
    }
}
