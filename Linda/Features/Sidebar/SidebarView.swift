//
//  SidebarView.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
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

    enum FolderPrompt: Equatable {
        case new(parentId: String?)
        case rename(ChatFolder)
    }

    var body: some View {
        content
            // The sidebar stays neutral: its icons and row actions do not take the accent.
            .tint(Look.neutralTint)
            #if os(macOS)
            // Settings: a gear floating over the sidebar's bottom left corner (also ⌘,). The account's name, server
            // and Log out are in Settings. The list scrolls under it.
            .overlay(alignment: .bottomLeading) {
                // The symbol size of the title bar's buttons (17 pt, measured against the chat's gear there), in a
                // round button of their height; the control's size alone draws it smaller.
                Button { app.openSettings() } label: {
                    Image(systemName: "gearshape").font(.system(size: 17)).frame(width: 16, height: 16)
                }
                    .accessibilityLabel("Settings")
                    .modifier(FloatingGlassButton())
                    .help("Open settings (⌘,)")
                    .uiTestID("toolbar.settings")
                    .padding(12)
            }
            #endif
            .navigationTitle("Linda")
            .toolbar {
                #if os(macOS)
                // While the sidebar shows, Back and Forward sit in its part of the title bar. Hidden, the
                // sidebar keeps only a sliver of title bar beside its button, so MainView moves them out.
                if !sidebarHidden {
                    BackForwardItems()
                    // New Chat and New Folder behind one +, in the sidebar's part of the title bar: the list has no
                    // New row and the section headers carry no buttons.
                    ToolbarItem {
                        Menu("New", systemImage: "plus") {
                            Button("New Chat", systemImage: "square.and.pencil") { app.newChat() }
                            if app.foldersAvailable {
                                Button("New Folder", systemImage: "folder.badge.plus") { startNewFolder(parentId: nil) }
                            }
                        }
                        .menuIndicator(.hidden)
                        .help("Create new chat or folder")
                        .uiTestID("sidebar.newMenu")
                    }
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
                Text("Its subfolders are deleted too. Their chats aren't: they move to Recents.")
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
        listBody(now: now)
        .listStyle(.sidebar)
        #if !os(macOS)
        .listSectionSpacing(20)
        #else
        .environment(\.defaultMinListHeaderHeight, 24)
        // Rows in the chat's own text size and weight, so the sidebar and the chat read as one page. Their color
        // is the list's own.
        .font(look.sidebarFont)
        #endif
        .themedSidebar()
        #if os(iOS)
        .refreshable { await app.refreshAll() }
        #endif
    }

    @ViewBuilder private func listBody(now: Date) -> some View {
        #if os(macOS)
        // Several chats can be picked together (⌘-click, Shift-click) for the context menu's Archive and Delete, and
        // the Delete key. The open chat stays open while more than one is picked.
        List(selection: Binding<Set<SidebarItem>>(
            get: {
                app.sidebarPicked.count > 1 ? Set(app.sidebarPicked.map { SidebarItem.chat($0) }) : Set([listSelection].compactMap { $0 })
            },
            set: { picked in
                let chats = picked.compactMap { item -> String? in if case .chat(let id) = item { id } else { nil } }
                if picked.count > 1, chats.count > 1 {
                    app.sidebarPicked = Set(chats)
                } else if let one = picked.count == 1 ? picked.first : chats.first.map({ .chat($0) }) {
                    app.sidebarPicked = []
                    // A row clicked opens in the main column, which is then the one in use.
                    app.splitFocused = false
                    app.selection = one
                }
            }
        )) {
            Section { defaultItems }
            sections(now: now)
        }
        .onChange(of: app.selection) { app.sidebarPicked = [] }
        .onDeleteCommand {
            if app.sidebarPicked.count > 1 {
                app.deleteAskMany = Array(app.sidebarPicked)
            } else if case .chat(let id)? = app.selection {
                app.deleteAsk = id
            } else if case .folder(let id)? = app.selection, let folder = app.folders.first(where: { $0.id == id }),
                      folder.actions.contains(.delete) {
                // Delete on a picked folder asks first, as on a chat.
                deletingFolder = folder
            }
        }
        #else
        List(selection: Binding(get: { listSelection }, set: { app.selection = $0 })) {
            Section { defaultItems }
            sections(now: now)
        }
        #endif
    }

    /// What the list shows as picked: New Chat while nothing is.
    private var listSelection: SidebarItem? {
        #if os(iOS)
        // On a phone a new chat that just got its id still reads as New Chat: a changed pick makes the collapsed
        // split view push the page again, which took the text field away while the next message was being typed.
        if sizeClass == .compact, let saved = app.savedDraftId, app.selection == .chat(saved) { return .newChat }
        return app.selection
        #else
        return app.openSubAgents?.isSplit == true ? app.sidebarShown : (app.selection ?? .newChat)
        #endif
    }

    // MARK: Items

    /// Rows the Mac's list leaves out: New Chat is in the toolbar's + menu (and ⌘N).
    static func hidden(_ item: SidebarItem) -> Bool {
        #if os(macOS)
        item == .newChat
        #else
        false
        #endif
    }

    var defaultItems: some View {
        // Automations only when the server lets this account use them; Notifications only when the server has them on.
        ForEach(SidebarItem.defaultItems.filter {
            ($0 != .automations || !app.automations.unavailable) && ($0 != .notifications || app.notificationsAvailable) && !Self.hidden($0)
        }, id: \.self) { item in
            // The list's own badge: the notifications not seen yet, and nothing at zero.
            SidebarDestinationRow(item: item, badge: item == .notifications ? app.inbox.count : 0)
        }
        .task(id: app.user?.id) { if app.user != nil, !app.automations.loaded { await app.automations.refresh(api: app.api) } }
    }

    @ViewBuilder func sections(now: Date) -> some View {
        // No folders, no Folders section: an empty heading is only noise (New Folder is in the toolbar's + menu).
        if app.foldersAvailable, !app.folders.isEmpty {
            Section(isExpanded: expandedBinding("folders")) {
                ForEach(FolderNode.tree(app.folders)) { node in
                    SidebarFolderRow(node: node, now: now)
                        .environment(\.uiTestScope, "sidebar.section.Folders")
                }
            } header: {
                // A plain section header, as the date sections: New Folder and the chat list's options (which chats
                // it shows, Mark All as Read) are in its context menu.
                Text("Folders")
                    .sidebarSectionGap()
                    .iconContextMenu {
                        Button("New Folder…", systemImage: "folder.badge.plus") { startNewFolder(parentId: nil) }
                        MenuDivider()
                        chatsMenu
                    }
                    #if os(macOS)
                    // A folder dropped on the heading leaves its parent for the top.
                    .dropDestination(for: String.self) { items, _ in SidebarDrag.dropOutside(items, app: app) }
                    #endif
                .uiTestID("sidebar.heading.Folders")
            }
        }

        if !app.pinned.isEmpty {
            Section(isExpanded: expandedBinding("pinned")) {
                ForEach(app.pinnedChats) { SidebarChatRow(chat: $0, now: now).environment(\.uiTestScope, "sidebar.pinned") }
            } header: {
                Text("Pinned").sidebarSectionGap().uiTestID("sidebar.heading.Pinned")
            }
        }

        // Each chat once in the whole list: one shown under Pinned or in an open folder isn't repeated here, as the
        // list can't hold the same row (tag) twice while chats move between lists.
        let elsewhere = Set(app.pinned.map(\.id)).union(app.folderChats.values.joined().map(\.id))
        // One list, newest first, with no date headings (Today, Yesterday…): each row shows its own age.
        let groups = SidebarOrganization.dateGroups(app.sidebarChats, excluding: elsewhere, now: now)
        let chats = groups.flatMap(\.chats)
        if !chats.isEmpty {
            Section(isExpanded: expandedBinding("chats")) {
                ForEach(chats) { chat in
                    SidebarChatRow(chat: chat, now: now)
                        .environment(\.uiTestScope, "sidebar.section.Chats")
                        #if os(macOS)
                        // A chat dropped on the chat list leaves its folder, and a folder its parent.
                        .dropDestination(for: String.self) { items, _ in SidebarDrag.dropOutside(items, app: app) }
                        #endif
                }
            } header: {
                Text("Recents")
                    .sidebarSectionGap()
                    .uiTestID("sidebar.heading.Recents")
                    .iconContextMenu {
                        // With no folders the Folders heading is hidden, so New Folder is offered here as well.
                        if app.foldersAvailable {
                            Button("New Folder…", systemImage: "folder.badge.plus") { startNewFolder(parentId: nil) }
                            MenuDivider()
                        }
                        chatsMenu
                    }
            }
        }
        if groups.isEmpty, app.chatListStatus != .active {
            Section {
                Text(app.chatListStatus == .archived ? "No archived chats" : "No chats")
                    .foregroundStyle(Palette.secondaryStyle)
                    // The way back to the active chats when no date section shows.
                    .iconContextMenu { chatsMenu }
            }
        }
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

/// One of the rows above the chats (Automations, Notifications): its symbol and name, and a count at
/// its end as the list draws badges, which shows nothing at zero.
struct SidebarDestinationRow: View {
    let item: SidebarItem
    var badge = 0

    var body: some View {
        if let symbol = item.symbol, let displayName = item.displayName {
            Label {
                Text(displayName).sidebarRowText()
            } icon: {
                Image(systemName: symbol)
            }
            .badge(badge)
            .tag(item)
            .themedSidebarRow(item)
            .uiTestID("sidebar.\(item)")
        }
    }
}

extension EnvironmentValues {
    /// The window's sidebar column is collapsed.
    @Entry var sidebarHidden = false
}

#if os(macOS)

/// Back and Forward as toolbar items of their own, which the system draws as one pair, then the system's gap, so
/// the next item keeps a glass shape of its own. The toolbar adds and removes them, so it lays itself out again.
struct BackForwardItems: ToolbarContent {
    @Environment(AppModel.self) private var app
    var placement: ToolbarItemPlacement = .automatic
    /// The system's gap after the pair, where another item follows it.
    var gapAfter = true

    var body: some ToolbarContent {
        // Each shows only while there is somewhere to go: a toolbar button is never greyed out.
        if app.canGoBack {
            ToolbarItem(placement: placement) {
                Button(action: { app.goBack() }) { Image(systemName: "chevron.left") }
                    .help("Go back (⌘[)")
                    .accessibilityLabel("Back")
                    .uiTestID("toolbar.back")
            }
        }
        if app.canGoForward {
            ToolbarItem(placement: placement) {
                Button(action: { app.goForward() }) { Image(systemName: "chevron.right") }
                    .help("Go forward (⌘])")
                    .accessibilityLabel("Forward")
                    .uiTestID("toolbar.forward")
            }
        }
        if gapAfter, app.canGoBack || app.canGoForward { ToolbarGap() }
    }
}
#endif

extension View {
    /// 20 points between a sidebar section's last row and the next section's heading. The iPhone's list takes it as
    /// `listSectionSpacing`; the Mac's has no such setting, so its headings are 5 points taller (24, with the list's
    /// `defaultMinListHeaderHeight`) and keep their text where it was above the rows.
    func sidebarSectionGap() -> some View {
        #if os(macOS)
        // 12 pt in the secondary text color: the system's header (11 pt semibold, faint) was hard to read.
        modifier(SidebarSectionFont()).foregroundStyle(Palette.secondaryText).textCase(nil)
            .padding(.bottom, 2.5).frame(height: 24, alignment: .bottom)
        #else
        self
        #endif
    }
}

#if os(macOS)
/// A round floating button as the system draws them: glass on macOS 26 and later, a bordered circle before.
private struct FloatingGlassButton: ViewModifier {
    func body(content: Content) -> some View {
        // Clear glass with the text's color: the app's accent tints glass solid, and this button is not an
        // accent of anything (he asked for it not to take the accent color).
        if #available(macOS 26.0, *) {
            content.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.extraLarge)
                .tint(nil).foregroundStyle(Palette.text)
        } else {
            content.buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.extraLarge)
                .tint(nil).foregroundStyle(Palette.text)
        }
    }
}
#endif

/// The sidebar's section labels: 12 pt in the app's text font.
private struct SidebarSectionFont: ViewModifier {
    @Environment(Look.self) private var look
    func body(content: Content) -> some View { content.font(look.sidebarSectionFont) }
}
