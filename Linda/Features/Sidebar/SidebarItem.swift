//
//  SidebarItem.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

enum SidebarItem: Hashable {
    case newChat
    case automations
    case notifications
    case chat(String)
    /// A folder's page: its overview, chats and knowledge, with a chat bar that starts chats in it.
    case folder(String)

    /// The rows above the chats: New, Automations and Notifications (Open WebUI's bell). Chats and automations are found in Spotlight; the
    /// plugins, prompts and skills are in Settings, as in Open WebUI's Workspace and Admin Panel.
    static let defaultItems: [SidebarItem] = [.newChat, .automations, .notifications]

    var shortcut: KeyboardShortcut? {
        switch self {
        case .newChat:
            .init("n", modifiers: .command)
        default: nil
        }
    }

    var displayName: String? {
        switch self {
        case .newChat:
            "New"
        case .automations:
            "Automations"
        case .notifications:
            "Notifications"
        default: nil
        }
    }

    var symbol: String? {
        switch self {
        case .newChat:
            "plus"
        case .automations:
            "alarm"
        case .notifications:
            "bell"
        default: nil
        }
    }
}
