import SwiftUI

/// Settings › Slides: the default theme for decks that don't name one, picked from a grid of every theme, the
/// built-in ones and the ones the model saved (save_theme), each shown as a small title slide drawn in it.
/// Theming itself is the model's: it writes a deck's theme and saves new ones. The choice lives in the person's
/// Open WebUI settings (`ui.linda_themes.default.slides`), so other devices and the model see it.
struct SlideSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private var library: ThemeLibrary { SlideThemeStore.shared.library }
    private var defaultID: String { library.defaultSlideChoice?.id ?? SlideThemePreset.linda.rawValue }

    private static let title = "Default theme"
    private static let caption = "For decks that don't name a theme. Ask the model to make more."

    var body: some View {
        SettingsPage {
            #if os(macOS)
            SettingsGroup(Self.title) {
                VStack(alignment: .leading, spacing: 14) {
                    Text(Self.caption).font(look.uiFont).foregroundStyle(Palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    grid
                }
            }
            #else
            Section {
                grid
                    .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
            } header: {
                Text(Self.title)
            } footer: {
                Text(Self.caption)
            }
            #endif
        }
        .task { await app.refreshThemes() }
    }

    private var grid: some View {
        ThemeGrid(items: library.slideChoices.map { choice in
                      ThemeGridItem(id: choice.id, name: choice.displayName) { SlideThemePreview(choice: choice) }
                  },
                  selection: defaultID, testIDPrefix: "settings.slides.theme") { id in
            app.userSettings.updateThemes { $0.setDefaultSlideTheme(id) }
        }
    }
}

/// A theme as a small title slide: a real HTML slide in it, with the theme's name as its title, drawn a little
/// closer than the whole slide (its middle two thirds) so the title reads at a card's size.
struct SlideThemePreview: View {
    let choice: ThemeChoice

    /// How much closer than the whole slide.
    static let zoom: CGFloat = 1.5

    /// The one-slide deck it draws.
    static func source(_ choice: ThemeChoice) -> String {
        let title = HTMLEntities.escapeText(Self.title(choice.displayName)).replacingOccurrences(of: "\n", with: "<br>")
        return "---\ntheme: \(choice.id)\n---\n<section class=\"slide pad stack center\">\n<h1 class=\"display\">\(title)</h1>\n</section>\n"
    }

    var body: some View {
        HTMLDeckThumbnail(source: Self.source(choice))
            .scaleEffect(Self.zoom)
            .clipped()
            .accessibilityHidden(true)
    }

    /// The name as the slide's title, a long one on two lines short enough to stay inside the part
    /// of the slide that's shown.
    static func title(_ name: String, lineLength: Int = 14) -> String {
        var lines: [String] = []
        for word in name.split(whereSeparator: \.isWhitespace) {
            if let last = lines.last, last.count + 1 + word.count <= lineLength {
                lines[lines.count - 1] = last + " " + word
            } else {
                lines.append(String(word))
            }
        }
        if lines.count > 2 { lines = Array(lines.prefix(2)); lines[1] += "…" }
        return lines.map { $0.count > lineLength + 2 ? $0.prefix(lineLength + 1) + "…" : $0 }.joined(separator: "\n")
    }
}
