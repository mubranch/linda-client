import SwiftUI

/// Settings › Appearance › Theme: a wrapping grid of small cards, System first, each a tiny window drawn in
/// the theme's colors over its name. The picked one is ringed in its accent.
struct AppThemePicker: View {
    @Environment(Look.self) private var look

    private var columns: [GridItem] {
        #if os(macOS)
        [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 10, alignment: .top)]
        #else
        [GridItem(.adaptive(minimum: 96, maximum: 150), spacing: 10, alignment: .top)]
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Theme").font(look.uiFont).foregroundStyle(Palette.text)
                Text(look.theme?.blurb ?? "Colors for the whole app. System follows light and dark mode.")
                    .font(look.uiFont).foregroundStyle(Palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 10) {
                card(nil)
                ForEach(AppTheme.all) { card($0) }
            }
        }
        #if os(macOS)
        .padding(.vertical, 14)
        #else
        .padding(.vertical, 6)
        #endif
    }

    private func card(_ theme: AppTheme?) -> some View {
        let selected = look.themeID == (theme?.id ?? "")
        let name = theme?.name ?? "System"
        return Button { look.themeID = theme?.id ?? "" } label: {
            VStack(alignment: .leading, spacing: 0) {
                AppThemePreview(theme: theme)
                    .aspectRatio(1.6, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.hairline))
                    .padding([.horizontal, .top], 6)
                Text(name)
                    .font(look.labelFont)
                    .foregroundStyle(Palette.text)
                    .lineLimit(1)
                    .padding(.horizontal, 10).padding(.top, 7).padding(.bottom, 8)
            }
        }
        .buttonStyle(AppThemeCardStyle(selected: selected, ring: theme?.accent ?? look.accent))
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .uiTestID("settings.theme." + (theme?.id ?? "system"))
    }
}

/// A tiny window in a theme's colors: a sidebar strip with a picked row, a message bubble, three lines of
/// code and a dot of the accent. nil draws the system look.
private struct AppThemePreview: View {
    let theme: AppTheme?

    var body: some View {
        let canvas = theme?.canvas ?? Color("CanvasBackground")
        let sidebar = theme?.sidebar ?? Color("SidebarBackground")
        let selection = theme?.selection ?? Color("SidebarSelection")
        let bubble = theme?.userBubble ?? Color("UserBubble")
        let text = theme?.text ?? Color("TextPrimary")
        let accent = theme?.accent ?? Color("AccentColor")
        let code = theme.map { [$0.syntax.keyword, $0.syntax.string, $0.syntax.type] } ?? [.purple, .green, .teal]
        GeometryReader { proxy in
            let unit = proxy.size.height / 10
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: unit * 0.7) {
                    Capsule().fill(text.opacity(0.35)).frame(height: unit * 0.8)
                    Capsule().fill(selection).frame(height: unit * 1.3)
                        .overlay(alignment: .leading) {
                            Capsule().fill(text.opacity(0.6)).frame(width: unit * 1.6, height: unit * 0.6).padding(.leading, unit * 0.4)
                        }
                    Capsule().fill(text.opacity(0.35)).frame(height: unit * 0.8).padding(.trailing, unit)
                    Spacer(minLength: 0)
                }
                .padding(unit * 0.9)
                .frame(width: proxy.size.width * 0.3)
                .background(sidebar)
                VStack(alignment: .leading, spacing: unit * 0.75) {
                    Capsule().fill(bubble).frame(width: proxy.size.width * 0.3, height: unit * 1.8)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    ForEach(Array(code.enumerated()), id: \.offset) { index, color in
                        Capsule().fill(color).frame(width: proxy.size.width * [0.34, 0.46, 0.26][index], height: unit * 0.9)
                    }
                    Spacer(minLength: 0)
                }
                .padding(unit)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .bottomTrailing) {
                    Circle().fill(accent).frame(width: unit * 1.6, height: unit * 1.6).padding(unit)
                }
                .background(canvas)
            }
        }
    }
}

/// The soft card Library and the other theme grids use, with a ring in the theme's accent on the picked one.
private struct AppThemeCardStyle: ButtonStyle {
    let selected: Bool
    let ring: Color
    func makeBody(configuration: Configuration) -> some View { CardBody(configuration: configuration, selected: selected, ring: ring) }

    private struct CardBody: View {
        let configuration: Configuration
        let selected: Bool
        let ring: Color
        @State private var hovering = false

        var body: some View {
            let card = RoundedRectangle(cornerRadius: 12, style: .continuous)
            configuration.label
                .background(hovering || configuration.isPressed ? PageMetrics.cardHover : PageMetrics.cardFill, in: card)
                .overlay(card.strokeBorder(ring, lineWidth: 2).opacity(selected ? 1 : 0))
                .contentShape(card)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}
