//
//  SidebarLabelStyle.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

struct SidebarSectionHeadingStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .modifier(HoverStyle())
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct SidebarTextStyle<Trailing: View>: ViewModifier {
    let isSelected: Bool
    var trailing: Trailing
    @State var isHovered = false

    init(isSelected: Bool) where Trailing == EmptyView {
        self.isSelected = isSelected
        self.trailing = EmptyView()
    }

    init(isSelected: Bool, @ViewBuilder trailing: () -> Trailing) {
        self.isSelected = isSelected
        self.trailing = trailing()
    }

    var showsTrailing: Bool { isHovered || isSelected }

    func body(content: Content) -> some View {
        // The trailing control sits in an overlay so it never sets the row's height:
        // hovered, selected and plain rows all take the space of their text alone.
        content
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, showsTrailing ? ChatBarButtonStyle.size + 4 : 0)
            .overlay(alignment: .trailing) {
                if showsTrailing {
                    trailing
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Color(.secondarySystemFill)
                } else if isHovered {
                    Color(.secondarySystemFill)
                        .opacity(0.5)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered in
                self.isHovered = isHovered
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct SidebarLabelStyle: LabelStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        SidebarLabel(configuration: configuration, isSelected: isSelected)
    }
}

/// The label's body: a view of its own, so it can keep hover state.
private struct SidebarLabel: View {
    let configuration: LabelStyleConfiguration
    let isSelected: Bool
    @Environment(\.keyboardShortcut) var keyboardShortcut
    @State var isHovered = false

    var body: some View {
        HStack {
            configuration.icon
                .imageScale(.large)
                .fontWeight(.medium)
                .frame(width: 22)
            configuration.title
                .lineLimit(1)
            Spacer()
            Text(keyboardShortcut, format: .keyboardShortcut)
                .foregroundStyle(.secondary)
                .opacity(isHovered ? 1 : 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background {
            if isSelected {
                Color(.secondarySystemFill)
            } else if isHovered {
                Color(.secondarySystemFill)
                    .opacity(0.5)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovered in
            self.isHovered = isHovered
        }
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
