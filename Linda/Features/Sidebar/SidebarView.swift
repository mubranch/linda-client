//
//  SidebarView.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @State var renaming: ChatSummary?
    @State var newTitle = ""
    @State var isAccountMenuPresented = false
    @AppStorage("sidebar.collapsed") private var collapsedRaw = ""
    @Environment(\.sidebarHidden) private var sidebarHidden
    @AppStorage("sidebar.sort.recents") private var recentsSort = SidebarSort.updated
    @AppStorage("sidebar.sort.pinned") private var pinnedSort = SidebarSort.updated

    var body: some View {
        content
            .navigationTitle("Linda")
            .toolbar {
                #if os(macOS)
                // While the sidebar shows, Back and Forward sit in its part of the title bar. Hidden, the
                // sidebar keeps only a sliver of title bar beside its button, so MainView moves them out.
                if !sidebarHidden {
                    ToolbarItem { BackForwardButtons() }
                }
                #else
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New Chat", systemImage: "square.and.pencil") {
                        app.newChat()
                    }
                }
                ToolbarItem(placement: .bottomBar) {
                    AccountButton(isPresented: $isAccountMenuPresented)
                }
                #endif
            }
            #if os(macOS)
            .safeAreaBar(edge: .bottom) {
                AccountButton(isPresented: $isAccountMenuPresented)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            .overlay(alignment: .bottom) {
                if isAccountMenuPresented {
                    ZStack(alignment: .bottom) {
                        Color.black.opacity(0.001)
                            .onTapGesture { isAccountMenuPresented = false }
                        AccountMenu(isPresented: $isAccountMenuPresented)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 46)
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottom)))
                    }
                }
            }
            .animation(.easeOut(duration: 0.12), value: isAccountMenuPresented)
            #endif
            .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Title", text: $newTitle)
                Button("Rename") {
                    if let chat = renaming {
                        Task { await app.rename(chat.id, to: newTitle) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
    }

    @ViewBuilder var content: some View {
        #if os(macOS)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(spacing: 2) {
                    defaultItems
                }
                sections
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentMargins(10)
        #else
        List(selection: Binding(get: { app.selection }, set: { app.selection = $0 })) {
            Section {
                defaultItems
            }
            sections
        }
        .listStyle(.sidebar)
        .refreshable { await app.refreshAll() }
        #endif
    }

    // MARK: Items

    var defaultItems: some View {
        ForEach(SidebarItem.defaultItems, id: \.self) { item in
            if let symbol = item.symbol,
                let displayName = item.displayName
            {
                #if os(macOS)
                Label(displayName, systemImage: symbol)
                    .keyboardShortcut(item.shortcut)
                    .labelStyle(
                        SidebarLabelStyle(
                            isSelected: isSelected(item)
                        )
                    )
                    .onTapGesture {
                        app.selection = item
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction {
                        app.selection = item
                    }
                #else
                Label(displayName, systemImage: symbol)
                    .tag(item)
                #endif
            }
        }
    }

    @ViewBuilder var sections: some View {
        if !app.pinned.isEmpty {
            SidebarSection("Pinned", isExpanded: expandedBinding("pinned")) {
                ForEach(sorted(app.pinned, by: pinnedSort)) { chatRow($0) }
            } sortMenu: {
                sortPicker($pinnedSort)
            }
        }

        SidebarSection("Recents", isExpanded: expandedBinding("recents")) {
            ForEach(sorted(app.chats, by: recentsSort)) { chatRow($0) }
        } sortMenu: {
            sortPicker($recentsSort)
        }
    }

    @ViewBuilder func chatRow(_ chat: ChatSummary) -> some View {
        #if os(macOS)
        Text(chat.title)
            .modifier(
                SidebarTextStyle(isSelected: app.selection == .chat(chat.id)) {
                    chatMenu(chat)
                }
            )
            .onTapGesture {
                app.selection = .chat(chat.id)
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                app.selection = .chat(chat.id)
            }
            .contextMenu {
                ChatActions(chatId: chat.id, title: chat.title, onRename: { startRename(chat) })
            }
            .help(chat.title)
        #else
        Text(chat.title)
            .lineLimit(1)
            .tag(SidebarItem.chat(chat.id))
            .contextMenu {
                ChatActions(chatId: chat.id, title: chat.title, onRename: { startRename(chat) })
            }
            .swipeActions(edge: .trailing) {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    Task { await app.delete(chat.id) }
                }
                Button("Archive", systemImage: "archivebox") {
                    Task { await app.archive(chat.id) }
                }
            }
            .swipeActions(edge: .leading) {
                Button(
                    app.isPinned(chat.id) ? "Unpin" : "Pin",
                    systemImage: app.isPinned(chat.id) ? "pin.slash" : "pin"
                ) {
                    Task { await app.togglePin(chat.id) }
                }
                .tint(.orange)
            }
        #endif
    }

    func chatMenu(_ chat: ChatSummary) -> some View {
        PanelMenu(debugName: "chat") {
            ChatActions(chatId: chat.id, title: chat.title, onRename: { startRename(chat) })
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.button)
        .buttonStyle(ChatBarButtonStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.vertical, -5)
        .help("More")
        .accessibilityLabel("More actions")
    }

    // MARK: State

    func isSelected(_ item: SidebarItem) -> Bool {
        switch (item, app.selection) {
        case (.newChat, nil):
            true
        default:
            app.selection == item
        }
    }

    var collapsed: Set<String> {
        Set(collapsedRaw.split(separator: ",").map(String.init))
    }

    /// Whether a section is open, remembered across launches.
    func expandedBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { !collapsed.contains(key) }, set: { expanded in
            var set = collapsed
            if expanded { set.remove(key) } else { set.insert(key) }
            collapsedRaw = set.sorted().joined(separator: ",")
        })
    }

    func sortPicker(_ selection: Binding<SidebarSort>) -> some View {
        PanelChoices(
            title: "Sort by",
            selection: selection,
            options: [("Recently updated", .updated), ("Recently created", .created), ("Name", .name)]
        )
    }

    func sorted(_ chats: [ChatSummary], by sort: SidebarSort) -> [ChatSummary] {
        switch sort {
        case .updated:
            chats.sorted { $0.updatedAt > $1.updatedAt }
        case .created:
            chats.sorted { $0.createdAt > $1.createdAt }
        case .name:
            chats.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
    }

    func startRename(_ chat: ChatSummary) {
        newTitle = chat.title
        renaming = chat
    }
}

extension EnvironmentValues {
    /// The window's sidebar column is collapsed.
    @Entry var sidebarHidden = false
}

#if os(macOS)

/// Back and Forward as one toolbar control, so they never split across the toolbar's overflow menu.
struct BackForwardButtons: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ControlGroup {
            Button(action: { app.goBack() }) { Image(systemName: "chevron.left") }
                .help("Back (⌘[)")
                .accessibilityLabel("Back")
                .disabled(!app.canGoBack)
            Button(action: { app.goForward() }) { Image(systemName: "chevron.right") }
                .help("Forward (⌘])")
                .accessibilityLabel("Forward")
                .disabled(!app.canGoForward)
        }
        .controlGroupStyle(.navigation)
    }
}
#endif
