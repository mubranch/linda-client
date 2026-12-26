import SwiftUI
import Testing
@testable import Linda

/// The app's color themes: each one complete and readable, and the chosen one kept across launches.
@MainActor
@Suite(.serialized)
struct AppThemeTests {
    @Test func idsAreUniqueAndNamed() {
        let ids = AppTheme.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(Set(AppTheme.all.map(\.name)).count == ids.count)
        for theme in AppTheme.all {
            #expect(!theme.id.isEmpty)
            #expect(!theme.name.isEmpty)
            #expect(!theme.blurb.isEmpty)
            #expect(AppTheme.named(theme.id) == theme)
        }
        // "" is the system look, never a theme.
        #expect(!ids.contains(""))
        #expect(AppTheme.named("") == nil)
        #expect(AppTheme.named("no-such-theme") == nil)
    }

    @Test func namesAreOurOwn() {
        for theme in AppTheme.all {
            let words = (theme.name + " " + theme.blurb).lowercased()
            for taken in ["sundell", "xcode", "hermes", "nous"] { #expect(!words.contains(taken), "\(theme.name)") }
        }
    }

    @Test func contrastIsMeasuredAsWCAGDoes() {
        #expect(abs(AppTheme.contrast(.white, .black) - 21) < 0.01)
        #expect(abs(AppTheme.contrast(Color(rgb: 0x777777), .white) - 4.48) < 0.01)
        #expect(AppTheme.contrast(Color(rgb: 0x123456), Color(rgb: 0x123456)) == 1)
    }

    @Test(arguments: AppTheme.all.map(\.id))
    func textIsReadable(id: String) throws {
        let theme = try #require(AppTheme.named(id))
        #expect(AppTheme.contrast(theme.text, theme.canvas) >= 4.5)
        #expect(AppTheme.contrast(theme.text, theme.surface) >= 4.5)
        #expect(AppTheme.contrast(theme.text, theme.sidebar) >= 4.5)
        #expect(AppTheme.contrast(theme.text, theme.userBubble) >= 4.5)
        #expect(AppTheme.contrast(theme.text, theme.selection) >= 4.5)
        #expect(AppTheme.contrast(theme.secondaryText, theme.canvas) >= 3)
        #expect(AppTheme.contrast(theme.secondaryText, theme.sidebar) >= 3)
        #expect(AppTheme.contrast(theme.accent, theme.canvas) >= 3)
        // Filled buttons: their label on the accent.
        #expect(AppTheme.contrast(theme.onAccent, theme.accent) >= 4.5)
    }

    @Test(arguments: AppTheme.all.map(\.id))
    func codeIsReadable(id: String) throws {
        let theme = try #require(AppTheme.named(id))
        let s = theme.syntax
        #expect(AppTheme.contrast(s.plain, theme.codeBackground) >= 4.5)
        for color in [s.keyword, s.string, s.type, s.call, s.number, s.property, s.tag, s.preprocessing] {
            #expect(AppTheme.contrast(color, theme.codeBackground) >= 3)
        }
        #expect(AppTheme.contrast(s.comment, theme.codeBackground) >= 2.5)
    }

    @Test func darkThemesAreDarkAndLightOnesLight() {
        for theme in AppTheme.all {
            let lighterText = AppTheme.contrast(theme.text, .black) > AppTheme.contrast(theme.canvas, .black)
            #expect(lighterText == (theme.scheme == .dark), "\(theme.name)")
        }
    }

    /// Puts the saved theme and the theme in use back as they were.
    private func keepingTheme(_ body: () -> Void) {
        let saved = UserDefaults.standard.string(forKey: "look.theme")
        let inUse = ThemeStore.shared.theme
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: "look.theme") }
            else { UserDefaults.standard.removeObject(forKey: "look.theme") }
            ThemeStore.shared.theme = inUse
        }
        body()
    }

    @Test func lookKeepsItsThemeAcrossLaunches() {
        keepingTheme {
            let look = Look()
            look.themeID = "neon"
            #expect(UserDefaults.standard.string(forKey: "look.theme") == "neon")
            #expect(ThemeStore.shared.theme?.id == "neon")
            #expect(look.accent == AppTheme.neon.accent)
            #expect(look.tint == AppTheme.neon.userBubble)

            // Settings offers no color themes any more, so a launch doesn't apply a saved one.
            let next = Look()
            #expect(next.themeID == "")
            #expect(next.theme == nil)
            #expect(ThemeStore.shared.theme == nil)

            next.reset()
            #expect(next.themeID == "")
            #expect(UserDefaults.standard.string(forKey: "look.theme") == "")
            #expect(ThemeStore.shared.theme == nil)
            #expect(Look().theme == nil)
        }
    }

    @Test func aTransientLookLeavesTheAppsThemeAlone() {
        keepingTheme {
            let look = Look()
            look.themeID = "dusk"
            let copy = look.transient()
            #expect(copy.themeID == "dusk")
            // A copy never saves; and since a launch applies no saved theme, making one leaves none in use.
            copy.themeID = "tide"
            #expect(ThemeStore.shared.theme == nil)
            #expect(UserDefaults.standard.string(forKey: "look.theme") == "dusk")
            copy.themeID = ""
            #expect(UserDefaults.standard.string(forKey: "look.theme") == "dusk")
        }
    }

    @Test func paletteFollowsTheTheme() {
        keepingTheme {
            ThemeStore.shared.theme = nil
            #expect(Palette.canvas == Color("CanvasBackground"))
            #expect(Palette.hover == Color.primary.opacity(0.09))
            ThemeStore.shared.theme = .ember
            #expect(Palette.canvas == AppTheme.ember.canvas)
            #expect(Palette.sidebar == AppTheme.ember.sidebar)
            #expect(Palette.composerFill == AppTheme.ember.surface)
            #expect(Palette.composerBorder == AppTheme.ember.border)
            #expect(Palette.text == AppTheme.ember.text)
            #expect(Palette.hover == AppTheme.ember.text.opacity(0.09))
            #expect(Palette.codeBackground == AppTheme.ember.codeBackground)
        }
    }

    @Test func codeTakesTheThemesColors() {
        keepingTheme {
            let code = "let name = \"Linda\" // hi\n"
            func colors(_ text: AttributedString) -> Set<Color> { Set(text.runs.compactMap(\.foregroundColor)) }

            ThemeStore.shared.theme = nil
            let system = colors(SyntaxHighlighter.highlight(code, language: "swift"))
            #expect(system == [.purple, .green, .secondary])

            ThemeStore.shared.theme = .workbench
            let syntax = AppTheme.workbench.syntax
            let themed = colors(SyntaxHighlighter.highlight(code, language: "swift"))
            #expect(themed == [syntax.plain, syntax.keyword, syntax.string, syntax.comment])

            // Colored again for another theme, not taken from what was remembered for the last one.
            ThemeStore.shared.theme = .neon
            #expect(colors(SyntaxHighlighter.highlight(code, language: "swift")).contains(AppTheme.neon.syntax.keyword))
        }
    }
}
