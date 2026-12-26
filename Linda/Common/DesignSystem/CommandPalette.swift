import SwiftUI

// The floating palette (first made for Search, which is now the system's Spotlight), shared by the panels laid out in it (the skill and
// prompt editors): a dimmed window, a material card near the top with a hairline edge and a deep shadow,
// a close button, small section labels and a footer of key hints.

extension View {
    /// The palette's card: material over the canvas, 18 pt corners, a hairline edge and a deep shadow.
    func commandPaletteCard() -> some View {
        self
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
            .background(Palette.canvas.opacity(0.6), in: RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.sheet, style: .continuous).strokeBorder(Palette.hairline))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
    }
}

/// A palette over the window: the window dims, a click outside closes (unless the panel holds work that a
/// stray click would lose), and the card sits near the top.
struct CommandPaletteOverlay<Content: View>: View {
    var maxWidth: CGFloat = 680
    var closesOnOutsideClick = true
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture { if closesOnOutsideClick { close() } }
            content
                .frame(maxWidth: maxWidth)
                .padding(.horizontal, 40)
                .padding(.top, 90)
                .padding(.bottom, 40)
        }
    }
}

/// The palette's close button, top right.
struct CommandPaletteCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "xmark").font(.system(size: 14, weight: .medium)) }
            .buttonStyle(HoverButtonStyle()).foregroundStyle(Palette.secondaryText).tip("Close", shortcut: "esc")
            .accessibilityLabel("Close")
    }
}

/// A small gray heading over a group of rows ("Recents", "Actions"), inset to line up with the rows' text.
struct CommandPaletteSection: View {
    @Environment(Look.self) private var look
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 4)
    }
}

/// A key hint in the palette's footer: a label and its keycaps. With an action it is also a button.
struct KeyHint: View {
    @Environment(Look.self) private var look
    let label: String
    let keys: [String]
    var action: (() -> Void)?

    init(_ label: String, _ keys: [String], action: (() -> Void)? = nil) {
        self.label = label
        self.keys = keys
        self.action = action
    }

    var body: some View {
        if let action {
            Button(action: action) { hint }.buttonStyle(HoverButtonStyle())
        } else {
            hint
        }
    }

    private var hint: some View {
        HStack(spacing: 6) {
            Text(label).font(look.captionFont).foregroundStyle(Palette.secondaryText)
            ForEach(keys, id: \.self) { key in
                Text(key).textRole(.small).foregroundStyle(Palette.secondaryText)
                    .padding(.horizontal, 5).frame(minWidth: 20, minHeight: 20)
                    .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Palette.composerBorder))
            }
        }
    }
}
