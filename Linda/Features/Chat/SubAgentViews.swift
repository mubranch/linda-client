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
    @State private var headerHovering = false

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
        // A line under the reply, hung from it by a small curved connector, with no card (he sent the look he
        // wants): one icon for how it's doing, then the title. The line is a link to the sub-agent's thread;
        // one with no thread of its own shows its task and report in place.
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                SubAgentConnector()
                    .stroke(Palette.secondaryText.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    .frame(width: 12, height: 11)
                    .offset(y: -5)
                    .accessibilityHidden(true)
                Button {
                    if let chatId { app.openSubAgentThread(chatId) } else { toggle() }
                } label: {
                    HStack(spacing: 5) {
                        statusView.frame(width: 14, height: 14)
                        titleText
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tip(chatId != nil ? "Open thread" : expanded ? "Hide details" : "Show task and report")
                .uiTestID("subagent.call.\(item["call_id"]?.string ?? item["id"]?.string ?? "")")
                Spacer(minLength: 0)
            }
            .onHover { headerHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: headerHovering)

            if expanded {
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
                }
                .padding(.leading, 18).padding(.bottom, 4)
            }
        }
    }

    private func toggle() { withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() } }

    private var titleText: some View {
        // The title is the text's color and only the curve is faint (he sent the look); a link, underlined
        // under the pointer.
        Text(title).font(look.labelFont).foregroundStyle(Palette.text).underline(headerHovering).lineLimit(1)
    }

    /// How it's doing, in the icon's place before the title: a tiny spinner while it works, a checkmark once
    /// it's done (he asked for both there), and a sign for the rest.
    @ViewBuilder private var statusView: some View {
        switch state {
        case .working, .waiting, .queued, .background:
            ProgressView().controlSize(.mini).accessibilityLabel(status)
        case .done:
            stateIcon("checkmark", Palette.secondaryText)
        case .failed:
            stateIcon("exclamationmark.triangle", .red)
        case .stopped:
            stateIcon("stop.circle", Palette.secondaryText)
        }
    }

    private func stateIcon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name).font(.system(size: 11, weight: .medium)).foregroundStyle(color).accessibilityLabel(status)
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(look.titleFont).foregroundStyle(Palette.secondaryText)
            content()
        }
    }
}

/// The connector from a reply down to a sub-agent's line under it: down from the top, then round to the right.
struct SubAgentConnector: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = min(rect.width, rect.height) * 0.8
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - radius))
        path.addQuadCurve(to: CGPoint(x: rect.minX + radius, y: rect.maxY), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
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
                                .tip("Show messages beside chat")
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
