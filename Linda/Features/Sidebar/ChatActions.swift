//
//  ChatActions.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// Rename, pin, fork, archive and delete: shared by the sidebar and the chat title menu.
struct ChatActions: View {
    @Environment(AppModel.self) private var app
    let chatId: String
    let title: String
    var onRename: () -> Void

    var body: some View {
        Button("Rename…", systemImage: "pencil", action: onRename)
        Button(app.isPinned(chatId) ? "Unpin" : "Pin", systemImage: app.isPinned(chatId) ? "pin.slash" : "pin") {
            Task { await app.togglePin(chatId) }
        }
        Button("Fork", systemImage: "arrow.triangle.branch") { Task { await app.fork(chatId) } }
        Button("Archive", systemImage: "archivebox") { Task { await app.archive(chatId) } }
        MenuDivider()
        Button("Delete", systemImage: "trash", role: .destructive) { Task { await app.delete(chatId) } }
    }
}
