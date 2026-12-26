import SwiftUI

/// A color theme for the whole app: canvas, sidebar, text, the chat bar, panels and code. Each is fixed
/// light or dark. No theme (id "") is the system look, which follows light and dark mode.
struct AppTheme: Identifiable, Hashable {
    /// Colors for code. Plain is code that is none of the others.
    struct Syntax: Hashable {
        var plain: Color
        var keyword: Color
        var string: Color
        var type: Color
        var call: Color
        var number: Color
        var comment: Color
        var property: Color
        var tag: Color
        var preprocessing: Color
    }

    let id: String
    let name: String
    /// One line under the name in Settings.
    let blurb: String
    let scheme: ColorScheme

    /// The page behind chats and lists.
    let canvas: Color
    let sidebar: Color
    /// The picked row in a sidebar or list.
    let selection: Color
    /// The chat bar, cards, panels and menus: a step off the canvas.
    let surface: Color
    /// The chat bar's outline.
    let border: Color
    let userBubble: Color
    let text: Color
    let secondaryText: Color
    let accent: Color
    let citationHighlight: Color
    let codeBackground: Color
    let syntax: Syntax

    /// Fills and lines made from the text color, at the opacities the system look uses for the label color.
    var hover: Color { text.opacity(0.09) }
    var pressed: Color { text.opacity(0.14) }
    var hairline: Color { text.opacity(0.1) }

    static func == (a: AppTheme, b: AppTheme) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    /// The theme with this id; nil for "" (System) and for an id no longer offered.
    static func named(_ id: String) -> AppTheme? { id.isEmpty ? nil : all.first { $0.id == id } }

    static let all: [AppTheme] = [dusk, neon, caduceus, workbench, ember, tide, phosphor, parchment]

    /// Pink keywords and orange strings on charcoal.
    static let dusk = AppTheme(
        id: "dusk", name: "Dusk", blurb: "Charcoal with pink and orange", scheme: .dark,
        canvas: Color(rgb: 0x191919), sidebar: Color(rgb: 0x151312), selection: Color(rgb: 0x2C2927),
        surface: Color(rgb: 0x232323), border: Color(rgb: 0x383838), userBubble: Color(rgb: 0x2C2C2C),
        text: Color(rgb: 0xA8BDBD), secondaryText: Color(rgb: 0x6B8A94), accent: Color(rgb: 0xE8338A),
        citationHighlight: Color(rgb: 0x4D1F38), codeBackground: Color(rgb: 0x131313),
        syntax: Syntax(plain: Color(rgb: 0xA8BDBD), keyword: Color(rgb: 0xE8338A), string: Color(rgb: 0xFA6320),
                       type: Color(rgb: 0x8282C9), call: Color(rgb: 0x338FE6), number: Color(rgb: 0xDB7057),
                       comment: Color(rgb: 0x6B8A94), property: Color(rgb: 0x21AB9E), tag: Color(rgb: 0x91B300),
                       preprocessing: Color(rgb: 0xB58A00)))

    /// Cyan, magenta and lime on near-black.
    static let neon = AppTheme(
        id: "neon", name: "Neon", blurb: "Cyan and magenta on near-black", scheme: .dark,
        canvas: Color(rgb: 0x0A0A14), sidebar: Color(rgb: 0x07070F), selection: Color(rgb: 0x1B1B38),
        surface: Color(rgb: 0x111122), border: Color(rgb: 0x2B2B52), userBubble: Color(rgb: 0x2A1040),
        text: Color(rgb: 0xD8F6FF), secondaryText: Color(rgb: 0x7C9AAE), accent: Color(rgb: 0x00E5FF),
        citationHighlight: Color(rgb: 0x4A0F52), codeBackground: Color(rgb: 0x06060E),
        syntax: Syntax(plain: Color(rgb: 0xD8F6FF), keyword: Color(rgb: 0xFF2BD6), string: Color(rgb: 0xA6FF00),
                       type: Color(rgb: 0x00E5FF), call: Color(rgb: 0x5CC8FF), number: Color(rgb: 0xFFB300),
                       comment: Color(rgb: 0x5F7A8C), property: Color(rgb: 0xB388FF), tag: Color(rgb: 0xFF2BD6),
                       preprocessing: Color(rgb: 0xFF6E40)))

