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
                    Palette.hover
                }
            }
            .onHover { isHovered in
                self.isHovered = isHovered
            }
    }
}

/// Send: an up arrow on a round button of the accent color, one of the two things the accent colors.
struct SendButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { SendBody(configuration: configuration) }

    private struct SendBody: View {
        @Environment(Look.self) private var look
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration

        var body: some View {
            configuration.label
                .foregroundStyle(look.onAccent)
                .frame(width: 26, height: 26)
                .background(look.accent.opacity(configuration.isPressed ? 0.75 : 1), in: Circle())
                .frame(width: ChatBarButtonStyle.size, height: ChatBarButtonStyle.size)
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.45)
        }
    }
}

/// An icon button in a chat bar: the whole square clickable, no hover fill.
/// `isOn` fills a control that's switched on.
struct ChatBarButtonStyle: ButtonStyle {
    /// Every chat bar button is this square; the text beside them is at least this tall, so they line up.
    static let size: CGFloat = 30

    var isOn = false
    var size: CGFloat = ChatBarButtonStyle.size

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Palette.primaryStyle)
            .frame(width: size, height: size)
            // On is a filled square, not the accent color.
            .background(isOn ? Palette.hover : .clear)
            .contentShape(Rectangle())
            // No hover fill of Linda's own: the glass the button sits on is the system's, and so is its hover.
            .clipShape(RoundedRectangle(cornerRadius: size < Self.size ? 6 : 8))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
