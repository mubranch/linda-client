//
//  AccountMenu.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// The signed-in account at the foot of the sidebar. On the Mac it opens `AccountMenu` above it;
/// on iPhone and iPad it's a menu.
struct AccountButton: View {
    @Environment(AppModel.self) private var app
    @Binding var isPresented: Bool

    var body: some View {
        #if os(macOS)
        Button(action: {
            isPresented.toggle()
        }) {
            label
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .hoverEffect()
                .clipShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Account menu")
        #else
        Menu {
            Section(app.user?.email ?? "") {
                Button("Settings", systemImage: "gearshape") { app.openSettings() }
                Button("Server", systemImage: "server.rack") { app.openSettings(.server) }
            }
            Button("Log Out", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                Task { await app.signOut() }
            }
        } label: {
            label
        }
        .accessibilityLabel("Account menu")
        #endif
    }

    var label: some View {
        HStack(spacing: 10) {
            Text(String(app.user?.name.prefix(1) ?? "?"))
                .textRole(.title)
                .foregroundStyle(Palette.canvasStyle)
                .frame(width: 28, height: 28)
                .background(Palette.primary.opacity(0.75), in: Circle())
            Text(app.user?.name ?? "")
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

#if os(macOS)
/// The menu that opens above the account row, like the reference app's.
struct AccountMenu: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(app.user?.email ?? "")
                .font(look.sidebarCaptionFont).foregroundStyle(Palette.secondaryText)
                .lineLimit(1)
                .padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
            item("Settings", icon: "gearshape", shortcut: "⌘,") { app.openSettings() }
            item(app.serverURL?.host() ?? "Server", icon: "server.rack") { app.openSettings(.server) }
            Divider().padding(.horizontal, 10).padding(.vertical, 4)
            item("Log out", icon: "rectangle.portrait.and.arrow.right") { Task { await app.signOut() } }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.canvas, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.composerBorder.opacity(0.7), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        .onExitCommand { isPresented = false }
    }

    private func item(_ title: String, icon: String, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
        Button {
            isPresented = false
            action()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).fontWeight(.light).frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 8)
                if let shortcut {
                    Text(shortcut).font(look.sidebarCaptionFont).foregroundStyle(Palette.secondaryText)
                }
            }
            .font(look.sidebarFont)
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverHighlight(cornerRadius: Radius.control)
    }
}
#endif
