import SwiftUI

/// The side panel for sub-agents: the chat's sub-agents as a list,
/// or one sub-agent's whole thread with a chat bar to send it more.
struct SubAgentPanel: View {
    @Environment(AppModel.self) private var app
    let state: SubAgentPanelState

    private var parent: ChatController? { state.parentChatId.map { app.controller(for: $0) } }
    private var threads: [SubAgentThread] { parent.map(SubAgentThread.threads) ?? [] }

    var body: some View {
        Group {
            if let threadId = state.threadId {
                SubAgentThreadView(thread: threads.first { $0.id == threadId }
                                   ?? SubAgentThread(id: threadId, title: "", status: .done),
                                   chat: app.controller(for: threadId),
                                   back: { app.openSubAgents?.threadId = nil })
                    .id(threadId)
            } else {
                SubAgentThreadList(threads: threads) { app.openSubAgents?.threadId = $0.id }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.canvas)
        .modifier(PanelToolbar(icon: "person.2", title: "Sub-agents", close: { app.openSubAgents = nil }) {
            if let threadId = state.threadId {
                ToolbarItem {
                    Button { app.selection = .chat(threadId) } label: { Label("Open as Chat", systemImage: "arrow.up.right.square") }
                        .help("Open as a chat")
                }
            }
        })
    }
}
