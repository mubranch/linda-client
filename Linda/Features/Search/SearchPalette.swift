import SwiftUI

/// Search as a palette over the window: type chips, a top action, recents or results, actions,
/// and key hints. Everything works from the keyboard.
struct SearchPalette: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @State private var query = ""
    @State private var kind: Kind = .all
    @State private var highlighted = 0
    @State private var serverChats: [ChatSummary] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    enum Kind: String, CaseIterable, Identifiable {
        case all = "All", chats = "Chats"
        var id: Self { self }
    }

    struct Row: Identifiable {
        var id: String
        var icon: String
        var tint: Color? = nil
        var title: String
        var detail: String? = nil
        var date: Date? = nil
        var action: () -> Void
    }

    // MARK: Content

    private var topRow: Row {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            return Row(id: "top", icon: "square.and.pencil", title: "New chat") { app.newChat() }
        }
        return Row(id: "top", icon: "bubble.left.and.text.bubble.right", title: "Ask “\(q)” in a new chat") { compose() }
    }

    private var items: [Row] {
        var rows: [Row] = []
        if kind == .all || kind == .chats {
            var chats = app.chats
            for c in serverChats where !chats.contains(where: { $0.id == c.id }) { chats.append(c) }
            rows += chats.map { chat in
                Row(id: "chat:" + chat.id, icon: "bubble.left", title: chat.title, date: chat.updatedDate) { app.selection = .chat(chat.id) }
            }
        }
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty {
            let serverIds = Set(serverChats.map { "chat:" + $0.id })
            rows = rows.filter { $0.title.lowercased().contains(q) || serverIds.contains($0.id) }
        }
        rows.sort { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
        return Array(rows.prefix(q.isEmpty ? 8 : 30))
    }

    private var actions: [Row] {
        guard query.isEmpty else { return [] }
        var rows = [Row(id: "a:chat", icon: "square.and.pencil", title: "New chat") { app.newChat() }]
        rows.append(Row(id: "a:settings", icon: "gearshape", title: "Settings") { app.openSettings() })
        return rows
    }

    /// Everything that can be highlighted, in order: the top row, results, actions.
    private var all: [Row] { [topRow] + items + actions }

    // MARK: View

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { close() }
            palette
                .frame(maxWidth: 680)
                .padding(.horizontal, 40)
                .padding(.top, 90)
        }
        .onAppear { focused = true }
        .task(id: query) {
            highlighted = 0
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count > 1 else { serverChats = []; return }
            searching = true
            defer { searching = false }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            serverChats = (try? await app.api?.searchChats(q)) ?? []
        }
        .onChange(of: kind) { highlighted = 0 }
    }

    private var palette: some View {
        let rows = all
        let resultRows = items
        let actionRows = actions
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                TextField("Search", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 17))
                    .focused($focused)
                    .onSubmit { activate(rows) }
                    .onKeyPress(.downArrow) { move(1, rows.count); return .handled }
                    .onKeyPress(.upArrow) { move(-1, rows.count); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                    .onKeyPress(.tab) { compose(); return .handled }
                    .onKeyPress(.leftArrow) { query.isEmpty ? (cycle(-1), KeyPress.Result.handled).1 : .ignored }
                    .onKeyPress(.rightArrow) { query.isEmpty ? (cycle(1), KeyPress.Result.handled).1 : .ignored }
                    .onKeyPress(characters: ["/"]) { _ in
                        guard query.isEmpty else { return .ignored }
                        cycle(1); return .handled
                    }
                if searching { ProgressView().controlSize(.small) }
                Button { close() } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)) }
                    .buttonStyle(HoverButtonStyle()).foregroundStyle(Palette.secondaryText).tip("Close", shortcut: "esc")
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 12)

            HStack(spacing: 4) {
                ForEach(Kind.allCases) { k in
                    Button { kind = k; focused = true } label: {
                        Text(k.rawValue).font(look.uiFont)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(kind == k ? Palette.text.opacity(0.1) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(HoverButtonStyle())
                    .foregroundStyle(kind == k ? Palette.text : Palette.secondaryText)
                }
                Spacer()
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
            Divider()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        row(rows[0], index: 0, showsReturn: true)
                            .padding(.bottom, 8)
                        if !resultRows.isEmpty {
                            section(query.isEmpty ? "Recents" : "Results")
                            ForEach(Array(resultRows.enumerated()), id: \.element.id) { i, r in row(r, index: i + 1) }
                        } else if !query.isEmpty && !searching {
                            Text("Nothing matches “\(query)”. Press Tab to ask in a new chat.")
                                .font(look.uiFont).foregroundStyle(Palette.secondaryText)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                        }
                        if !actionRows.isEmpty {
                            section("Actions").padding(.top, 8)
                            ForEach(Array(actionRows.enumerated()), id: \.element.id) { i, r in row(r, index: 1 + resultRows.count + i) }
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 460)
                .onChange(of: highlighted) { _, i in
                    if rows.indices.contains(i) { withAnimation(.linear(duration: 0.08)) { proxy.scrollTo(rows[i].id) } }
                }
            }
            Divider()
            HStack(spacing: 18) {
                hint("Close", ["esc"])
                hint("Change type", ["←", "→"])
                hint("Next type", ["/"])
                Spacer()
                hint("Compose", ["tab"])
            }
            .padding(.horizontal, 22).padding(.vertical, 12)
        }
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background(Palette.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Palette.hairline))
        .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
    }

    private func section(_ title: String) -> some View {
        Text(title).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
    }

    private func row(_ r: Row, index: Int, showsReturn: Bool = false) -> some View {
        let on = highlighted == index
        return Button { highlighted = index; run(r) } label: {
            HStack(spacing: 12) {
                Image(systemName: r.icon)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(r.tint ?? Palette.text)
                    .frame(width: 22)
                HStack(spacing: 0) {
                    Text(r.title).foregroundStyle(Palette.text)
                    if let detail = r.detail { Text(" · " + detail).foregroundStyle(Palette.secondaryText) }
                }
                .font(look.uiFont.weight(.regular))
                .lineLimit(1)
                Spacer(minLength: 8)
                if on {
                    Image(systemName: "return")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondaryText)
                        .frame(width: 26, height: 22)
                        // A quiet keycap that reads in light and dark: a soft fill and a hairline edge.
                        .background(Palette.text.opacity(showsReturn ? 0.08 : 0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.text.opacity(0.12), lineWidth: 0.5))
                } else if let date = r.date {
                    Text(date.relativeDescription).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(on ? Palette.text.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(r.id)
        .onHover { if $0 { highlighted = index } }
    }

    private func hint(_ label: String, _ keys: [String]) -> some View {
        HStack(spacing: 6) {
            Text(label).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            ForEach(keys, id: \.self) { key in
                Text(key).font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Palette.composerBorder))
            }
        }
    }

    // MARK: Keys

    private func move(_ delta: Int, _ count: Int) {
        guard count > 0 else { return }
        highlighted = (highlighted + delta + count) % count
    }

    private func cycle(_ delta: Int) {
        let kinds = Kind.allCases
        guard let i = kinds.firstIndex(of: kind) else { return }
        kind = kinds[(i + delta + kinds.count) % kinds.count]
    }

    private func activate(_ rows: [Row]) {
        guard rows.indices.contains(highlighted) else { return }
        run(rows[highlighted])
    }

    private func run(_ r: Row) {
        close()
        r.action()
    }

    /// Starts a new chat with the query in the composer.
    private func compose() {
        let text = query.trimmingCharacters(in: .whitespaces)
        close()
        app.newChat()
        if !text.isEmpty { app.pendingComposerText = text }
    }

    private func close() { app.showingSearch = false }
}
