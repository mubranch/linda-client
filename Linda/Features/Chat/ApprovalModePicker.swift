//
//  ApprovalModePicker.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

/// Open WebUI's Tool Permissions: how tool calls run in this chat (Full access, Auto, Ask for approval).
struct ApprovalModePicker: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look
    @AppStorage(ToolApprovalMode.storageKey) private var raw: String?

    private var mode: ToolApprovalMode { ToolApprovalMode.resolved(raw, autoEnabled: app.toolAutoReviewEnabled) }
    private var modes: [ToolApprovalMode] { [.full, .auto, .ask].filter { $0 != .auto || app.toolAutoReviewEnabled } }

    var body: some View {
        SystemMenu(edge: .above, width: 300, debugName: "approval") {
            Section("Tool Permissions") {
                ForEach(modes, id: \.self) { option in
                    MenuCheck(title: option.title, systemImage: option.icon, detail: option.detail, on: option == mode) { raw = option.rawValue }
                }
            }
        } panel: {
            PanelSectionLabel("Tool permissions")
            ForEach(modes, id: \.self) { option in
                Button { raw = option.rawValue } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: option.icon).font(.system(size: 14, weight: .light)).frame(width: 20).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title)
                            Text(option.detail).font(look.captionFont).foregroundStyle(Palette.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        if option == mode {
                            Image(systemName: "checkmark").font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.primaryStyle)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: mode.icon).font(.system(size: 12))
                Text(mode.shortTitle)
            }
            .foregroundStyle(mode == .full ? Palette.secondaryText : Palette.text)
        }
        .buttonStyle(HoverButtonStyle(inset: 6))
        .font(look.labelFont)
        .fixedSize()
        .hoverHighlight(padding: EdgeInsets(top: 5, leading: 8, bottom: 5, trailing: 8))
        .tip("Change tool permissions (\(mode.title))")
    }
}

