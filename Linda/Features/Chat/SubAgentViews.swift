import SwiftUI

/// Sub-agent runs, from Open WebUI's built-in `delegate_task` or the community Sub Agent plugin
/// (`run_sub_agent`, `run_parallel_sub_agents`), shown as their own rows instead of a generic tool line.
enum SubAgent {
    enum Source { case native, plugin }

    struct Task: Hashable {
        var title: String
        var prompt: String
    }

    static func source(of name: String) -> Source? {
        if name == "delegate_task" || name.hasSuffix("_delegate_task") { return .native }
        if name.hasSuffix("run_sub_agent") || name.hasSuffix("run_parallel_sub_agents") { return .plugin }
        return nil
    }

    /// The community Sub Agent plugin, by its tool id (for example `sub_agent` or `sub_agent_7bfeb0b7`).
    static func isPlugin(_ toolId: String) -> Bool { toolId == "sub_agent" || toolId.hasPrefix("sub_agent_") }

    static func isCall(_ item: JSONValue) -> Bool {
        ["function_call", "tool"].contains(item["type"]?.string ?? "") && source(of: item["name"]?.string ?? "") != nil
    }

    static func json(_ value: JSONValue?) -> JSONValue? {
        if let text = value?.string { return try? JSONDecoder().decode(JSONValue.self, from: Data(text.utf8)) }
        return value
    }

    /// The tasks a call hands out: one for `delegate_task` and `run_sub_agent`, several for the parallel form.
    static func tasks(_ item: JSONValue) -> [Task] {
        let args = json(item["arguments"])
        if let list = args?["tasks"]?.array {
            return list.map { Task(title: $0["description"]?.string ?? "Task", prompt: $0["prompt"]?.string ?? "") }
        }
        let prompt = args?["task"]?.string ?? args?["prompt"]?.string ?? ""
        let title = args?["title"]?.string ?? args?["description"]?.string
        return [Task(title: (title?.isEmpty == false ? title! : String(prompt.prefix(60))), prompt: prompt)]
    }