    /// Gold and cornsilk on navy.
    static let caduceus = AppTheme(
        id: "caduceus", name: "Caduceus", blurb: "Gold on navy", scheme: .dark,
        canvas: Color(rgb: 0x0E1527), sidebar: Color(rgb: 0x0A1020), selection: Color(rgb: 0x1D2844),
        surface: Color(rgb: 0x151E36), border: Color(rgb: 0xCD7F32).opacity(0.6), userBubble: Color(rgb: 0x1F2A4A),
        text: Color(rgb: 0xFFF8DC), secondaryText: Color(rgb: 0xB8860B), accent: Color(rgb: 0xFFD700),
        citationHighlight: Color(rgb: 0x4A3A10), codeBackground: Color(rgb: 0x0A1020),
        syntax: Syntax(plain: Color(rgb: 0xFFF8DC), keyword: Color(rgb: 0xFFBF00), string: Color(rgb: 0x9FD4A3),
                       type: Color(rgb: 0x8FB8FF), call: Color(rgb: 0xFFD700), number: Color(rgb: 0xFF9E64),
                       comment: Color(rgb: 0x7A8499), property: Color(rgb: 0xD9B36C), tag: Color(rgb: 0xCD7F32),
                       preprocessing: Color(rgb: 0xE0A050)))

    /// A code editor's dark default: gray with pink, coral and sky blue.
    static let workbench = AppTheme(
        id: "workbench", name: "Workbench", blurb: "An editor's dark gray", scheme: .dark,
        canvas: Color(rgb: 0x1F1F24), sidebar: Color(rgb: 0x252529), selection: Color(rgb: 0x3B3B43),
        surface: Color(rgb: 0x2A2A30), border: Color(rgb: 0x414148), userBubble: Color(rgb: 0x34343B),
        text: Color(rgb: 0xDFDFE0), secondaryText: Color(rgb: 0x8E8E96), accent: Color(rgb: 0x0A84FF),
        citationHighlight: Color(rgb: 0x1C3A5C), codeBackground: Color(rgb: 0x1A1A1E),
        syntax: Syntax(plain: Color(rgb: 0xDFDFE0), keyword: Color(rgb: 0xFC5FA3), string: Color(rgb: 0xFC6A5D),
                       type: Color(rgb: 0x5DD8FF), call: Color(rgb: 0x67B7A4), number: Color(rgb: 0xD0BF69),
                       comment: Color(rgb: 0x6C7986), property: Color(rgb: 0x4EB0CC), tag: Color(rgb: 0xD0A8FF),
                       preprocessing: Color(rgb: 0xFD8F3F)))

    /// Burnt orange on charcoal brown.
    static let ember = AppTheme(
        id: "ember", name: "Ember", blurb: "Burnt orange on charcoal", scheme: .dark,
        canvas: Color(rgb: 0x1C1512), sidebar: Color(rgb: 0x15100D), selection: Color(rgb: 0x35241B),
        surface: Color(rgb: 0x261C17), border: Color(rgb: 0x4C3427), userBubble: Color(rgb: 0x3A2218),
        text: Color(rgb: 0xF2E3D5), secondaryText: Color(rgb: 0xA68A78), accent: Color(rgb: 0xFF6B1A),
        citationHighlight: Color(rgb: 0x5A2A10), codeBackground: Color(rgb: 0x140F0C),
        syntax: Syntax(plain: Color(rgb: 0xF2E3D5), keyword: Color(rgb: 0xFF6B1A), string: Color(rgb: 0xFFC857),
                       type: Color(rgb: 0xE8A87C), call: Color(rgb: 0xFFAA5C), number: Color(rgb: 0xFF5C5C),
                       comment: Color(rgb: 0x7D675B), property: Color(rgb: 0xD9A066), tag: Color(rgb: 0xFF8C42),
                       preprocessing: Color(rgb: 0xC9B458)))

    /// Deep ocean blue with seafoam.
    static let tide = AppTheme(
        id: "tide", name: "Tide", blurb: "Deep blue with seafoam", scheme: .dark,
        canvas: Color(rgb: 0x0B1A2A), sidebar: Color(rgb: 0x08141F), selection: Color(rgb: 0x16324D),
        surface: Color(rgb: 0x10243A), border: Color(rgb: 0x204362), userBubble: Color(rgb: 0x143552),
        text: Color(rgb: 0xDDF3F0), secondaryText: Color(rgb: 0x7FA3B5), accent: Color(rgb: 0x5EEAD4),
        citationHighlight: Color(rgb: 0x0F4A4A), codeBackground: Color(rgb: 0x07121D),
        syntax: Syntax(plain: Color(rgb: 0xDDF3F0), keyword: Color(rgb: 0x5AB4FF), string: Color(rgb: 0x7EE8C5),
                       type: Color(rgb: 0x9AD1FF), call: Color(rgb: 0x5EEAD4), number: Color(rgb: 0xF2C879),
                       comment: Color(rgb: 0x5C7F92), property: Color(rgb: 0x8BD3E6), tag: Color(rgb: 0x5AB4FF),
                       preprocessing: Color(rgb: 0xC7A6FF)))

