import Foundation
import Testing
@testable import Linda

/// Document themes: the front matter the model writes (read on every streamed chunk), the built-in themes and
/// their overrides, readable colors, callouts and page breaks, what the exports carry, saved document themes
/// and the default, and what the model is told.
@MainActor
struct DocumentThemeTests {
    static let sample = """
    ---
    theme: editorial
    accent: "#9E2B25"
    cover: true
    title: The Long Game
    subtitle: "Notes: on patience"
    author: Ada Park
    date: March 2026
    ---
    # The Long Game

    Opening paragraph.

    > [!TIP] Before you start
    > Read the summary first.

    > [!warning]
    > Mind the gap.

    <!-- page-break -->

    ## Appendix

    > A plain quote.
    """

    // MARK: Front matter

    @Test func frontMatterIsReadAndHidden() {
        let page = DocumentPage.parse(Self.sample)
        #expect(page.theme.preset == .editorial)
        #expect(page.theme.accent == SlideColor(hex: 0x9E2B25))
        #expect(page.fields["subtitle"] == "Notes: on patience")
        #expect(page.blocks.first.map { if case .heading(1, let t) = $0.kind { t.text } else { "" } } == "The Long Game")
        // The cover stands in for the first heading, which repeats its title.
        #expect(page.cover?.title?.text == "The Long Game" && page.cover?.hiddenBlock == 0)
        #expect(page.cover?.subtitle?.text == "Notes: on patience" && page.cover?.author?.text == "Ada Park")
        #expect(page.visibleBlocks.first?.id == 1)
    }

    @Test func streamedChunksNeverShowFrontMatter() {
        let text = Self.sample
        var sawBlocks = false
        for end in stride(from: 1, through: text.count, by: 3) {
            let chunk = String(text.prefix(end))
            let page = DocumentPage.parse(chunk)
            let closed = chunk.components(separatedBy: "\n").dropFirst().contains { $0 == "---" }
            if !closed {
                // Unclosed front matter (or its opening line alone) draws nothing yet.
                #expect(page.blocks.isEmpty, "Chunk ending at \(end) drew blocks")
            } else if !page.blocks.isEmpty {
                sawBlocks = true
                #expect(page.theme.preset == .editorial)
            }
        }
        #expect(sawBlocks)
        #expect(DocumentPage.parse("---").blocks.isEmpty)
        // A rule then a heading isn't front matter.
        #expect(DocumentPage.parse("---\n# Title").blocks.count == 2)
    }

    @Test func coverFallsBackToTheFirstHeadingThenTheDocumentsTitle() {
        let page = DocumentPage.parse("---\ncover: yes\nauthor: Me\n---\n# Heading title\n\nText.")
        #expect(page.cover?.title?.text == "Heading title" && page.cover?.hiddenBlock == 0)
        let bare = DocumentPage.parse("---\ncover: true\n---\nJust text.", title: "Doc title")
        #expect(bare.cover?.title == nil && bare.cover?.fallbackTitle == "Doc title")
        #expect(DocumentPage.parse("---\ncover: false\ntitle: X\n---\nText").cover == nil)
    }

    // MARK: Themes

