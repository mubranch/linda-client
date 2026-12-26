import SwiftUI

/// The agent's to-do list while it works, never inside the chat bar. On the Mac a button in the chat's toolbar (a
/// ring for how much is done and the count); on the iPhone a small pill over the chat bar that also names the step.
/// A click opens the whole list.
struct TodoListView: View {
    @Environment(Look.self) private var look
    let todos: [TodoItem]
    /// In the chat's toolbar (the Mac): only the ring and the count, as a toolbar button.
    var inToolbar = false
    @State private var open = false

    private var done: Int { todos.filter { $0.status == "completed" }.count }
    /// Cancelled items don't count toward the total.
    private var total: Int { todos.filter { $0.status != "cancelled" }.count }
    /// The step being worked on, else the next one.
    private var current: TodoItem? {
        todos.first { $0.status == "in_progress" } ?? todos.first { $0.status == "pending" }
    }

    var body: some View {
        if inToolbar { toolbarButton } else { pill }
    }

    private var toolbarButton: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 6) {
                TodoRing(done: done, total: total).frame(width: 14, height: 14)
                Text("\(done) of \(total)").monospacedDigit().font(look.labelFont).foregroundStyle(Palette.secondaryText)
            }
        }
        .help(current.map { "To-dos: \($0.content)" } ?? "Show to-dos")
        .accessibilityLabel("To-dos, \(done) of \(total) done")
        .uiTestID("chat.todos")
        .popover(isPresented: $open, arrowEdge: .bottom) { list }
    }

    private var pill: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 8) {
                TodoRing(done: done, total: total).frame(width: 14, height: 14)
                Text("\(done) of \(total)").monospacedDigit().foregroundStyle(Palette.secondaryText)
                if let current {
                    Text(current.content).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.tail)
                }
            }
            .font(look.labelFont)
            .padding(.horizontal, 12).frame(height: 30)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 15)
        .help("Show to-dos")
        .accessibilityLabel("To-dos, \(done) of \(total) done")
        .uiTestID("chat.todos")
        .popover(isPresented: $open, arrowEdge: .top) { list }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(todos) { todo in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        icon(todo.status).frame(width: 16)
                        Text(todo.content)
                            .strikethrough(todo.status == "cancelled")
                            .foregroundStyle(todo.status == "pending" || todo.status == "in_progress" ? Palette.text : Palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(look.uiFont)
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        .frame(width: 340)
        .frame(maxHeight: 360)
        .fixedSize(horizontal: false, vertical: true)
        .uiTestContainer("chat.todos.list")
    }

    @ViewBuilder private func icon(_ status: String) -> some View {
        switch status {
        case "completed": Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.primaryStyle).accessibilityLabel("Done")
        case "in_progress": ProgressView().controlSize(.small).accessibilityLabel("Working")
        case "cancelled": Image(systemName: "minus.circle").foregroundStyle(Palette.secondaryText).accessibilityLabel("Cancelled")
        default: Image(systemName: "circle").foregroundStyle(Palette.secondaryText).accessibilityLabel("To do")
        }
    }
}

/// How much of the list is done, as the context ring is drawn: a stroke that fills, no center.
private struct TodoRing: View {
    let done: Int
    let total: Int

    var body: some View {
        ZStack {
            Circle().stroke(Palette.text.opacity(0.15), lineWidth: 2)
            Circle().trim(from: 0, to: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
                .stroke(Palette.primaryStyle, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .animation(.easeOut(duration: 0.2), value: done)
    }
}

/// "Context compacted" where Open WebUI summarised the conversation before this message; opens to the summary.
struct ContextCompactionLabel: View {
    @Environment(Look.self) private var look
    let summary: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { if !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { open.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "rectangle.compress.vertical").font(.system(size: 11))
                    Text("Context compacted")
                }
                .font(look.labelFont).foregroundStyle(Palette.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Hides the summary" : "Shows the summary")
            if open {
                ScrollView {
                    Text(summary).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 320)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
