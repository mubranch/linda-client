//
//  SidebarSection.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// A small icon button in a section heading or a row, such as the Folders heading's +.
struct SidebarIconButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    init(_ title: String, systemImage: String, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
        }
        .buttonStyle(ChatBarButtonStyle(size: ChatBarButtonStyle.compactSize))
        .help(title)
        .accessibilityLabel(title)
    }
}

/// A heading's or row's ⋯ (or other icon) button that opens a panel menu.
struct SidebarMenuButton<Content: View>: View {
    let title: String
    var systemImage = "ellipsis"
    var debugName: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        PanelMenu(debugName: debugName) {
            content()
        } label: {
            Image(systemName: systemImage)
        }
        .menuStyle(.button)
        .buttonStyle(ChatBarButtonStyle(size: ChatBarButtonStyle.compactSize))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}
