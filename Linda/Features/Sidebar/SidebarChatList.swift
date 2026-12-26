//
//  SidebarChatList.swift
//  Linda
//
//  The sidebar's chat and folder rows, laid out as Open WebUI 0.14's sidebar is: folders as a tree
//  with their chats inside, a Pinned group, and chats under date headings, each chat with an unread
//  or approval dot and its age.
//

import SwiftUI

/// What the rows ask the sidebar to do when it needs a dialog (names to type, a delete to confirm).
struct SidebarActions {
    var renameChat: (ChatSummary) -> Void = { _ in }
    var newFolder: (_ parentId: String?) -> Void = { _ in }
    var renameFolder: (ChatFolder) -> Void = { _ in }
    var deleteFolder: (ChatFolder) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var sidebarActions = SidebarActions()
}

/// A chat or a folder dragged in the sidebar travels as this text, so other dropped text isn't taken for one.
enum SidebarDrag {
    static let prefix = "linda-chat:"
    static let folderPrefix = "linda-folder:"
    static func payload(_ chatId: String) -> String { prefix + chatId }
    static func folderPayload(_ folderId: String) -> String { folderPrefix + folderId }
    static func chatIds(_ items: [String]) -> [String] { ids(items, prefix) }
    static func folderIds(_ items: [String]) -> [String] { ids(items, folderPrefix) }
    private static func ids(_ items: [String], _ prefix: String) -> [String] {
        items.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }.filter { !$0.isEmpty }
    }

    /// Chats and folders dropped where no folder is: the chats leave their folders, the folders go to the top.
    @MainActor static func dropOutside(_ items: [String], app: AppModel) -> Bool {
        let chats = chatIds(items)
        let folders = folderIds(items).filter { app.canMoveFolder($0, toParent: nil) }
        guard !chats.isEmpty || !folders.isEmpty else { return false }
        Task {
            for id in chats { await app.moveChat(id, toFolder: nil) }
            for id in folders { await app.moveFolder(id, toParent: nil) }
        }
        return true
    }
}

// MARK: - Chat row

struct SidebarChatRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.sidebarActions) private var actions
    let chat: ChatSummary
    var now: Date = .now

    private var dot: SidebarChatDot.Kind? {
        if chat.pendingApproval == true { return .approval }
        return app.isUnread(chat) ? .unread : nil
    }

    var body: some View {
        // A title made from a message that mentions a skill reads `$Name`, not the raw `<$id|Name>`.
        let title = SkillMentions.readable(chat.title)
        let age = SidebarOrganization.shortAge(of: chat.updatedDate, now: now)
        let isWorking = app.isWorking(chat.id)
        // An unread or approval dot before the title, only on a row that has one (the others stay flush left); on
        // the right the spinner while it works, else the age.
        HStack(spacing: 6) {
            if let dot, !isWorking {
                SidebarChatDot(kind: dot)
            }
            Text(title)
                .lineLimit(1)
                .sidebarRowText()
            Spacer(minLength: 4)
            // No ⋯ button on the row: its menu is the row's right-click menu (he asked for the buttons to go).
            status(isWorking: isWorking, age: age)
        }
        // A row's title, dot and status change at once, never animated: a section folding or opening animates the
        // list, and a row view the list hands to another chat (or a chat renamed or set working) during it faded
        // the old title, dot and age into the new title and spinner, and could stay drawn half one, half the other.
        .transaction { $0.animation = nil }
        .tag(SidebarItem.chat(chat.id))
        .themedSidebarRow(.chat(chat.id))
        .uiTestID("sidebar.chat.\(chat.id)")
        .iconContextMenu {
            // A right-click on one of several picked chats acts on them all.
            if app.sidebarPicked.count > 1, app.sidebarPicked.contains(chat.id) {
                let ids = Array(app.sidebarPicked)
                Button("Archive \(ids.count) Chats", systemImage: "archivebox") { Task { await app.archive(ids) } }
                    .disabled(ids.allSatisfy { app.isArchived($0) })
                Divider()
                Button("Delete \(ids.count) Chats…", systemImage: "trash", role: .destructive) { app.deleteAskMany = ids }
                    .uiTestID("menu.deleteMany")
            } else {
                ChatActions(chatId: chat.id, title: chat.title, onRename: { actions.renameChat(chat) })
            }
        }
        #if os(macOS)
        .draggable(SidebarDrag.payload(chat.id)) {
            Label(title, systemImage: "bubble.left")
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .help(title)
        #else
        // No full swipe: it would delete the chat on the server at once, with no way back.
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                app.deleteAsk = chat.id
            }
            Button(chat.archived == true ? "Unarchive" : "Archive", systemImage: "archivebox") {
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
            .tint(.gray)
        }
        #endif
    }

    @ViewBuilder private func status(isWorking: Bool, age: String) -> some View {
        if isWorking {
            SidebarWorkingIndicator().uiTestID("sidebar.working")
        } else {
            // The Mac's rows show no age: the day headings already say when.
            #if !os(macOS)
            SidebarAgeText(text: age)
            #endif
        }
    }
}

/// How many chats in a folder are unread, as Open WebUI counts them.
struct SidebarUnreadBadge: View {
    let count: Int

