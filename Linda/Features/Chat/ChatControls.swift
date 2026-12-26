import SwiftUI

/// How full the chat's context is: the latest reply's usage against the model's window; a token-usage filter's
/// status line fills in what the server leaves out. When neither reports, it estimates: what Open WebUI added to
/// the latest prompt (tools, system, search results) plus the conversation's text and tool results at ~4
/// characters a token. Nothing until the chat has a reply, so a new chat shows no empty ring.
struct ChatContextRing: View {
    @Environment(AppModel.self) private var app
    let chat: ChatController
    let state: ComposerState
    /// The numbers written out (the chat's settings) instead of the small ring.
    var asCard = false

    var body: some View {
        let path = chat.path
        let reported = Self.reported(path)
        let window = app.contextWindows[state.model] ?? app.models.first(where: { $0.id == state.model })?.contextWindow ?? reported?.window
        if let compacted = chat.compacted, reported?.used == compacted.staleUsed {
            // Compacted since the last number the server gave: that number is the old, larger context.
            ContextRing(used: Self.afterCompaction(path, checkpoint: compacted.checkpoint) + state.text.count / 4,
                        window: window, estimated: true, asCard: asCard)
        } else if let used = reported?.used {
            ContextRing(used: used, window: window, asCard: asCard)
        } else if path.contains(where: { !$0.isUser }) {
            let added = path.last { $0.contextBreakdown != nil }?.addedContextTokens ?? 0
            ContextRing(used: max(1, added + path.reduce(0) { $0 + $1.promptCharacters } / 4) + state.text.count / 4,
                        window: window, estimated: true, asCard: asCard)
        } else if asCard {
            ContextRing(used: nil, window: window, asCard: true)
        }
    }
}

extension ChatContextRing {
    /// The latest context number the server gave for the chat: a reply's usage, or a token-usage filter's line.
    static func reported(_ path: [ChatMessage]) -> (used: Int, window: Int?)? {
        guard let reply = path.last(where: { !$0.isUser && ($0.contextTokens != nil || $0.contextFromStatus != nil) }) else { return nil }
        let status = reply.contextFromStatus
        return (status?.used ?? reply.contextTokens).map { ($0, status?.window) }
    }

    /// An estimate of the context after a compaction, at ~4 characters a token: the summary that replaced the
    /// earlier messages, the messages from the checkpoint on, and what Open WebUI adds to each prompt.
    static func afterCompaction(_ path: [ChatMessage], checkpoint: String) -> Int {
        let start = path.firstIndex { $0.id == checkpoint } ?? path.count
        let summary = start < path.count ? (path[start].contextSummary?.count ?? 0) : 0
        let kept = path[start...].reduce(0) { $0 + $1.promptCharacters }
        let added = path.last { $0.contextBreakdown != nil }?.addedContextTokens ?? 0
        return max(1, added + (summary + kept) / 4)
    }
}

#if os(macOS)
/// A chat's own part of the title bar: its to-dos while a reply works through a list, and the gear that opens its
/// settings (model, machine, features, context). Two chats side by side each have their own.
struct ChatControls: ToolbarContent {
    let app: AppModel
    let chat: ChatController
    var placement: ToolbarItemPlacement = .primaryAction
    /// This chat is the one in the pane (split view).
    var inPane = false

    var body: some ToolbarContent {
        // The agent's to-dos, only while a reply is working through a list: visible or absent, never disabled.
        if chat.isStreaming, chat.pendingQuestion == nil, TodoItem.hasActive(chat.todos) {
            ToolbarItem(placement: placement) { TodoListView(todos: chat.todos, inToolbar: true) }
        }
        ToolbarItem(placement: placement) { ChatSettingsButton(chat: chat, inPane: inPane) }
    }
}
#endif