    /// A green terminal screen.
    static let phosphor = AppTheme(
        id: "phosphor", name: "Phosphor", blurb: "A green terminal screen", scheme: .dark,
        canvas: Color(rgb: 0x050D07), sidebar: Color(rgb: 0x030805), selection: Color(rgb: 0x102C18),
        surface: Color(rgb: 0x0A160D), border: Color(rgb: 0x1D4C2A), userBubble: Color(rgb: 0x0E2E18),
        text: Color(rgb: 0xB8F5C8), secondaryText: Color(rgb: 0x5FA574), accent: Color(rgb: 0x33FF66),
        citationHighlight: Color(rgb: 0x14401F), codeBackground: Color(rgb: 0x030805),
        syntax: Syntax(plain: Color(rgb: 0xB8F5C8), keyword: Color(rgb: 0x33FF66), string: Color(rgb: 0xD6FF7A),
                       type: Color(rgb: 0x7DFFB2), call: Color(rgb: 0x00E0A0), number: Color(rgb: 0xFFD866),
                       comment: Color(rgb: 0x4C7F5B), property: Color(rgb: 0x9BE8B0), tag: Color(rgb: 0x33FF66),
                       preprocessing: Color(rgb: 0xE6C34A)))

    /// Warm paper with brown ink; the one light theme.
    static let parchment = AppTheme(
        id: "parchment", name: "Parchment", blurb: "Warm paper and brown ink", scheme: .light,
        canvas: Color(rgb: 0xF7F1E3), sidebar: Color(rgb: 0xEFE6D2), selection: Color(rgb: 0xE0D2B6),
        surface: Color(rgb: 0xFFFBF0), border: Color(rgb: 0xD8C9A8), userBubble: Color(rgb: 0xEADFC6),
        text: Color(rgb: 0x3B2A1A), secondaryText: Color(rgb: 0x7A6650), accent: Color(rgb: 0x8B4513),
        citationHighlight: Color(rgb: 0xF3D98A), codeBackground: Color(rgb: 0xEFE7D3),
        syntax: Syntax(plain: Color(rgb: 0x3B2A1A), keyword: Color(rgb: 0x9B2C5E), string: Color(rgb: 0xB5521B),
                       type: Color(rgb: 0x2F6F8F), call: Color(rgb: 0x5B5EA6), number: Color(rgb: 0x9A6700),
                       comment: Color(rgb: 0x8C7B62), property: Color(rgb: 0x3F7F5F), tag: Color(rgb: 0x2F6F8F),
                       preprocessing: Color(rgb: 0x7A5C00)))

    // MARK: Contrast

