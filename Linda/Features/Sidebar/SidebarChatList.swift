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

/// A chat dragged in the sidebar travels as this text, so other dropped text isn't taken for a chat.
enum SidebarDrag {
    static let prefix = "linda-chat:"
    static func payload(_ chatId: String) -> String { prefix + chatId }
    static func chatIds(_ items: [String]) -> [String] {
        items.compactMap { $0.hasPrefix(prefix) ? String($0.dropFirst(prefix.count)) : nil }.filter { !$0.isEmpty }
    }
}

// MARK: - Chat row

struct SidebarChatRow: View {
    @Environment(AppModel.self) private var app
    @Environment(\.sidebarActions) private var actions
    let chat: ChatSummary
    var now: Date = .now
    #if os(macOS)
    @State private var hover = SidebarRowHover()
    #endif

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
        // the right the spinner while it works, else the age (on the Mac the ⋯ menu under the pointer).
        HStack(spacing: 6) {
            if let dot, !isWorking {
                SidebarChatDot(kind: dot)
            }
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            #if os(macOS)
            if hover.showsMenuButton {
                SidebarMenuButton(title: "More", debugName: "chat", onOpenChange: { hover.menuOpen = $0 }) {
                    ChatActions(chatId: chat.id, title: chat.title, onRename: { actions.renameChat(chat) })
                }
                .frame(height: 14)
            } else {
                status(isWorking: isWorking, age: age)
            }
            #else
            status(isWorking: isWorking, age: age)
            #endif
        }
        // A row's title, dot and status change at once, never animated: a section folding or opening animates the
        // list, and a row view the list hands to another chat (or a chat renamed or set working) during it faded
        // the old title, dot and age into the new title and spinner, and could stay drawn half one, half the other.
        .transaction { $0.animation = nil }
        .tag(SidebarItem.chat(chat.id))
        .themedSidebarRow(.chat(chat.id))
        .uiTestID("sidebar.chat.\(chat.id)")
        .contextMenu {
            ChatActions(chatId: chat.id, title: chat.title, onRename: { actions.renameChat(chat) })
        }
        #if os(macOS)
        .sidebarRowHover($hover)
        .draggable(SidebarDrag.payload(chat.id)) {
            Label(title, systemImage: "bubble.left")
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8))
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
            .tint(.orange)
        }
        #endif
    }

    @ViewBuilder private func status(isWorking: Bool, age: String) -> some View {
        if isWorking {
            SidebarWorkingIndicator().uiTestID("sidebar.working")
        } else {
            SidebarAgeText(text: age)
        }
    }
}

/// How many chats in a folder are unread, as Open WebUI counts them.
struct SidebarUnreadBadge: View {
    let count: Int

    var body: some View {
        Text(SidebarOrganization.badge(count))
            .font(.caption2)
            .fontWeight(.semibold)
            .monospacedDigit()
            .foregroundStyle(SidebarChatDot.unreadColor)
            .padding(.horizontal, 4)
            .frame(minWidth: 16, minHeight: 16)
            .background(SidebarChatDot.unreadColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            .fixedSize()
            .help("Unread or waiting for approval")
            .accessibilityLabel("\(count) unread")
    }
}

// MARK: - Folders

/// A folder, and while it's open its subfolders and its chats.
struct SidebarFolderRow: View {
    @Environment(AppModel.self) private var app
    let node: FolderNode
    var now: Date = .now
    #if os(macOS)
    @State private var hover = SidebarRowHover()
    #endif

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
                    Text(node.folder.name).lineLimit(1)
                } icon: {
                    // The label colour, set on the icon: the sidebar list tints row icons with the accent.
                    Image(systemName: node.folder.symbol).foregroundStyle(Palette.primary)
                }
                Spacer(minLength: 4)
                if node.folder.unreadCount > 0 {
                    SidebarUnreadBadge(count: node.folder.unreadCount)
                }
                #if os(macOS)
                if hover.showsMenuButton {
                    SidebarMenuButton(title: "Folder actions", onOpenChange: { hover.menuOpen = $0 }) {
                        FolderActions(folder: node.folder)
                    }
                        .frame(height: 14)
                }
                #endif
            }
            .contentShape(Rectangle())
            // As a chat row: its name and badge change at once, never faded into each other while the list animates.
            .transaction { $0.animation = nil }
            .contextMenu { FolderActions(folder: node.folder) }
            .uiTestID("sidebar.folderRow.\(node.id)")
            #if os(macOS)
            .sidebarRowHover($hover)
            .dropDestination(for: String.self) { items, _ in drop(items) }
            #endif
        }
        .uiTestID("sidebar.folder.\(node.id)")
    }

    /// Chats dropped on a folder move into it, and the folder opens to show them.
    private func drop(_ items: [String]) -> Bool {
        let ids = SidebarDrag.chatIds(items)
        guard !ids.isEmpty, node.folder.takesChats else { return false }
        if !node.folder.isExpanded { app.setFolderExpanded(node.id, true) }
        Task { for id in ids { await app.moveChat(id, toFolder: node.id) } }
        return true
    }
}

/// A folder's ⋯ menu and context menu.
struct FolderActions: View {
    @Environment(AppModel.self) private var app
    @Environment(\.sidebarActions) private var actions
    let folder: ChatFolder

    var body: some View {
        let offered = folder.actions
        if offered.contains(.newSubfolder) {
            Button("New Subfolder…", systemImage: "folder.badge.plus") { actions.newFolder(folder.id) }
        }
        if offered.contains(.rename) {
            Button("Rename…", systemImage: "pencil") { actions.renameFolder(folder) }
        }
        Button("Mark All as Read", systemImage: "checkmark") { Task { await app.markFolderRead(folder.id) } }
            .disabled(folder.unreadCount == 0)
        if offered.contains(.delete) {
            MenuDivider()
            Button("Delete…", systemImage: "trash", role: .destructive) { actions.deleteFolder(folder) }
        }
    }
}
