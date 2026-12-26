import SwiftUI

/// The replies to a question asked of several models, as Open WebUI's MultiResponseMessages shows them: a
/// column per model, side by side on the Mac (scrolling sideways when more than two), and on iPhone one at a
/// time under a strip of the models' names. Each column has its own versions and actions; the one the
/// conversation goes on from is marked, and clicking another column's name goes on from that one instead.
struct MultiReplyView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    /// The reply on the visible branch (the followed column's).
    let reply: ChatMessage
    let columns: [(column: ChatController.ReplyColumn, shown: ChatMessage)]
    let chat: ChatController
    let composer: ComposerState
    let speech: SpeechPlayer
    let isLatest: Bool
    /// iPhone: the column shown, when it isn't the followed one (picked while the replies stream).
    @State private var viewing: Int?

    static let spacing: CGFloat = 12

    /// A column's width: two share the width; more are a little narrower than half, so the next one
    /// shows at the edge and the row scrolls sideways.
    static func columnWidth(_ available: CGFloat, count: Int, spacing: CGFloat = spacing) -> CGFloat {
        guard count > 1 else { return available }
        if count == 2 { return (available - spacing) / 2 }
        return max(260, (available - 2 * spacing) / 2.3)
    }

    var body: some View {
        #if os(macOS)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: Self.spacing) {
                ForEach(columns, id: \.column.id) { entry in
                    column(entry.column, entry.shown)
                        .containerRelativeFrame(.horizontal) { width, _ in
                            Self.columnWidth(width, count: columns.count)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollIndicators(columns.count > 2 ? .visible : .hidden)
        .uiTestContainer("replies.\(reply.parentId ?? "")")
        #else
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(columns, id: \.column.id) { entry in tab(entry.column, entry.shown) }
                }
            }
            .scrollIndicators(.hidden)
            if let shown = (columns.first { $0.column.modelIdx == viewing } ?? columns.first { $0.shown.id == reply.id }
                            ?? columns.first)?.shown {
                row(shown)
            }
        }
        .uiTestContainer("replies.\(reply.parentId ?? "")")
        #endif
    }

    private func row(_ message: ChatMessage) -> some View {
        MessageRow(message: message, chat: chat, composer: composer, speech: speech,
                   isLatest: isLatest, branch: chat.branchPosition(of: message))
            .environment(\.inReplyColumn, true)
    }

    private func modelName(_ column: ChatController.ReplyColumn, _ shown: ChatMessage) -> String {
        app.modelName(shown.selectedModelId ?? shown.model ?? column.model)
    }

    #if os(macOS)
    private func column(_ column: ChatController.ReplyColumn, _ shown: ChatMessage) -> some View {
        let followed = shown.id == reply.id
        return VStack(alignment: .leading, spacing: 8) {
            Button { chat.showReply(shown.id) } label: {
                HStack(spacing: 6) {
                    Image(systemName: followed ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(followed ? Palette.primaryStyle : AnyShapeStyle(Palette.secondaryText))
                    Text(modelName(column, shown)).lineLimit(1)
                    if !shown.done { ProgressView().controlSize(.mini) }
                }
                .font(look.labelFont)
                .foregroundStyle(followed ? Palette.text : Palette.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(chat.isStreaming)
            .help(followed ? "Conversation continues from this reply" : "Continue conversation from this reply")
            .uiTestID("replies.pick.\(column.modelIdx)")
            row(shown)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(followed ? Palette.hover.opacity(0.5) : .clear))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(followed ? Palette.primary.opacity(0.35) : Palette.hairline))
        .uiTestContainer("replies.column.\(column.modelIdx)")
    }
    #else
    private func tab(_ column: ChatController.ReplyColumn, _ shown: ChatMessage) -> some View {
        let followed = viewing.map { $0 == column.modelIdx } ?? (shown.id == reply.id)
        return Button {
            viewing = column.modelIdx
            // While they stream, only the view changes; the conversation goes on from the picked one after.
            if !chat.isStreaming { chat.showReply(shown.id) }
        } label: {
            HStack(spacing: 5) {
                Text(modelName(column, shown)).lineLimit(1)
                if !shown.done { ProgressView().controlSize(.mini) }
            }
            .font(look.labelFont)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .foregroundStyle(followed ? Palette.text : Palette.secondaryText)
            .background(Capsule().fill(followed ? Palette.hover : .clear))
            .overlay(Capsule().strokeBorder(followed ? Color.clear : Palette.hairline))
        }
        .buttonStyle(.plain)
        .uiTestID("replies.pick.\(column.modelIdx)")
    }
    #endif
}

extension EnvironmentValues {
    /// A reply shown in a column beside other models' replies.
    @Entry var inReplyColumn = false
}
