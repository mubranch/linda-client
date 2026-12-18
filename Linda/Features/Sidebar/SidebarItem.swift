//
//  SidebarItem.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

enum SidebarItem: Hashable {
    case newChat
    case search
    case library
    case automations
    case chat(String)

    /// The rows above the chats: New and Library. Search is the sidebar's search field (⌘K still opens the Search palette); the
    /// plugins, prompts and skills are in Settings, as in Open WebUI's Workspace and Admin Panel.
    static let defaultItems: [SidebarItem] = [.newChat, .library, .automations]

    var shortcut: KeyboardShortcut? {
        switch self {
        case .newChat:
            .init("n", modifiers: .command)
        case .search:
            .init("k", modifiers: .command)
        default: nil
        }
    }

    var displayName: String? {
        switch self {
        case .newChat:
            "New"
        case .search:
            "Search"
        case .library:
            "Library"
        case .automations:
            "Automations"
        default: nil
        }
    }

    var symbol: String? {
        switch self {
        case .newChat:
            "plus"
        case .search:
            "magnifyingglass"
        case .library:
            "square.stack"
        case .automations:
            "alarm"
        default: nil
        }
    }
}
