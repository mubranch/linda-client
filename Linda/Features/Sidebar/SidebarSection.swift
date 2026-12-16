//
//  SidebarSection.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

enum SidebarSort: String { case updated, created, name }

/// A titled group of sidebar rows that folds away when its heading is clicked.
/// The heading shows a sort menu while the pointer is over it.
struct SidebarSection<Content: View, SortMenu: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var sortMenu: SortMenu

    init(
        _ title: String,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: () -> Content,
        @ViewBuilder sortMenu: () -> SortMenu
    ) {
        self.title = title
        self._isExpanded = isExpanded
        self.content = content()
        self.sortMenu = sortMenu()
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 2) {
            SidebarSectionHeading(title: title, isExpanded: $isExpanded) {
                sortMenu
            }
            if isExpanded {
                content
            }
        }
        #else
        Section(isExpanded: $isExpanded) {
            content
        } header: {
            SidebarSectionHeading(title: title, isExpanded: $isExpanded) {
                sortMenu
            }
        }
        #endif
    }
}

struct SidebarSectionHeading<SortMenu: View>: View {
    let title: String
    @Binding var isExpanded: Bool
    @ViewBuilder var sortMenu: SortMenu
    @State var isHovered = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            #if os(macOS)
            Image(systemName: "chevron.right")
                .imageScale(.small)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .opacity(isHovered ? 1 : 0)
            #endif
            Spacer()
            PanelMenu {
                sortMenu
            } label: {
                Image(systemName: "line.3.horizontal.decrease")
            }
            .menuStyle(.button)
            .buttonStyle(ChatBarButtonStyle())
            .menuIndicator(.hidden)
            .fixedSize()
            .padding(.vertical, -5)
            #if os(macOS)
            .opacity(isHovered ? 1 : 0)
            #endif
            .help("Sort \(title.lowercased())")
            .accessibilityLabel("Sort \(title)")
        }
        .foregroundStyle(.secondary)
        #if os(macOS)
        .modifier(SidebarSectionHeadingStyle())
        .onHover { isHovered in
            self.isHovered = isHovered
        }
        .onTapGesture {
            withAnimation(.snappy(duration: 0.2)) {
                isExpanded.toggle()
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction {
            isExpanded.toggle()
        }
        #endif
    }
}