    var body: some View {
        Text(SidebarOrganization.badge(count))
            .textRole(.title)
            .monospacedDigit()
            .foregroundStyle(SidebarChatDot.unreadColor)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(SidebarChatDot.unreadColor.opacity(0.12), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .fixedSize()
            .help("Unread or waiting for approval")
            .accessibilityLabel("\(count) unread")
    }
}

// MARK: - Folders

/// A folder, and while it's open its subfolders and its chats, as in Open WebUI's sidebar. Its row is picked as
/// any other row is, which opens the folder's page; the chevron opens and closes it in place.
struct SidebarFolderRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.sidebarActions) private var actions
    let node: FolderNode
    var now: Date = .now

    private var isExpanded: Binding<Bool> {
        Binding(get: { node.folder.isExpanded }, set: { app.setFolderExpanded(node.id, $0) })
    }

    /// Its chats, but a pinned one shows under Pinned only: a row can be in the list once.
    private var chats: [ChatSummary] { (app.folderChats[node.id] ?? []).filter { !app.isPinned($0.id) } }

    var body: some View {
        DisclosureGroup(isExpanded: isExpanded) {
            ForEach(node.children) { SidebarFolderRow(node: $0, now: now) }
            ForEach(chats) { SidebarChatRow(chat: $0, now: now).environment(\.uiTestScope, "sidebar.folder.\(node.id)") }
        } label: {
            HStack(spacing: 6) {
                Label {
                    Text(node.folder.name).lineLimit(1).sidebarRowText()
                } icon: {
                    Image(systemName: node.folder.symbol)
                }
                Spacer(minLength: 4)
                if node.folder.unreadCount > 0 {
                    SidebarUnreadBadge(count: node.folder.unreadCount)
                }
            }
            .contentShape(Rectangle())
            // As a chat row: its name and badge change at once, never faded into each other while the list animates.
            .transaction { $0.animation = nil }
            .tag(SidebarItem.folder(node.id))
            .themedSidebarRow(.folder(node.id))
            #if os(iOS)
            // The iPhone's list opens and closes a folder from its chevron; a tap on the name opens its page.
            .onTapGesture { app.openFolder(node.id) }
            #endif
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the folder's page")
            .iconContextMenu { FolderActions(folder: node.folder) }
            .uiTestID("sidebar.folderRow.\(node.id)")
            #if os(macOS)
            .draggable(SidebarDrag.folderPayload(node.id)) {
                Label(node.folder.name, systemImage: node.folder.symbol)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            }
            .dropDestination(for: String.self) { items, _ in drop(items) }
            .help(node.folder.name)
            #endif
        }
        .uiTestID("sidebar.folder.\(node.id)")
    }

    /// Chats and folders dropped on a folder move into it, and the folder opens to show them.
    private func drop(_ items: [String]) -> Bool {
        let chats = node.folder.takesChats ? SidebarDrag.chatIds(items) : []
        let folders = SidebarDrag.folderIds(items).filter { app.canMoveFolder($0, toParent: node.id) }
        guard !chats.isEmpty || !folders.isEmpty else { return false }
        if !node.folder.isExpanded { app.setFolderExpanded(node.id, true) }
        Task {
            for id in chats { await app.moveChat(id, toFolder: node.id) }
            for id in folders { await app.moveFolder(id, toParent: node.id) }
        }
        return true
    }
}

/// A folder's context menu.
struct FolderActions: View {
    @Environment(AppModel.self) private var app
    @Environment(\.sidebarActions) private var actions
    let folder: ChatFolder

    var body: some View {
        let offered = folder.actions
        if folder.takesChats {
            Button("New Chat in Folder", systemImage: "square.and.pencil") { app.newChat(inFolder: folder.id) }
        }
        Button("Folder Settings…", systemImage: "gearshape") { app.openFolderSettings(folder.id) }
            .uiTestID("menu.folderSettings")
        MenuDivider()
        if offered.contains(.newSubfolder) {
            Button("New Subfolder…", systemImage: "folder.badge.plus") { actions.newFolder(folder.id) }
        }
        if offered.contains(.rename) {
            Button("Rename…", systemImage: "pencil") { actions.renameFolder(folder) }
        }
        MoveFolderMenu(folder: folder)
        Button("Mark All as Read", systemImage: "checkmark") { Task { await app.markFolderRead(folder.id) } }
            .disabled(folder.unreadCount == 0)
        if offered.contains(.delete) {
            MenuDivider()
            Button("Delete…", systemImage: "trash", role: .destructive) { actions.deleteFolder(folder) }
        }
    }
}

/// Where a folder can go: into another of the person's folders, or out to the top, as Open WebUI's Move.
struct MoveFolderMenu: View {
    @Environment(AppModel.self) private var app
    let folder: ChatFolder

    var body: some View {
        let targets = MoveToFolderMenu.paths(app.folders).filter { app.canMoveFolder(folder.id, toParent: $0.id) }
        if !folder.isShared, !targets.isEmpty || folder.parentId != nil {
            PanelSubmenu("Move to Folder", systemImage: "folder") {
                ForEach(targets) { entry in
                    Button(entry.path, systemImage: "folder") { Task { await app.moveFolder(folder.id, toParent: entry.id) } }
                }
                if folder.parentId != nil {
                    if !targets.isEmpty { MenuDivider() }
                    Button("Move to Top Level", systemImage: "arrow.up.to.line") { Task { await app.moveFolder(folder.id, toParent: nil) } }
                }
            }
        }
    }
}
