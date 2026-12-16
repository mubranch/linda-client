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
    case plugins
    case chat(String)

    static let defaultItems: [SidebarItem] = [
        .newChat, .search, .plugins
    ]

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
        case .plugins:
            "Plugins"
        default: nil
        }
    }

    var symbol: String? {
        switch self {
        case .newChat:
            "plus"
        case .search:
            "magnifyingglass"
        case .plugins:
            "poweroutlet.type.b"
        default: nil
        }
    }
}