    /// The tool output for a call, matched by call id.
    static func output(for item: JSONValue, in items: [JSONValue]) -> String? {
        guard let id = item["call_id"]?.string ?? item["id"]?.string else { return nil }
        guard let out = items.first(where: { $0["type"]?.string == "function_call_output" && $0["call_id"]?.string == id }) else { return nil }
        if let text = out["output"]?.string { return text }
        let parts = (out["output"]?.array ?? []).compactMap { $0["text"]?.string }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    /// A finished background sub-agent's report, as Open WebUI posts it in the chat.
    struct Report {
        var title, chatId, status, duration, result: String
    }

    /// The reports in an internal "[ASYNC SUBAGENT COMPLETE …]" message (one per finished sub-agent).
    static func reports(in content: String) -> [Report] {
        content.components(separatedBy: "\n")
            .split(whereSeparator: { $0.hasPrefix("[ASYNC SUBAGENT COMPLETE") })
            .map { $0.joined(separator: "\n") }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { block in
                let parts = block.components(separatedBy: "--- RESULT ---")
                let head = parts[0]
                func field(_ pattern: String) -> String {
                    guard let r = head.range(of: pattern, options: .regularExpression) else { return "" }
                    let line = head[r]
                    return line.split(separator: ":", maxSplits: 1).dropFirst().first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
                }
                let title = field(#"(?m)^Title: .*$"#)
                let duration = head.range(of: #"Duration: \S+"#, options: .regularExpression).map { String(head[$0].dropFirst(10)) } ?? ""
                return Report(
                    title: title.isEmpty ? field(#"(?m)^Original task: .*$"#) : title,
                    chatId: field(#"(?m)^Subagent chat: .*$"#),
                    status: String(field(#"(?m)^Status: .*$"#).split(separator: " ").first ?? ""),
                    duration: duration,
                    result: (parts.count > 1 ? parts.dropFirst().joined(separator: "--- RESULT ---") : head)
                        .trimmingCharacters(in: .whitespacesAndNewlines))
            }
    }

    /// How a sub-agent call is doing, as its card says it.
    enum CallState: Equatable { case queued, working, waiting, background, done, failed, stopped }

    /// A call's state from its result, the reply it is in and the server's thread for it. A `delegate_task` call
    /// is marked completed as soon as its arguments are in, before the sub-agent starts, so until its result
    /// comes the call works while the reply does (or its thread runs). With the server's "Running at once"
    /// limit reached, a native call has no thread yet: it is queued.
    static func callState(result: String?, itemStatus: String?, replyLive: Bool, thread: ChatChild?,
                          native: Bool, threadsListed: Bool) -> CallState {
        if let result {
            if result.hasPrefix("Error") || json(.string(result))?["error"] != nil { return .failed }
            guard json(.string(result))?["status"]?.string == "dispatched" else { return .done }
            switch thread?.status {
            case "waiting": return .waiting
            case "done": return .done
            default: return .background
            }
        }
        switch itemStatus {
        case "failed": return .failed
        case "incomplete", "cancelled": return .stopped
        default: break
        }
        if let thread {
            if thread.status == "waiting" { return .waiting }
            if thread.isActive || replyLive { return .working }
            return .done
        }
        guard replyLive else { return .stopped }
        return native && threadsListed ? .queued : .working
    }

    /// The sub-agent chat id in a `delegate_task` result ("Subagent chat: …" or the background JSON).
    static func chatId(in result: String) -> String? {
        if let id = json(.string(result))?["subagent_chat_id"]?.string { return id }
        guard let range = result.range(of: #"Subagent chat: (\S+)"#, options: .regularExpression) else { return nil }
        return String(result[range].dropFirst("Subagent chat: ".count))
    }
}

/// One sub-agent call in a reply: who did it, what it was asked, its report, and its own chat.
struct SubAgentCallView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    /// The reply the call is in is still being written.
    @Environment(\.replyLive) private var replyLive
    let item: JSONValue
    let result: String?
    let replyModel: String?
    @State private var expanded = false

    private var source: SubAgent.Source { SubAgent.source(of: item["name"]?.string ?? "") ?? .native }
    private var tasks: [SubAgent.Task] { SubAgent.tasks(item) }
    private var state: SubAgent.CallState {
        let thread = chatId.flatMap { id in parent?.children.first { $0.id == id } }
        return SubAgent.callState(result: result, itemStatus: item["status"]?.string, replyLive: replyLive, thread: thread,
                                  native: source == .native, threadsListed: parent?.children.contains(where: \.isSubAgent) == true)
    }
    /// Dispatched to run on its own: its report comes later, in a message of its own.
    private var background: Bool { result.flatMap { SubAgent.json(.string($0)) }?["status"]?.string == "dispatched" }
    private var failed: Bool { state == .failed }

    /// The chat the call is in.
    private var parent: ChatController? { app.currentChatId.flatMap { app.loadedController(for: $0) } }

    /// The sub-agent's own chat (native sub-agents only): named in the result, or while it works,
    /// the chat's sub-agent thread with its title, so it opens as soon as it starts.
    private var chatId: String? {
        guard source == .native else { return nil }
        return parent?.subAgentChatId(for: item, result: result) ?? result.flatMap(SubAgent.chatId)
    }

    private var modelId: String? { SubAgent.json(item["arguments"])?["model_id"]?.string }
    private var modelLabel: String {
        if let modelId { return app.modelName(modelId) }
        return source == .plugin ? "Plugin's default model" : app.modelName(replyModel)
    }

    private var title: String {
        if tasks.count > 1 { return "\(tasks.count) sub-agents in parallel" }
        return tasks.first?.title ?? "Sub-agent"
    }

    private var status: String {
        switch state {
        case .queued: "Queued"
        case .working: "Working"
        case .waiting: "Waiting for you"
        case .background: "Running in background"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
    }

    private var report: String? {
        guard let result, !background else { return nil }
        if let error = SubAgent.json(.string(result))?["error"]?.string { return error }
        // Drop the "Subagent chat: …" line; the Open thread button stands in for it.
        return result.replacingOccurrences(of: #"(?m)^Subagent chat: \S+\n*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // With its own chat, the row opens that thread beside the chat;
            // the chevron still shows the task and report in place.
            HStack(spacing: 2) {
                Button {
                    if let chatId { app.openSubAgentThread(chatId) } else { toggle() }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "text.append")
                            .font(.system(size: 14, weight: .light))
                            .foregroundStyle(Palette.secondaryText)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                            Text("Sub-agent · \(modelLabel)").font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if state == .working || state == .waiting { ProgressView().controlSize(.small) }
                        Text(status).font(look.captionFont)
                            .foregroundStyle(failed ? Color.red : Palette.secondaryText)
                        if chatId == nil { chevron }
                    }
                    .padding(.leading, 12).padding(.trailing, chatId == nil ? 12 : 4).padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle(inset: 0, cornerRadius: 10))
                .tip(chatId != nil ? "Open thread" : expanded ? "Hide details" : "Show task and report")
                .uiTestID("subagent.call.\(item["call_id"]?.string ?? item["id"]?.string ?? "")")
                if chatId != nil {
                    Button { toggle() } label: { chevron.frame(width: 16, height: 16) }
                        .buttonStyle(IconButtonStyle())
                        .tip(expanded ? "Hide details" : "Show task and report")
                        .accessibilityLabel(expanded ? "Hide details" : "Show details")
                        .padding(.trailing, 6)
                }
            }

            if expanded {
                Divider()
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(tasks.enumerated()), id: \.offset) { _, task in
                        section(tasks.count > 1 ? task.title : "Task") {
                            Text(task.prompt).font(look.labelFont).foregroundStyle(Palette.secondaryText)
                                .textSelection(.enabled).lineLimit(12)
                        }
                    }
                    if let report, !report.isEmpty {
                        section(failed ? "Error" : "Report") {
                            MarkdownText(report).font(look.labelFont)
                        }
                    } else if state == .background {
                        Text("Its report arrives in this chat when it finishes.")
                            .font(look.labelFont).foregroundStyle(Palette.secondaryText)
                    }
                    if let chatId {
                        Button { app.openSubAgentThread(chatId) } label: {
                            Label("Open thread", systemImage: "sidebar.right")
                        }
                        .buttonStyle(SoftFieldButtonStyle())
                        .tip("See every step the sub-agent took, and reply to it")
                    }
                }
                .padding(12)
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.hairline))
    }

    private func toggle() { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }

    private var chevron: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Palette.secondaryText)
            .rotationEffect(.degrees(expanded ? 180 : 0))
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(look.captionFont.weight(.medium)).foregroundStyle(Palette.secondaryText)
            content()
        }
    }
}

/// The report a background sub-agent leaves in the chat when it finishes (Open WebUI posts it as an
/// internal message), shown as a compact row that opens to the report, like Open WebUI's own.
struct SubAgentReportView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    let content: String
    @State private var expanded: Set<Int> = []

