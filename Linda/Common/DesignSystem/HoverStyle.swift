//
//  HoverStyle.swift
//  Linda
//
//  Created by Mustafa on 12/14/26.
//

import SwiftUI

extension View where Self == Image {
    func iconStyle() -> some View {
        self.modifier(IconStyle())
    }
}

extension View {
    func hoverEffect() -> some View {
        self.modifier(HoverStyle())
    }
}

struct IconStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .imageScale(.large)
            .fontWeight(.medium)
    }
}

struct HoverStyle: ViewModifier {
    @State var isHovered = false

    func body(content: Content) -> some View {
        content
            .background {
                if isHovered {
                    Color(.secondarySystemFill)
                        .opacity(0.5)
                }
            }
            .onHover { isHovered in
                self.isHovered = isHovered
            }
    }
}

/// An icon button in a chat bar or toolbar row: a square hover fill, the whole square clickable.
/// `isOn` tints a control that's switched on, such as Tools.
struct ChatBarButtonStyle: ButtonStyle {
    /// Every chat bar button is this square; the text beside them is at least this tall, so they line up.
    static let size: CGFloat = 30
    /// For a button inside a sidebar row, which is only as tall as its text plus padding.
    static let compactSize: CGFloat = 24

    var isOn = false
    var size: CGFloat = ChatBarButtonStyle.size

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .frame(width: size, height: size)
            .contentShape(Rectangle())
            .hoverEffect()
            .clipShape(RoundedRectangle(cornerRadius: size < Self.size ? 6 : 8))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
