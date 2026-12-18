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
    var onOpenChange: (Bool) -> Void = { _ in }
    @ViewBuilder var content: () -> Content

    var body: some View {
        PanelMenu(debugName: debugName, onOpenChange: onOpenChange) {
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

#if os(macOS)
/// Hover for a row that shows a ⋯ menu button only under the pointer: it goes on at once and off a moment after the
/// pointer leaves, so the pointer can reach the button (and the menu below it) without the button vanishing on the way,
/// and it stays on while that menu is open, since taking the button away closes its menu.
struct SidebarRowHover {
    static let lingerDelay: Duration = .milliseconds(400)

    private(set) var pointerInside = false
    var menuOpen = false
    private(set) var lingering = false

    var showsMenuButton: Bool { pointerInside || lingering || menuOpen }

    /// The pointer entered or left; returns true when the caller should start the linger delay.
    mutating func pointer(inside: Bool) -> Bool {
        pointerInside = inside
        if inside { lingering = false; return false }
        lingering = true
        return true
    }

    /// The linger delay ran out without the pointer coming back.
    mutating func lingerEnded() { if !pointerInside { lingering = false } }
}

extension View {
    /// Tracks `hover` for a row with a ⋯ button (see `SidebarRowHover`).
    func sidebarRowHover(_ hover: Binding<SidebarRowHover>) -> some View {
        modifier(SidebarRowHoverModifier(hover: hover))
    }
}

private struct SidebarRowHoverModifier: ViewModifier {
    @Binding var hover: SidebarRowHover
    @State private var linger: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.onHover { inside in
            linger?.cancel()
            guard hover.pointer(inside: inside) else { return }
            linger = Task { @MainActor in
                try? await Task.sleep(for: SidebarRowHover.lingerDelay)
                guard !Task.isCancelled else { return }
                hover.lingerEnded()
            }
        }
    }
}
#endif
