import SwiftUI

// Shared pieces for the full-page screens (Plugins, Search, Settings): a black pill action,
// soft gray cards, a search field and relative times, laid out like the reference app.

enum PageMetrics {
    static let maxWidth: CGFloat = 960
    static let horizontalInset: CGFloat = 48
    static var cardFill: Color { Palette.primary.opacity(0.04) }
    static var cardHover: Color { Palette.primary.opacity(0.07) }
}

extension Date {
    /// Open WebUI timestamps are seconds, or nanoseconds on some tables.
    init(serverTime value: Int) {
        self.init(timeIntervalSince1970: TimeInterval(value > 10_000_000_000 ? value / 1_000_000_000 : value))
    }

    var relativeDescription: String {
        let seconds = Date.now.timeIntervalSince(self)
        if seconds < 60 { return "just now" }
        return RelativeDateTimeFormatter().localizedString(for: self, relativeTo: .now)
    }
}

/// The black rounded "New" button: dimmed when it's off, red for a destructive action.
struct PrimaryPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { PillBody(configuration: configuration) }

    private struct PillBody: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: Configuration

        var body: some View {
            let fill = configuration.role == .destructive ? Color.red : Palette.text
            configuration.label
                .font(Look.font(Look.baseUISize, weight: 450))
                .foregroundStyle(configuration.role == .destructive ? Color.white : Palette.canvas)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(fill.opacity(configuration.isPressed ? 0.8 : 1),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
    }
}

/// A soft gray rounded card that darkens slightly on hover.
struct CardButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 12
    func makeBody(configuration: Configuration) -> some View {
        CardBody(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct CardBody: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(hovering || configuration.isPressed ? PageMetrics.cardHover : PageMetrics.cardFill,
                            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

/// An inline search field with a ⌘F hint.
struct PageSearchField: View {
    @Environment(Look.self) private var look
    @Binding var text: String
    var prompt = "Search"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").fontWeight(.light).foregroundStyle(Palette.secondaryText)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(look.uiFont)
                .focused($focused)
            #if os(macOS)
            if text.isEmpty && !focused {
                HStack(spacing: 3) {
                    keycap("⌘"); keycap("F")
                }
            }
            #endif
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(HoverButtonStyle(inset: 3)).foregroundStyle(Palette.secondaryText)
                    .accessibilityLabel("Clear search").tip("Clear search")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(PageMetrics.cardFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .background {
            Button("") { focused = true }.keyboardShortcut("f", modifiers: .command).hidden()
        }
    }

    private func keycap(_ key: String) -> some View {
        Text(key)
            .font(.system(size: 10))
            .foregroundStyle(Palette.secondaryText)
            .frame(width: 16, height: 16)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Palette.secondaryText.opacity(0.4)))
    }
}
