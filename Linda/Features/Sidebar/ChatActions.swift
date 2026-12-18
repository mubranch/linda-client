//
//  ChatActions.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// Rename, pin, move to a folder, fork, mark unread, archive and delete: shared by the sidebar and the chat title menu.
struct ChatActions: View {
    @Environment(AppModel.self) private var app
    let chatId: String
    let title: String
    var onRename: () -> Void

    var body: some View {
        #if os(macOS)
        // Open WebUI's split screen: this chat beside the one open, each with its own chat bar.
        if app.openSubAgents == .split(chatId) {
            Button("Close Split View", systemImage: "square.split.2x1") { app.toggleSplitChat(chatId) }
                .uiTestID("menu.splitView")
        } else if app.canSplit(chatId) {
            Button("Open in Split View", systemImage: "square.split.2x1") { app.toggleSplitChat(chatId) }
                .uiTestID("menu.splitView")
        }
        MenuDivider()
        #endif
        Button("Rename…", systemImage: "pencil", action: onRename)
        Button(app.isPinned(chatId) ? "Unpin" : "Pin", systemImage: app.isPinned(chatId) ? "pin.slash" : "pin") {
            Task { await app.togglePin(chatId) }
        }
        MoveToFolderMenu(chatId: chatId)
        Button("Fork", systemImage: "arrow.triangle.branch") { Task { await app.fork(chatId) } }
        if app.selection != .chat(chatId) {
            Button("Mark as Unread", systemImage: "circle.fill") { Task { await app.markUnread(chatId) } }
        }
        if app.chatSummary(chatId)?.archived == true {
            Button("Unarchive", systemImage: "archivebox") { Task { await app.archive(chatId) } }
        } else {
            Button("Archive", systemImage: "archivebox") { Task { await app.archive(chatId) } }
        }
        MenuDivider()
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.delete(chatId) } }
    }
}

/// Move to Folder: every folder, nested ones named with their parents, and out of its folder when in one.
struct MoveToFolderMenu: View {
    @Environment(AppModel.self) private var app
    let chatId: String

    var body: some View {
        if app.foldersAvailable, !app.folders.isEmpty {
            let current = app.folderId(ofChat: chatId)
            PanelSubmenu("Move to Folder", systemImage: "folder") {
                // Only folders this person may write: a shared folder they can only read takes no chats.
                ForEach(Self.paths(app.folders).filter { entry in app.folders.first { $0.id == entry.id }?.takesChats ?? true }) { entry in
                    let symbol = app.folders.first { $0.id == entry.id }?.symbol ?? "folder"
                    Button(entry.path, systemImage: entry.id == current ? "checkmark" : symbol) {
                        Task { await app.moveChat(chatId, toFolder: entry.id) }
                    }
                    .disabled(entry.id == current)
                }
                if current != nil || app.isProbablyInFolder(chatId) {
                    MenuDivider()
                    Button("Remove from Folder", systemImage: "folder.badge.minus") {
                        Task { await app.moveChat(chatId, toFolder: nil) }
                    }
                }
            }
        }
    }

    /// Folders in tree order, each named by its path ("Work › Clients").
    static func paths(_ folders: [ChatFolder]) -> [FolderPath] {
        let byId = Dictionary(folders.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return FolderNode.tree(folders).flattened().map { entry in
            var names = [entry.folder.name]
            var parent = entry.folder.parentId
            var seen: Set<String> = [entry.folder.id]
            while let id = parent, let folder = byId[id], seen.insert(id).inserted, names.count <= entry.depth {
                names.insert(folder.name, at: 0)
                parent = folder.parentId
            }
            return FolderPath(id: entry.folder.id, path: names.joined(separator: " › "))
        }
    }
}

struct FolderPath: Identifiable, Equatable {
    let id: String
    let path: String
}
