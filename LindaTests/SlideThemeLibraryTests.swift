import Foundation
import Testing
@testable import Linda

/// Saved slide themes: how they're kept in Open WebUI's `ui` settings, how a deck's `theme:` finds one (or
/// the default theme), what the model is told, and the tool functions and skill that make them.
@MainActor
struct SlideThemeLibraryTests {
    static let acme = SavedTheme(id: "acme-brand", name: "Acme Brand", description: "Navy and amber for Acme decks",
                                 tokens: ["base": "midnight", "accent": "#F59E0B", "font": "futura"], createdBy: .model,
                                 createdAt: Date(timeIntervalSince1970: 1_765_000_000))

    static var library: ThemeLibrary {
        var library = ThemeLibrary()
        library.slides = [acme]
        return library
    }

    // MARK: Storage

    @Test func roundTripsThroughJSONKeepingUnknownKeys() {
        let json: JSONValue = [
            "version": 1,
            "slides": [Self.acme.json, ["id": "acme-brand", "name": "Duplicate"], ["name": ""]],
            "docs": [["id": "letter", "name": "Letter", "tokens": ["font": "serif"]]],
            "default": ["slides": "acme-brand", "docs": "letter"],
            "future": ["x": 1],
        ]
        let library = ThemeLibrary(json: json)
        #expect(library.slides == [Self.acme])  // the first of each id, and none without a name
        #expect(library.docs.map(\.id) == ["letter"])
        #expect(library.defaults == ["slides": "acme-brand", "docs": "letter"])
        #expect(ThemeLibrary(json: library.json) == library)
        #expect(library.json["future"]?["x"]?.int == 1)
        #expect(library.json["slides"]?[0]?["tokens"]?["accent"]?.string == "#F59E0B")
        #expect(library.json["slides"]?[0]?["created_by"]?.string == "model")
        #expect(ThemeLibrary(json: nil) == ThemeLibrary())
    }

    @Test func savingTheDefaultKeepsTheOtherSettings() {
        let settings = UserSettings()
        settings.set("system", .string("Be brief"))
        settings.set(ThemeLibrary.key, Self.library.json)
        settings.updateThemes { $0.setDefaultSlideTheme("acme-brand") }
        #expect(settings.ui["system"]?.string == "Be brief")
        #expect(settings.themes.slides == [Self.acme])
        #expect(settings.themes.defaults["slides"] == "acme-brand")
        #expect(settings.ui[ThemeLibrary.key]?["default"]?["slides"]?.string == "acme-brand")
        // Linda's own theme is the default when none is set.
        settings.updateThemes { $0.setDefaultSlideTheme(SlideThemePreset.linda.rawValue) }
        #expect(settings.themes.defaults["slides"] == nil)
        #expect(settings.ui["system"]?.string == "Be brief")
    }

    // MARK: Resolution

    @Test func aSavedThemeIsItsBaseWithItsTokensUnderTheDecksOwn() {
        let spec = SlideDeck.parse("---\ntheme: acme-brand\nfont: serif\n---\n# A").theme
        #expect(spec.preset == nil && spec.name == "acme-brand")
        let effective = Self.library.effective(spec)
        #expect(effective.preset == .midnight)
        #expect(effective.accent == SlideColor(hex: 0xF59E0B))
        #expect(effective.headingFont == .serif)  // the deck's own token wins
        #expect(Self.library.effective(effective) == effective)
        // By its shown name too.
        #expect(Self.library.effective(SlideDeck.parse("---\ntheme: \"Acme Brand\"\n---\n# A").theme).accent == SlideColor(hex: 0xF59E0B))
        let resolved = SlideResolvedTheme.resolve(spec, dark: false, library: Self.library)
        #expect(resolved.palette.background == SlideThemePreset.midnight.palette(dark: false).background)
        #expect(resolved.headingFont == .serif)
    }

