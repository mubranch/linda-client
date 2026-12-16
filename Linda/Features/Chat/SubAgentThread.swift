import Foundation

/// One sub-agent's own chat, as listed in the side panel: what it was asked, how it went, and its chat id.
struct SubAgentThread: Identifiable, Hashable {
    enum Status: Hashable { case running, done, failed, stopped }

    /// The sub-agent's chat id on the server.
    var id: String
    var title: String
    var status: Status
    var modelId: String?
    var duration: String?

    var isRunning: Bool { status == .running }

    /// "564.4s" as "9m 24s", to show how long a thread ran.
    static func formatted(_ duration: String) -> String? {
        guard !duration.isEmpty else { return nil }
        guard let seconds = Double(duration.trimmingCharacters(in: CharacterSet(charactersIn: "s"))) else { return duration }
        return Duration.seconds(seconds.rounded()).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
    }

    /// The sub-agents a chat started, oldest first: each `delegate_task` call with a chat of its own,
    /// updated by the reports background sub-agents leave when they finish.
    static func threads(in chat: ChatController) -> [SubAgentThread] {
        var threads: [SubAgentThread] = []
        func upsert(_ thread: SubAgentThread) {
            if let index = threads.firstIndex(where: { $0.id == thread.id }) {
                threads[index].status = thread.status
                if threads[index].title.isEmpty { threads[index].title = thread.title }
                if let duration = thread.duration { threads[index].duration = duration }
            } else {
                threads.append(thread)
            }
        }
        for message in chat.path {
            if message.isSubAgentReport {
                for report in SubAgent.reports(in: message.content) where !report.chatId.isEmpty {
                    let status: Status = switch report.status {
                    case "completed": .done
                    case "interrupted": .stopped
                    default: .failed
                    }
                    upsert(SubAgentThread(id: report.chatId, title: report.title, status: status,
                                          duration: formatted(report.duration)))
                }
                continue
            }
            for item in message.output where SubAgent.isCall(item) && SubAgent.source(of: item["name"]?.string ?? "") == .native {
                guard let result = SubAgent.output(for: item, in: message.output), let id = SubAgent.chatId(in: result) else { continue }
                let json = SubAgent.json(.string(result))
                let status: Status = if json?["status"]?.string == "dispatched" { .running }
                    else if result.hasPrefix("Error") || json?["error"] != nil { .failed }
                    else { .done }
                upsert(SubAgentThread(id: id, title: SubAgent.tasks(item).first?.title ?? "", status: status,
                                      modelId: SubAgent.json(item["arguments"])?["model_id"]?.string ?? message.model))
            }
        }
        return threads.map { thread in
            var thread = thread
            if thread.title.isEmpty { thread.title = "Sub-agent" }
            return thread
        }
    }
}

/// What the sub-agent panel shows: the list of a chat's sub-agents, or one of their threads.
struct SubAgentPanelState: Hashable {
    /// The chat whose sub-agents are listed.
    var parentChatId: String?
    /// The thread open in the panel; nil shows the list.
    var threadId: String?
}

extension AppModel {
    /// Opens a sub-agent's thread beside the current chat.
    func openSubAgentThread(_ chatId: String) {
        openSubAgents = SubAgentPanelState(parentChatId: currentChatId, threadId: chatId)
    }

    /// Shows the current chat's sub-agents in the side panel.
    func showSubAgents() {
        openSubAgents = SubAgentPanelState(parentChatId: currentChatId)
    }
}
