import SwiftUI

/// Search across chats, opened from the sidebar's Search row.
struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var query = ""
    @State private var results: [ChatSummary] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    private var shown: [ChatSummary] { query.isEmpty ? app.recentChats : results }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").fontWeight(.light).foregroundStyle(Palette.secondaryText)
                    TextField("Search chats", text: $query)
                        .textFieldStyle(.plain)
                        .font(look.uiFont)
                        .focused($focused)
                    if searching { ProgressView().controlSize(.small) }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.composerBorder))

                VStack(alignment: .leading, spacing: 2) {
                    Text(query.isEmpty ? "Recent chats" : "\(results.count) result\(results.count == 1 ? "" : "s")")
                        .font(look.sectionFont).foregroundStyle(Palette.secondaryText)
                        .padding(.horizontal, 12).padding(.bottom, 6)
                    ForEach(shown) { chat in
                        Button { app.selection = .chat(chat.id) } label: {
                            HStack(spacing: 12) {
                                Text(SkillMentions.readable(chat.title)).font(look.uiFont).foregroundStyle(Palette.text).lineLimit(1)
                                Spacer(minLength: 12)
                                Text(chat.updatedDate.relativeDescription)
                                    .font(look.captionFont).foregroundStyle(Palette.secondaryText)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                        }
                        .buttonStyle(CardButtonStyle(cornerRadius: 8))
                    }
                    if !query.isEmpty && !searching && results.isEmpty {
                        Text("No chats found").font(look.uiFont).foregroundStyle(Palette.secondaryText)
                            .padding(12)
                    }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, PageMetrics.horizontalInset)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .background(Palette.canvas)
        .navigationTitle("Search")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { focused = true }
        .task(id: query) {
            guard !query.isEmpty else { results = []; searching = false; return }
            searching = true
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let found = try? await app.api?.searchChats(query)
            // A search replaced by a newer query must not clear its results or spinner.
            guard !Task.isCancelled else { return }
            results = found ?? []
            searching = false
        }
    }
}