    @Test func builtInNamesWinThenSavedThenTheDefault() {
        var library = Self.library
        // A saved theme that somehow took a built-in name never hides the built-in one.
        library.slides.append(SavedTheme(id: "midnight", name: "Midnight", tokens: ["base": "paper"]))
        library.setDefaultSlideTheme("acme-brand")
        #expect(library.effective(SlideDeck.parse("---\ntheme: midnight\n---\n# A").theme).preset == .midnight)
        #expect(library.effective(SlideDeck.parse("---\ntheme: midnight\n---\n# A").theme).accent == nil)
        // No theme, or an unknown one: the default theme, under the deck's own tokens.
        for markdown in ["# A", "---\ntheme: neon-dreams\n---\n# A"] {
            let effective = library.effective(SlideDeck.parse(markdown).theme)
            #expect(effective.preset == .midnight && effective.accent == SlideColor(hex: 0xF59E0B))
        }
        let accented = library.effective(SlideDeck.parse("---\naccent: \"#00FF00\"\n---\n# A").theme)
        #expect(accented.accent == SlideColor(hex: 0x00FF00) && accented.headingFont == .futura)
        // A built-in default.
        library.setDefaultSlideTheme("ocean")
        #expect(library.effective(SlideThemeSpec()).preset == .ocean)
        // A default that's gone: Linda's own.
        library.setDefaultSlideTheme("deleted-theme")
        #expect(library.defaultSlideChoice == nil)
        #expect(SlideResolvedTheme.resolve(SlideThemeSpec(), dark: false, library: library)
            == SlideResolvedTheme.resolve(SlideThemeSpec(), dark: false, library: ThemeLibrary()))
    }

    @Test func choicesListBuiltInThemesFirst() {
        let ids = Self.library.slideChoices.map(\.id)
        #expect(ids == SlideThemePreset.allCases.map(\.rawValue) + ["acme-brand"])
        #expect(Self.library.slideChoice(named: "dark") == .builtIn(.slate))
        #expect(Self.library.slideChoice(named: "ACME-BRAND") == .saved(Self.acme))
        #expect(Self.library.slideChoice(named: "nope") == nil)
    }

    @Test func namesBecomeSlugsAsTheToolMakesThem() {
        #expect(ThemeLibrary.slug("Acme Brand") == "acme-brand")
        #expect(ThemeLibrary.slug("  Café — Noir!! ") == "cafe-noir")
        #expect(ThemeLibrary.slug("***").isEmpty)
        #expect(ThemeLibrary.slug(String(repeating: "a", count: 60)).count == 40)
    }

    // MARK: What the model sees

    @Test func theSystemMessageListsSavedThemesAndTheDefault() {
        #expect(DocumentTool.themesContext(ThemeLibrary()) == nil)
        var library = Self.library
        library.slides.append(SavedTheme(id: "plain", name: "Plain", tokens: ["base": "mono", "accent": "#0055FF"]))
        let text = DocumentTool.themesContext(library) ?? ""
        #expect(text.contains("- acme-brand \"Acme Brand\": Navy and amber for Acme decks (made with save_theme)"))
        #expect(text.contains("- plain \"Plain\": based on mono, accent #0055FF (made by the user)"))
        #expect(!text.contains("default slide theme"))
        library.setDefaultSlideTheme("acme-brand")
        #expect(DocumentTool.themesContext(library)?.contains("default slide theme is acme-brand") == true)
        // A built-in default alone is still worth saying.
        var builtIn = ThemeLibrary()
        builtIn.setDefaultSlideTheme("paper")
        #expect(DocumentTool.themesContext(builtIn)?.contains("default slide theme is paper") == true)
        #expect(DocumentTool.instructions(canEdit: true).contains("save_theme"))
    }

    @Test func theToolHasTheThemeFunctionsAndKnowsEveryBuiltInName() throws {
        #expect(DocumentTool.revision >= 5)
        let source = try #require(DocumentTool.source)
        #expect(source.contains("async def save_theme(") && source.contains("async def delete_theme("))
        #expect(source.contains("__user__: dict = None"))
        #expect(source.contains("update_user_settings_by_id") && source.contains("SETTINGS_KEY = \"\(ThemeLibrary.key)\""))
        for preset in SlideThemePreset.allCases { #expect(source.contains("\"\(preset.rawValue)\": (\"#")) }
        for alias in SlideThemePreset.aliases.keys { #expect(source.contains("\"\(alias)\": \"")) }
        for font in SlideFont.allCases { #expect(source.contains("\"\(font.rawValue)\"")) }
        for key in SavedTheme.tokenKeys where key != "base" { #expect(source.contains("\"\(key)\"")) }
    }

    @Test func themeCallsAreApprovedAndNeverTakenForDocuments() {
        let call: JSONValue = ["type": "function_call", "name": "save_theme", "call_id": "c1", "arguments": "{}"]
        #expect(DocumentTool.isThemeCall(call) && !DocumentTool.isCall(call))
        #expect(DocumentTool.isToolName("save_theme") && DocumentTool.isToolName("linda_documents_delete_theme"))
        #expect(DocumentTool.themeOperation(of: "linda_documents_save_theme") == .save)
        #expect(!DocumentTool.isThemeCall(["type": "function_call", "name": "save_themes"]))
    }

    @Test func theSkillCarriesItsRevision() {
        #expect(ThemeSkill.revision(of: ThemeSkill.content) == ThemeSkill.revision)
        #expect(ThemeSkill.revision(of: "# Old copy") == 0)
        #expect(ThemeSkill.revision(of: nil) == 0)
        #expect(ThemeSkill.content.contains("save_theme") && ThemeSkill.content.contains("4.5:1"))
        for font in SlideFont.allCases { #expect(ThemeSkill.content.contains(font.rawValue)) }
        #expect(WorkspaceSkill.isValidID(ThemeSkill.id))
    }

    // MARK: Refreshing after the model saves one

    /// A reply that called save_theme makes Linda reload the settings the tool changed on the server.
    @Test func aFinishedSaveThemeCallReloadsTheThemes() async throws {
        URLProtocol.registerClass(ThemeStubServer.self)
        defer { URLProtocol.unregisterClass(ThemeStubServer.self) }
        let saved = Self.acme.json
        ThemeStubServer.settings = #"{"ui":{"system":"Be brief"}}"#
        let app = AppModel()
        let api = APIClient(baseURL: URL(string: "https://themes.linda.test")!, token: "t")
        app.useForTesting(api: api)
        await app.userSettings.load(api: api)
        #expect(app.userSettings.themes.slides.isEmpty)

        // The tool wrote the theme into the person's settings on the server.
        let data = try JSONEncoder().encode(JSONValue.object(["ui": ["system": "Be brief", "linda_themes": ["slides": [saved]]]]))
        ThemeStubServer.settings = String(decoding: data, as: UTF8.self)
        let chat = ChatController(app: app)
        let user = ChatMessage(id: "u1", parentId: nil, role: "user", content: "Make an Acme theme", done: true)
        var reply = ChatMessage(id: "r1", parentId: "u1", role: "assistant", content: "Saved.", done: true)
        reply.output = [["type": "function_call", "name": "save_theme", "call_id": "c1", "arguments": "{\"name\":\"Acme Brand\"}", "status": "completed"],
                        ["type": "function_call_output", "call_id": "c1", "output": [["type": "input_text", "text": "Saved."]]]]
        chat.seed([user, reply], chatId: "c")
        app.replyFinished(chat)
        for _ in 0..<1000 where app.userSettings.themes.slides.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(app.userSettings.themes.slides.map(\.id) == ["acme-brand"])
        #expect(SlideThemeStore.shared.library.slides.map(\.id) == ["acme-brand"])
        app.userSettings.reset()
    }
}

/// Answers GET /api/v1/users/user/settings on themes.linda.test with `settings`; anything else is a 404.
final class ThemeStubServer: URLProtocol {
    nonisolated(unsafe) static var settings = "{}"

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "themes.linda.test" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let isSettings = request.httpMethod == "GET" && request.url?.path == "/api/v1/users/user/settings"
        let body = isSettings ? Self.settings : #"{"detail":"Not Found"}"#
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: isSettings ? 200 : 404, httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
