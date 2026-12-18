import SwiftUI

/// Settings › Docs: the default theme for documents that don't name one, picked from a grid of every document
/// theme, the built-in ones and the ones the model saved (save_theme with kind "docs"), each shown as the top of
/// a page drawn in it. Theming itself is the model's. The choice lives in the person's Open WebUI settings
/// (`ui.linda_themes.default.docs`), so other devices and the model see it.
struct DocSettings: View {
    @Environment(AppModel.self) private var app
    @Environment(Look.self) private var look

    private var library: ThemeLibrary { SlideThemeStore.shared.library }
    private var defaultID: String { library.defaultDocChoice?.id ?? DocThemePreset.linda.rawValue }

    private static let title = "Default theme"
    private static let caption = "For documents that don't name a theme. Ask the model to make more."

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
        ThemeGrid(items: library.docChoices.map { choice in
                      ThemeGridItem(id: choice.id, name: choice.displayName) { DocThemePreview(choice: choice) }
                  },
                  selection: defaultID, shape: .pageTop, selectedLabel: "default theme",
                  testIDPrefix: "settings.docs.theme") { id in
            app.userSettings.updateThemes { $0.setDefaultDocTheme(id) }
        }
    }
}

/// A document theme as the top of a page: a heading with the theme's name, a paragraph and a point, drawn by the
/// document page itself at a fixed size and scaled to the card.
struct DocThemePreview: View {
    @Environment(\.colorScheme) private var scheme
    let choice: DocThemeChoice

    /// The width the page is laid out at before it's scaled to the card.
    static let pageWidth: CGFloat = 300

    var body: some View {
        // The theme on its own, not under the default theme it might be compared with.
        let theme = DocResolvedTheme.resolve(choice.spec, dark: scheme == .dark, library: ThemeLibrary())
        let style = DocPageStyle(theme: theme, base: 13)
        let page = DocumentPage.parse("# \(choice.displayName)\n\nA page in this theme, with a [link](https://example.com) and **bold** words.\n\n- A first point\n- A second point")
        GeometryReader { geo in
            DocPageContent(page: page, style: style, session: nil)
                .padding(.horizontal, 26)
                .padding(.top, 22)
                .frame(width: Self.pageWidth, alignment: .topLeading)
                .scaleEffect(geo.size.width / Self.pageWidth, anchor: .topLeading)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .background(style.background)
        .clipped()
        .environment(\.colorScheme, theme.followsAppearance ? scheme : (theme.palette.background.isDark ? .dark : .light))
        .accessibilityHidden(true)
    }
}
