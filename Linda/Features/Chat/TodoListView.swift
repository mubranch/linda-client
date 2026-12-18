import SwiftUI

/// The agent's to-do list above the chat bar while it works, as Open WebUI's TodoList shows it: "2 out of
/// 5 to-dos completed", folding, each item with its state.
struct TodoListView: View {
    @Environment(Look.self) private var look
    let todos: [TodoItem]
    @State private var collapsed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(.easeOut(duration: 0.15)) { collapsed.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checklist").font(.system(size: 11))
                    Text("\(todos.filter { $0.status == "completed" }.count) out of \(todos.count) to-dos completed")
                    Spacer()
                    Image(systemName: collapsed ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .semibold))
                }
                .font(.caption).foregroundStyle(Palette.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(collapsed ? "Expand to-dos" : "Collapse to-dos")
            if !collapsed {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(todos.enumerated()), id: \.offset) { index, todo in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                icon(todo.status).frame(width: 14)
                                Text("\(index + 1). \(todo.content)")
                                    .strikethrough(todo.status == "completed" || todo.status == "cancelled")
                                    .foregroundStyle(todo.status == "pending" || todo.status == "in_progress" ? Palette.text : Palette.secondaryText)
                                    .lineLimit(2)
                            }
                            .font(look.labelFont)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 160)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Palette.text.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private func icon(_ status: String) -> some View {
        switch status {
        case "completed": Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.secondaryText)
        case "in_progress": ProgressView().controlSize(.mini)
        case "cancelled": Image(systemName: "circle.dashed").font(.system(size: 10)).foregroundStyle(Palette.secondaryText)
        default: Image(systemName: "circle").font(.system(size: 10)).foregroundStyle(Palette.secondaryText)
        }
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