    @Test func presetsAreDistinctAndAnswerToAliases() {
        let looks = DocThemePreset.allCases.map { preset -> String in
            let t = DocResolvedTheme.resolve({ var s = DocThemeSpec(); s.preset = preset; return s }(), dark: false, library: ThemeLibrary())
            return "\(t.palette.background.hex)\(t.palette.accent.hex)\(t.headingFont)\(t.bodyFont)\(t.measure)\(t.headingStyle)"
        }
        #expect(Set(looks).count == DocThemePreset.allCases.count)
        #expect(DocThemePreset.allCases.count == 8)
        #expect(DocThemePreset("Serif") == .editorial && DocThemePreset("night") == .dark && DocThemePreset("default") == .linda)
        #expect(DocThemePreset("neon") == nil)
        for alias in DocThemePreset.aliases.keys { #expect(DocThemePreset(rawValue: alias) == nil || DocThemePreset.aliases[alias] == DocThemePreset(rawValue: alias)) }
    }

    @Test func tokensOverrideThePreset() {
        let spec = DocumentPage.parse("""
        ---
        theme: report
        background: "#FFF8E7"
        text: "#222222"
        font: didot
        body_font: charter
        measure: wide
        heading-style: caps
        nonsense: 12
        ---
        Text
        """).theme
        let theme = DocResolvedTheme.resolve(spec, dark: false, library: ThemeLibrary())
        #expect(theme.preset == .report)
        #expect(theme.palette.background == SlideColor(hex: 0xFFF8E7))
        #expect(theme.palette.text == SlideColor(hex: 0x222222))
        #expect(theme.headingFont == .didot && theme.bodyFont == .charter)
        #expect(theme.measure == .wide && theme.headingStyle == .caps)
        #expect(!theme.followsAppearance)
        // Linda's own page follows the appearance; a background of its own stops that.
        #expect(DocResolvedTheme.resolve(DocThemeSpec(), dark: true, library: ThemeLibrary()).followsAppearance)
        #expect(DocResolvedTheme.resolve(DocThemeSpec(), dark: true, library: ThemeLibrary()).palette.background.isDark)
        // Bad values are ignored.
        let bad = DocThemeSpec(fields: ["measure": "huge", "heading-style": "wavy", "accent": "not a color", "font": "comic sans"])
        #expect(bad.measure == nil && bad.headingStyle == nil && bad.accent == nil && bad.headingFont == nil)
    }

    @Test func colorsThatWouldBeHardToReadAreMadeReadable() {
        let spec = DocThemeSpec(fields: ["theme": "report", "text": "#EEEEEE", "accent": "#FFE066", "muted": "#F4F4F4"])
        let theme = DocResolvedTheme.resolve(spec, dark: false, library: ThemeLibrary())
        let page = theme.palette.background
        #expect(theme.palette.text.contrast(with: page) >= 4.5)
        #expect(theme.palette.accent.contrast(with: page) >= 3)
        #expect(theme.palette.muted.contrast(with: page) >= 3)
        for preset in DocThemePreset.allCases {
            for dark in [false, true] {
                var s = DocThemeSpec()
                s.preset = preset
                let t = DocResolvedTheme.resolve(s, dark: dark, library: ThemeLibrary())
                #expect(t.palette.text.contrast(with: t.palette.background) >= 4.5, "\(preset) text")
                for kind in DocCalloutKind.allCases {
                    #expect(t.calloutColor(kind).contrast(with: t.calloutFill(kind)) >= 2.6, "\(preset) \(kind)")
                }
            }
        }
    }

    // MARK: Callouts and page breaks

    @Test func calloutsAndPageBreaksParse() {
        let page = DocumentPage.parse(Self.sample)
        let quotes = page.blocks.compactMap { if case .quote(let q) = $0.kind { q } else { nil } }
        #expect(quotes.map(\.callout) == [.tip, .warning, nil])
        #expect(quotes[0].title?.text == "Before you start" && quotes[0].paragraphs.map(\.text) == ["Read the summary first."])
        #expect(quotes[1].title == nil && quotes[1].paragraphs.map(\.text) == ["Mind the gap."])
        #expect(page.blocks.contains { $0.kind == .pageBreak })
        // A comment that isn't a page break is hidden.
        #expect(DocumentPage.parse("A\n\n<!-- a note\nover lines -->\n\nB").blocks.count == 2)

        let blocks = DocumentMarkdown.parse(Self.sample)
        #expect(blocks.contains(.pageBreak))
        #expect(blocks.contains(.callout(kind: .tip, title: [.text("Before you start")], blocks: [.paragraph([.text("Read the summary first.")])])))
        #expect(blocks.contains(.callout(kind: .warning, title: nil, blocks: [.paragraph([.text("Mind the gap.")])])))
        #expect(blocks.contains(.quote([.paragraph([.text("A plain quote.")])])))
    }

    // MARK: Exports

    @Test func htmlCarriesTheTheme() {
        let html = DocumentExport.html(title: "The Long Game", markdown: Self.sample, library: ThemeLibrary())
        #expect(html.contains("background: #FBF8F2"))
        #expect(html.contains("color: #22201C"))
        #expect(html.contains("\"Baskerville\"") && html.contains("\"Charter\""))
        #expect(html.contains("max-width: 6.0in"))
        #expect(html.contains("<header class=\"cover\">") && html.contains("<h1 class=\"cover-title\">The Long Game</h1>"))
        #expect(html.contains("Notes: on patience") && html.contains("Ada Park · March 2026"))
        #expect(!html.contains("<h1>The Long Game</h1>"))  // the cover stands in for it
        #expect(html.contains("<div class=\"callout callout-tip\">") && html.contains("<p class=\"callout-title\">Before you start</p>"))
        #expect(html.contains("<p class=\"callout-title\">Warning</p>"))
        #expect(html.contains("<div class=\"page-break\"></div>") && html.contains("page-break-after: always"))
        let report = DocumentExport.html(title: "R", markdown: "---\ntheme: technical\n---\n# R", library: ThemeLibrary())
        #expect(report.contains("border-left: 4px solid #0E7490"))
        // Without a theme, the page is Linda's plain one.
        let plain = DocumentExport.html(title: "P", markdown: "# P", library: ThemeLibrary())
        #expect(plain.contains("background: #FFFFFF") && plain.contains("<h1>P</h1>") && !plain.contains("class=\"cover\""))
    }

    @Test func docxCarriesTheTheme() throws {
        let data = DocumentExport.docx(title: "The Long Game", markdown: Self.sample, library: ThemeLibrary())
        let files = try ZipReader.entries(data)
        let document = String(decoding: try #require(files["word/document.xml"]), as: UTF8.self)
        let styles = String(decoding: try #require(files["word/styles.xml"]), as: UTF8.self)
        let settings = String(decoding: try #require(files["word/settings.xml"]), as: UTF8.self)
        #expect(document.contains("<w:background w:color=\"FBF8F2\"/>") && settings.contains("<w:displayBackgroundShape/>"))
        #expect(document.contains("<w:br w:type=\"page\"/>"))
        #expect(document.contains("<w:pStyle w:val=\"Title\"/>") && document.contains("The Long Game"))
        #expect(document.contains("Before you start") && document.contains(">Warning<"))
        #expect(document.contains("w:left=\"1800\""))  // a narrow measure: 1.25in side margins
        #expect(styles.contains("w:ascii=\"Baskerville\"") && styles.contains("w:ascii=\"Charter\""))
        #expect(styles.contains("<w:color w:val=\"22201C\"/>"))
        let tip = DocResolvedTheme.resolve(DocumentPage.parse(Self.sample).theme, dark: false, library: ThemeLibrary()).calloutColor(.tip).hex
        #expect(document.contains("w:color=\"\(tip)\""))
        let plain = String(decoding: try #require(try ZipReader.entries(DocumentExport.docx(title: "P", markdown: "# P", library: ThemeLibrary()))["word/document.xml"]), as: UTF8.self)
        #expect(!plain.contains("w:background"))
    }

    @Test func pdfPaintsAThemedPageToItsEdges() async throws {
        let pdf = try await DocumentExport.pdf(title: "Dark", markdown: "---\ntheme: dark\n---\n# Dark\n\nText.", library: ThemeLibrary())
        #expect(pdf.starts(with: Data("%PDF".utf8)))
        let painted = DocumentExport.paintingBackground(pdf, color: SlideColor(hex: 0x16181D))
        #expect(painted.count > 0)
    }

    // MARK: Saved document themes

    static let house = SavedTheme(id: "acme-house", name: "Acme House", description: "Acme reports",
                                  tokens: ["base": "report", "accent": "#0055AA", "measure": "wide"], createdBy: .model)

    @Test func savedDocThemesResolveAfterBuiltInsAndBeforeTheDefault() {
        var library = ThemeLibrary()
        library.docs = [Self.house, SavedTheme(id: "editorial", name: "Editorial", tokens: ["base": "dark"])]
        let named = library.effectiveDoc(DocumentPage.parse("---\ntheme: acme-house\nmeasure: narrow\n---\nA").theme)
        #expect(named.preset == .report && named.accent == SlideColor(hex: 0x0055AA))
        #expect(named.measure == .narrow)  // the document's own token wins
        #expect(library.effectiveDoc(named) == named)
        #expect(library.effectiveDoc(DocumentPage.parse("---\ntheme: \"Acme House\"\n---\nA").theme).preset == .report)
        // A built-in name wins over a saved theme that took it.
        #expect(library.effectiveDoc(DocumentPage.parse("---\ntheme: editorial\n---\nA").theme).preset == .editorial)
        // No theme or an unknown one: the default, else Linda's.
        #expect(library.effectiveDoc(DocThemeSpec()).preset == nil)
        library.setDefaultDocTheme("acme-house")
        #expect(library.defaults["docs"] == "acme-house")
        for markdown in ["A", "---\ntheme: neon\n---\nA"] {
            #expect(library.effectiveDoc(DocumentPage.parse(markdown).theme).accent == SlideColor(hex: 0x0055AA))
        }
        #expect(DocResolvedTheme.resolve(DocThemeSpec(), dark: false, library: library).measure == .wide)
        library.setDefaultDocTheme("linda")
        #expect(library.defaults["docs"] == nil)
        #expect(library.docChoices.map(\.id) == DocThemePreset.allCases.map(\.rawValue) + ["acme-house", "editorial"])
        #expect(library.docChoice(named: "ACME-HOUSE") == .saved(Self.house))
        // Slide and document defaults are separate.
        library.setDefaultSlideTheme("midnight")
        #expect(library.defaultDocChoice == nil && library.defaultSlideChoice == .builtIn(.midnight))
    }

    @Test func settingsKeepTheDocDefaultBesideTheSlidesOne() {
        let settings = UserSettings()
        settings.updateThemes { $0.setDefaultSlideTheme("paper") }
        settings.updateThemes { $0.setDefaultDocTheme("academic") }
        #expect(settings.ui[ThemeLibrary.key]?["default"]?["docs"]?.string == "academic")
        #expect(settings.ui[ThemeLibrary.key]?["default"]?["slides"]?.string == "paper")
    }

    @Test func theModelIsToldTheDocThemesAndTheDefault() {
        var library = ThemeLibrary()
        library.docs = [Self.house, SavedTheme(id: "plain-letter", name: "Plain Letter", tokens: ["base": "memo", "font": "georgia"])]
        let text = DocumentTool.themesContext(library) ?? ""
        #expect(text.contains("saved document themes"))
        #expect(text.contains("- acme-house \"Acme House\": Acme reports (made with save_theme)"))
        #expect(text.contains("- plain-letter \"Plain Letter\": based on memo, font georgia (made by the user)"))
        #expect(!text.contains("saved slide themes"))
        library.setDefaultDocTheme("warm")
        #expect(DocumentTool.themesContext(library)?.contains("default document theme is warm") == true)
        let instructions = DocumentTool.instructions(canEdit: true)
        for preset in DocThemePreset.allCases { #expect(instructions.contains(preset.rawValue)) }
        #expect(instructions.contains("[!NOTE]") && instructions.contains("<!-- page-break -->") && instructions.contains("cover: true"))
        #expect(instructions.contains("kind \"slides\" or \"docs\""))
    }

    @Test func theToolSavesDocThemesWithAKind() throws {
        #expect(DocumentTool.revision >= 6)
        let source = try #require(DocumentTool.source)
        #expect(source.contains("kind: str = \"slides\""))
        #expect(source.contains("async def delete_theme(self, name: str, kind: str = \"slides\""))
        #expect(source.contains("measure: str = \"\"") && source.contains("heading_style: str = \"\""))
        #expect(source.contains("library[kind_key]"))
        for preset in DocThemePreset.allCases { #expect(source.contains("\"\(preset.rawValue)\": (\"#")) }
        for alias in DocThemePreset.aliases.keys { #expect(source.contains("\"\(alias)\": \"")) }
        for key in SavedTheme.docTokenKeys where key != "base" { #expect(source.contains("\"\(key)\"")) }
        #expect(source.contains("\"plain\", \"rule\", \"accent-bar\", \"caps\"") && source.contains("\"narrow\", \"normal\", \"wide\""))
        #expect(ThemeSkill.revision >= 2 && ThemeSkill.revision(of: ThemeSkill.content) == ThemeSkill.revision)
        #expect(ThemeSkill.name == "Theme designer" && ThemeSkill.content.contains("kind \"docs\""))
        for preset in DocThemePreset.allCases { #expect(ThemeSkill.content.contains(preset.rawValue)) }
    }

    @Test func libraryPreviewsSkipFrontMatterAndMarkers() {
        let preview = LibraryIndex.preview(Self.sample, title: "The Long Game")
        #expect(!preview.contains("theme") && !preview.contains("[!TIP]") && !preview.contains("page-break"))
        #expect(preview.hasPrefix("Opening paragraph."))
        #expect(preview.contains("Before you start"))
    }
}