    /// The WCAG contrast ratio of two colors, 1 (the same) to 21 (black on white). Opacity is ignored.
    static func contrast(_ a: Color, _ b: Color) -> Double {
        let (la, lb) = (luminance(a), luminance(b))
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    private static func luminance(_ color: Color) -> Double {
        let c = color.resolve(in: EnvironmentValues())
        func linear(_ v: Float) -> Double {
            let v = Double(max(0, min(1, v)))
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.red) + 0.7152 * linear(c.green) + 0.0722 * linear(c.blue)
    }
}

extension Color {
    /// 0xRRGGBB in sRGB.
    init(rgb: UInt32) {
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

/// The theme in use, read by `Palette` and by the text views and code coloring. Views that read a
/// `Palette` color while drawing are drawn again when the theme changes. Set through `Look.themeID`.
@Observable
final class ThemeStore {
    static let shared = ThemeStore()
    /// nil is the system look.
    var theme: AppTheme?

    func set(_ new: AppTheme?) {
        // Only a real change: setting the same theme would still redraw everything that reads it.
        if theme?.id != new?.id { theme = new }
    }
}

// MARK: - Window chrome

extension View {
    /// With a theme, the title bar over the page takes the theme's canvas; the system's own otherwise.
    @ViewBuilder func themedToolbar() -> some View {
        #if os(macOS)
        if let theme = ThemeStore.shared.theme {
            toolbarBackground(theme.canvas, for: .windowToolbar)
        } else {
            self
        }
        #else
        if let theme = ThemeStore.shared.theme {
            toolbarBackground(theme.canvas, for: .navigationBar)
        } else {
            self
        }
        #endif
    }

    /// With a theme, the sidebar list sits on the theme's sidebar color in the theme's text color; the
    /// system's sidebar otherwise.
    func themedSidebar() -> some View { modifier(ThemedSidebar()) }

    /// With a theme, the picked sidebar row is filled with the theme's selection color.
    func themedSidebarRow(_ item: SidebarItem) -> some View { modifier(ThemedSidebarRow(item: item)) }
}

private struct ThemedSidebar: ViewModifier {
    func body(content: Content) -> some View {
        if let theme = ThemeStore.shared.theme {
            content
                .scrollContentBackground(.hidden)
                .background(theme.sidebar)
                .foregroundStyle(theme.text)
                #if os(iOS)
                .toolbarBackground(theme.sidebar, for: .navigationBar, .bottomBar)
                #endif
        } else {
            content
        }
    }
}

private struct ThemedSidebarRow: ViewModifier {
    let item: SidebarItem

    func body(content: Content) -> some View {
        if ThemeStore.shared.theme != nil {
            content.listRowBackground(Fill(item: item))
        } else {
            content
        }
    }

    /// Reads the selection itself, so picking a chat redraws the fills and not every row.
    private struct Fill: View {
        @Environment(AppModel.self) private var app
        #if os(iOS)
        @Environment(\.horizontalSizeClass) private var sizeClass
        #endif
        let item: SidebarItem

        private var selected: Bool {
            #if os(iOS)
            // A phone's list is left when a chat opens, and a row stays plain while it shows.
            if sizeClass == .compact { return false }
            return app.selection == item
            #else
            // Several chats picked together are all filled, and the open chat only if it is one of them.
            if app.sidebarPicked.count > 1 {
                if case .chat(let id) = item { return app.sidebarPicked.contains(id) }
                return false
            }
            return (app.selection ?? .newChat) == item
            #endif
        }

        var body: some View {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(selected ? (ThemeStore.shared.theme?.selection ?? .clear) : .clear)
        }
    }
}

#if os(macOS)
/// Gives the window the theme's canvas as its background, so the title bar and any bare edge match the
/// page; the system's window background with no theme.
struct ThemedWindow: NSViewRepresentable {
    let theme: AppTheme?

    /// Whether the window has a theme's color, and what it had before the first one.
    final class Coordinator { var themed = false; var original: NSColor? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let coordinator = context.coordinator
        // With no theme, and none before it, the window is left exactly as the system made it.
        guard theme != nil || coordinator.themed else { return }
        let color = theme.map { NSColor($0.canvas) }
        // The view joins its window after this first runs.
        DispatchQueue.main.async {
            guard let window = view.window else { return }
            if let color {
                if !coordinator.themed { coordinator.original = window.backgroundColor }
                coordinator.themed = true
                window.backgroundColor = color
            } else {
                coordinator.themed = false
                window.backgroundColor = coordinator.original ?? .windowBackgroundColor
            }
        }
    }
}
#endif

extension AppTheme {
    /// Text on an accent fill: white, or the canvas when white is too faint on a bright accent (Neon, Caduceus, Phosphor).
    var onAccent: Color {
        if Self.contrast(.white, accent) >= 4.5 { return .white }
        if Self.contrast(canvas, accent) >= 4.5 { return canvas }
        return .black
    }
}

/// `.borderedProminent`, except in a theme: the accent fill with `onAccent` text, so a bright accent stays readable.
struct ProminentButton: ViewModifier {
    func body(content: Content) -> some View {
        if let theme = ThemeStore.shared.theme {
            content.buttonStyle(ThemedProminentStyle(fill: theme.accent, label: theme.onAccent))
        } else {
            content.buttonStyle(.borderedProminent)
        }
    }
}

private struct ThemedProminentStyle: ButtonStyle {
    let fill: Color
    let label: Color

    func makeBody(configuration: Configuration) -> some View { ProminentBody(configuration: configuration, fill: fill, label: label) }

    private struct ProminentBody: View {
        let configuration: Configuration
        let fill: Color
        let label: Color
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var controlSize

        var body: some View {
            let large = controlSize == .large || controlSize == .extraLarge
            configuration.label
                .fontWeight(.medium)
                .foregroundStyle(label)
                .padding(.horizontal, large ? 14 : 10)
                .padding(.vertical, large ? 7 : 4)
                .background(fill.opacity(configuration.isPressed ? 0.8 : 1),
                            in: RoundedRectangle(cornerRadius: large ? 8 : 6, style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .contentShape(Rectangle())
        }
    }
}

extension View {
    func prominentButton() -> some View { modifier(ProminentButton()) }
}
