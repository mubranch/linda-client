import SwiftUI

/// The side panel for sub-agents: the chat's sub-agents as a list,
/// or one sub-agent's whole thread with a chat bar to send it more.
struct SubAgentPanel: View {
    @Environment(AppModel.self) private var app
    let state: SubAgentPanelState

    // Made when the panel was opened; making them here would change state during the view update.
    private var parent: ChatController? { state.parentChatId.map { app.loadedController(for: $0) ?? app.controller(for: $0) } }
    private var threads: [SubAgentThread] { parent.map(SubAgentThread.threads) ?? [] }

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
        .modifier(PanelToolbar(icon: state.isSplit ? "square.split.2x1" : "text.append",
                               title: state.isSplit ? "Split View" : "Sub-agents", close: { app.openSubAgents = nil }) {
            if let threadId = state.threadId {
                ToolbarItem {
                    Button { app.selection = .chat(threadId) } label: { Label("Open as Chat", systemImage: "scope") }
                        .help("Open as a chat")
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
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(targeted ? Color.accentColor : Palette.hairline, style: StrokeStyle(lineWidth: targeted ? 2 : 1, dash: [6, 5]))
                .background(targeted ? Color.accentColor.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(16)
        }
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { items, _ in app.dropIntoSplit(items) } isTargeted: { targeted = $0 }
        .uiTestID("split.dropPane")
    }
}
