//
//  SidebarLabelStyle.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// The small spinner on a sidebar chat that is working, sized to the row's trailing button.
struct SidebarWorkingIndicator: View {
    var body: some View {
        ProgressView()
            .controlSize(.mini)
            .help("Working")
            .accessibilityLabel("Working")
    }
}

/// A chat's short age at the end of its row, as Open WebUI shows it ("7h", "2w").
struct SidebarAgeText: View {
    let text: String

    var body: some View {
        Text(text)
            .textRole(.small)
            .monospacedDigit()
            .foregroundStyle(Palette.tertiaryStyle)
            .lineLimit(1)
            .fixedSize()
            .accessibilityHidden(true)
    }
}

/// The dot before a chat's title: blue when it has news, yellow while a tool call waits for approval.
struct SidebarChatDot: View {
    enum Kind { case unread, approval }
    let kind: Kind
    /// Open WebUI's sky blue for unread.
    static let unreadColor = Color(red: 0.05, green: 0.65, blue: 0.91)

    var body: some View {
        Circle()
            .fill(kind == .approval ? Color.yellow : Self.unreadColor)
            .frame(width: 7, height: 7)
            .help(kind == .approval ? "Waiting for approval" : "Unread")
            .accessibilityLabel(kind == .approval ? "Waiting for approval" : "Unread")
            .uiTestID(kind == .approval ? "sidebar.approvalDot" : "sidebar.unreadDot")
    }
}

/// A sidebar row's title in the chat's own text (font, size and weight). Its color is the list's own, as is a
/// picked row's: Linda sets only the tint (he said not to manipulate color by hand).
/// Set on the title itself: the Mac's sidebar list gives its rows the system's font whatever the list is given.
private struct SidebarRowText: ViewModifier {
    @Environment(Look.self) private var look

    func body(content: Content) -> some View {
        #if os(macOS)
        content
            .font(look.sidebarFont)
        #else
        content
        #endif
    }
}

extension View {
    func sidebarRowText() -> some View { modifier(SidebarRowText()) }
}
