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
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    /// A folder name being typed: for a new folder (under a parent, or at the top) or a rename.
    @State var folderPrompt: FolderPrompt?
    @State var folderName = ""
    @State var deletingFolder: ChatFolder?
    /// The server's matches for `query` (titles and messages, as Search finds them); nil until they arrive.
    @State var found: [ChatSummary]?

    enum FolderPrompt: Equatable {
        case new(parentId: String?)
        case rename(ChatFolder)
    }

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
            .edgeBar(.bottom) {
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
            .alert(folderPromptTitle, isPresented: Binding(get: { folderPrompt != nil }, set: { if !$0 { folderPrompt = nil } })) {
                TextField("Name", text: $folderName)
                Button(folderPromptIsRename ? "Rename" : "Create") { submitFolderPrompt() }
                Button("Cancel", role: .cancel) {}
            }
            .alert(
                "Delete “\(deletingFolder?.name ?? "")”?",
                isPresented: Binding(get: { deletingFolder != nil }, set: { if !$0 { deletingFolder = nil } })
            ) {
                Button("Delete", role: .destructive) {
                    if let folder = deletingFolder {
                        Task { await app.deleteFolder(folder.id) }
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Its subfolders are deleted too. Their chats aren't: they move to Chats.")
            }
            .environment(\.sidebarActions, SidebarActions(
                renameChat: { startRename($0) },
                newFolder: { startNewFolder(parentId: $0) },
                renameFolder: { folder in
                    folderName = folder.name
                    folderPrompt = .rename(folder)
                },
                deleteFolder: { deletingFolder = $0 }
            ))
    }

    @ViewBuilder var content: some View {
        // Ages ("7h") and date headings move on as time passes.
        TimelineView(.everyMinute) { context in
            list(now: context.date)
        }
    }

    /// One standard sidebar list on the Mac and iPhone: the destinations, then Pinned, Folders and the chats
    /// under their date sections (Today, Yesterday…), each a section that folds away.
    @ViewBuilder func list(now: Date) -> some View {
        List(selection: Binding(get: { listSelection }, set: { app.selection = $0 })) {
            Section {
                defaultItems
            }
            sections(now: now)
        }
        .listStyle(.sidebar)
        .themedSidebar()
        .searchable(text: Binding(get: { app.sidebarQuery }, set: { app.sidebarQuery = $0 }), placement: .sidebar, prompt: "Search")
        .task(id: app.sidebarQuery) {
            let text = app.sidebarQuery.trimmingCharacters(in: .whitespaces)
            // The last query's matches go at once; the title filter shows until this one's are in.
            found = nil
            guard !text.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let results = try? await app.api?.searchChats(text)
            guard !Task.isCancelled else { return }
            found = results ?? []
        }
        #if os(iOS)
        .refreshable { await app.refreshAll() }
        #endif
    }

    /// What the search shows: the server's matches once they're in, and until then the loaded chats whose title matches.
    private var searchResults: [ChatSummary] {
        if let found { return found }
        let text = app.sidebarQuery.trimmingCharacters(in: .whitespaces)
        let loaded = AppModel.mergedRecents([app.pinned, app.sidebarChats] + app.folderChats.values.map { $0 })
        return loaded.filter { SkillMentions.readable($0.title).localizedStandardContains(text) }
    }

    /// What the list shows as picked: New Chat while nothing is.
    private var listSelection: SidebarItem? {
        #if os(iOS)
        // On a phone a new chat that just got its id still reads as New Chat: a changed pick makes the collapsed
        // split view push the page again, which took the text field away while the next message was being typed.
        if sizeClass == .compact, let saved = app.savedDraftId, app.selection == .chat(saved) { return .newChat }
        return app.selection
        #else
        return app.selection ?? .newChat
        #endif
    }

    // MARK: Items

    var defaultItems: some View {
        // Automations only when the server lets this account use them.
        ForEach(SidebarItem.defaultItems.filter { $0 != .automations || !app.automations.unavailable }, id: \.self) { item in
            if let symbol = item.symbol, let displayName = item.displayName {
                // The icon in the label colour, set on the icon itself: the sidebar list tints row icons with the accent.
                Label {
                    Text(displayName)
                } icon: {
                    Image(systemName: symbol).foregroundStyle(Palette.primary)
                }
                .tag(item)
                .themedSidebarRow(item)
                    .uiTestID("sidebar.\(item)")
            }
        }
        .task(id: app.user?.id) { if app.user != nil, !app.automations.loaded { await app.automations.refresh(api: app.api) } }
    }

    @ViewBuilder func sections(now: Date) -> some View {
        if !app.sidebarQuery.trimmingCharacters(in: .whitespaces).isEmpty {
            Section("Results") {
                let results = searchResults
                ForEach(results) { SidebarChatRow(chat: $0, now: now).environment(\.uiTestScope, "sidebar.results") }
                if results.isEmpty {
                    Text(found == nil ? "Searching…" : "No chats found")
                        .foregroundStyle(Palette.secondaryStyle)
                        .uiTestID("sidebar.noResults")
                }
            }
        } else {
            browsing(now: now)
        }
    }

    @ViewBuilder func browsing(now: Date) -> some View {
        if !app.pinned.isEmpty {
            Section(isExpanded: expandedBinding("pinned")) {
                ForEach(app.pinnedChats) { SidebarChatRow(chat: $0, now: now).environment(\.uiTestScope, "sidebar.pinned") }
            } header: {
                Text("Pinned").uiTestID("sidebar.heading.Pinned")
            }
        }

        if app.foldersAvailable {
            Section(isExpanded: expandedBinding("folders")) {
                ForEach(FolderNode.tree(app.folders)) { node in
                    SidebarFolderRow(node: node, now: now)
                        .environment(\.uiTestScope, "sidebar.section.Folders")
                }
            } header: {
                HStack(spacing: 2) {
                    Text("Folders")
                    Spacer(minLength: 4)
                    SidebarIconButton("New Folder", systemImage: "plus") { startNewFolder(parentId: nil) }
                        .uiTestID("sidebar.newFolder")
                    // The chat list's options: which chats it shows, and Mark All as Read.
                    SidebarMenuButton(title: "Chat list options", debugName: "folders") { chatsMenu }
                }
                .uiTestID("sidebar.heading.Folders")
            }
        }

        // Each chat once in the whole list: one shown under Pinned or in an open folder isn't repeated here, as the
        // list can't hold the same row (tag) twice while chats move between lists.
        let elsewhere = Set(app.pinned.map(\.id)).union(app.folderChats.values.joined().map(\.id))
        let groups = SidebarOrganization.dateGroups(app.sidebarChats, excluding: elsewhere, now: now)
        ForEach(groups) { group in
            Section(isExpanded: expandedBinding("date." + group.title)) {
                ForEach(group.chats) { chat in
                    SidebarChatRow(chat: chat, now: now)
                        .environment(\.uiTestScope, "sidebar.section.Chats")
                        #if os(macOS)
                        // A chat dropped on the chat list leaves its folder.
                        .dropDestination(for: String.self) { items, _ in leaveFolders(items) }
                        #endif
                }
            } header: {
                Text(group.title)
                    .uiTestID("sidebar.date.\(group.title)")
                    .contextMenu { chatsMenu }
            }
        }
        if groups.isEmpty, app.chatListStatus != .active {
            Section {
                Text(app.chatListStatus == .archived ? "No archived chats" : "No chats")
                    .foregroundStyle(Palette.secondaryStyle)
                    // The way back to the active chats when no date section shows.
                    .contextMenu { chatsMenu }
            }
        }
    }

    private func leaveFolders(_ items: [String]) -> Bool {
        let ids = SidebarDrag.chatIds(items)
        guard !ids.isEmpty else { return false }
        Task { for id in ids { await app.moveChat(id, toFolder: nil) } }
        return true
    }

    /// The chat list's options, as Open WebUI's Chats menu: which chats, and Mark all as read. In the Folders
    /// header's ⋯ menu and the date sections' context menu. Chats are always newest first by last activity.
    @ViewBuilder var chatsMenu: some View {
        PanelChoices(
            title: "Chats",
            selection: Binding(get: { app.chatListStatus }, set: { app.chatListStatus = $0 }),
            options: [("Active", .active), ("Archived", .archived), ("All", .all)]
        )
        MenuDivider()
        Button("Mark All as Read", systemImage: "checkmark") {
            Task { await app.markAllRead() }
        }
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

    var folderPromptIsRename: Bool {
        if case .rename = folderPrompt { true } else { false }
    }

    var folderPromptTitle: String {
        switch folderPrompt {
        case .rename: "Rename Folder"
        case .new(let parentId?): "New Folder in “\(app.folders.first { $0.id == parentId }?.name ?? "Folder")”"
        default: "New Folder"
        }
    }

    func startNewFolder(parentId: String?) {
        folderName = ""
        folderPrompt = .new(parentId: parentId)
    }

    func submitFolderPrompt() {
        let name = folderName
        switch folderPrompt {
        case .new(let parentId):
            Task { await app.createFolder(name: name, parentId: parentId) }
        case .rename(let folder):
            Task { await app.renameFolder(folder.id, to: name) }
        case nil:
            break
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