    private var reports: [SubAgent.Report] { SubAgent.reports(in: content) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(reports.enumerated()), id: \.offset) { index, report in
                Button {
                    withAnimation(.easeOut(duration: 0.15)) {
                        if expanded.contains(index) { expanded.remove(index) } else { expanded.insert(index) }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: report.status == "completed" ? "checkmark.circle" : "exclamationmark.circle")
                        Text("\(label(report.status)) · \(report.title)").lineLimit(1)
                        if !report.duration.isEmpty { Text(report.duration).monospacedDigit() }
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(expanded.contains(index) ? 180 : 0))
                    }
                    .font(look.labelFont).foregroundStyle(Palette.secondaryText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverButtonStyle())
                if expanded.contains(index) {
                    VStack(alignment: .leading, spacing: 6) {
                        MarkdownText(report.result).font(look.labelFont)
                        if !report.chatId.isEmpty {
                            Button("Open thread") { app.openSubAgentThread(report.chatId) }
                                .buttonStyle(HoverButtonStyle()).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                                .tip("Show its messages beside the chat")
                        }
                    }
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func label(_ status: String) -> String {
        switch status {
        case "completed": "Sub-agent finished"
        case "interrupted": "Sub-agent stopped"
        default: "Sub-agent failed"
        }
    }
}
