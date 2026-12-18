import SwiftUI

/// Messages Open WebUI writes into a chat itself, stored with role `user` and `meta.internal`: a background
/// command's result, a timer going off, or a message from another chat. Open WebUI's web app shows each as
/// a quiet row that opens to its text (ProcessResultRow, TimerRow, ChatMessageRow), never as the person's
/// own bubble; these do the same.
enum ServerMessage {
    /// One finished command from a "[BACKGROUND PROCESS COMPLETE …]" message (several that finished
    /// together share one message).
    struct ProcessReport: Hashable {
        var command, status, exitCode, output: String

        var label: String {
            status == "unknown" ? "Command lost" : exitCode == "0" ? "Command finished" : "Command failed"
        }
        var failed: Bool { status != "unknown" && exitCode != "0" }
    }

    static func processReports(in content: String) -> [ProcessReport] {
        content.components(separatedBy: "\n")
            .split(whereSeparator: { $0.hasPrefix("[BACKGROUND PROCESS COMPLETE") && $0.hasSuffix("]") })
            .map { $0.joined(separator: "\n") }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { block in
                let parts = block.components(separatedBy: "--- OUTPUT ---")
                let head = parts[0]
                func field(_ pattern: Regex<(Substring, Substring)>) -> String {
                    head.firstMatch(of: pattern).map { String($0.1).trimmingCharacters(in: .whitespaces) } ?? ""
                }
                return ProcessReport(
                    command: field(/(?m)^Command: (.*)$/),
                    status: field(/(?m)^Status: (\S+)/),
                    exitCode: field(/Exit code: (\S+)/),
                    output: parts.dropFirst().joined(separator: "--- OUTPUT ---").trimmingCharacters(in: .whitespacesAndNewlines))
            }
    }

    /// One message from another chat (`send_message`), as `<message from="chat" title="…">text</message>`.
    struct ChatNote: Hashable {
        var chatId, title, text: String
    }

    static func chatNotes(in content: String) -> [ChatNote] {
        content.matches(of: /(?m)^<message from="([^"]*)" title="([^"]*)">\n([\s\S]*?)\n<\/message>/).map {
            ChatNote(chatId: String($0.1), title: ReplyContent.unescape(String($0.2)), text: String($0.3))
        }
    }
}

/// The compact line these rows share: gray text, a chevron, and the detail indented under a hairline.
private struct ServerMessageLine<Label: View, Detail: View>: View {
    @Environment(Look.self) private var look
    @Binding var expanded: Bool
    @ViewBuilder var label: Label
    @ViewBuilder var detail: Detail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    label
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(look.labelFont).foregroundStyle(Palette.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverButtonStyle())
            if expanded {
                detail
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Palette.hairline).frame(width: 1) }
            }
        }
    }
}

/// Background commands that finished: "Command finished · ls -la", opening to the output.
struct ProcessReportView: View {
    let content: String
    @State private var expanded: Set<Int> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(ServerMessage.processReports(in: content).enumerated()), id: \.offset) { index, report in
                ServerMessageLine(expanded: binding(index)) {
                    Image(systemName: report.failed ? "exclamationmark.circle" : "terminal")
                    Text("\(report.label) · ").fixedSize()
                    Text(report.command).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                    if report.failed { Text(report.exitCode).monospacedDigit() }
                } detail: {
                    ScrollView {
                        Text(report.output.isEmpty ? "No output" : String(report.output.suffix(20_000)))
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Palette.secondaryText)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 320)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(_ index: Int) -> Binding<Bool> {
        Binding(get: { expanded.contains(index) },
                set: { if $0 { expanded.insert(index) } else { expanded.remove(index) } })
    }
}

/// A timer the model set going off: "Timer · its note".
struct TimerMessageView: View {
    let content: String
    @State private var expanded = false

    var body: some View {
        ServerMessageLine(expanded: $expanded) {
            Image(systemName: "timer")
            Text("Timer · \(content)").lineLimit(1)
        } detail: {
            Text(content).foregroundStyle(Palette.secondaryText).textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Messages another chat sent this one: "Its title · what it said".
struct ChatNoteView: View {
    @Environment(Look.self) private var look
    let content: String
    @State private var expanded: Set<Int> = []

    var body: some View {
        let notes = ServerMessage.chatNotes(in: content)
        VStack(alignment: .leading, spacing: 4) {
            if notes.isEmpty {
                // Not in the shape send_message writes: show the text as it is.
                ServerMessageLine(expanded: binding(0)) {
                    Image(systemName: "bubble.left")
                    Text(content).lineLimit(1)
                } detail: {
                    MarkdownText(content).font(look.labelFont)
                }
            }
            ForEach(Array(notes.enumerated()), id: \.offset) { index, note in
                ServerMessageLine(expanded: binding(index)) {
                    Image(systemName: "bubble.left")
                    Text("\(note.title) · \(note.text)").lineLimit(1)
                } detail: {
                    MarkdownText(note.text).font(look.labelFont)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func binding(_ index: Int) -> Binding<Bool> {
        Binding(get: { expanded.contains(index) },
                set: { if $0 { expanded.insert(index) } else { expanded.remove(index) } })
    }
}
