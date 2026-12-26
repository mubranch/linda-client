import SwiftUI

/// The chat's sub-agents in the side panel, newest last, each opening its thread.
struct SubAgentThreadList: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Environment(\.inTitleBar) private var inTitleBar
    let threads: [SubAgentThread]
    let open: (SubAgentThread) -> Void
    /// Stops a working sub-agent, as the web app's Stop; nil hides it.
    var stop: ((SubAgentThread) -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            if !inTitleBar {
                HStack {
                    Text("Sub-agents").font(look.uiFont).foregroundStyle(Palette.text)
                    Spacer()
                    Button { app.openSubAgents = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle()).tip("Close").accessibilityLabel("Close")
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                Divider()
            }
            if threads.isEmpty {
                ContentUnavailableView("No sub-agents yet", systemImage: "square.stack.3d.up",
                                       description: Text("When a reply hands work to a sub-agent, its thread shows up here."))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(threads) { thread in
                            HStack(spacing: 4) {
                                Button { open(thread) } label: { row(thread) }
                                    .buttonStyle(RowHoverButtonStyle())
                                    .disabled(!thread.hasChat)
                                    .tip(thread.hasChat ? "Open thread" : "Starts when a running sub-agent finishes")
                                    .uiTestID("subagents.thread.\(thread.id)")
                                if thread.isActive, thread.hasChat, let stop {
                                    Button("Stop") { stop(thread) }
                                        .buttonStyle(SoftFieldButtonStyle())
                                        .tip("Stop sub-agent")
                                        .uiTestID("subagents.stop.\(thread.id)")
                                }
                            }
                        }
                    }
                    .padding(10)
                }
            }
        }
    }

    private func row(_ thread: SubAgentThread) -> some View {
        HStack(spacing: 10) {
            SubAgentStatusIcon(status: thread.status)
            VStack(alignment: .leading, spacing: 1) {
                Text(thread.title).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                Text(subtitle(thread)).font(look.captionFont).foregroundStyle(Palette.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 8)
            if thread.hasChat {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryText)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func subtitle(_ thread: SubAgentThread) -> String {
        var parts: [String] = []
        if let model = thread.modelId { parts.append(app.modelName(model)) }
        let status = switch thread.status {
        case .queued: "Queued"
        case .running: "Working"
        case .waiting: "Waiting for you"
        case .done: "Done"
        case .failed: "Failed"
        case .stopped: "Stopped"
        }
        parts.append(status)
        if let duration = thread.duration { parts.append(duration) }
        return parts.joined(separator: " · ")
    }
}

/// A sub-agent's icon with a small dot for how it's doing.
struct SubAgentStatusIcon: View {
    let status: SubAgentThread.Status

    var body: some View {
        Image(systemName: "square.stack.3d.up")
            .font(.system(size: 15, weight: .light))
            .foregroundStyle(Palette.secondaryText)
            .frame(width: 20, height: 20)
            .overlay(alignment: .topTrailing) {
                if let color {
                    Circle().fill(color).frame(width: 6, height: 6)
                        .overlay(Circle().strokeBorder(Palette.canvas, lineWidth: 1))
                        .offset(x: 1, y: -1)
                }
            }
            .accessibilityHidden(true)
    }

    private var color: Color? {
        switch status {
        case .running: .green
        case .waiting: .yellow
        case .failed: .red
        case .queued, .done, .stopped: nil
        }
    }
}
