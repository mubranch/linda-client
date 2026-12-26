import SwiftUI

/// Settings › Appearance: Light, Dark or Auto as three small pictures of a desktop, as System Settings
/// shows them, in the grid every theme choice in Settings uses (ThemeGrid).
struct AppearanceModePicker: View {
    @Environment(AppModel.self) private var app

    private static let modes: [(id: String, name: String)] = [("light", "Light"), ("dark", "Dark"), ("system", "Auto")]

    var body: some View {
        ThemeGrid(items: Self.modes.map { mode in ThemeGridItem(id: mode.id, name: mode.name) { thumbnail(mode.id) } },
                  selection: app.appearance, shape: .desktop, selectedLabel: "selected", testIDPrefix: "appearance.mode") { id in
            app.appearance = id
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
    }

    @ViewBuilder private func thumbnail(_ mode: String) -> some View {
        switch mode {
        case "light": ModeDesktop(dark: false)
        case "dark": ModeDesktop(dark: true)
        default:
            // Auto: the light desktop on the left half, the dark one on the right.
            ModeDesktop(dark: true)
                .overlay {
                    ModeDesktop(dark: false).mask(alignment: .leading) {
                        GeometryReader { g in Rectangle().frame(width: g.size.width / 2) }
                    }
                }
        }
    }
}

/// A tiny desktop: wallpaper, a menu with a selected row, and a window's corner with its three buttons.
private struct ModeDesktop: View {
    @Environment(Look.self) private var look
    let dark: Bool

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: dark ? [Color(hex: "#3B2F8F") ?? .indigo, Color(hex: "#141A4A") ?? .black]
                                            : [Color(hex: "#CFE0F5") ?? .white, Color(hex: "#5F8FD9") ?? .blue],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(dark ? Color(white: 0.16).opacity(0.9) : Color.white.opacity(0.75))
                    .frame(width: w * 0.56, height: h * 0.34)
                    .overlay(alignment: .topLeading) {
                        Capsule().fill(look.accent).frame(width: w * 0.42, height: h * 0.13).padding(.leading, 3).padding(.top, 3)
                    }
                    .offset(x: w * 0.03, y: h * 0.13)
                UnevenRoundedRectangle(topLeadingRadius: 6, style: .continuous)
                    .fill(dark ? Color(white: 0.09) : Color(white: 0.97))
                    .frame(width: w * 0.66, height: h * 0.42)
                    .overlay(alignment: .topLeading) {
                        HStack(spacing: 3.5) {
                            ForEach(["#FF5F57", "#FEBC2E", "#28C840"], id: \.self) { c in
                                Circle().fill(Color(hex: c) ?? .gray).frame(width: 6, height: 6)
                            }
                        }
                        .padding(.leading, 7).padding(.top, 7)
                    }
                    .offset(x: w * 0.34, y: h * 0.58)
            }
        }
    }
}
